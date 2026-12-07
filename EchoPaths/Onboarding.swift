import SwiftUI

/// First-run setup. Built for people who can't see the screen well:
/// - every step is read aloud and starts with "Step N of 7", so people always know where they are
///   and how much is left
/// - the first step says how long setup takes
/// - buttons are named in instructions, never only located (WCAG 1.3.3)
/// - "Hear again" repeats a step; nothing advances on its own
struct OnboardingView: View {
    @ObservedObject var echo: EchoSession
    let onFinish: () -> Void

    @State private var index = 0
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 64

    private let steps = OnboardingStep.all
    private var step: OnboardingStep { steps[index] }
    private var isLast: Bool { index == steps.count - 1 }
    private var stepLabel: String { "Step \(index + 1) of \(steps.count)" }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: step.symbol)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                        .padding(.top, 20)

                    Text(step.title)
                        .font(.largeTitle.weight(.heavy))
                        .multilineTextAlignment(.center)
                        .accessibilityLabel("\(stepLabel). \(step.title)")
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)

                    Text(step.body)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.92))
                        .fixedSize(horizontal: false, vertical: true)

                    extras
                    tryIt
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .onAppear { announce(force: false) }
        .onChange(of: index) { _, _ in announce(force: false) }
    }

    // MARK: - Pieces

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Text(stepLabel)
                    .font(.headline)
                    .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.85))
                    .accessibilityHidden(true)   // already part of the title's spoken label
                Spacer()
                Button {
                    announce(force: true)
                } label: {
                    Label("Hear again", systemImage: "speaker.wave.2.fill")
                        .font(.headline)
                }
                .foregroundStyle(.yellow)
                .frame(minHeight: 44)
                .accessibilityHint("Reads this step aloud again.")
                if !isLast {
                    Button("Skip") { index = steps.count - 1 }
                        .font(.headline)
                        .foregroundStyle(.yellow)
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.leading, 12)
                        .accessibilityLabel("Skip setup")
                        .accessibilityHint("Goes to the last step.")
                }
            }
            // Progress bar: a visual "how much is left", with its value spoken by VoiceOver.
            ProgressView(value: Double(index + 1), total: Double(steps.count))
                .tint(.yellow)
                .accessibilityLabel("Setup progress")
                .accessibilityValue(stepLabel)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    @ViewBuilder private var extras: some View {
        if step.tryIt == .sound {
            HeadphoneStatus(connected: echo.headphonesConnected)
        }
        if step.tryIt == .mainScreen && voiceOverOn {
            Text("Tip: with VoiceOver, double-tap with two fingers anywhere to hear what's ahead.")
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var tryIt: some View {
        switch step.tryIt {
        case .sound:
            VStack(spacing: 12) {
                TryButton(title: "Play sound on the left", systemImage: "arrow.left") { echo.previewSound(azimuth: -1.4) }
                TryButton(title: "Play sound ahead", systemImage: "arrow.up") { echo.previewSound(azimuth: 0) }
                TryButton(title: "Play sound on the right", systemImage: "arrow.right") { echo.previewSound(azimuth: 1.4) }
                TryButton(title: "Play sound behind you", systemImage: "arrow.down") { echo.previewSound(azimuth: .pi) }
            }
        case .taps:
            VStack(spacing: 12) {
                TryButton(title: "Feel: far away", systemImage: "tortoise.fill") { echo.previewFar() }
                TryButton(title: "Feel: very close", systemImage: "exclamationmark.triangle.fill") { echo.previewClose() }
                TryButton(title: "Feel: facing your goal", systemImage: "scope") { echo.previewOnCourse() }
                TryButton(title: "Feel: arrived", systemImage: "checkmark.circle.fill") { echo.previewArrived() }
            }
        case .modes:
            VStack(spacing: 12) {
                InfoRow(symbol: Mode.explore.symbol, title: "Explore",
                        text: "Taps get faster as an obstacle gets closer. A steady tick comes from the open path.")
                InfoRow(symbol: Mode.goTo.symbol, title: "Go to",
                        text: "Choose a saved place, like a door. Follow the sound until you arrive.")
                InfoRow(symbol: "qrcode", title: "QR codes",
                        text: "When the camera sees one, a chime comes from it and you hear the artwork's name. Choose Go to, then the name, and it's read when you arrive.")
                InfoRow(symbol: "map.fill", title: "Learning a space",
                        text: "The map saves itself as you walk. Next time, it opens again, with its places and QR codes.")
                InfoRow(symbol: "clock.fill", title: "Directions",
                        text: "Given as clock positions. 12 o'clock is straight ahead, 3 o'clock is right, 6 o'clock is behind, 9 o'clock is left.")
            }
        case .mainScreen:
            VStack(spacing: 12) {
                InfoRow(symbol: "rectangle.split.3x1", title: "1. Four small icons at the top",
                        text: "From left: Pause stops all sound and vibration. Guide, the question mark, plays this setup again. Maps saves or opens a map. Helper, two people, is for a sighted helper.")
                InfoRow(symbol: "rectangle.fill", title: "2. Readout",
                        text: "Large distance and direction. Tap it to hear it again.")
                InfoRow(symbol: "figure.walk", title: "3. Explore and Go to",
                        text: "Your two modes, side by side.")
                InfoRow(symbol: "eye.fill", title: "4. What's ahead?",
                        text: "The largest button, along the bottom edge. Names the object, person or sign in front of you.")
            }
        case .none:
            EmptyView()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if index > 0 {
                Button { index -= 1 } label: {
                    Text("Back").frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(PressableStyle())
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.7), lineWidth: 1.5))
                .accessibilityHint("Goes to step \(index) of \(steps.count).")
            }
            Button {
                if isLast { onFinish() } else { index += 1 }
            } label: {
                Text(isLast ? "Start" : "Next").frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(PressableStyle())
            .font(.title3.weight(.heavy))
            .foregroundStyle(.black)
            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 18))
            .accessibilityHint(isLast ? "Turns on the camera and starts Echo Paths."
                                      : "Goes to step \(index + 2) of \(steps.count).")
        }
        .padding(24)
    }

    // MARK: - Speech

    private func announce(force: Bool) {
        if voiceOverOn {
            // VoiceOver reads the screen itself; move its focus to the new step's title,
            // which is labelled "Step N of 7. Title".
            titleFocused = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { titleFocused = true }
            return
        }
        var text = "\(stepLabel)"
        if isLast { text += ", the last step" }
        text += ". \(step.title). \(step.body)"
        if step.tryIt == .sound {
            text += echo.headphonesConnected
                ? " Headphones are connected."
                : " No headphones are connected. Without them, Echo Paths will say directions out loud instead."
        }
        echo.speak("\(text) \(step.spokenHint)")
    }
}

