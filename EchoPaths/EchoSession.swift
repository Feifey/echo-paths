import ARKit
import AVFoundation
import Combine
import RealityKit
import SwiftUI

/// Two modes only (fewer modes = less to remember):
/// Explore keeps you safe while walking; Go to leads you to a saved place.
enum Mode: String, CaseIterable, Identifiable {
    case explore = "Explore"
    case goTo = "Go to"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .explore: return "figure.walk"
        case .goTo: return "location.north.line.fill"
        }
    }

    var hint: String {
        switch self {
        case .explore: return "Taps get faster as an obstacle gets closer. A steady tick comes from the open path."
        case .goTo: return "Choose a saved place, then follow the sound to it."
        }
    }
}

/// What the big readout card shows and says.
struct Readout: Equatable {
    var symbol: String
    /// Direction to point the big arrow, in radians (0 = straight ahead). nil shows `symbol` instead.
    var arrow: Double?
    var headline: String
    var detail: String

    var spoken: String { "\(headline). \(detail)".spokenForm }

    static func scanning(_ detail: String) -> Readout {
        Readout(symbol: "camera.viewfinder", arrow: nil, headline: "Scanning", detail: detail)
    }
}

/// A saved scan of a room, with its places, named by the user ("Studio", "Classroom").
struct SavedMap: Identifiable, Hashable {
    let name: String
    let url: URL
    let date: Date
    var id: URL { url }
}

struct SavedPoint: Identifiable, Hashable {
    let id: UUID
    let name: String
    var position: SIMD3<Float>
}

/// A QR code the camera has seen, kept where it is in the room so you can be guided to it.
/// In a museum these sit next to artworks and link to text or an audio guide.
struct InfoCode: Identifiable, Hashable {
    let id: UUID
    let payload: String
    var position: SIMD3<Float>
    /// The artwork's name, so several codes in one room can be told apart:
    /// the first phrase of a text code, the title of a linked web page, or the sound file's name.
    var title: String

    /// A web address, if the code holds one.
    var url: URL? {
        guard let u = URL(string: payload), let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https", u.host != nil else { return nil }
        return u
    }

    /// A link straight to a sound file plays inside the app, so the camera keeps running.
    var isAudio: Bool {
        guard let ext = url?.pathExtension.lowercased() else { return false }
        return ["mp3", "m4a", "aac", "wav", "aiff"].contains(ext)
    }

    /// The website, such as "museum.org".
    var site: String? {
        url?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    /// A first guess at the name, before any web page title arrives.
    static func initialTitle(for payload: String) -> String {
        let probe = InfoCode(id: UUID(), payload: payload, position: .zero, title: "")
        if probe.isAudio, let file = probe.url?.deletingPathExtension().lastPathComponent {
            return cleanTitle(file.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " "))
        }
        if let site = probe.site { return site }
        // "Untitled (Echo), 2026. A large wall piece…" → "Untitled (Echo)"
        var t = payload.split(whereSeparator: \.isNewline).first.map(String.init) ?? payload
        for sep in [". ", ", ", " — ", " – ", " - ", "; "] {
            if let r = t.range(of: sep), t.distance(from: t.startIndex, to: r.lowerBound) >= 3 {
                t = String(t[..<r.lowerBound])
            }
        }
        return cleanTitle(t)
    }

    /// At most 8 words, no surrounding spaces or quotes.
    static func cleanTitle(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”")))
        let words = t.split(whereSeparator: \.isWhitespace)
        return words.count > 8 ? words.prefix(8).joined(separator: " ") + "…" : words.joined(separator: " ")
    }

    /// The linked page's own title ("Water Lilies | City Museum" → "Water Lilies").
    /// Only the scanned code's own address is fetched, once, when the code is first found.
    static func fetchPageTitle(_ url: URL) async -> String? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode < 400 else { return nil }
        let head = data.prefix(300_000)
        guard let html = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) else { return nil }
        let patterns = [
            #"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#,
            #"<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:title["']"#,
            #"<title[^>]*>([^<]+)</title>"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let r = Range(m.range(at: 1), in: html) else { continue }
            var t = String(html[r])
            for (entity, char) in [("&amp;", "&"), ("&#39;", "'"), ("&#039;", "'"), ("&quot;", "\""),
                                   ("&rsquo;", "’"), ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">")] {
                t = t.replacingOccurrences(of: entity, with: char)
            }
            for sep in [" | ", " – ", " — ", " - ", " · "] {
                if let r = t.range(of: sep), t.distance(from: t.startIndex, to: r.lowerBound) >= 3 {
                    t = String(t[..<r.lowerBound])
                }
            }
            let clean = cleanTitle(t)
            if !clean.isEmpty { return clean }
        }
        return nil
    }
}

/// Runs the AR session and turns what the LiDAR sees into vibration, sound and speech.
final class EchoSession: NSObject, ObservableObject, ARSessionDelegate {
    /// One session for the whole app, so Siri, Back Tap and the Action button can reach it.
    static let shared = EchoSession()

