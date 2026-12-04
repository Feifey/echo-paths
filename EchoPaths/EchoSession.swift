import ARKit
import Combine
import RealityKit
import SwiftUI

enum Mode: String, CaseIterable, Identifiable {
    case sense = "Sense"
    case path = "Path"
    case guide = "Guide"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .sense: return "hand.raised.fill"
        case .path: return "arrow.triangle.branch"
        case .guide: return "location.north.line.fill"
        }
    }

    /// VoiceOver hint for the mode button.
    var hint: String {
        switch self {
        case .sense: return "Vibrates faster as things in front of you get closer."
        case .path: return "Plays a sound from the direction with the most open space."
        case .guide: return "Leads you to a saved point with sound and vibration."
        }
    }

    var spokenHelp: String {
        switch self {
        case .sense: return "Sense. The phone taps faster as things get closer."
        case .path: return "Path. Follow the sound toward open space."
        case .guide: return "Guide."
        }
    }
}

struct SavedPoint: Identifiable, Hashable {
    let id: UUID
    let name: String
    var position: SIMD3<Float>
}

/// Runs the AR session and turns what the LiDAR sees into vibration, sound and speech.
final class EchoSession: NSObject, ObservableObject, ARSessionDelegate {
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    let supportsLiDAR = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)

    @Published private(set) var mode: Mode = .sense
    @Published private(set) var status = "Starting…"
    @Published private(set) var readout = ""
    @Published private(set) var points: [SavedPoint] = []
    @Published private(set) var target: SavedPoint?
    @Published private(set) var hasSavedMap = false
    /// The moving scan mesh is off by default when Reduce Motion is on.
    @Published var showScan = !UIAccessibility.isReduceMotionEnabled { didSet { applyDebugOptions() } }
    /// User-controlled pause for all automatic sound, vibration and speech (WCAG 2.2.2).
    @Published private(set) var feedbackPaused = false
    /// True while onboarding is on screen, so guidance doesn't buzz underneath it.
    var paused = false
    private var lastSpokenDirection = ""
    private var nextDirectionSpeech: CFTimeInterval = 0

    private let haptics = Haptics()
    private let audio = SpatialAudio()
    private let voice = Voice()
    private let work = DispatchQueue(label: "echo.depth", qos: .userInitiated)

    private var reading: DepthReading?
    private var analyzing = false
    private var lastAnalysis: TimeInterval = 0
    private var timer: Timer?
    private var nextTap: CFTimeInterval = 0
    private var nextPing: CFTimeInterval = 0
    private var nextSpeech: CFTimeInterval = 0
    private var anchorsByID: [UUID: ARAnchor] = [:]
    private var visuals: [UUID: AnchorEntity] = [:]
    private var wasRelocalizing = false
    private var pendingPointed: SIMD3<Float>?
    private var pendingStanding: SIMD3<Float>?

    private static let pointPrefix = "ep:"
    private static var mapURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("echo-paths.worldmap")
    }

    override init() {
        super.init()
        hasSavedMap = FileManager.default.fileExists(atPath: Self.mapURL.path)
    }

    // MARK: - Lifecycle

    func start() {
        guard supportsLiDAR else {
            status = "This prototype needs an iPhone with LiDAR (a Pro model)."
            return
        }
        guard timer == nil else { return }
        arView.session.delegate = self
        arView.renderOptions.insert(.disableMotionBlur)
        applyDebugOptions()
        arView.session.run(makeConfig())

        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        voice.say("Echo Paths. " + Mode.sense.spokenHelp)
    }

    private func makeConfig(map: ARWorldMap? = nil) -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            c.sceneReconstruction = .meshWithClassification
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            c.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            c.frameSemantics.insert(.sceneDepth)
        }
        c.initialWorldMap = map
        return c
    }

    private func applyDebugOptions() {
        arView.debugOptions = showScan ? [.showSceneUnderstanding] : []
    }

    // MARK: - Modes

    func select(_ m: Mode, announce: Bool = true) {
        mode = m
        nextPing = 0
        nextSpeech = CACurrentMediaTime() + 3
        guard announce else { return }
        if m == .guide {
            if let target {
                voice.say("Guiding to \(target.name).")
            } else {
                voice.say("Guide. Mark a point first, then choose it from Points.")
            }
        } else {
            voice.say(m.spokenHelp)
        }
    }

    func guide(to p: SavedPoint) {
        target = p
        mode = .guide
        nextPing = 0
        nextSpeech = CACurrentMediaTime() + 5
        voice.say("Guiding to \(p.name). Follow the sound. A soft tap means you are facing it.")
    }

    func stopGuiding() {
        target = nil
        select(.sense)
    }

    // MARK: - Feedback loop (20 times a second)

    func togglePause() {
        feedbackPaused.toggle()
        if feedbackPaused {
            setReadout("Paused")
            voice.say("Paused. Sound and vibration are off.")
        } else {
            nextPing = 0
            voice.say("Resumed.")
        }
    }

    /// With Mono Audio on (Settings › Accessibility › Audio & Visual), left/right sound
    /// can't be heard, so say the direction whenever it changes.
    private func speakDirectionIfMono(_ words: String, _ now: CFTimeInterval) {
        guard UIAccessibility.isMonoAudioEnabled, words != lastSpokenDirection, now >= nextDirectionSpeech else { return }
        lastSpokenDirection = words
        nextDirectionSpeech = now + 2
        voice.say(words, interrupt: false)
    }

    private func tick() {
        guard !paused, !feedbackPaused, let frame = arView.session.currentFrame,
              case .normal = frame.camera.trackingState else { return }
        let now = CACurrentMediaTime()
        switch mode {
        case .sense: senseTick(now)
        case .path: pathTick(now)
        case .guide: guideTick(now, Pose(frame.camera.transform))
        }
    }

    /// Haptic cane: taps get faster and stronger as the obstacle ahead gets closer.
    private func senseTick(_ now: CFTimeInterval) {
        guard let r = reading else { setReadout("Scanning…"); return }
        setReadout(r.ahead < 3 ? String(format: "%.1f m ahead", r.ahead) : "Clear ahead")
        obstacleTaps(now, ahead: r.ahead, range: 3)
    }

    /// Open way: a ping from the most open direction.
    private func pathTick(_ now: CFTimeInterval) {
        guard let r = reading else { setReadout("Scanning…"); return }
        obstacleTaps(now, ahead: r.ahead, range: 1)

        var best = 0
        var bestScore = -Float.infinity
        for i in r.bins.indices {
            let score = r.bins[i] - 0.4 * abs(r.binAzimuths[i])   // prefer straight ahead when it's a tie
            if score > bestScore { bestScore = score; best = i }
        }
        let clearance = r.bins[best]
        let azimuth = r.binAzimuths[best]

        if clearance < 1 {
            setReadout("Blocked")
            if now >= nextSpeech {
                voice.say("Blocked. Turn slowly to find a way.")
                nextSpeech = now + 4
            }
            return
        }
        setReadout("Open: " + Direction.words(azimuth))
        speakDirectionIfMono(Direction.words(azimuth), now)
        if now >= nextPing {
            audio.ping(azimuth: azimuth, distance: clearance)
            nextPing = now + 0.7
        }
    }

    /// Wayfinding to a saved point: 3D sound from its direction, a tap when facing it, spoken distance.
    private func guideTick(_ now: CFTimeInterval, _ pose: Pose) {
        guard let target else { setReadout("Choose a point"); return }
        let rel = pose.relative(target.position)

        if rel.distance < 0.8 {
            voice.say("You have arrived at \(target.name).")
            haptics.success()
            self.target = nil
            select(.sense, announce: false)
            return
        }

        let direction = Direction.words(rel.azimuth)
        let facing = abs(rel.azimuth) < 0.2
        setReadout(String(format: "%@ · %.1f m · %@", target.name, rel.distance, direction))
        speakDirectionIfMono(direction, now)

        if let ahead = reading?.ahead, ahead < 0.9 {
            obstacleTaps(now, ahead: ahead, range: 0.9)          // obstacle warning wins
        } else if facing, now >= nextTap {
            haptics.tap(intensity: 0.5, sharpness: 0.3)          // "you're on course"
            nextTap = now + 0.6
        }

        if now >= nextPing {
            audio.ping(azimuth: rel.azimuth, distance: rel.distance, high: facing)
            nextPing = now + Double(max(0.3, min(1.2, 0.25 + rel.distance * 0.12)))
        }

        if now >= nextSpeech, !voice.isSpeaking {
            let m = max(1, Int(rel.distance.rounded()))
            voice.say("\(target.name), \(m) meter\(m == 1 ? "" : "s"), \(direction)", interrupt: false)
            nextSpeech = now + 8
        }
    }

    private func obstacleTaps(_ now: CFTimeInterval, ahead: Float, range: Float) {
        guard ahead < range, now >= nextTap else { return }
        let t = max(0, min(1, (ahead - 0.3) / max(0.1, range - 0.3)))   // 0 = very close, 1 = edge of range
        haptics.tap(intensity: 1 - 0.6 * t, sharpness: 0.8 - 0.5 * t)
        nextTap = now + Double(0.07 + 0.6 * t)
    }

    private func setReadout(_ s: String) {
        if readout != s { readout = s }
    }

    // MARK: - Onboarding previews

    func speak(_ text: String) { voice.say(text) }
    func previewSound(azimuth: Float) { audio.ping(azimuth: azimuth, distance: 1.5, high: true) }
    func previewFar() { haptics.taps(count: 4, interval: 0.6, intensity: 0.4, sharpness: 0.3) }
    func previewClose() { haptics.taps(count: 14, interval: 0.08, intensity: 1, sharpness: 0.8) }
    func previewOnCourse() { haptics.taps(count: 3, interval: 0.6, intensity: 0.5, sharpness: 0.3) }
    func previewArrived() { haptics.success() }

    // MARK: - Actions

    /// Says what surface is at the center of the screen, using the LiDAR mesh labels.
    func describeAhead() {
        guard let frame = arView.session.currentFrame, let p = reading?.centerPoint else {
            voice.say("I can't see anything ahead yet.")
            return
        }
        let distance = simd_distance(p, Pose(frame.camera.transform).position)
        let meshes = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        work.async { [weak self] in
            let label = MeshLabel.classify(point: p, anchors: meshes).spoken ?? "Something"
            DispatchQueue.main.async {
                self?.voice.say(String(format: "%@, %.1f meters", label, distance))
            }
        }
    }

    /// Remember where the phone points and stands at the moment "Mark" is pressed.
    func prepareMark() {
        pendingPointed = reading?.centerPoint
        pendingStanding = arView.session.currentFrame.map { Pose($0.camera.transform).position }
    }

    func savePoint(named name: String, standingHere: Bool) {
        guard let pos = standingHere ? pendingStanding : (pendingPointed ?? pendingStanding) else {
            voice.say("Couldn't place a point. Try again.")
            return
        }
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(pos.x, pos.y, pos.z, 1)
        arView.session.add(anchor: ARAnchor(name: Self.pointPrefix + name, transform: t))
        haptics.success()
        voice.say("Saved \(name).")
    }

    func remove(_ p: SavedPoint) {
        if let a = anchorsByID[p.id] { arView.session.remove(anchor: a) }
        forget(p.id)
    }

    func distanceText(to p: SavedPoint) -> String {
        guard let f = arView.session.currentFrame else { return "" }
        return String(format: "%.1f m", Pose(f.camera.transform).relative(p.position).distance)
    }

    // MARK: - Saving the scanned space

    func saveMap() {
        arView.session.getCurrentWorldMap { [weak self] map, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let map else {
                    self.voice.say("Couldn't save yet. Walk around and scan a bit more.")
                    return
                }
                do {
                    let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    try data.write(to: Self.mapURL, options: .atomic)
                    self.hasSavedMap = true
                    self.voice.say("Map saved with \(self.points.count) points.")
                } catch {
                    self.voice.say("Saving the map failed.")
                }
            }
        }
    }

    func loadMap() {
        guard let data = try? Data(contentsOf: Self.mapURL),
              let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
            voice.say("No saved map.")
            return
        }
        for id in Array(anchorsByID.keys) { forget(id) }
        target = nil
        select(.sense, announce: false)
        wasRelocalizing = true
        arView.session.run(makeConfig(map: map), options: [.resetTracking, .removeExistingAnchors])
        voice.say("Map loaded. Look around slowly so I can find where you are.")
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !analyzing, frame.timestamp - lastAnalysis >= 0.1 else { return }
        analyzing = true
        lastAnalysis = frame.timestamp
        work.async { [weak self] in
            let r = DepthScan.analyze(frame)
            DispatchQueue.main.async {
                self?.reading = r
                self?.analyzing = false
            }
        }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        for a in anchors {
            guard let n = a.name, n.hasPrefix(Self.pointPrefix), anchorsByID[a.identifier] == nil else { continue }
            let name = String(n.dropFirst(Self.pointPrefix.count))
            anchorsByID[a.identifier] = a
            points.append(SavedPoint(id: a.identifier, name: name, position: Self.position(of: a)))
            addVisual(for: a, name: name)
        }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        for a in anchors where anchorsByID[a.identifier] != nil {
            let pos = Self.position(of: a)
            if let i = points.firstIndex(where: { $0.id == a.identifier }) { points[i].position = pos }
            if target?.id == a.identifier { target?.position = pos }
        }
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for a in anchors where anchorsByID[a.identifier] != nil { forget(a.identifier) }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        switch camera.trackingState {
        case .normal:
            status = "Tracking"
            if wasRelocalizing {
                wasRelocalizing = false
                haptics.success()
                voice.say("Found the saved map.")
            }
        case .notAvailable:
            status = "Tracking unavailable"
        case .limited(let reason):
            switch reason {
            case .initializing: status = "Starting — move the phone slowly"
            case .relocalizing: status = "Finding saved map — look around"
            case .excessiveMotion: status = "Moving too fast"
            case .insufficientFeatures: status = "Not enough detail — point at more of the room"
            @unknown default: status = "Limited tracking"
            }
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        status = "AR error: \(error.localizedDescription)"
    }

    // MARK: - Helpers

    private func forget(_ id: UUID) {
        anchorsByID[id] = nil
        points.removeAll { $0.id == id }
        visuals[id]?.removeFromParent()
        visuals[id] = nil
        if target?.id == id { target = nil }
    }

    private static func position(of a: ARAnchor) -> SIMD3<Float> {
        SIMD3(a.transform.columns.3.x, a.transform.columns.3.y, a.transform.columns.3.z)
    }

    /// A glowing dot with a floating name, so sighted helpers can see the saved points.
    private func addVisual(for anchor: ARAnchor, name: String) {
        let root = AnchorEntity(anchor: anchor)
        let dot = ModelEntity(mesh: .generateSphere(radius: 0.05), materials: [UnlitMaterial(color: .systemYellow)])
        root.addChild(dot)

        let textMesh = MeshResource.generateText(name, extrusionDepth: 0.002, font: .boldSystemFont(ofSize: 0.07))
        let label = ModelEntity(mesh: textMesh, materials: [UnlitMaterial(color: .white)])
        label.position = [-textMesh.bounds.center.x, 0.09, 0]
        let billboard = Entity()
        billboard.components.set(BillboardComponent())
        billboard.addChild(label)
        root.addChild(billboard)

        arView.scene.addAnchor(root)
        visuals[anchor.identifier] = root
    }
}
