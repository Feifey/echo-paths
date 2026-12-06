import AppIntents

/// Hands-free controls. The phone is held like a flashlight, so tapping the screen is awkward.
/// These show up in Siri, the Shortcuts app, Back Tap (Settings › Accessibility › Touch › Back Tap)
/// and the Action button (Settings › Action Button › Shortcut).

struct WhatsAheadIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Ahead"
    static let description = IntentDescription("Says what is in front of the camera and how far away it is.")
    /// The camera only works with Echo Paths open, so bring it to the front.
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let echo = EchoSession.shared
        // If the app was just opened by this shortcut, give the camera a moment to start.
        for _ in 0..<40 where !echo.isRunning {
            try await Task.sleep(for: .milliseconds(100))
        }
        echo.describeAhead()
        return .result()
    }
}

struct TogglePauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume"
    static let description = IntentDescription("Turns Echo Paths' sound and vibration off, or back on.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        EchoSession.shared.togglePause()
        return .result()
    }
}

struct EchoPathsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhatsAheadIntent(),
            phrases: [
                "What's ahead in \(.applicationName)",
                "Ask \(.applicationName) what's ahead",
                "\(.applicationName) what's ahead",
            ],
            shortTitle: "What's Ahead",
            systemImageName: "eye.fill"
        )
        AppShortcut(
            intent: TogglePauseIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Resume \(.applicationName)",
            ],
            shortTitle: "Pause or Resume",
            systemImageName: "pause.fill"
        )
    }
}