    /// True once the camera is running and delivering frames.
    var isRunning: Bool { arView.session.currentFrame != nil }

    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    let supportsLiDAR = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)

    @Published private(set) var mode: Mode = .explore
    @Published private(set) var status = "Move the phone slowly"
    @Published private(set) var readout = Readout.scanning("Move the phone slowly")
    @Published private(set) var points: [SavedPoint] = []
    @Published private(set) var target: SavedPoint?
    /// QR codes seen since the app opened.
    @Published private(set) var codes: [InfoCode] = []
    /// The code being read on screen. Walking feedback stops while it's open.
    @Published var openedCode: InfoCode? {
        didSet {
            guard openedCode == nil, oldValue != nil else { return }
            voice.stopReading()
            stopCodeAudio()
            codeOpenedFrom = nil
            nextPing = 0
        }
    }
    @Published private(set) var codeAudioPlaying = false
    /// True while an artwork's text is being read aloud.
    @Published private(set) var codeReading = false
    /// Where you stood when a code was opened. Walking a meter away closes it, so walking feedback comes back.
    private var codeOpenedFrom: SIMD3<Float>?
    @Published private(set) var savedMaps: [SavedMap] = []
    /// The map that was last saved or loaded in this session, so saving again can offer the same name.
    @Published private(set) var currentMapName: String?
    var hasSavedMap: Bool { !savedMaps.isEmpty }
    @Published private(set) var feedbackPaused = false
    @Published private(set) var headphonesConnected = false
    /// What the helper's aiming cross is pointing at ("Door · 2.3 m").
    @Published private(set) var aimText = ""
    /// The scan mesh, on the Helper screen only. On every time Helper opens; the helper can turn it off.
    @Published var showScan = true { didSet { applyDebugOptions() } }
    /// A place the helper tapped on screen (its yellow ball), to move, rename or delete.
    @Published var tappedPlace: SavedPoint?

    /// True while onboarding is on screen: no feedback at all.
    var paused = false
    /// True while the helper screen is open: no walking feedback, but the aim label updates.
    var helperOpen = false {
        didSet {
            aimText = ""
            if !helperOpen { nextPing = 0 }
            if helperOpen { showScan = true } else { applyDebugOptions() }
        }
    }

    private let haptics = Haptics()
    private let audio = SpatialAudio()
    private let voice = Voice()
    private let work = DispatchQueue(label: "echo.depth", qos: .userInitiated)
    private let vision = DispatchQueue(label: "echo.vision", qos: .userInitiated)
    private var recognizing = false
    /// "What's ahead?" answers from a recognition made in the last second, so the answer is instant.
    private var prefetched: (rec: Recognition, time: CFTimeInterval, forward: SIMD3<Float>)?
    private var prefetching = false
    private var nextPrefetch: CFTimeInterval = 0
    private var describing = false
    /// Lowest surface seen so far (world y): the floor, once it's been in view.
    private var observedFloor: Float?
    /// Explore: where the open path goes. A bend is stored as a world direction so it doesn't jump as you turn.
    private enum Path { case straight, bend(SIMD3<Float>), none }
    private var path: Path = .straight
    private var pathChosenAt: CFTimeInterval = 0
    /// Explore: "Blocked" is said once per time you get stuck, not over and over.
    private var blockedSince: CFTimeInterval?
    private var saidBlocked = false
    /// Explore: "Too close" is said once each time something gets right in front of the phone.
    private var saidTooClose = false
    /// Go to: "behind you" is said once until you've turned toward the place.
    private var saidBehind = false
    /// Recent positions and facing, to tell walking or turning apart from standing still.
    private var motion: [(t: CFTimeInterval, position: SIMD3<Float>, forward: SIMD3<Float>)] = []
    /// Explore: keep suggesting the same side for a few seconds instead of flipping left and right.
    private var preferredSide: Float = 0
    private var preferredSideUntil: CFTimeInterval = 0
    /// Explore: the last direction that had an open path. When you turn to face a wall,
    /// the tick keeps coming from there, from behind you if that's where it is.
    private var lastOpen: (direction: SIMD3<Float>, time: CFTimeInterval)?

    private var reading: DepthReading?
    private var analyzing = false
    private var lastAnalysis: TimeInterval = 0
    private var timer: Timer?
    private var nextTap: CFTimeInterval = 0
    private var nextPing: CFTimeInterval = 0
    private var nextSpeech: CFTimeInterval = 0
    private var nextAim: CFTimeInterval = 0
    private var lastSpokenDirection = ""
    private var nextDirectionSpeech: CFTimeInterval = 0
    private var anchorsByID: [UUID: ARAnchor] = [:]
    private var visuals: [UUID: AnchorEntity] = [:]
    private var wasRelocalizing = false { didSet { isFindingMap = wasRelocalizing } }
    /// A saved map is open but the phone hasn't found where it is yet. Saving now would lose its places.
    @Published private(set) var isFindingMap = false
    /// The 3D scan saved with the open map, from earlier visits. Merged with this visit's scan
    /// when saving and in the 3D view, so the whole map is kept, not only what was scanned since opening it.
    private var baseMesh = ScanMesh()

    private func loadBaseMesh(for name: String?) {
        baseMesh = ScanMesh()
        guard let name else { return }
        let url = Self.meshURL(forMap: name)
        Task.detached(priority: .userInitiated) {
            let mesh = (try? Data(contentsOf: url)).flatMap { ScanMesh(data: $0) } ?? ScanMesh()
            await MainActor.run { [weak self] in
                if self?.currentMapName == name { self?.baseMesh = mesh }
            }
        }
    }
    private var pendingPointed: SIMD3<Float>?
    private var pendingStanding: SIMD3<Float>?
    private var routeObserver: NSObjectProtocol?
    private var codePlayer: AVPlayer?
    /// Each QR code is also an anchor in the map, so it's saved with the map and back on the next visit.
    private var codeAnchors: [UUID: ARAnchor] = [:]   // code id → its anchor
    private static let codePrefix = "qr:"
    /// When each code (by its content) was last announced: a code is announced again
    /// whenever you come back to it, at most every 30 seconds.
    private var lastCodeAnnouncement: [String: CFTimeInterval] = [:]
    private static let codeSeparator = "\u{1F}"

    /// Learning a space: the map saves itself while you walk, and opens again next time.
    @Published var autosaveMaps = UserDefaults.standard.object(forKey: "autosaveMaps") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autosaveMaps, forKey: "autosaveMaps") }
    }
    /// The map that opens automatically next time.
    private var lastMapName: String? {
        get { UserDefaults.standard.string(forKey: "lastMapName") }
        set { UserDefaults.standard.set(newValue, forKey: "lastMapName") }
    }
    /// Where an unnamed walk is saved. Naming it (Helper → Save map…) keeps it for good.
    static let autoMapName = "Last walk"
    private var nextAutosave: CFTimeInterval = 0
    /// When the open map (or "Last walk") was last written, for the Maps screen.
    @Published private(set) var lastSavedAt: Date?
    private var savingMap = false
    private var relocalizingSince: CFTimeInterval?
    private var saidStillFinding = false
    private let saving = DispatchQueue(label: "echo.save", qos: .utility)
    private var codePlayerObserver: NSObjectProtocol?

    private static let pointPrefix = "ep:"
    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    /// Each map is one file in the app's private Documents/Maps folder, named after the map.
    private static var mapsFolder: URL { documents.appendingPathComponent("Maps", isDirectory: true) }

    override init() {
        super.init()
        voice.onReadingChange = { [weak self] reading in
            DispatchQueue.main.async { self?.codeReading = reading }
        }
        migrateOldMap()
        refreshMaps()
        headphonesConnected = audio.headphonesConnected
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshHeadphones() }
        if !supportsLiDAR {
            readout = Readout(symbol: "exclamationmark.triangle.fill", arrow: nil,
                              headline: "Needs LiDAR",
                              detail: "This prototype works on iPhone Pro models with a LiDAR sensor.")
        }
    }

    deinit {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    }

    // MARK: - Lifecycle

    func start() {
        guard supportsLiDAR, timer == nil else { return }
        arView.session.delegate = self
        arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        arView.renderOptions.insert(.disableMotionBlur)
        applyDebugOptions()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // Learning: open the map from last time, so its places and QR codes come back on their own.
        if autosaveMaps, let name = lastMapName, let saved = savedMaps.first(where: { $0.name == name }),
           let map = Self.readMap(saved.url) {
            currentMapName = name
            wasRelocalizing = true
            relocalizingSince = nil
            loadBaseMesh(for: name)
            arView.session.run(makeConfig(map: map))
            voice.say("Echo Paths is on. Opening the map \(name). Look around slowly so I can find where you are. Obstacle taps work meanwhile.")
            return
        }
        arView.session.run(makeConfig())
        voice.say("Echo Paths is on. Explore mode. Walk slowly for 5 seconds while the phone scans the room.")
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

    /// The scan mesh, drawn by the app as see-through lines over the camera: where there are lines, it's scanned.
    /// (RealityKit's own scene-understanding debug view doesn't always show up, so it isn't used.)
    /// On the Helper screen, tapping near a yellow ball (within 60 pt on screen) picks that place.
    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard helperOpen, let f = arView.session.currentFrame else { return }
        let tap = g.location(in: arView)
        let camera = Pose(f.camera.transform)
        var best: (SavedPoint, CGFloat)?
        for p in points {
            guard camera.relative(p.position).distance < 15, let s = arView.project(p.position) else { continue }
            // project() also returns points behind the camera: keep only those in front.
            let toPoint = p.position - camera.position
            guard simd_dot(toPoint, camera.forward) > 0 else { continue }
            let d = hypot(s.x - tap.x, s.y - tap.y)
            if d < 60, d < (best?.1 ?? .infinity) { best = (p, d) }
        }
        guard let (p, _) = best else { return }
        haptics.doubleTaps(count: 1, interval: 0)
        tappedPlace = p
    }

    private func applyDebugOptions() {
        arView.debugOptions = []
        clearMeshOverlay()
        if showScan, helperOpen, let anchors = arView.session.currentFrame?.anchors { updateMeshOverlay(anchors) }
    }

    private var meshEntities: [UUID: AnchorEntity] = [:]
    private var meshUpdatedAt: [UUID: CFTimeInterval] = [:]
    private static let meshMaterial: UnlitMaterial = {
        var m = UnlitMaterial(color: UIColor(red: 0.2, green: 0.9, blue: 1, alpha: 1))
        m.blending = .transparent(opacity: .init(floatLiteral: 0.55))
        m.triangleFillMode = .lines
        return m
    }()

    private func clearMeshOverlay() {
        meshEntities.values.forEach { $0.removeFromParent() }
        meshEntities.removeAll()
        meshUpdatedAt.removeAll()
    }

    /// Each mesh piece is redrawn at most once a second, as ARKit refines it.
    private func updateMeshOverlay(_ anchors: [ARAnchor]) {
        guard showScan, helperOpen else { return }
        let now = CACurrentMediaTime()
        for case let m as ARMeshAnchor in anchors {
            if let t = meshUpdatedAt[m.identifier], now - t < 1.0 { continue }
            meshUpdatedAt[m.identifier] = now
            guard let resource = Self.meshResource(m.geometry) else { continue }
            let model = ModelEntity(mesh: resource, materials: [Self.meshMaterial])
            if let root = meshEntities[m.identifier] {
                root.children.removeAll()
                root.addChild(model)
            } else {
                let root = AnchorEntity(anchor: m)
                root.addChild(model)
                arView.scene.addAnchor(root)
                meshEntities[m.identifier] = root
            }
        }
    }

    private func removeMeshOverlay(_ anchors: [ARAnchor]) {
        for case let m as ARMeshAnchor in anchors {
            meshEntities[m.identifier]?.removeFromParent()
            meshEntities[m.identifier] = nil
            meshUpdatedAt[m.identifier] = nil
        }
    }

    private static func meshResource(_ g: ARMeshGeometry) -> MeshResource? {
        let v = g.vertices
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(v.count)
        for i in 0..<v.count {
            let p = v.buffer.contents().advanced(by: v.offset + v.stride * i)
                .assumingMemoryBound(to: (Float, Float, Float).self).pointee
            positions.append(SIMD3(p.0, p.1, p.2))
        }
        let f = g.faces
        let count = f.count * f.indexCountPerPrimitive
        let raw = f.buffer.contents()
        var indices: [UInt32] = []
        indices.reserveCapacity(count)
        for i in 0..<count {
            indices.append(f.bytesPerIndex == 2
                ? UInt32(raw.advanced(by: i * 2).assumingMemoryBound(to: UInt16.self).pointee)
                : raw.advanced(by: i * 4).assumingMemoryBound(to: UInt32.self).pointee)
        }
        guard !indices.isEmpty else { return nil }
        var d = MeshDescriptor(name: "scan")
        d.positions = MeshBuffers.Positions(positions)
        d.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [d])
    }

    private func refreshHeadphones() {
        let connected = audio.headphonesConnected
        guard connected != headphonesConnected else { return }
        headphonesConnected = connected
        lastSpokenDirection = ""
        guard timer != nil, !paused else { return }
        voice.say(connected ? "Headphones connected. Sounds now come from the direction to go."
                            : "Headphones disconnected. Directions will be spoken.")
    }

    // MARK: - Modes

    func select(_ m: Mode, announce: Bool = true) {
        if m == .explore { target = nil }
        mode = m
        nextPing = 0
        lastSpokenDirection = ""
        nextSpeech = CACurrentMediaTime() + 3
        guard announce, m == .explore else { return }
        voice.say("Explore. Taps get faster as an obstacle gets closer. A steady tick comes from the open path. Walk toward the tick.")
    }

    func guide(to p: SavedPoint) {
        target = p
        mode = .goTo
        nextPing = 0
        lastSpokenDirection = ""
        nextSpeech = CACurrentMediaTime() + 6
        saidBehind = false
        var whereText = ""
        if let f = arView.session.currentFrame {
            let rel = Pose(f.camera.transform).relative(p.position)
            whereText = ", \(max(1, Int(rel.distance.rounded()))) meters, \(Direction.words(rel.azimuth))"
        }
        let how = needsSpokenDirections ? "Directions will be spoken as you turn." : "Turn toward the sound."
        voice.say("Going to \(p.name)\(whereText). \(how) A quick double tap means you're facing it.")
    }

    func togglePause() {
        feedbackPaused.toggle()
        if feedbackPaused {
            setReadout(Readout(symbol: "pause.circle.fill", arrow: nil, headline: "Paused",
                               detail: "Sound and vibration are off."))
            voice.say("Paused. Sound and vibration are off.")
        } else {
            nextPing = 0
            voice.say("Sound and vibration are on.")
        }
    }

    /// Reads the current readout aloud again (tap on the readout card).
    func repeatReadout() { voice.say(readout.spoken) }

    // MARK: - Feedback loop (20 times a second)

    private func tick() {
        guard !paused, let frame = arView.session.currentFrame else { return }
        let now = CACurrentMediaTime()
        if openedCode != nil { watchWalkingAway(Pose(frame.camera.transform)); return }
        if helperOpen { helperTick(now); return }
        prefetchRecognition(now, frame)
        autosaveIfDue(now, frame)
        guard !feedbackPaused else { return }

        // Looking for a saved map: obstacle taps still work (they only need the last few seconds of movement),
        // but Go to waits until the map is found. Give up after 90 seconds and start a new scan
        // (saved as a new map, so the saved one is never overwritten).
        var relocalizing = false
        if case .limited(.relocalizing) = frame.camera.trackingState { relocalizing = true }
        if relocalizing {
            if relocalizingSince == nil { relocalizingSince = now; saidStillFinding = false }
            if !saidStillFinding, now - relocalizingSince! > 30 {
                saidStillFinding = true
                voice.say("Still looking for \(currentMapName ?? "the map"). Go to where you started scanning it, "
                          + "and look around slowly at walls and furniture.", interrupt: false)
            }
            if now - relocalizingSince! > 90 { startNewScan(); return }
        } else {
            relocalizingSince = nil
        }
        let normal: Bool = { if case .normal = frame.camera.trackingState { return true }; return false }()
        guard normal || (relocalizing && mode == .explore) else {
            setReadout(.scanning(status))
            return
        }
        switch mode {
        case .explore:
            // Camera pointing steeply down: probably sitting down or reaching for something.
            let lookingDown = -frame.camera.transform.columns.2.y < -0.6
            exploreTick(now, Pose(frame.camera.transform), lookingDown: lookingDown)
        case .goTo: guideTick(now, Pose(frame.camera.transform))
        }
    }

    /// Explore = haptic cane + path sound.
    /// - Taps speed up as something in your 60 cm walking corridor gets closer, from 1.5 m.
    /// - Path sound: a steady tick every 0.8 s from the open path's direction. When something is within
    ///   1.5 m, the path bends toward the smallest open turn; otherwise it's straight ahead.
    /// - "Blocked" is spoken once, only within 0.5 m with no open path, and not while you're standing
    ///   still or looking down (sitting down, reaching for a chair). The taps still warn you.
    private func exploreTick(_ now: CFTimeInterval, _ pose: Pose, lookingDown: Bool) {
        guard let r = reading else { setReadout(.scanning("Measuring the space")); return }
        let active = isWalkingOrTurning(now, pose)
        obstacleTaps(now, ahead: r.ahead, range: 1.5)

        // Right in front of the phone: the fastest taps, and say so instead of guessing a path.
        if r.tooClose {
            setReadout(Readout(symbol: "hand.raised.fill", arrow: nil, headline: "Too close",
                               detail: "Something is right in front of you. Step back."))
            if !saidTooClose, !lookingDown {
                voice.say("Too close. Step back.", interrupt: true)
                saidTooClose = true
            }
            return
        }
        saidTooClose = false

        let pathAzimuth = updatePath(r, pose, now)
        let distance = String(format: "%.1f m", r.ahead)

        if let az = pathAzimuth {
            lastOpen = (simd_normalize(pose.forward * cos(az) + pose.right * sin(az)), now)
        } else if let open = lastOpen, now - open.time < 30 {
            // Nothing open in view, but there was a moment ago: point back to it, even behind you.
            let az = azimuth(of: open.direction, from: pose)
            if abs(az) > 0.35 {
                let words = Direction.isBehind(az) ? "behind you" : "at \(Direction.words(az))"
                if !lookingDown, now >= nextPing {
                    audio.tick(azimuth: az)
                    nextPing = now + 0.8
                }
                setReadout(Readout(symbol: "arrow.up", arrow: quantized(az), headline: distance,
                                   detail: "Open path \(words)"))
                if r.ahead < 0.5 {
                    if blockedSince == nil { blockedSince = now }
                    if !saidBlocked, now - blockedSince! >= 1.0, active, !lookingDown {
                        voice.say("Blocked. Open path \(words).", interrupt: false)
                        saidBlocked = true
                    }
                } else {
                    speakDirectionIfNeeded("Open path \(words)", now)
                }
                return
            }
        }

        // Dead end: nothing open in view. Say which way to turn, and tick from that side.
        if pathAzimuth == nil {
            let side = turnSide(r, pose, now)
            let words = side < 0 ? "left" : "right"
            let sideAz = side * Float.pi / 2
            if !lookingDown, now >= nextPing {
                audio.tick(azimuth: sideAz)
                nextPing = now + 0.8
            }
            if r.ahead < 0.5 {
                if blockedSince == nil { blockedSince = now }
                setReadout(Readout(symbol: "hand.raised.fill", arrow: quantized(sideAz), headline: "Blocked",
                                   detail: "Turn \(words)"))
                if !saidBlocked, now - blockedSince! >= 1.0, active, !lookingDown {
                    voice.say("Blocked. Turn \(words).", interrupt: false)
                    saidBlocked = true
                }
            } else {
                setReadout(Readout(symbol: "arrow.up", arrow: quantized(sideAz), headline: distance,
                                   detail: "No open path ahead. Turn \(words)"))
                speakDirectionIfNeeded("Turn \(words)", now)
            }
            return
        }
        if r.ahead >= 0.8 { blockedSince = nil; saidBlocked = false }   // backed off or turned: a new episode

        // A steady tick from the open path's direction, every 0.8 s, also when it's straight ahead.
        // Paused while the phone points down (sitting down, reaching for something).
        let az = pathAzimuth ?? 0
        if !lookingDown, now >= nextPing {
            audio.tick(azimuth: az)
            nextPing = now + 0.8
        }

        // The path bends.
        if abs(az) >= 0.1 {
            let words = Direction.words(az)
            setReadout(Readout(symbol: "arrow.up", arrow: quantized(az), headline: distance,
                               detail: "Path at \(words)"))
            speakDirectionIfNeeded("Path at \(words)", now)
            return
        }

        // Straight ahead is the path.
        lastSpokenDirection = ""
        if r.ahead >= 1.5 {
            setReadout(Readout(symbol: "checkmark.circle.fill", arrow: nil, headline: "Clear",
                               detail: "No obstacle within 1.5 m"))
        } else {
            setReadout(Readout(symbol: "exclamationmark.triangle.fill", arrow: nil, headline: distance,
                               detail: "Obstacle in your path"))
        }
    }

    /// Where the open path goes, relative to where the phone points: 0 = straight ahead, nil = nowhere open.
    /// Keeps a chosen bend while it's still open, so the sound doesn't jump around as you turn.
    private func updatePath(_ r: DepthReading, _ pose: Pose, _ now: CFTimeInterval) -> Float? {
        if r.ahead >= 1.5 { path = .straight; return 0 }

        if case .bend(let d) = path {
            let az = azimuth(of: d, from: pose)
            if abs(az) < 0.08 {
                if r.ahead >= 1.0 { path = .straight; return 0 }   // turned onto it, and it's open
            } else if let c = clearance(r, at: az) {
                if c >= 1.0 { return az }
            } else if now - pathChosenAt < 3 {
                return az                                          // out of view while you turn: keep it a moment
            }
        }
        if let az = chooseWayAround(r, now) {
            path = .bend(simd_normalize(pose.forward * cos(az) + pose.right * sin(az)))
            pathChosenAt = now
            preferredSide = az < 0 ? -1 : 1
            preferredSideUntil = now + 4
            return az
        }
        if r.ahead >= 1.0 { path = .straight; return 0 }       // nothing better, but still a step or two of room
        path = .none
        return nil
    }

    /// Which way to turn at a dead end: -1 left, 1 right.
    /// The side with more room in view wins; if they're about the same, the side of the last open path,
    /// then the side suggested last time. Kept for 4 seconds so it doesn't flip while you turn.
    private func turnSide(_ r: DepthReading, _ pose: Pose, _ now: CFTimeInterval) -> Float {
        if now < preferredSideUntil, preferredSide != 0 { return preferredSide }
        let left = r.binAzimuths.indices.filter { r.binAzimuths[$0] < 0 }.map { r.bins[$0] }.max() ?? 0
        let right = r.binAzimuths.indices.filter { r.binAzimuths[$0] > 0 }.map { r.bins[$0] }.max() ?? 0
        var side: Float
        if abs(left - right) > 0.2 {
            side = left > right ? -1 : 1
        } else if let open = lastOpen, now - open.time < 30, abs(azimuth(of: open.direction, from: pose)) > 0.05 {
            side = azimuth(of: open.direction, from: pose) < 0 ? -1 : 1
        } else {
            side = preferredSide != 0 ? preferredSide : 1
        }
        preferredSide = side
        preferredSideUntil = now + 4
        return side
    }

    /// True if you've moved 25 cm or turned about 15° in the last 1.5 seconds.
    private func isWalkingOrTurning(_ now: CFTimeInterval, _ pose: Pose) -> Bool {
        motion.append((now, pose.position, pose.forward))
        motion.removeAll { now - $0.t > 1.5 }
        guard let first = motion.first else { return false }
        var moved = pose.position - first.position
        moved.y = 0
        let turned = acos(max(-1, min(1, simd_dot(first.forward, pose.forward))))
        return simd_length(moved) > 0.25 || turned > 0.25
    }

    /// The smallest turn with at least 1.2 m of open walking corridor, sticking to the same side for a while.
    private func chooseWayAround(_ r: DepthReading, _ now: CFTimeInterval) -> Float? {
        let needed = max(1.2, r.ahead + 0.4)
        let open = r.binAzimuths.indices.filter { abs(r.binAzimuths[$0]) >= 0.05 && r.bins[$0] >= needed }
        let sameSide = now < preferredSideUntil
            ? open.filter { r.binAzimuths[$0] * preferredSide > 0 } : []
        let pool = sameSide.isEmpty ? open : sameSide
        return pool.min { a, b in
            let ta = abs(r.binAzimuths[a]), tb = abs(r.binAzimuths[b])
            return ta != tb ? ta < tb : r.bins[a] > r.bins[b]
        }.map { r.binAzimuths[$0] }
    }

    /// Open distance along the tested heading nearest to `az`, or nil if it's outside the camera's view.
    private func clearance(_ r: DepthReading, at az: Float) -> Float? {
        guard abs(az) <= 0.35 else { return nil }
        let i = r.binAzimuths.indices.min { abs(r.binAzimuths[$0] - az) < abs(r.binAzimuths[$1] - az) }!
        return r.bins[i]
    }

    private func azimuth(of direction: SIMD3<Float>, from pose: Pose) -> Float {
        atan2(simd_dot(direction, pose.right), simd_dot(direction, pose.forward))
    }

    /// Go to: 3D sound from the place's direction, a tap when facing it, spoken distance.
    private func guideTick(_ now: CFTimeInterval, _ pose: Pose) {
        guard let target else {
            setReadout(Readout(symbol: "mappin.slash", arrow: nil, headline: "No place chosen",
                               detail: "Choose Go to, then a place."))
            return
        }
        let rel = pose.relative(target.position)
        // A QR code is usually on a wall or a label stand: arm's length away is close enough.
        let code = codes.first { $0.id == target.id }

        if rel.distance < (code == nil ? 0.8 : 1.0) {
            setReadout(Readout(symbol: "checkmark.seal.fill", arrow: nil, headline: "Arrived",
                               detail: "You're at \(target.name)."))
            haptics.success()
            select(.explore, announce: false)
            if let code { open(code, arrived: true) } else { voice.say("Arrived at \(target.name).") }
            return
        }

        let words = Direction.words(rel.azimuth)
        let facing = abs(rel.azimuth) < 0.2
        // Headphone sound behind you is easy to confuse with in front, so say it once.
        if Direction.isBehind(rel.azimuth) {
            if !saidBehind {
                voice.say("\(target.name) is behind you. Turn around.", interrupt: false)
                saidBehind = true
            }
        } else if abs(rel.azimuth) < 1.5 {
            saidBehind = false
        }
        setReadout(Readout(symbol: "arrow.up", arrow: quantized(rel.azimuth),
                           headline: String(format: "%.1f m", rel.distance),
                           detail: "\(target.name) · \(words)"))
        speakDirectionIfNeeded(words, now)

        if let ahead = reading?.ahead, ahead < 0.9 {
            obstacleTaps(now, ahead: ahead, range: 0.9)          // obstacle warning wins
        } else if facing, now >= nextTap {
            haptics.doubleTaps(count: 1, interval: 0)            // "you're facing it"
            nextTap = now + 1.0
        }

        if now >= nextPing {
            audio.ping(azimuth: rel.azimuth, distance: rel.distance, high: facing)
            nextPing = now + Double(max(0.3, min(1.2, 0.25 + rel.distance * 0.12)))
        }

        if now >= nextSpeech, !voice.isSpeaking {
            let m = max(1, Int(rel.distance.rounded()))
            voice.say("\(target.name), \(m) meter\(m == 1 ? "" : "s"), \(words)", interrupt: false)
            nextSpeech = now + 8
        }
    }

    /// Helper screen: keep the "aiming at" label current, about every 1.5 seconds.
    private func helperTick(_ now: CFTimeInterval) {
        guard now >= nextAim, !recognizing, let frame = arView.session.currentFrame else { return }
        nextAim = now + 1.5
        guard let p = reading?.centerPoint else {
            aimText = "Nothing measured. Move closer."
            return
        }
        let distance = simd_distance(p, Pose(frame.camera.transform).position)
        let orientation = currentImageOrientation
        recognizing = true
        vision.async { [weak self] in
            let rec = Recognizer.run(frame, orientation: orientation, readText: false)
            let label = rec.object.map { rec.objectConfident ? $0 : "Maybe \(Self.withArticle($0))" } ?? "Surface"
            DispatchQueue.main.async {
                guard let self else { return }
                self.recognizing = false
                guard self.helperOpen else { return }
                self.aimText = String(format: "%@ · %.1f m", label, distance)
            }
        }
    }

    private func obstacleTaps(_ now: CFTimeInterval, ahead: Float, range: Float) {
        guard ahead < range, now >= nextTap else { return }
        let t = max(0, min(1, (ahead - 0.3) / max(0.1, range - 0.3)))   // 0 = very close, 1 = edge of range
        haptics.tap(intensity: 1 - 0.6 * t, sharpness: 0.9 - 0.8 * t)   // far: dull single thud; close: sharp
        nextTap = now + Double(0.07 + 0.6 * t)
    }

    /// Without headphones (or with Mono Audio on), left/right sound can't be heard,
    /// so say the direction whenever it changes.
    private var needsSpokenDirections: Bool {
        UIAccessibility.isMonoAudioEnabled || !headphonesConnected
    }

    private func speakDirectionIfNeeded(_ words: String, _ now: CFTimeInterval) {
        guard needsSpokenDirections, words != lastSpokenDirection, now >= nextDirectionSpeech else { return }
        lastSpokenDirection = words
        nextDirectionSpeech = now + 2
        voice.say(words, interrupt: false)
    }

    /// Round to 5° steps so the arrow doesn't jitter.
    private func quantized(_ azimuth: Float) -> Double {
        let step = 5.0 * .pi / 180
        return (Double(azimuth) / step).rounded() * step
    }

    private func setReadout(_ r: Readout) {
        if readout != r { readout = r }
    }

    // MARK: - Onboarding previews

    func speak(_ text: String) { voice.say(text) }
    func previewSound(azimuth: Float) { audio.ping(azimuth: azimuth, distance: 1.5, high: true) }
    func previewFar() { haptics.taps(count: 4, interval: 0.67, intensity: 0.4, sharpness: 0.1) }
    func previewClose() { haptics.taps(count: 14, interval: 0.08, intensity: 1, sharpness: 0.8) }
    func previewOnCourse() { haptics.doubleTaps(count: 3, interval: 1.0) }
    func previewArrived() { haptics.success() }

    // MARK: - Actions

    /// Says what's ahead: the object in the middle of the view and the nearest person, then any sign text.
    /// Uses Apple's on-device Vision models; distances come from LiDAR.
    /// Answers right away from the background recognition when it's recent and you haven't turned;
    /// sign text takes longer, so it follows as a second sentence.
    func describeAhead() {
        guard let frame = arView.session.currentFrame else {
            voice.say("The camera is starting. Walk slowly for a few seconds.")
            return
        }
        guard !describing else { return }
        describing = true
        haptics.tap(intensity: 0.4, sharpness: 0.6)   // "looking"
        let now = CACurrentMediaTime()
        let pose = Pose(frame.camera.transform)
        let center = reading?.centerPoint
        let meshes = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        let orientation = currentImageOrientation
        let recent = prefetched.flatMap { p in
            now - p.time < 1.5 && simd_dot(p.forward, pose.forward) > cos(0.2) ? p.rec : nil
        }

        vision.async { [weak self] in
            let rec = recent ?? Recognizer.run(frame, orientation: orientation, readText: false)

            // A QR code within reach: read it instead of describing the room.
            let codeSpots = rec.codes.compactMap { c in c.position.map { (c, pose.relative($0)) } }
                .sorted { $0.1.distance < $1.1.distance }
            if let (near, rel) = codeSpots.first, rel.distance < 1.2 {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.describing = false
                    self.noteCodes(rec.codes, announce: false)
                    // Not stored yet (for example while the saved map is still being found): read it anyway.
                    let code = self.codes.first(where: { $0.payload == near.payload })
                        ?? InfoCode(id: UUID(), payload: near.payload, position: near.position ?? .zero,
                                    title: InfoCode.initialTitle(for: near.payload))
                    self.open(code, arrived: false)
                }
                return
            }
            let codePart = codeSpots.first.map { "QR code, \(Self.rough($0.1.distance)), \(Direction.words($0.1.azimuth))" }

            let meshLabel = rec.object == nil
                ? center.flatMap { MeshLabel.classify(point: $0, anchors: meshes).spoken } : nil
            let sentence = Self.describe(rec, meshLabel: meshLabel,
                                         centerDistance: center.map { simd_distance($0, pose.position) },
                                         codePart: codePart)
            DispatchQueue.main.async {
                self?.noteCodes(rec.codes, announce: false)
                self?.voice.say(sentence)
            }

            let sign = Recognizer.run(frame, orientation: orientation, objects: false, readText: true).text
            DispatchQueue.main.async {
                self?.describing = false
                if let sign { self?.voice.say("Sign: \(sign).", interrupt: false) }
            }
        }
    }

    /// Recognize people and objects about once a second in the background (not text: it's slower).
    private func prefetchRecognition(_ now: CFTimeInterval, _ frame: ARFrame) {
        guard now >= nextPrefetch, !prefetching, !describing, !paused else { return }
        nextPrefetch = now + 1.0
        prefetching = true
        let forward = Pose(frame.camera.transform).forward
        let orientation = currentImageOrientation
        vision.async { [weak self] in
            let rec = Recognizer.run(frame, orientation: orientation, readText: false)
            DispatchQueue.main.async {
                self?.prefetched = (rec, now, forward)
                self?.prefetching = false
                self?.noteCodes(rec.codes, announce: true)
            }
        }
    }

    /// Short on purpose: the thing in the middle first, then people, then a sign. At most two of these.
    /// Distances are rough ("2 meters", "within reach"): precise decimals are noise when you're listening.
    private static func describe(_ rec: Recognition, meshLabel: String?, centerDistance: Float?,
                                 codePart: String? = nil) -> String {
        var parts: [String] = []
        if let codePart { parts.append(codePart) }   // in a museum, the code is what you're looking for
        let away = centerDistance.map { ", " + rough($0) } ?? ""

        if let object = rec.object {
            parts.append(rec.objectConfident ? "\(object)\(away)" : "Maybe \(withArticle(object))\(away)")
        } else if let m = meshLabel, ["Wall", "Floor"].contains(m) {
            parts.append("\(m)\(away)")
        } else if rec.people.isEmpty, !away.isEmpty {
            parts.append("Something\(away)")
        }

        if let nearest = rec.people.first {
            let distance = nearest.distance.map { ", " + rough($0) } ?? ""
            let words = Direction.words(nearest.azimuth)
            parts.append(rec.people.count == 1 ? "Person\(distance), \(words)"
                                               : "\(rec.people.count) people, nearest\(distance), \(words)")
        }
        if let text = rec.text { parts.append("Sign: \(text)") }

        let said = parts.prefix(2)
        return said.isEmpty ? "Nothing recognized. Move closer and try again." : said.joined(separator: ". ") + "."
    }

    /// 0.6 → "within reach", 1.4 → "1 meter", 2.6 → "3 meters".
    private static func rough(_ d: Float) -> String {
        if d < 0.8 { return "within reach" }
        let m = max(1, Int(d.rounded()))
        return "\(m) meter\(m == 1 ? "" : "s")"
    }

    /// "chair" → "a chair", "elevator" → "an elevator", "stairs" → "stairs".
    private static func withArticle(_ name: String) -> String {
        let lower = name.lowercased()
        if ["people", "crowd", "stairs", "luggage"].contains(lower) { return lower }
        return ("aeiou".contains(lower.first ?? "x") ? "an " : "a ") + lower
    }

    private var currentImageOrientation: CGImagePropertyOrientation {
        Recognizer.imageOrientation(for: arView.window?.windowScene?.interfaceOrientation ?? .portrait)
    }

    /// Remember where the phone points and stands at the moment a Mark button is pressed.
    func prepareMark() {
        pendingPointed = reading?.centerPoint
        // "Where I'm standing" is your feet, not the phone: step back to the body and down to the floor.
        // No need to point the phone down. Guidance only uses distance across the floor anyway.
        pendingStanding = arView.session.currentFrame.map {
            let pose = Pose($0.camera.transform)
            var p = pose.position - pose.forward * 0.25
            p.y = (observedFloor ?? (p.y - DepthScan.assumedPhoneHeight)) + 0.05
            return p
        }
    }

    /// Places are only saved while tracking is steady; otherwise their position could be off.
    private var trackingIsSteady: Bool {
        guard let f = arView.session.currentFrame, case .normal = f.camera.trackingState else { return false }
        return true
    }

    func savePoint(named name: String, standingHere: Bool) {
        guard !wasRelocalizing else {
            voice.say("Still finding \(currentMapName ?? "the map"). Look around slowly, then save the place again.")
            return
        }
        guard trackingIsSteady else {
            voice.say("The camera lost track for a moment. Hold steady, look around slowly, then save the place again.")
            return
        }
        guard let pos = standingHere ? pendingStanding : (pendingPointed ?? pendingStanding) else {
            voice.say("Couldn't save the place. Aim the cross at a surface and try again.")
            return
        }
        // Two places with the same name can't be told apart (and moving one leaves the other): number them.
        var name = name, n = 2
        let base = name
        while points.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { name = "\(base) \(n)"; n += 1 }
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(pos.x, pos.y, pos.z, 1)
        arView.session.add(anchor: ARAnchor(name: Self.pointPrefix + name, transform: t))
        haptics.success()
        if let map = currentMapName {
            voice.say("Saved \(name), added to \(map).")
        } else {
            voice.say("Saved \(name).")
        }
        saveIntoOpenMapSoon()
    }

    /// Write changes to places into the open map right away, so they're kept even if the app closes.
    /// If a save is already running (it may hold the old positions), try again until this one is written.
    private func saveIntoOpenMapSoon(attempt: Int = 0) {
        guard let map = currentMapName, attempt < 20 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.wasRelocalizing, self.currentMapName == map else { return }
            if self.savingMap { self.saveIntoOpenMapSoon(attempt: attempt + 1); return }
            self.writeMap(named: map) { _ in }
        }
    }

    func remove(_ p: SavedPoint) {
        if let a = anchorsByID[p.id] { arView.session.remove(anchor: a) }
        forget(p.id)
        saveIntoOpenMapSoon()
    }

    /// Anchors can't change, so a renamed or moved place is a new anchor that replaces the old one.
    private func replace(_ p: SavedPoint, name: String, position: SIMD3<Float>) {
        let wasTarget = target?.id == p.id
        if let a = anchorsByID[p.id] { arView.session.remove(anchor: a) }
        forget(p.id)
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(position.x, position.y, position.z, 1)
        let anchor = ARAnchor(name: Self.pointPrefix + name, transform: t)
        arView.session.add(anchor: anchor)
        // Keep guiding to it if it was the destination.
        if wasTarget { target = SavedPoint(id: anchor.identifier, name: name, position: position) }
        saveIntoOpenMapSoon()
    }

    func renamePoint(_ p: SavedPoint, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != p.name else { return }
        replace(p, name: name, position: p.position)
        voice.say("Renamed to \(name).")
    }

    /// Moves a place to the cross or to where you stand, as remembered by `prepareMark()`.
    func movePoint(_ p: SavedPoint, standingHere: Bool) {
        guard !wasRelocalizing else {
            voice.say("Still finding \(currentMapName ?? "the map"). Look around slowly, then move the place again.")
            return
        }
        guard trackingIsSteady else {
            voice.say("The camera lost track for a moment. Hold steady, look around slowly, then move the place again.")
            return
        }
        guard let pos = standingHere ? pendingStanding : (pendingPointed ?? pendingStanding) else {
            voice.say("Couldn't move \(p.name). Aim the cross at a surface and try again.")
            return
        }
        // Copies with the same name (saved twice before names were numbered) would stay behind: remove them too.
        let copies = points.filter { $0.id != p.id && $0.name.caseInsensitiveCompare(p.name) == .orderedSame }
        copies.forEach { c in
            if let a = anchorsByID[c.id] { arView.session.remove(anchor: a) }
            forget(c.id)
        }
        replace(p, name: p.name, position: pos)
        haptics.success()
        voice.say("Moved \(p.name).")
    }

    func distanceText(to p: SavedPoint) -> String {
        guard let f = arView.session.currentFrame else { return "" }
        return String(format: "%.1f m", Pose(f.camera.transform).relative(p.position).distance)
    }

    // MARK: - QR codes

    /// Remembers each code where it was seen, named after its artwork.
    /// A new code is announced once, with a chime from its direction.
    private func noteCodes(_ found: [Recognition.Code], announce: Bool) {
        for c in found {
            // Still finding the saved map, or no distance yet: say it's there, but don't store a position
            // that could be wrong.
            guard !wasRelocalizing, let p = c.position else {
                if announce, dueForAnnouncement(c.payload) { announceDirectionOnly(c) }
                continue
            }
            if let i = codes.firstIndex(where: { $0.payload == c.payload }) {
                // The latest sighting is usually the closest, so the most accurate.
                let moved = simd_distance(codes[i].position, p) > 0.3
                codes[i].position = p
                if target?.id == codes[i].id { target?.position = p }
                if moved { anchor(codes[i]) }
                if announce, dueForAnnouncement(c.payload) { self.announce(codes[i].id) }
                continue
            }
            var code = InfoCode(id: UUID(), payload: c.payload, position: p, title: "")
            code.title = uniqueTitle(InfoCode.initialTitle(for: c.payload), for: code.id)
            codes.append(code)
            anchor(code)

            // A web page's own title names the artwork better than the website does. Wait up to 4 s for it.
            let codeID = code.id
            if announce { lastCodeAnnouncement[c.payload] = CACurrentMediaTime() }   // the title may take a moment
            if let url = code.url, !code.isAudio {
                Task { @MainActor [weak self] in
                    let title = await InfoCode.fetchPageTitle(url)
                    guard let self else { return }
                    if let title, let i = self.codes.firstIndex(where: { $0.id == codeID }) {
                        self.codes[i].title = self.uniqueTitle(title, for: codeID)
                        if self.target?.id == codeID {
                            self.target = SavedPoint(id: codeID, name: self.codes[i].title,
                                                     position: self.codes[i].position)
                        }
                        self.anchor(self.codes[i])
                    }
                    if announce { self.announce(codeID) }
                }
            } else if announce {
                self.announce(codeID)
            }
        }
    }

    private func dueForAnnouncement(_ payload: String) -> Bool {
        CACurrentMediaTime() - (lastCodeAnnouncement[payload] ?? 0) > 30
    }

    private var canAnnounce: Bool { openedCode == nil && !feedbackPaused && !helperOpen && !paused }

    private func announce(_ codeID: UUID) {
        guard let code = codes.first(where: { $0.id == codeID }), canAnnounce,
              let f = arView.session.currentFrame else { return }
        lastCodeAnnouncement[code.payload] = CACurrentMediaTime()
        let rel = Pose(f.camera.transform).relative(code.position)
        audio.ping(azimuth: rel.azimuth, distance: rel.distance, high: true)
        haptics.doubleTaps(count: 1, interval: 0)
        let next = rel.distance < 1.2 ? "To read it, press What's ahead." : "To go to it, choose Go to."
        voice.say("QR code: \(code.title), \(Self.rough(rel.distance)), \(Direction.words(rel.azimuth)). \(next)",
                  interrupt: false)
    }

    /// A code seen without a usable distance: name and direction only.
    private func announceDirectionOnly(_ c: Recognition.Code) {
        guard canAnnounce else { return }
        lastCodeAnnouncement[c.payload] = CACurrentMediaTime()
        let title = codes.first(where: { $0.payload == c.payload })?.title ?? InfoCode.initialTitle(for: c.payload)
        audio.ping(azimuth: c.azimuth, distance: 1.5, high: true)
        haptics.doubleTaps(count: 1, interval: 0)
        voice.say("QR code: \(title), \(Direction.words(c.azimuth)). Move closer.", interrupt: false)
    }

    /// Two codes for different works with the same name get "2", "3" so they can be told apart.
    private func uniqueTitle(_ base: String, for id: UUID) -> String {
        let base = base.isEmpty ? "QR code" : base
        let taken = Set(codes.filter { $0.id != id }.map { $0.title.lowercased() })
        var title = base, n = 2
        while taken.contains(title.lowercased()) { title = "\(base) \(n)"; n += 1 }
        return title
    }

    /// Puts (or moves) the code's anchor, so the next map save includes it.
    private func anchor(_ code: InfoCode) {
        if let old = codeAnchors[code.id] { arView.session.remove(anchor: old) }
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(code.position.x, code.position.y, code.position.z, 1)
        let a = ARAnchor(name: Self.codePrefix + code.title + Self.codeSeparator + code.payload, transform: t)
        codeAnchors[code.id] = a
        arView.session.add(anchor: a)
    }

    private func clearCodes() {
        codes.removeAll()
        codeAnchors.removeAll()
        openedCode = nil
    }

    func guide(to code: InfoCode) {
        guide(to: SavedPoint(id: code.id, name: code.title, position: code.position))
    }

    func distanceText(to code: InfoCode) -> String {
        distanceText(to: SavedPoint(id: code.id, name: "", position: code.position))
    }

    /// Shows the code's content and reads it: text is read aloud, a sound file plays, a web page can be opened.
    func open(_ code: InfoCode, arrived: Bool) {
        let lead = arrived ? "Arrived at \(code.title)." : "\(code.title)."
        openedCode = code
        codeOpenedFrom = arView.session.currentFrame.map { Pose($0.camera.transform).position }
        if code.isAudio, let url = code.url {
            voice.say("\(lead) Playing its audio.")
            playCodeAudio(url)
        } else if code.url != nil {
            voice.say("\(lead) The QR code links to a web page. Choose Open page to read it.")
        } else {
            voice.read(arrived ? "\(lead) \(code.payload)" : code.payload)
        }
    }

    /// Read aloud, or stop reading if it's already being read.
    func toggleCodeReading() {
        guard let code = openedCode else { return }
        if codeReading { voice.stopReading(); return }
        if code.url == nil {
            voice.read(code.payload)
        } else {
            voice.say("\(code.title). The QR code links to \(code.site ?? "a web page").")
        }
    }

    /// Pointing the phone away isn't a reliable signal (it sways as you stand and listen),
    /// but walking away is: after a meter, stop reading and bring walking feedback back.
    private func watchWalkingAway(_ pose: Pose) {
        guard let from = codeOpenedFrom else { return }
        var moved = pose.position - from
        moved.y = 0
        guard simd_length(moved) > 1.0 else { return }
        openedCode = nil
        voice.say("Stopped. Walking feedback is on.")
    }

    func playCodeAudio(_ url: URL) {
        stopCodeAudio()
        let player = AVPlayer(url: url)
        codePlayer = player
        codePlayerObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak self] _ in self?.stopCodeAudio() }
        player.play()
        codeAudioPlaying = true
    }

    func stopCodeAudio() {
        codePlayer?.pause()
        codePlayer = nil
        if let o = codePlayerObserver { NotificationCenter.default.removeObserver(o) }
        codePlayerObserver = nil
        codeAudioPlaying = false
    }

    // MARK: - Saving the scanned space

    /// Saves the scan, its places and QR codes under a name. Saving with an existing name replaces that map.
    func saveMap(named rawName: String) {
        let name = Self.cleanMapName(rawName)
        guard !name.isEmpty else { return }
        guard !wasRelocalizing else {
            voice.say("Still finding \(currentMapName ?? "the map"). Look around slowly first, so its places aren't lost.")
            return
        }
        let adding = currentMapName?.caseInsensitiveCompare(name) == .orderedSame
        writeMap(named: name) { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.voice.say("Couldn't save yet. Walk around and scan a bit more, then try again.")
                return
            }
            self.currentMapName = name
            self.haptics.success()
            let count = self.points.count
            self.voice.say("\(adding ? "Updated" : "Saved") map \(name), with \(count) place\(count == 1 ? "" : "s").")
        }
    }

    /// Every 30 seconds while the space is well mapped, save into the open map, or a new map if none is open.
    /// Each visit adds to the map: new areas, places and QR codes.
    private func autosaveIfDue(_ now: CFTimeInterval, _ frame: ARFrame) {
        guard autosaveMaps, now >= nextAutosave, !savingMap, !wasRelocalizing else { return }
        guard case .normal = frame.camera.trackingState,
              frame.worldMappingStatus == .mapped || frame.worldMappingStatus == .extending else { return }
        nextAutosave = now + 30
        autosave { _ in }
    }

    /// Saves into the open map. A new scan gets its own new map ("Walk Dec 10 3.42 PM"),
    /// so it never overwrites an earlier one.
    private func autosave(done: @escaping (Bool) -> Void) {
        let name = currentMapName ?? newWalkName()
        writeMap(named: name) { [weak self] ok in
            if ok, let self, self.currentMapName == nil {
                self.currentMapName = name
                self.baseMesh = ScanMesh()
            }
            done(ok)
        }
    }

    private func newWalkName() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d h.mm a"
        let base = "Walk " + f.string(from: Date())
        var name = base, n = 2
        while mapExists(named: name) { name = "\(base) (\(n))"; n += 1 }
        return name
    }

    /// Saves right away, such as when the app goes to the background.
    func saveNow() {
        guard autosaveMaps, timer != nil, !wasRelocalizing, !savingMap,
              let f = arView.session.currentFrame,
              f.worldMappingStatus == .mapped || f.worldMappingStatus == .extending else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "Save map")
        autosave { _ in UIApplication.shared.endBackgroundTask(task) }
    }

    private func writeMap(named name: String, done: @escaping (Bool) -> Void) {
        savingMap = true
        // The map file has no 3D surfaces, so save the LiDAR mesh next to it, for the 3D view.
        let meshAnchors = arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        let base = baseMesh
        arView.session.getCurrentWorldMap { [weak self] map, _ in
            guard let self else { return }
            guard let map else {
                DispatchQueue.main.async { self.savingMap = false; done(false) }
                return
            }
            self.saving.async {
                var ok = false
                do {
                    try FileManager.default.createDirectory(at: Self.mapsFolder, withIntermediateDirectories: true)
                    let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    try data.write(to: Self.url(forMap: name), options: .atomic)
                    ok = true
                    let mesh = ScanMesh.merged(base: base, with: ScanMesh(anchors: meshAnchors))
                    if !mesh.isEmpty { try? mesh.data().write(to: Self.meshURL(forMap: name), options: .atomic) }
                } catch {}
                DispatchQueue.main.async {
                    self.savingMap = false
                    if ok { self.lastMapName = name; self.lastSavedAt = Date(); self.refreshMaps() }
                    done(ok)
                }
            }
        }
    }

    private static func readMap(_ url: URL) -> ARWorldMap? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }

    func loadMap(_ saved: SavedMap) {
        guard let map = Self.readMap(saved.url) else {
            voice.say("Couldn't open \(saved.name).")
            return
        }
        for id in Array(anchorsByID.keys) { forget(id) }
        clearCodes()
        select(.explore, announce: false)
        currentMapName = saved.name
        lastMapName = saved.name
        wasRelocalizing = true
        relocalizingSince = nil
        loadBaseMesh(for: saved.name)
        clearMeshOverlay()
        arView.session.run(makeConfig(map: map), options: [.resetTracking, .removeExistingAnchors])
        voice.say("Loading \(saved.name). Stand where you scanned and look around slowly so I can find where you are.")
    }

    /// The saved map wasn't found here: scan this space as a new one instead of waiting forever.
    private func startNewScan() {
        let missing = currentMapName ?? "the saved map"
        for id in Array(anchorsByID.keys) { forget(id) }
        clearCodes()
        target = nil
        mode = .explore
        currentMapName = nil
        baseMesh = ScanMesh()
        wasRelocalizing = false
        relocalizingSince = nil
        motion.removeAll()
        path = .straight
        lastOpen = nil
        observedFloor = nil
        clearMeshOverlay()
        arView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
        voice.say("Couldn't find \(missing) here, so I'm learning this space as a new map. \(missing) is kept as it was. "
                  + "To try \(missing) again, ask a helper to open it from Saved maps.")
    }

    func deleteMap(_ saved: SavedMap) {
        try? FileManager.default.removeItem(at: saved.url)
        try? FileManager.default.removeItem(at: Self.meshURL(forMap: saved.name))
        if currentMapName == saved.name { currentMapName = nil }
        if lastMapName == saved.name { lastMapName = nil }
        refreshMaps()
    }

    /// Renames a saved map (and its 3D scan). Returns false if the name is empty or taken.
    @discardableResult
    func renameMap(_ saved: SavedMap, to rawName: String) -> Bool {
        let name = Self.cleanMapName(rawName)
        guard !name.isEmpty else { return false }
        if name == saved.name { return true }
        let taken = savedMaps.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.name != saved.name }
        guard !taken else { return false }
        let fm = FileManager.default
        do {
            try fm.moveItem(at: saved.url, to: Self.url(forMap: name))
        } catch { return false }
        let oldMesh = Self.meshURL(forMap: saved.name)
        if fm.fileExists(atPath: oldMesh.path) { try? fm.moveItem(at: oldMesh, to: Self.meshURL(forMap: name)) }
        if currentMapName == saved.name { currentMapName = name }
        if lastMapName == saved.name { lastMapName = name }
        refreshMaps()
        voice.say("Renamed to \(name).")
        return true
    }

    func mapExists(named rawName: String) -> Bool {
        let name = Self.cleanMapName(rawName)
        return savedMaps.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func refreshMaps() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.mapsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        savedMaps = urls
            .filter { $0.pathExtension == "worldmap" }
            .map { url in
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return SavedMap(name: url.deletingPathExtension().lastPathComponent, url: url, date: date)
            }
            .sorted { $0.date > $1.date }   // most recent first
    }

    /// The first version kept a single unnamed map; keep it as "My map".
    private func migrateOldMap() {
        let old = Self.documents.appendingPathComponent("echo-paths.worldmap")
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        try? FileManager.default.createDirectory(at: Self.mapsFolder, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: old, to: Self.url(forMap: "My map"))
    }

    private static func url(forMap name: String) -> URL {
        mapsFolder.appendingPathComponent(name).appendingPathExtension("worldmap")
    }

    private static func meshURL(forMap name: String) -> URL {
        mapsFolder.appendingPathComponent(name).appendingPathExtension("scanmesh")
    }

    // MARK: - 3D view

    /// What has been scanned since the app opened (or since the map was found), with its places and QR codes.
    func liveSnapshot() async -> ScanSnapshot? {
        let anchors = arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        let markers = points.map { ScanMarker(kind: .place, name: $0.name, position: $0.position) }
            + codes.map { ScanMarker(kind: .code, name: $0.title, position: $0.position) }
        let title = currentMapName.map { wasRelocalizing ? "\($0) (finding it…)" : $0 } ?? "This Scan"
        // While the map is still being found, this visit's scan isn't lined up with it yet: show the saved scan only.
        let base = baseMesh, finding = wasRelocalizing
        let mesh = await Task.detached(priority: .userInitiated) {
            finding ? base : ScanMesh.merged(base: base, with: ScanMesh(anchors: anchors))
        }.value
        return ScanSnapshot(title: title, mesh: mesh, markers: markers, featurePoints: [])
    }

    /// A saved map: its surfaces (if saved with them), places and QR codes, read from its files.
    static func snapshot(for saved: SavedMap) async -> ScanSnapshot? {
        await Task.detached(priority: .userInitiated) {
            guard let map = readMap(saved.url) else { return nil }
            var markers: [ScanMarker] = []
            for a in map.anchors {
                guard let n = a.name else { continue }
                if n.hasPrefix(pointPrefix) {
                    markers.append(ScanMarker(kind: .place, name: String(n.dropFirst(pointPrefix.count)), position: position(of: a)))
                } else if n.hasPrefix(codePrefix) {
                    let title = n.dropFirst(codePrefix.count).components(separatedBy: codeSeparator).first ?? "QR code"
                    markers.append(ScanMarker(kind: .code, name: title, position: position(of: a)))
                }
            }
            let mesh = (try? Data(contentsOf: meshURL(forMap: saved.name))).flatMap { ScanMesh(data: $0) } ?? ScanMesh()
            return ScanSnapshot(title: saved.name, mesh: mesh, markers: markers,
                                featurePoints: mesh.isEmpty ? map.rawFeaturePoints.points : [])
        }.value
    }

    /// Map names become file names, so drop characters files can't use.
    static func cleanMapName(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        return String(raw.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .prefix(40))
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !analyzing, frame.timestamp - lastAnalysis >= 0.1 else { return }
        analyzing = true
        lastAnalysis = frame.timestamp
        // Prefer ARKit's own floor plane; otherwise the lowest surface seen so far.
        let planeFloor = frame.anchors
            .compactMap { $0 as? ARPlaneAnchor }
            .filter { $0.classification == .floor }
            .map { $0.transform.columns.3.y }
            .min()
        let floorY = planeFloor ?? observedFloor
        work.async { [weak self] in
            let r = DepthScan.analyze(frame, floorY: floorY)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = r
                self.analyzing = false
                if let low = r?.lowestSurface { self.observedFloor = min(self.observedFloor ?? low, low) }
            }
        }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        updateMeshOverlay(anchors)
        for a in anchors {
            // A QR code saved in a loaded map.
            if let n = a.name, n.hasPrefix(Self.codePrefix), !codeAnchors.values.contains(where: { $0.identifier == a.identifier }) {
                let parts = n.dropFirst(Self.codePrefix.count).components(separatedBy: Self.codeSeparator)
                guard parts.count == 2, !codes.contains(where: { $0.payload == parts[1] }) else {
                    session.remove(anchor: a)   // an older copy of a code that's already known
                    continue
                }
                let code = InfoCode(id: UUID(), payload: parts[1], position: Self.position(of: a), title: parts[0])
                codes.append(code)
                codeAnchors[code.id] = a
                continue
            }
            guard let n = a.name, n.hasPrefix(Self.pointPrefix), anchorsByID[a.identifier] == nil else { continue }
            let name = String(n.dropFirst(Self.pointPrefix.count))
            anchorsByID[a.identifier] = a
            points.append(SavedPoint(id: a.identifier, name: name, position: Self.position(of: a)))
            addVisual(for: a, name: name)
        }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        updateMeshOverlay(anchors)
        // When a saved map is found, ARKit moves its anchors into place.
        for (codeID, a) in codeAnchors {
            guard let updated = anchors.first(where: { $0.identifier == a.identifier }),
                  let i = codes.firstIndex(where: { $0.id == codeID }) else { continue }
            codes[i].position = Self.position(of: updated)
            if target?.id == codeID { target?.position = codes[i].position }
        }
        for a in anchors where anchorsByID[a.identifier] != nil {
            let pos = Self.position(of: a)
            if let i = points.firstIndex(where: { $0.id == a.identifier }) { points[i].position = pos }
            if target?.id == a.identifier { target?.position = pos }
        }
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        removeMeshOverlay(anchors)
        for a in anchors where anchorsByID[a.identifier] != nil { forget(a.identifier) }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        switch camera.trackingState {
        case .normal:
            status = "Ready"
            if wasRelocalizing {
                wasRelocalizing = false
                relocalizingSince = nil
                // The room's coordinates just moved to match the map: forget positions from before.
                motion.removeAll()
                path = .straight
                lastOpen = nil
                observedFloor = nil
                nextAutosave = CACurrentMediaTime() + 10
                haptics.success()
                let extra = codes.isEmpty ? "" : " and QR codes"
                voice.say("Found \(currentMapName ?? "the map"). Its places\(extra) are back.")
            }
        case .notAvailable:
            status = "Camera tracking isn't available"
        case .limited(let reason):
            switch reason {
            case .initializing: status = "Move the phone slowly"
            case .relocalizing: status = "Look around slowly to find the saved map"
            case .excessiveMotion: status = "Slow down a little"
            case .insufficientFeatures: status = "Point the camera at more of the room"
            @unknown default: status = "Move the phone slowly"
            }
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        status = "Camera stopped. Close and reopen Echo Paths."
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

    /// A glowing dot with a floating name, so sighted helpers can see the saved places.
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

extension String {
    /// "Door · 3.2 m · left" → "Door, 3.2 meters, left" so speech doesn't say "m" or "middle dot".
    var spokenForm: String {
        replacingOccurrences(of: #"(\d) m\b"#, with: "$1 meters", options: .regularExpression)
            .replacingOccurrences(of: " · ", with: ", ")
    }
}
