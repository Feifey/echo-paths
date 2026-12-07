import AVFoundation
import CoreHaptics
import UIKit

/// Vibration patterns.
final class Haptics {
    private var engine: CHHapticEngine?

    init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = false
            e.resetHandler = { [weak self] in try? self?.engine?.start() }
            try e.start()
            engine = e
        } catch {
            print("Haptics unavailable: \(error)")
        }
    }

    /// One short tap.
    func tap(intensity: Float, sharpness: Float) {
        play([CHHapticEvent(eventType: .hapticTransient, parameters: [
            .init(parameterID: .hapticIntensity, value: intensity),
            .init(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: 0)])
    }

    /// A run of evenly spaced taps (used to demo "far" and "close" in onboarding).
    func taps(count: Int, interval: Double, intensity: Float, sharpness: Float) {
        play((0..<count).map { i in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                .init(parameterID: .hapticIntensity, value: intensity),
                .init(parameterID: .hapticSharpness, value: sharpness),
            ], relativeTime: Double(i) * interval)
        })
    }

    /// "You're facing it": a quick, crisp double tap, repeated. Rhythm and sharpness make it
    /// unlike the single, dull taps that mean an obstacle is far away.
    func doubleTaps(count: Int, interval: Double) {
        play((0..<count).flatMap { i -> [CHHapticEvent] in
            [0.0, 0.1].map { offset in
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    .init(parameterID: .hapticIntensity, value: 0.7),
                    .init(parameterID: .hapticSharpness, value: 1.0),
                ], relativeTime: Double(i) * interval + offset)
            }
        })
    }

    /// Three rising taps: saved, arrived, found.
    func success() {
        play((0..<3).map { i in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                .init(parameterID: .hapticIntensity, value: 0.5 + 0.25 * Float(i)),
                .init(parameterID: .hapticSharpness, value: 0.6),
            ], relativeTime: Double(i) * 0.12)
        })
    }

    private func play(_ events: [CHHapticEvent]) {
        guard let engine else { return }
        do {
            try engine.makePlayer(with: CHHapticPattern(events: events, parameters: [])).start(atTime: CHHapticTimeImmediate)
        } catch {
            try? engine.start()
        }
    }
}

/// 3D sound: a short "ping" placed in a direction around the listener. Needs headphones.
final class SpatialAudio {
    private let engine = AVAudioEngine()
    private let environment = AVAudioEnvironmentNode()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private lazy var highPing = makePing(frequency: 880, duration: 0.14)
    private lazy var lowPing = makePing(frequency: 523, duration: 0.16)
    /// Behind you: a low double pulse ("bum-bum"). Headphones alone can't make front and back
    /// sound different enough, so behind gets its own pitch and rhythm.
    private lazy var behindPing = makeDoublePulse(frequency: 262)
    /// Explore's path sound: shorter and softer than Go to's ping, so the two are easy to tell apart.
    private lazy var pathTick = makePing(frequency: 1_320, duration: 0.06)
    private var configObserver: NSObjectProtocol?

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        engine.attach(environment)
        engine.attach(player)
        connectGraph()

        player.renderingAlgorithm = .HRTFHQ
        player.sourceMode = .pointSource          // always place the sound in 3D
        environment.outputType = .headphones
        environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        environment.distanceAttenuationParameters.referenceDistance = 1
        environment.distanceAttenuationParameters.maximumDistance = 10
        environment.distanceAttenuationParameters.rolloffFactor = 0.6