// MARK: - Content

struct OnboardingStep {
    enum TryIt { case none, sound, taps, modes, mainScreen }

    let symbol: String
    let title: String
    let body: String
    var tryIt: TryIt = .none
    /// Extra spoken guidance for people who can't see the screen. Buttons are named, not just located.
    var spokenHint: String = "Choose Next, at the bottom of the screen, to continue."

    static let all: [OnboardingStep] = [
        OnboardingStep(
            symbol: "waveform.path",
            title: "Welcome to Echo Paths",
            body: "Echo Paths helps you move indoors with sound and vibration. Setup has 7 short steps and takes about 2 minutes."
        ),
        OnboardingStep(
            symbol: "flashlight.on.fill",
            title: "Hold it like a flashlight",
            body: "Hold the phone upright at chest height. Point the back camera where you're walking."
        ),
        OnboardingStep(
            symbol: "headphones",
            title: "Put on headphones",
            body: "Directional sound needs headphones with left and right sound, like AirPods. Spatial audio headphones work best. The phone speaker can't show direction.",
            tryIt: .sound,
            spokenHint: "To test, choose the four Play sound buttons: left, ahead, right and behind. Behind you is a low, muffled double pulse. Then choose Next."
        ),
        OnboardingStep(
            symbol: "hand.tap.fill",
            title: "Feel the taps",
            body: "Slow, soft single taps: an obstacle is far. Fast, strong taps: it's close, slow down. A quick double tap: you're facing your goal. Three rising taps: you've arrived.",
            tryIt: .taps,
            spokenHint: "To feel each pattern, choose the four Feel buttons. Then choose Next."
        ),
        OnboardingStep(
            symbol: "figure.walk",
            title: "Two modes",
            body: "Explore keeps you safe while you walk. Go to leads you to a saved place.",
            tryIt: .modes,
            spokenHint: "Explore: taps get faster as an obstacle gets closer, and a steady tick comes from the open path. Walk toward the tick. Go to leads you to a saved place, like a door. Follow the sound until you arrive. Directions are clock positions. 12 o'clock is straight ahead, 3 o'clock is right, 6 o'clock is behind, 9 o'clock is left. Choose Next to continue."
        ),
        OnboardingStep(
            symbol: "rectangle.grid.1x2.fill",
            title: "The main screen",
            body: "From top to bottom, the main screen has 4 parts.",
            tryIt: .mainScreen,
            spokenHint: "First, at the top, three small buttons: Pause, Guide and Helper. Pause stops all sound and vibration. Guide plays this setup again. Helper is for a sighted helper who saves places for you. Second, a large readout with distance and direction. Tap it to hear it again. Third, Explore and Go to, side by side. Last, along the bottom edge, the largest button: What's ahead. Choose Next to continue."
        ),
        OnboardingStep(
            symbol: "camera.fill",
            title: "Ready to start",
            body: "Echo Paths uses the camera to measure distance. Nothing leaves your phone. Walk slowly for the first few seconds while it scans.",
            spokenHint: "Choose Start, at the bottom of the screen. If asked, allow camera access."
        ),
    ]
}

// MARK: - Small views

private struct HeadphoneStatus: View {
    let connected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: connected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .accessibilityHidden(true)
            Text(connected ? "Headphones connected"
                           : "No headphones connected. Echo Paths will say directions out loud instead.")
                .font(.body.weight(.bold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(connected ? .black : .yellow)
        .padding(14)
        .background(connected ? Color.yellow : Color(white: 0.16), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.yellow, lineWidth: 2))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct TryButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(title).multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            .font(.title3.weight(.bold))
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.yellow, lineWidth: 1.5))
        .accessibilityLabel(title)
    }
}

private struct InfoRow: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title)
                .frame(width: 44)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.bold))
                Text(text)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
