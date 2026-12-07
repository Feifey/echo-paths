import ARKit
import Vision

/// What "What's ahead?" found, using Apple's on-device Vision models plus LiDAR distance.
/// Nothing leaves the phone.
struct Recognition {
    struct Person { let azimuth: Float; let distance: Float? }
    /// A QR code in view: what it says, and where it is in the room (nil when LiDAR can't measure it).
    struct Code { let payload: String; let position: SIMD3<Float>?; let azimuth: Float }

    var people: [Person] = []
    /// Spoken name of the object at the center of the view, such as "Curtain".
    var object: String?
    /// True when the model is fairly sure; otherwise say "maybe".
    var objectConfident = false
    /// Text read from a sign or label near the center.
    var text: String?
    /// QR codes anywhere in view, such as the info codes next to artworks in a museum.
    var codes: [Code] = []
}

enum Recognizer {
    /// Vision's image classifier knows about 1,300 labels. Only these are useful for getting around;
    /// everything else (scene words like "structure" or "indoor") is ignored.
    static let names: [String: String] = [
        "curtain": "Curtain", "door": "Door", "window": "Window",
        "chair": "Chair", "armchair": "Armchair", "folding_chair": "Chair", "swivel_chair": "Chair",
        "chair_other": "Chair", "high_chair": "High chair", "stool": "Stool", "sofa": "Sofa", "bench": "Bench",
        "table": "Table", "desk": "Desk", "kitchen_countertop": "Counter", "bed": "Bed",
        "bookshelf": "Bookshelf", "cabinet": "Cabinet", "closet": "Closet", "refrigerator": "Fridge",
        "kitchen_sink": "Sink", "toilet_seat": "Toilet", "piano": "Piano", "lamp": "Lamp",
        "television": "TV", "computer_monitor": "Monitor", "computer": "Computer", "laptop": "Laptop",
        "whiteboard": "Whiteboard", "painting": "Painting", "clock": "Clock",
        "stairs": "Stairs", "elevator": "Elevator", "escalator": "Escalator",
        "people": "People", "crowd": "Crowd",
        "plant": "Plant", "decorative_plant": "Plant", "tree": "Tree", "fence": "Fence", "pole": "Pole",
        "sign": "Sign", "street_sign": "Street sign", "traffic_light": "Traffic light",
        "crosswalk": "Crosswalk", "sidewalk": "Sidewalk",
        "bicycle": "Bicycle", "scooter": "Scooter", "motorcycle": "Motorcycle", "car": "Car", "bus": "Bus",
        "stroller": "Stroller", "wheelchair": "Wheelchair", "shopping_cart": "Cart", "cart": "Cart",
        "trash_can": "Trash can", "cardboard_box": "Box", "suitcase": "Suitcase", "luggage": "Luggage",
        "backpack": "Backpack", "bag": "Bag", "umbrella": "Umbrella", "bottle": "Bottle", "cup": "Cup",
        "dog": "Dog", "cat": "Cat",
    ]

    /// People and objects take about 0.1–0.2 s; reading text takes longer, so it can run on its own.
    static func run(_ frame: ARFrame, orientation: CGImagePropertyOrientation,
                    objects: Bool = true, readText: Bool) -> Recognition {
        let handler = VNImageRequestHandler(cvPixelBuffer: frame.capturedImage, orientation: orientation)

        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false

        // Look at the middle of the view: that's what's ahead, not what's off to the side.
        let classify = VNClassifyImageRequest()
        classify.regionOfInterest = CGRect(x: 0.2, y: 0.25, width: 0.6, height: 0.5)

        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.minimumTextHeight = 0.03
        text.regionOfInterest = CGRect(x: 0.1, y: 0.15, width: 0.8, height: 0.7)

        // QR codes anywhere in the picture. Fast; range is about 10 times the code's width.
        let barcodes = VNDetectBarcodesRequest()
        barcodes.symbologies = [.qr]

        var requests: [VNRequest] = objects ? [humans, classify, barcodes] : []
        if readText { requests.append(text) }
        try? handler.perform(requests)

        var result = Recognition()
        let pose = Pose(frame.camera.transform)

        // People, with LiDAR distance at the middle of each body.
        for obs in (humans.results ?? []) where obs.confidence > 0.5 {
            let raw = rawPoint(CGPoint(x: obs.boundingBox.midX, y: obs.boundingBox.midY), orientation)
            if let p = DepthScan.worldPoint(frame, rawX: raw.x, rawY: raw.y) {
                let rel = pose.relative(p)
                result.people.append(.init(azimuth: rel.azimuth, distance: rel.distance))
            } else {
                // No depth: estimate direction from where the person is in the picture.
                result.people.append(.init(azimuth: Float(obs.boundingBox.midX - 0.5) * 0.85, distance: nil))
            }
        }
        result.people.sort { ($0.distance ?? 99) < ($1.distance ?? 99) }

        for obs in (barcodes.results ?? []) {
            guard let payload = obs.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !payload.isEmpty else { continue }
            let raw = rawPoint(CGPoint(x: obs.boundingBox.midX, y: obs.boundingBox.midY), orientation)
            let p = DepthScan.worldPoint(frame, rawX: raw.x, rawY: raw.y)
            let az = p.map { pose.relative($0).azimuth } ?? Float(obs.boundingBox.midX - 0.5) * 0.85
            result.codes.append(.init(payload: payload, position: p, azimuth: az))
        }

        if let best = (classify.results ?? []).first(where: { names[$0.identifier] != nil && $0.confidence >= 0.15 }) {
            let name = names[best.identifier]!
            // Don't say "People" when the person detector already counted them.
            if !(result.people.count > 0 && (name == "People" || name == "Crowd")) {
                result.object = name
                result.objectConfident = best.confidence >= 0.35
            }
        }

        if readText {
            let lines = (text.results ?? [])
                .compactMap { $0.topCandidates(1).first }
                .filter { $0.confidence >= 0.5 && $0.string.count >= 2 }
                .prefix(2)
                .map(\.string)
            let joined = lines.joined(separator: ", ")
            if !joined.isEmpty { result.text = String(joined.prefix(60)) }
        }
        return result
    }

    /// The interface orientation's matching image orientation for the back camera.
    static func imageOrientation(for o: UIInterfaceOrientation) -> CGImagePropertyOrientation {
        switch o {
        case .portraitUpsideDown: return .left
        case .landscapeLeft: return .down
        case .landscapeRight: return .up
        default: return .right
        }
    }

    /// Vision's point (0...1, origin bottom-left of the upright image) → the sensor image (0...1, origin top-left).
    private static func rawPoint(_ p: CGPoint, _ o: CGImagePropertyOrientation) -> CGPoint {
        switch o {
        case .right: return CGPoint(x: 1 - p.y, y: 1 - p.x)
        case .left: return CGPoint(x: p.y, y: p.x)
        case .down: return CGPoint(x: 1 - p.x, y: p.y)
        default: return CGPoint(x: p.x, y: 1 - p.y)
        }
    }
}