        // Connecting AirPods (or any route change) stops the engine and can change the output format.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.connectGraph()
            self.startIfNeeded()
        }
        startIfNeeded()
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    /// Mono into the 3D mixer (required for placement), stereo out of it (left and right ears).
    private func connectGraph() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 44_100, channels: 2)!
        engine.connect(player, to: environment, format: format)
        engine.connect(environment, to: engine.mainMixerNode, format: stereo)
    }

    /// True when sound can come from left and right: wired, Bluetooth or USB headphones.
    /// The phone's own speaker can't show direction.
    var headphonesConnected: Bool {
        let stereoPorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { stereoPorts.contains($0.portType) }
    }

    /// azimuth: radians, negative = left, positive = right. distance in meters (closer = louder).
    func ping(azimuth: Float, distance: Float, high: Bool = false) {
        let behind = abs(azimuth) > .pi / 2
        play(behind ? behindPing : high ? highPing : lowPing, azimuth: azimuth, distance: distance, volume: 1)
    }

    private func play(_ buffer: AVAudioPCMBuffer, azimuth: Float, distance: Float, volume: Float) {
        startIfNeeded()
        player.volume = volume
        // Small angles are hard to hear, so widen them: 10° off sounds like about 18° off.
        // Larger angles are stretched less, so behind (180°) stays behind.
        let mag = abs(azimuth)
        let wide = mag < 0.5 ? mag * 1.8 : 0.9 + (min(mag, .pi) - 0.5) * (.pi - 0.9) / (.pi - 0.5)
        let a = wide * (azimuth < 0 ? -1 : 1)
        // Behind already has its own sound (the low double pulse), so only muffle it a little:
        // strong muffling made it too quiet to hear.
        player.occlusion = wide > .pi / 2 ? -3 : 0
        let d = min(max(distance, 1), 6)
        // The listener faces -z, so "straight ahead" is (0, 0, -d).
        player.position = AVAudio3DPoint(x: sin(a) * d, y: 0, z: -cos(a) * d)
        player.scheduleBuffer(buffer, at: nil, options: [.interrupts])
        if !player.isPlaying { player.play() }
    }

    /// A soft tick from the direction of the open path (Explore). Behind you, it's the low double pulse.
    func tick(azimuth: Float) {
        if abs(azimuth) > .pi / 2 {
            play(behindPing, azimuth: azimuth, distance: 2, volume: 0.9)
        } else {
            play(pathTick, azimuth: azimuth, distance: 2, volume: 0.55)
        }
    }

    private func startIfNeeded() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            player.play()
        } catch {
            print("Audio unavailable: \(error)")
        }
    }

    /// Two short low pulses, 0.2 s apart.
    private func makeDoublePulse(frequency: Float) -> AVAudioPCMBuffer {
        let single = makePing(frequency: frequency, duration: 0.12)
        let gap = AVAudioFrameCount(format.sampleRate * 0.08)
        let total = single.frameLength * 2 + gap
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total)!
        buffer.frameLength = total
        let out = buffer.floatChannelData![0], src = single.floatChannelData![0]
        for i in 0..<Int(total) { out[i] = 0 }
        for i in 0..<Int(single.frameLength) {
            // Low notes sound quieter than high ones at the same level, so boost them.
            let v = max(-1, min(1, src[i] * 1.6))
            out[i] = v
            out[i + Int(single.frameLength + gap)] = v
        }
        return buffer
    }

    /// A click plus a tone with overtones. A pure sine wave is very hard to place in space;
    /// the sharp click and the overtones give the ears the cues they need.
    private func makePing(frequency: Float, duration: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        let rate = Float(format.sampleRate)
        var seed: UInt32 = 0x9E37_79B9
        for i in 0..<Int(frames) {
            let t = Float(i) / rate
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(seed) / Float(UInt32.max) * 2 - 1
            let click = noise * exp(-t * 140)
            var tone: Float = 0
            for (harmonic, level) in [(1, 1.0), (2, 0.5), (3, 0.3), (5, 0.18)] as [(Float, Float)] {
                tone += level * sin(2 * Float.pi * frequency * harmonic * t)
            }
            let attack = min(1, t / 0.002)
            data[i] = (0.35 * tone * exp(-t * 20) + 0.6 * click) * attack * 0.8
        }
        return buffer
    }
}

/// Spoken announcements.
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    /// A long text being read, such as an artwork description. It can be stopped, unlike a VoiceOver announcement.
    private var reading: AVSpeechUtterance?
    /// Called with true when reading starts and false when it ends or is stopped.
    var onReadingChange: ((Bool) -> Void)?

    override init() {
        super.init()
        synth.delegate = self
    }

    var isSpeaking: Bool { synth.isSpeaking }

    /// Reads a long text with the speech voice (VoiceOver's own voice settings when VoiceOver is on),
    /// so it can be stopped with a button or by walking away.
    func read(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.prefersAssistiveTechnologySettings = true
        if !UIAccessibility.isVoiceOverRunning { u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05 }
        reading = u
        synth.speak(u)
        onReadingChange?(true)
    }

    func stopReading() {
        guard reading != nil else { return }
        synth.stopSpeaking(at: .word)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { ended(u) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { ended(u) }

    private func ended(_ u: AVSpeechUtterance) {
        guard u === reading else { return }
        reading = nil
        onReadingChange?(false)
    }

    func say(_ text: String, interrupt: Bool = true) {
        // With VoiceOver on, speak through VoiceOver so two voices don't talk over each other.
        if UIAccessibility.isVoiceOverRunning {
            let priority: UIAccessibilityPriority = interrupt ? .high : .default
            let announcement = NSAttributedString(string: text, attributes: [
                .accessibilitySpeechAnnouncementPriority: priority.rawValue,
            ])
            UIAccessibility.post(notification: .announcement, argument: announcement)
            return
        }
        if interrupt { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synth.speak(u)
    }
}
