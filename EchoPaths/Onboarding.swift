import SwiftUI

/// First-run walkthrough. Each step is read aloud (or by VoiceOver), and the sound and
/// vibration steps let people try them. Instructions name each button, never only its position
/// or color (WCAG 1.3.3).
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
    private var monoAudio: Bool { UIAccessibility.isMonoAudioEnabled }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: step.symbol)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                        .padding(.top, 24)
                    Text(step.title)
                        .font(.largeTitle.weight(.heavy))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Text(step.body)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.9))
                    if step.tryIt == .sound && monoAudio {
                        Text("Mono Audio is on in Settings, so Echo Paths will also say directions out loud.")
                            .font(.body.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.yellow)
                    }
                    if step.tryIt == .modes && voiceOverOn {
                        Text("Tip: with VoiceOver, double-tap with two fingers anywhere to hear what's ahead.")
                            .font(.body.weight(.semibold))
                            .multilineTextAlignment(.center)
                    }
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
        .onAppear(perform: announce)
        .onChange(of: index) { _, _ in announce() }
    }

    // MARK: - Pieces

    private var topBar: some View {
        HStack {
            Text("Step \(index + 1) of \(steps.count)")
                .font(.headline)
                .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.8))
            Spacer()
            if !isLast {
                Button("Skip") { index = steps.count - 1 }
                    .font(.headline)
                    .foregroundStyle(.yellow)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityHint("Goes to the last step.")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    @ViewBuilder private var tryIt: some View {
        switch step.tryIt {
        case .sound:
            VStack(spacing: 12) {
                TryButton(title: "Play sound on the left", systemImage: "arrow.left") { echo.previewSound(azimuth: -1.4) }
                TryButton(title: "Play sound ahead", systemImage: "arrow.up") { echo.previewSound(azimuth: 0) }
                TryButton(title: "Play sound on the right", systemImage: "arrow.right") { echo.previewSound(azimuth: 1.4) }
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
                ModeRow(mode: .sense, text: "Warns you about what's in front of you.")
                ModeRow(mode: .path, text: "Points you toward open space.")
                ModeRow(mode: .guide, text: "Leads you to a saved place, like a door.")
            }
        case .none:
            EmptyView()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if index > 0 {
                Button { index -= 1 } label: {
                    Text("Back").frame(maxWidth: .infinity, minHeight: 60)
                }
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.7), lineWidth: 1.5))
                .accessibilityHint("Goes to step \(index) of \(steps.count).")
            }
            Button {
                if isLast { onFinish() } else { index += 1 }
            } label: {
                Text(isLast ? "Start" : "Next").frame(maxWidth: .infinity, minHeight: 60)
            }
            .font(.title3.weight(.heavy))
            .foregroundStyle(.black)
            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityHint(isLast ? "Turns on the camera and starts Echo Paths."
                                      : "Goes to step \(index + 2) of \(steps.count).")
        }
        .padding(24)
    }

    // MARK: - Speech

    private func announce() {
        if voiceOverOn {
            // VoiceOver reads the screen itself; move its focus to the new step's title.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { titleFocused = true }
        } else {
            var text = "\(step.title). \(step.body)"
            if step.tryIt == .sound && monoAudio {
                text += " Mono Audio is on, so I will also say directions out loud."
            }
            echo.speak("\(text) \(step.spokenHint)")
        }
    }
}

// MARK: - Content

struct OnboardingStep {
    enum TryIt { case none, sound, taps, modes }

    let symbol: String
    let title: String
    let body: String
    var tryIt: TryIt = .none
    /// Extra spoken guidance for people who can't see the screen. Buttons are named, not just located.
    var spokenHint: String = "Choose the Next button, at the bottom of the screen, to continue."

    static let all: [OnboardingStep] = [
        OnboardingStep(
            symbol: "waveform.path",
            title: "Welcome to Echo Paths",
            body: "Echo Paths helps you find your way indoors with sound and vibration. This takes about a minute."
        ),
        OnboardingStep(
            symbol: "flashlight.on.fill",
            title: "Hold it like a flashlight",
            body: "Hold the phone upright at chest height, with the back camera facing where you're walking. It measures the space in front of you."
        ),
        OnboardingStep(
            symbol: "headphones",
            title: "Put on headphones",
            body: "Sounds come from the direction you should go. Try each side to check your headphones.",
            tryIt: .sound,
            spokenHint: "Use the buttons Play sound on the left, Play sound ahead, and Play sound on the right. Then choose Next."
        ),
        OnboardingStep(
            symbol: "hand.tap.fill",
            title: "Feel the taps",
            body: "Slow, light taps mean something is far away. Fast, strong taps mean slow down: something is close.",
            tryIt: .taps,
            spokenHint: "Use the four Feel buttons to try each pattern. Then choose Next."
        ),
        OnboardingStep(
            symbol: "square.grid.3x1.below.line.grid.1x2",
            title: "Three modes",
            body: "Switch modes with the Sense, Path and Guide buttons on the main screen.",
            tryIt: .modes,
            spokenHint: "Sense warns you about what's in front of you. Path points you toward open space. Guide leads you to a saved place, like a door. Choose Next to continue."
        ),
        OnboardingStep(
            symbol: "mappin.and.ellipse",
            title: "Saving places",
            body: "A helper can point at a door or exhibit and choose Mark to save it. Later, choose it from Points and follow the sound. Choose \"What's ahead?\" anytime to hear what's in front of you. More has Pause, for silence."
        ),
        OnboardingStep(
            symbol: "camera.fill",
            title: "Ready to start",
            body: "Echo Paths needs the camera to measure distance. Nothing leaves your phone. Walk slowly for the first few seconds while it scans the room.",
            spokenHint: "Choose the Start button, at the bottom of the screen. If asked, allow camera access."
        ),
    ]
}

// MARK: - Small views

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
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .foregroundStyle(.white)
        .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.yellow, lineWidth: 1.5))
        .accessibilityLabel(title)
    }
}

private struct ModeRow: View {
    let mode: Mode
    let text: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: mode.symbol)
                .font(.title)
                .frame(width: 44)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.rawValue).font(.title3.weight(.bold))
                Text(text).font(.body).foregroundStyle(.white.opacity(0.9))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
