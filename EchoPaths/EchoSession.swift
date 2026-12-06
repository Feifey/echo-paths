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
        case .explore: return "Vibrates as things in front of you get closer, and plays a sound toward the way around."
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
    @Published private(set) var savedMaps: [SavedMap] = []
    /// The map that was last saved or loaded in this session, so saving again can offer the same name.
    @Published private(set) var currentMapName: String?
    var hasSavedMap: Bool { !savedMaps.isEmpty }
    @Published private(set) var feedbackPaused = false
    @Published private(set) var headphonesConnected = false
    /// What the helper's aiming cross is pointing at ("Door · 2.3 m").
    @Published private(set) var aimText = ""
    /// The moving scan mesh (helper screen only) is off by default when Reduce Motion is on.
    @Published var showScan = !UIAccessibility.isReduceMotionEnabled { didSet { applyDebugOptions() } }

    /// True while onboarding is on screen: no feedback at all.
    var paused = false
    /// True while the helper screen is open: no walking feedback, but the aim label updates.
    var helperOpen = false {
        didSet {
            aimText = ""
            if !helperOpen { nextPing = 0 }
        }
    }

    private let haptics = Haptics()
    private let audio = SpatialAudio()
    private let voice = Voice()
    private let work = DispatchQueue(label: "echo.depth", qos: .userInitiated)
    private let vision = DispatchQueue(label: "echo.vision", qos: .userInitiated)
    private var recognizing = false
    /// Lowest surface seen so far (world y): the floor, once it's been in view.
    private var observedFloor: Float?
    /// Explore: when the obstacle ahead first came within 1 m (ignores a single noisy frame).
    private var closeSince: CFTimeInterval?
    /// Explore: the way around we suggested, as a world direction, so it doesn't jump around as you turn.
    private var wayDirection: SIMD3<Float>?
    /// Explore: keep suggesting the same side for a few seconds instead of flipping left and right.
    private var preferredSide: Float = 0
    private var preferredSideUntil: CFTimeInterval = 0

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
    private var wasRelocalizing = false
    private var pendingPointed: SIMD3<Float>?
    private var pendingStanding: SIMD3<Float>?
    private var routeObserver: NSObjectProtocol?

    private static let pointPrefix = "ep:"
    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    /// Each map is one file in the app's private Documents/Maps folder, named after the map.
    private static var mapsFolder: URL { documents.appendingPathComponent("Maps", isDirectory: true) }

    override init() {
        super.init()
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
        arView.renderOptions.insert(.disableMotionBlur)
        applyDebugOptions()
        arView.session.run(makeConfig())

        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        voice.say("Echo Paths is ready. Explore mode. Walk slowly while it scans the room.")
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

    private func refreshHeadphones() {
        let connected = audio.headphonesConnected
        guard connected != headphonesConnected else { return }
        headphonesConnected = connected
        lastSpokenDirection = ""
        guard timer != nil, !paused else { return }
        voice.say(connected ? "Headphones connected. Directions will come from the sound."
                            : "Headphones disconnected. I'll say directions out loud.")
    }

    // MARK: - Modes

    func select(_ m: Mode, announce: Bool = true) {
        if m == .explore { target = nil }
        mode = m
        nextPing = 0
        lastSpokenDirection = ""
        nextSpeech = CACurrentMediaTime() + 3
        guard announce, m == .explore else { return }
        voice.say("Explore. The phone vibrates as things get closer, and a sound points the way around.")
    }

    func guide(to p: SavedPoint) {
        target = p
        mode = .goTo
        nextPing = 0
        lastSpokenDirection = ""
        nextSpeech = CACurrentMediaTime() + 6
        let how = needsSpokenDirections ? "I'll say the direction as you turn." : "Follow the sound."
        voice.say("Going to \(p.name). \(how) A soft tap means you're facing it.")
    }

    func togglePause() {
        feedbackPaused.toggle()
        if feedbackPaused {
            setReadout(Readout(symbol: "pause.circle.fill", arrow: nil, headline: "Paused",
                               detail: "Sound and vibration are off."))
            voice.say("Paused. Sound and vibration are off.")
        } else {
            nextPing = 0
            voice.say("Resumed.")
        }
    }

    /// Reads the current readout aloud again (tap on the readout card).
    func repeatReadout() { voice.say(readout.spoken) }

    // MARK: - Feedback loop (20 times a second)

    private func tick() {
        guard !paused, let frame = arView.session.currentFrame else { return }
        let now = CACurrentMediaTime()
        if helperOpen { helperTick(now); return }
        guard !feedbackPaused else { return }
        guard case .normal = frame.camera.trackingState else {
            setReadout(.scanning(status))
            return
        }
        switch mode {
        case .explore: exploreTick(now, Pose(frame.camera.transform))
        case .goTo: guideTick(now, Pose(frame.camera.transform))
        }
    }

    /// Explore = haptic cane + "way around" sound.
    /// Taps speed up as the obstacle in your walking corridor gets closer (from 2.5 m).
    /// Only when it's within 1 m does it suggest a way around: the smallest turn
    /// whose own walking corridor is open, played as a sound from that direction.
    private func exploreTick(_ now: CFTimeInterval, _ pose: Pose) {
        guard let r = reading else { setReadout(.scanning("Measuring the space")); return }
        obstacleTaps(now, ahead: r.ahead, range: 2.5)

        guard r.ahead < 2.5 else {
            resetWayAround()
            setReadout(Readout(symbol: "checkmark.circle.fill", arrow: nil, headline: "Clear",
                               detail: "Nothing within 2.5 m ahead"))
            return
        }
        let distance = String(format: "%.1f m", r.ahead)
        guard r.ahead < 1.0 else {
            // Still room to walk: no need to turn yet. The taps say how close it is.
            resetWayAround()
            setReadout(Readout(symbol: "exclamationmark.triangle.fill", arrow: nil, headline: distance,
                               detail: "Obstacle ahead"))
            return
        }

        // Within 1 m. Wait a moment so one noisy frame doesn't send you turning.
        if closeSince == nil { closeSince = now }
        guard now - closeSince! >= 0.4 else {
            setReadout(Readout(symbol: "exclamationmark.triangle.fill", arrow: nil, headline: distance,
                               detail: "Slow down"))
            return
        }

        // Keep the way we already suggested while it's still open.
        if let d = wayDirection {
            let az = azimuth(of: d, from: pose)
            if let c = clearance(r, at: az), c < 0.8 { wayDirection = nil }
        }
        if wayDirection == nil, let az = chooseWayAround(r, now) {
            wayDirection = simd_normalize(pose.forward * cos(az) + pose.right * sin(az))
            preferredSide = az < 0 ? -1 : 1
            preferredSideUntil = now + 4
        }

        guard let d = wayDirection else {
            setReadout(Readout(symbol: "hand.raised.fill", arrow: nil, headline: "Blocked",
                               detail: "Turn slowly to find a way"))
            if now >= nextSpeech {
                voice.say("Blocked. Turn slowly to find a way.", interrupt: false)
                nextSpeech = now + 4
            }
            return
        }
        let az = azimuth(of: d, from: pose)
        let words = Direction.words(az)
        setReadout(Readout(symbol: "arrow.up", arrow: quantized(az), headline: distance,
                           detail: "Way around: \(words)"))
        speakDirectionIfNeeded("Way around, \(words)", now)
        if now >= nextPing {
            audio.ping(azimuth: az, distance: 1.5)
            nextPing = now + 0.7
        }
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

    private func resetWayAround() {
        closeSince = nil
        wayDirection = nil
        lastSpokenDirection = ""
    }

    /// Go to: 3D sound from the place's direction, a tap when facing it, spoken distance.
    private func guideTick(_ now: CFTimeInterval, _ pose: Pose) {
        guard let target else {
            setReadout(Readout(symbol: "mappin.slash", arrow: nil, headline: "No place chosen",
                               detail: "Choose Go to, then pick a place."))
            return
        }
        let rel = pose.relative(target.position)

        if rel.distance < 0.8 {
            setReadout(Readout(symbol: "checkmark.seal.fill", arrow: nil, headline: "Arrived",
                               detail: "You're at \(target.name)."))
            voice.say("You've arrived at \(target.name).")
            haptics.success()
            select(.explore, announce: false)
            return
        }

        let words = Direction.words(rel.azimuth)
        let facing = abs(rel.azimuth) < 0.2
        setReadout(Readout(symbol: "arrow.up", arrow: quantized(rel.azimuth),
                           headline: String(format: "%.1f m", rel.distance),
                           detail: "\(target.name) · \(words)"))
        speakDirectionIfNeeded(words, now)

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
        haptics.tap(intensity: 1 - 0.6 * t, sharpness: 0.8 - 0.5 * t)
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
    func previewFar() { haptics.taps(count: 4, interval: 0.6, intensity: 0.4, sharpness: 0.3) }
    func previewClose() { haptics.taps(count: 14, interval: 0.08, intensity: 1, sharpness: 0.8) }
    func previewOnCourse() { haptics.taps(count: 3, interval: 0.6, intensity: 0.5, sharpness: 0.3) }
    func previewArrived() { haptics.success() }

    // MARK: - Actions

    /// Says what's ahead: people (with distance and direction), the object in the middle of the view,
    /// and any sign text. Uses Apple's on-device Vision models; distances come from LiDAR.
    /// The LiDAR mesh label is only used for walls and floors, where it's reliable.
    func describeAhead() {
        guard let frame = arView.session.currentFrame else {
            voice.say("The camera isn't ready yet. Walk slowly so it can scan.")
            return
        }
        guard !recognizing else { return }
        recognizing = true
        haptics.tap(intensity: 0.4, sharpness: 0.6)   // "looking"
        let pose = Pose(frame.camera.transform)
        let center = reading?.centerPoint
        let meshes = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        let orientation = currentImageOrientation

        vision.async { [weak self] in
            let rec = Recognizer.run(frame, orientation: orientation, readText: true)
            let meshLabel = center.flatMap { MeshLabel.classify(point: $0, anchors: meshes).spoken }
            let sentence = Self.describe(rec, meshLabel: meshLabel,
                                         centerDistance: center.map { simd_distance($0, pose.position) })
            DispatchQueue.main.async {
                self?.recognizing = false
                self?.voice.say(sentence)
            }
        }
    }

    private static func describe(_ rec: Recognition, meshLabel: String?, centerDistance: Float?) -> String {
        var parts: [String] = []
        for person in rec.people.prefix(2) {
            let words = Direction.words(person.azimuth)
            if let d = person.distance {
                parts.append(String(format: "Person, %.1f meters, %@", d, words))
            } else {
                parts.append("Person, \(words)")
            }
        }
        let away = centerDistance.map { String(format: ", %.1f meters ahead", $0) } ?? ""
        if let object = rec.object {
            parts.append(rec.objectConfident ? "\(object)\(away)" : "Maybe \(Self.withArticle(object))\(away)")
        } else if let m = meshLabel, ["Wall", "Floor"].contains(m) {
            parts.append("\(m)\(away)")
        } else if rec.people.isEmpty, !away.isEmpty {
            parts.append("Something\(away)")
        }
        if let text = rec.text { parts.append("Sign says: \(text)") }
        return parts.isEmpty ? "I can't tell what's ahead. Try again a little closer."
                             : parts.joined(separator: ". ") + "."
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

    func savePoint(named name: String, standingHere: Bool) {
        guard let pos = standingHere ? pendingStanding : (pendingPointed ?? pendingStanding) else {
            voice.say("Couldn't place that. Aim at a surface and try again.")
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

    /// Saves the scan and its places under a name. Saving with an existing name replaces that map.
    func saveMap(named rawName: String) {
        let name = Self.cleanMapName(rawName)
        guard !name.isEmpty else { return }
        arView.session.getCurrentWorldMap { [weak self] map, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let map else {
                    self.voice.say("Couldn't save yet. Walk around and scan a bit more, then try again.")
                    return
                }
                do {
                    try FileManager.default.createDirectory(at: Self.mapsFolder, withIntermediateDirectories: true)
                    let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    try data.write(to: Self.url(forMap: name), options: .atomic)
                    self.currentMapName = name
                    self.refreshMaps()
                    self.haptics.success()
                    let count = self.points.count
                    self.voice.say("Saved map \(name), with \(count) place\(count == 1 ? "" : "s").")
                } catch {
                    self.voice.say("Couldn't save the map. Try again.")
                }
            }
        }
    }

    func loadMap(_ saved: SavedMap) {
        guard let data = try? Data(contentsOf: saved.url),
              let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
            voice.say("Couldn't open \(saved.name).")
            return
        }
        for id in Array(anchorsByID.keys) { forget(id) }
        select(.explore, announce: false)
        currentMapName = saved.name
        wasRelocalizing = true
        arView.session.run(makeConfig(map: map), options: [.resetTracking, .removeExistingAnchors])
        voice.say("Loading \(saved.name). Stand where you scanned and look around slowly so I can find where you are.")
    }

    func deleteMap(_ saved: SavedMap) {
        try? FileManager.default.removeItem(at: saved.url)
        if currentMapName == saved.name { currentMapName = nil }
        refreshMaps()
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
            status = "Ready"
            if wasRelocalizing {
                wasRelocalizing = false
                haptics.success()
                voice.say("Found \(currentMapName ?? "the saved map"). Your places are back.")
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
