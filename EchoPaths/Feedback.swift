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

/// 3D sound: a short "ping" placed in a direction around the listener. Best with headphones.
final class SpatialAudio {
    private let engine = AVAudioEngine()
    private let environment = AVAudioEnvironmentNode()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private lazy var highPing = makePing(frequency: 988, duration: 0.12)
    private lazy var lowPing = makePing(frequency: 523, duration: 0.16)

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        engine.attach(environment)
        engine.attach(player)
        engine.connect(player, to: environment, format: format)   // mono input is required for 3D placement
        engine.connect(environment, to: engine.mainMixerNode, format: nil)

        player.renderingAlgorithm = .HRTFHQ
        environment.outputType = .headphones
        environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        environment.distanceAttenuationParameters.referenceDistance = 1
        environment.distanceAttenuationParameters.maximumDistance = 10
        environment.distanceAttenuationParameters.rolloffFactor = 0.6
        startIfNeeded()
    }

    /// True when sound can come from left and right: wired, Bluetooth or USB headphones.
    /// The phone's own speaker can't show direction.
    var headphonesConnected: Bool {
        let stereoPorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { stereoPorts.contains($0.portType) }
    }

    /// azimuth: radians, negative = left, positive = right. distance in meters (closer = louder).
    func ping(azimuth: Float, distance: Float, high: Bool = false) {
        startIfNeeded()
        let d = min(max(distance, 1), 6)
        // The listener faces -z, so "straight ahead" is (0, 0, -d).
        player.position = AVAudio3DPoint(x: sin(azimuth) * d, y: 0, z: -cos(azimuth) * d)
        player.scheduleBuffer(high ? highPing : lowPing, at: nil, options: [.interrupts])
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

    private func makePing(frequency: Float, duration: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        let rate = Float(format.sampleRate)
        for i in 0..<Int(frames) {
            let t = Float(i) / rate
            let attack = min(1, t / 0.005)
            let decay = exp(-t * 18)
            data[i] = sin(2 * Float.pi * frequency * t) * attack * decay * 0.8
        }
        return buffer
    }
}

/// Spoken announcements.
final class Voice {
    private let synth = AVSpeechSynthesizer()

    var isSpeaking: Bool { synth.isSpeaking }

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
