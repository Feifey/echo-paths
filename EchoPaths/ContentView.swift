import RealityKit
import SafariServices
import SwiftUI

/// Root: the AR session always runs underneath.
/// The main screen shows the live camera behind dark, readable cards.
/// With Increase Contrast or Reduce Transparency on, the camera is hidden behind solid black.
/// A sighted helper opens the Helper screen to mark places.
struct ContentView: View {
    @StateObject private var echo = EchoSession.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showOnboarding = false
    @State private var showHelper = false
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    /// Bump when the app changes enough that people should hear setup again.
    @AppStorage("setupVersion") private var setupVersion = 0
    private static let currentSetupVersion = 7
    /// Show the setup guide on every launch (for demos). Set to false to show it only once.
    private static let setupEveryLaunch = true
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            ARContainer(arView: echo.arView)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            if showHelper {
                HelperView(echo: echo,
                           onDone: { showHelper = false },
                           onReplaySetup: { showHelper = false; showOnboarding = true })
            } else {
                MainView(echo: echo,
                         onOpenHelper: { showHelper = true },
                         onOpenSetup: { showOnboarding = true })
                    .background((contrast == .increased || reduceTransparency ? Color.black : Color.clear).ignoresSafeArea())
            }
        }
        .onAppear {
            // Prototype for demos: the setup guide opens every time the app starts. Skip goes straight to the end.
            if Self.setupEveryLaunch || !(hasOnboarded && setupVersion >= Self.currentSetupVersion) {
                showOnboarding = true
            } else {
                echo.start()
            }
        }
        .onChange(of: showOnboarding) { _, shown in echo.paused = shown }
        .onChange(of: scenePhase) { _, phase in if phase == .background { echo.saveNow() } }
        .onChange(of: showHelper) { _, open in
            echo.helperOpen = open
            if open { echo.speak("Helper screen. This is for a sighted helper to save places.") }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView(echo: echo) {
                hasOnboarded = true
                setupVersion = Self.currentSetupVersion
                showOnboarding = false
                echo.paused = false
                echo.start()
            }
        }
    }
}

// MARK: - Main screen (for the person walking)

/// Top to bottom, the order onboarding describes:
/// readout card · What's ahead? · Explore | Go to · Pause | Helper.
/// Big targets sit in the bottom half, within thumb reach while holding the phone like a flashlight.
struct MainView: View {
    @ObservedObject var echo: EchoSession
    let onOpenHelper: () -> Void
    let onOpenSetup: () -> Void
    @State private var showPlaces = false
    @State private var showMaps = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var pairLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView { content }   // very large text: scroll instead of cutting off (WCAG 1.4.10)
            } else {
                content
            }
        }
        // VoiceOver Magic Tap (two-finger double-tap): the most-used action.
        .accessibilityAction(.magicTap) { echo.describeAhead() }
        .sheet(isPresented: $showPlaces) { PlacesSheet(echo: echo) }
        .sheet(isPresented: $showMaps) { MapsSheet(echo: echo) }
        .sheet(item: $echo.openedCode) { code in CodeSheet(echo: echo, code: code) }
    }

    /// Layout by how often each control is used while walking:
    /// - top: small buttons (Pause, Guide, Helper), used rarely; Helper is for a sighted person
    /// - middle: the readout, for people with some sight
    /// - bottom: the two modes, then What's ahead? as the largest button along the bottom edge,
    ///   where a thumb reaches it while holding the phone like a flashlight, and easy to find by touch
    private var content: some View {
        VStack(spacing: 12) {
            pairLayout {
                SmallButton(title: echo.feedbackPaused ? "Resume" : "Pause",
                            systemImage: echo.feedbackPaused ? "play.fill" : "pause.fill",
                            selected: echo.feedbackPaused,
                            hint: echo.feedbackPaused ? "Turns sound and vibration back on."
                                                      : "Turns off all sound and vibration.",
                            inputLabels: ["Pause", "Resume"]) {
                    echo.togglePause()
                }
                SmallButton(title: "Guide", systemImage: "questionmark.circle.fill",
                            hint: "Plays the setup guide again.",
                            inputLabels: ["How to use", "Help", "Setup guide"]) {
                    onOpenSetup()
                }
                SmallButton(title: "Maps", systemImage: "map.fill",
                            hint: "Save this map, open another one, or view the 3D scan.",
                            inputLabels: ["Map", "Save map", "Saved maps"]) {
                    showMaps = true
                }
                SmallButton(title: "Helper", systemImage: "person.2.fill",
                            hint: "For a sighted helper: save places and maps.",
                            inputLabels: ["Helper tools"]) {
                    onOpenHelper()
                }
            }

            ReadoutCard(readout: echo.readout, mode: echo.mode, paused: echo.feedbackPaused) {
                echo.repeatReadout()
            }
            .frame(minHeight: typeSize.isAccessibilitySize ? 320 : 0)

            pairLayout {
                BigButton(title: "Explore", systemImage: Mode.explore.symbol,
                          selected: echo.mode == .explore, hint: Mode.explore.hint,
                          inputLabels: ["Explore"]) {
                    echo.select(.explore)
                }
                BigButton(title: echo.target.map { "Going to \($0.name)" } ?? "Go to…",
                          systemImage: Mode.goTo.symbol,
                          selected: echo.mode == .goTo, hint: Mode.goTo.hint,
                          inputLabels: ["Go to", "Places"]) {
                    showPlaces = true
                }
            }

            BigButton(title: "What's ahead?", systemImage: "eye.fill", prominent: true, large: true,
                      hint: "Names the object, person or sign in front of the camera, with its distance. Reads a QR code within reach.",
                      inputLabels: ["What's ahead", "Ahead", "Describe"]) {
                echo.describeAhead()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The one thing to look at: a big arrow or symbol, a huge number, one short sentence.
/// Tapping it reads it aloud again.
struct ReadoutCard: View {
    let readout: Readout
    let mode: Mode
    let paused: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 84
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 60

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Text(paused ? "PAUSED" : mode.rawValue.uppercased())
                    .font(.headline.weight(.heavy))
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.85))

                Group {
                    if let angle = readout.arrow {
                        Image(systemName: "arrow.up")
                            .rotationEffect(.radians(angle))
                    } else {
                        Image(systemName: readout.symbol)
                    }
                }
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(.yellow)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: readout.arrow)

                Text(readout.headline)
                    .font(.system(size: headlineSize, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text(readout.detail)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Label("Tap to hear again", systemImage: "speaker.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .readableBackground(RoundedRectangle(cornerRadius: 28))   // camera shows faintly through
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(.yellow, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 28))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readout.spoken)
        .accessibilityHint("Double-tap to hear this again.")
        .accessibilityAddTraits([.isButton, .updatesFrequently])
        .accessibilityInputLabels([Text("Repeat"), Text("Hear again")])
    }
}

// MARK: - Places (Go to)

struct PlacesSheet: View {
    @ObservedObject var echo: EchoSession
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SavedPoint?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if let target = echo.target {
                    Section {
                        Button(role: .destructive) {
                            echo.select(.explore)
                            dismiss()
                        } label: {
                            Label("Stop going to \(target.name)", systemImage: "xmark.circle.fill")
                                .font(.title3.weight(.semibold))
                                .frame(minHeight: 52)
                        }
                    }
                }

                if !echo.codes.isEmpty {
                    Section("QR codes found") {
                        ForEach(echo.codes) { code in
                            let distance = echo.distanceText(to: code)
                            Button {
                                echo.guide(to: code)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "qrcode")
                                        .font(.title2)
                                        .foregroundStyle(.yellow)
                                        .accessibilityHidden(true)
                                    Text(code.title)
                                        .font(.title2.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    Spacer(minLength: 8)
                                    Text(distance)
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 60)
                            }
                            .accessibilityLabel("\(code.title), QR code, \(distance.spokenForm)")
                            .accessibilityHint("Guides you to the code, then reads it.")
                            .accessibilityAction(named: "Read now") { dismiss(); echo.open(code, arrived: false) }
                            .contextMenu {
                                Button("Read now", systemImage: "text.bubble") { dismiss(); echo.open(code, arrived: false) }
                            }
                        }
                    }
                }

                if echo.points.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No saved places yet")
                                .font(.title3.weight(.bold))
                            Text("Ask a sighted helper to choose Helper, aim at a place like a door, and choose Mark.")
                                .font(.body)
                        }
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Section("Saved places") {
                        ForEach(echo.points) { p in
                            let distance = echo.distanceText(to: p)
                            let isTarget = echo.target?.id == p.id
                            Button {
                                echo.guide(to: p)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isTarget ? "location.fill" : "mappin.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.yellow)
                                        .accessibilityHidden(true)
                                    Text(p.name)
                                        .font(.title2.weight(.bold))
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 8)
                                    Text(distance)
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 60)
                            }
                            .accessibilityLabel("\(p.name), \(distance.spokenForm)\(isTarget ? ", current destination" : "")")
                            .accessibilityHint("Guides you here.")
                            .accessibilityAction(named: "Rename") { newName = p.name; renaming = p }
                            .accessibilityAction(named: "Delete") { echo.remove(p) }
                            .swipeActions(edge: .leading) {
                                Button("Rename", systemImage: "pencil") { newName = p.name; renaming = p }.tint(.blue)
                            }
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { newName = p.name; renaming = p }
                                Button("Delete", systemImage: "trash", role: .destructive) { echo.remove(p) }
                            }
                        }
                        .onDelete { offsets in
                            offsets.map { echo.points[$0] }.forEach(echo.remove)
                        }
                    }
                }
            }
            .navigationTitle("Choose a Place")
            .alert("Rename Place", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Place name", text: $newName)
                Button("Rename") {
                    if let p = renaming { echo.renamePoint(p, to: newName) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if !echo.points.isEmpty { EditButton() } }
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - QR code content

/// What a QR code holds, in large type, with one clear action for each kind of content.
struct CodeSheet: View {
    @ObservedObject var echo: EchoSession
    let code: InfoCode
    @Environment(\.dismiss) private var dismiss
    @State private var showPage = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(code.title)
                        .font(.largeTitle.weight(.heavy))
                    if let url = code.url {
                        Text(url.absoluteString)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else {
                        Text(code.payload)
                            .font(.title.weight(.semibold))
                            .textSelection(.enabled)
                    }

                    if code.isAudio, let url = code.url {
                        actionButton(echo.codeAudioPlaying ? "Stop audio" : "Play audio",
                                     systemImage: echo.codeAudioPlaying ? "stop.fill" : "play.fill") {
                            echo.codeAudioPlaying ? echo.stopCodeAudio() : echo.playCodeAudio(url)
                        }
                    } else if code.url != nil {
                        actionButton("Open page", systemImage: "safari.fill") { showPage = true }
                    }
                    actionButton(echo.codeReading ? "Stop reading" : "Read aloud",
                                 systemImage: echo.codeReading ? "stop.fill" : "speaker.wave.2.fill",
                                 prominent: code.url == nil) {
                        echo.toggleCodeReading()
                    }

                    Text("Reading stops when you choose Done or walk away. Walking feedback is off while this is open.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // VoiceOver Magic Tap (two-finger double-tap) stops or restarts reading.
            .accessibilityAction(.magicTap) {
                if code.isAudio, let url = code.url {
                    echo.codeAudioPlaying ? echo.stopCodeAudio() : echo.playCodeAudio(url)
                } else {
                    echo.toggleCodeReading()
                }
            }
            .navigationTitle("QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(isPresented: $showPage) {
            if let url = code.url { SafariView(url: url).ignoresSafeArea() }
        }
    }

    private func actionButton(_ title: String, systemImage: String, prominent: Bool = true,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(prominent ? .yellow : .gray)
        .foregroundStyle(prominent ? .black : .white)
    }
}

/// An in-app browser, so VoiceOver can read the page and the camera session stays put.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

// MARK: - Helper screen (for a sighted helper)

struct HelperView: View {
    @ObservedObject var echo: EchoSession
    let onDone: () -> Void
    let onReplaySetup: () -> Void
    @State private var naming = false
    @State private var markStanding = false
    @State private var showGuide = false
    @State private var savingMap = false
    @State private var choosingMap = false
    @State private var editingPlaces = false
    /// A place being moved: the Mark buttons move it instead of making a new one.
    @State private var moving: SavedPoint?
    @State private var renaming: SavedPoint?
    @State private var newName = ""
    @AppStorage("seenHelperGuide") private var seenHelperGuide = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Helper")
                    .font(.largeTitle.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    showGuide = true
                } label: {
                    Label("How it works", systemImage: "questionmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 48, minHeight: 48)
                }
                .accessibilityLabel("How Helper works")
                .accessibilityInputLabels([Text("How it works"), Text("Help")])
                Button("Done", action: onDone)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 48)
                    .background(Color.yellow, in: Capsule())
                    .accessibilityHint("Returns to the main screen.")
            }
            .padding(12)
            .readableBackground(RoundedRectangle(cornerRadius: 18))

            Text(moving.map { "Moving \($0.name). Aim the cross at its new spot, or stand there." }
                 ?? "Aim the cross at a place, like a door, then choose Mark. Tap a yellow ball to change it.")
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(12)
                .readableBackground(RoundedRectangle(cornerRadius: 14))

            Spacer(minLength: 0)
            Reticle().accessibilityHidden(true).allowsHitTesting(false)
            Text(echo.aimText.isEmpty ? "Measuring…" : "Aiming at: \(echo.aimText)")
                .font(.title3.weight(.bold))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .readableBackground(Capsule())
                .accessibilityLabel(echo.aimText.isEmpty ? "Measuring" : "Aiming at \(echo.aimText.spokenForm)")
                .accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: 0)

            if let p = moving {
                BigButton(title: "Move \(p.name) to the cross", systemImage: "scope", prominent: true,
                          hint: "Puts \(p.name) where the cross is aiming.",
                          inputLabels: ["Move", "Move to aim"]) {
                    echo.prepareMark()
                    echo.movePoint(p, standingHere: false)
                    moving = nil
                }
                HStack(spacing: 12) {
                    BigButton(title: "Move to where I'm standing", systemImage: "figure.stand",
                              hint: "Puts \(p.name) at your feet.",
                              inputLabels: ["Move here"]) {
                        echo.prepareMark()
                        echo.movePoint(p, standingHere: true)
                        moving = nil
                    }
                    BigButton(title: "Cancel move", systemImage: "xmark.circle",
                              hint: "Leaves \(p.name) where it was.",
                              inputLabels: ["Cancel"]) {
                        moving = nil
                    }
                }
            } else {
            BigButton(title: "Mark what I'm aiming at", systemImage: "scope", prominent: true,
                      hint: "Saves the place under the cross. You'll name it next.",
                      inputLabels: ["Mark", "Mark aim"]) {
                echo.prepareMark()
                markStanding = false
                naming = true
            }
            HStack(spacing: 12) {
                BigButton(title: "Mark where I'm standing", systemImage: "figure.stand",
                          hint: "Saves the spot under your feet. No need to point the phone down. You'll name it next.",
                          inputLabels: ["Mark here", "Mark standing"]) {
                    echo.prepareMark()
                    markStanding = true
                    naming = true
                }
                Menu {
                    Button("Edit places…", systemImage: "mappin.and.ellipse") { editingPlaces = true }
                    Button("Save map…", systemImage: "square.and.arrow.down") { savingMap = true }
                    Button("Maps and 3D scan…", systemImage: "map") { choosingMap = true }
                    Toggle("Show scan mesh", isOn: $echo.showScan)
                    Button("Replay setup guide", systemImage: "questionmark.circle") { onReplaySetup() }
                } label: {
                    BigLabel(title: "More tools", systemImage: "ellipsis.circle", selected: false, prominent: false)
                }
                .accessibilityLabel("More tools")
                .accessibilityHint("Edit places, save or open a map, show the scan, or replay the setup guide.")
            }
            }
        }
        .padding(16)
        // Tapping a yellow ball on screen picks that place.
        .confirmationDialog(echo.tappedPlace?.name ?? "",
                            isPresented: Binding(get: { echo.tappedPlace != nil }, set: { if !$0 { echo.tappedPlace = nil } }),
                            titleVisibility: .visible, presenting: echo.tappedPlace) { p in
            Button("Move") {
                moving = p
                echo.speak("Moving \(p.name). Aim the cross at its new spot, then choose Move.")
            }
            Button("Rename") { newName = p.name; renaming = p }
            Button("Delete", role: .destructive) { echo.remove(p) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Place", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Place name", text: $newName)
            Button("Rename") {
                if let p = renaming { echo.renamePoint(p, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .sheet(isPresented: $editingPlaces) {
            EditPlacesSheet(echo: echo) { p in
                moving = p
                echo.speak("Moving \(p.name). Aim the cross at its new spot, then choose Move.")
            }
        }
        .sheet(isPresented: $naming) { NameSheet(echo: echo, standingHere: markStanding) }
        .sheet(isPresented: $showGuide) { HelperGuide(echo: echo) }
        .sheet(isPresented: $savingMap) { SaveMapSheet(echo: echo) }
        .sheet(isPresented: $choosingMap) { MapsSheet(echo: echo) }
        .onAppear {
            if !seenHelperGuide { seenHelperGuide = true; showGuide = true }
        }
    }
}

/// Explains the Helper screen to the sighted helper, the first time and from "How it works".
struct HelperGuide: View {
    @ObservedObject var echo: EchoSession
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("figure.walk", "Walk around the room for about 20 seconds, so the phone can scan it."),
        ("scope", "Aim the cross at a place, like a door, and choose Mark what I'm aiming at. Or stand on a spot and choose Mark where I'm standing. It saves the spot under your feet, so there's no need to point the phone down."),
        ("character.cursor.ibeam", "Pick a name, like Door, or type one."),
        ("square.and.arrow.down", "Choose More tools, then Save map, and give the map a name, like Studio. The room, its places and QR codes are kept after the app closes. The map also saves itself every 30 seconds. To use it again later, or to see the 3D scan, choose Maps on the main screen."),
        ("checkmark.circle.fill", "Choose Done and hand the phone back. They choose Go to, then the place, and follow the sound."),
    ]

    private var spoken: String {
        "Helper is for a sighted friend, guide or staff member. You save places so the person using Echo Paths can be led to them. "
            + steps.enumerated().map { "Step \($0.offset + 1). \($0.element.1)" }.joined(separator: " ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Helper is for a sighted friend, guide or staff member. You save places so the person using Echo Paths can be led to them.")
                        .font(.title3.weight(.semibold))
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 14) {
                            Text("\(i + 1)")
                                .font(.title2.weight(.heavy))
                                .foregroundStyle(.black)
                                .frame(width: 44, height: 44)
                                .background(Color.yellow, in: Circle())
                                .accessibilityHidden(true)
                            Text(step.1)
                                .font(.body.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Step \(i + 1) of \(steps.count). \(step.1)")
                    }
                    Button {
                        echo.speak(spoken)
                    } label: {
                        Label("Read aloud", systemImage: "speaker.wave.2.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.white)
                }
                .padding(20)
            }
            .navigationTitle("How Helper Works")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Got it") { dismiss() }.fontWeight(.bold)
                }
            }
        }
    }
}

/// Aiming cross with a dark outline, so it shows on light and dark surfaces.
private struct Reticle: View {
    var body: some View {
        ZStack {
            Circle().stroke(.black, lineWidth: 7)
            Circle().stroke(.yellow, lineWidth: 3)
            Image(systemName: "plus")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.yellow)
                .shadow(color: .black, radius: 0, x: 1, y: 1)
                .shadow(color: .black, radius: 0, x: -1, y: -1)
        }
        .frame(width: 92, height: 92)
    }
}

struct NameSheet: View {
    @ObservedObject var echo: EchoSession
    let standingHere: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""

    private let presets = ["Door", "Exit", "Stairs", "Elevator", "Restroom", "Seat",
                           "Desk", "Exhibit 1", "Exhibit 2", "Exhibit 3"]

    var body: some View {
        NavigationStack {
            Form {
                Section(standingHere ? "Name the spot where you're standing" : "Name the place you aimed at") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                        ForEach(presets, id: \.self) { name in
                            Button { save(name) } label: {
                                Text(name).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .tint(.yellow)
                            .foregroundStyle(.black)
                            .accessibilityHint("Saves this place as \(name).")
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Or type a name") {
                    TextField("Place name", text: $custom)
                        .submitLabel(.done)
                        .onSubmit { if !trimmed.isEmpty { save(trimmed) } }
                    Button("Save place") { save(trimmed) }
                        .disabled(trimmed.isEmpty)
                }
            }
            .navigationTitle("Name This Place")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var trimmed: String { custom.trimmingCharacters(in: .whitespaces) }

    private func save(_ name: String) {
        echo.savePoint(named: name, standingHere: standingHere)
        dismiss()
    }
}

/// The helper renames, moves or deletes saved places. Moving happens on the Helper screen, with the cross.
struct EditPlacesSheet: View {
    @ObservedObject var echo: EchoSession
    let onMove: (SavedPoint) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: SavedPoint?
    @State private var renaming: SavedPoint?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if echo.points.isEmpty {
                    Text("No saved places yet. Aim the cross at a place and choose Mark.")
                        .font(.body)
                        .padding(.vertical, 8)
                } else {
                    Section {
                        ForEach(echo.points) { p in
                            let distance = echo.distanceText(to: p)
                            Button { chosen = p } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.title2).foregroundStyle(.yellow)
                                        .accessibilityHidden(true)
                                    Text(p.name).font(.title2.weight(.bold)).foregroundStyle(.primary)
                                    Spacer(minLength: 8)
                                    Text(distance).font(.title3).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 60)
                            }
                            .accessibilityLabel("\(p.name), \(distance.spokenForm)")
                            .accessibilityHint("Rename, move or delete.")
                            .accessibilityAction(named: "Rename") { startRename(p) }
                            .accessibilityAction(named: "Move") { move(p) }
                            .accessibilityAction(named: "Delete") { echo.remove(p) }
                            .swipeActions(edge: .leading) {
                                Button("Rename", systemImage: "pencil") { startRename(p) }.tint(.blue)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { echo.remove(p) }
                                Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { move(p) }.tint(.orange)
                            }
                        }
                    } footer: {
                        Text("Changes are saved into the open map.")
                    }
                }
            }
            .navigationTitle("Edit Places")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(chosen?.name ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                                titleVisibility: .visible, presenting: chosen) { p in
                Button("Rename") { startRename(p) }
                Button("Move") { move(p) }
                Button("Delete", role: .destructive) { echo.remove(p) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Place", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Place name", text: $newName)
                Button("Rename") {
                    if let p = renaming { echo.renamePoint(p, to: newName) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func startRename(_ p: SavedPoint) {
        newName = p.name
        renaming = p
    }

    private func move(_ p: SavedPoint) {
        dismiss()
        onMove(p)
    }
}

// MARK: - Maps

/// The helper types a name for the map.
/// The map in use is updated (its places stay, new ones are added). Another existing map is only replaced on purpose.
struct SaveMapSheet: View {
    @ObservedObject var echo: EchoSession
    var onOpened: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmReplace = false
    @FocusState private var focused: Bool

    private var cleaned: String { EchoSession.cleanMapName(name) }
    private var inUse: Bool {
        guard let current = echo.currentMapName else { return false }
        return current.caseInsensitiveCompare(cleaned) == .orderedSame
    }
    private var other: SavedMap? {
        inUse ? nil : echo.savedMaps.first { $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }
    }
    private var placeCount: String { "\(echo.points.count) place\(echo.points.count == 1 ? "" : "s")" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("For example, Studio or Classroom", text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityLabel("Map name")
                } header: {
                    Text("Map name")
                } footer: {
                    if inUse && echo.isFindingMap {
                        Text("Still finding \(cleaned). Look around slowly until the phone says it found it, then save.")
                    } else if inUse {
                        Text("\(cleaned) is open. Saving adds the new places and areas to it. Its places stay. Now \(placeCount).")
                    } else if other != nil {
                        Text("\(cleaned) isn't open. To add to it, open it first, then add places. Replacing it deletes its old places.")
                    } else {
                        Text("Saves this room and its \(placeCount) on this phone as a new map.")
                    }
                }
                Section {
                    if let other {
                        Button("Open \(other.name) to add to it") {
                            echo.loadMap(other)
                            dismiss()
                            onOpened()
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        Button("Replace \(other.name)", role: .destructive) { confirmReplace = true }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        Button(inUse ? "Save to \(cleaned)" : "Save map", action: save)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .disabled(cleaned.isEmpty || (inUse && echo.isFindingMap))
                    }
                }
            }
            .confirmationDialog("Replace \(cleaned)?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive, action: save)
            } message: {
                Text("Its old places and QR codes are deleted. This can't be undone.")
            }
            .navigationTitle("Save Map")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                name = echo.currentMapName ?? ""
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !cleaned.isEmpty else { return }
        echo.saveMap(named: cleaned)
        dismiss()
    }
}

/// Everything about maps in one place, one tap from the main screen:
/// the map in use, saving it, seeing the 3D scan, and opening or deleting other maps.
struct MapsSheet: View {
    @ObservedObject var echo: EchoSession
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var viewing: ViewTarget?
    @State private var renaming: SavedMap?
    @State private var newName = ""

    enum ViewTarget: Identifiable {
        case live, saved(SavedMap)
        var id: String { if case .saved(let m) = self { return m.name }; return "live" }
    }

    private func startRename(_ map: SavedMap) {
        newName = map.name
        renaming = map
    }

    private var currentName: String { echo.currentMapName ?? "Not saved yet" }
    private var savedText: String {
        if let at = echo.lastSavedAt { return "Saved \(at.formatted(.relative(presentation: .named)))" }
        if echo.autosaveMaps { return echo.currentMapName == nil ? "Saves itself as a new map" : "Saves itself every 30 seconds" }
        return "Not saved since the app opened"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("In use") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(currentName).font(.title2.weight(.bold))
                        Text(savedText).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)

                    Button { saving = true } label: {
                        Label(echo.currentMapName.map { "Save to \($0)…" } ?? "Save map…", systemImage: "square.and.arrow.down")
                            .font(.title3.weight(.semibold)).frame(minHeight: 48)
                    }
                    Button { viewing = .live } label: {
                        Label("View 3D scan", systemImage: "cube.transparent")
                            .font(.title3.weight(.semibold)).frame(minHeight: 48)
                    }
                    .accessibilityHint("Shows what the camera has scanned, with places and QR codes. For a sighted helper.")
                    Toggle("Save automatically", isOn: $echo.autosaveMaps)
                        .font(.title3)
                        .frame(minHeight: 48)
                }

                Section {
                    ForEach(echo.savedMaps) { map in
                        HStack(spacing: 12) {
                            Button {
                                echo.loadMap(map)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(map.name).font(.title3.weight(.bold))
                                        Text("Saved \(map.date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if map.name == echo.currentMapName {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.yellow)
                                            .accessibilityLabel("In use")
                                    }
                                }
                                .frame(minHeight: 52)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens this map. Then look around slowly so the phone can find where you are.")

                            Button { viewing = .saved(map) } label: {
                                Image(systemName: "cube.transparent")
                                    .font(.title2)
                                    .frame(width: 48, height: 48)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("View 3D scan of \(map.name)")
                        }
                        .accessibilityAction(named: "Rename") { startRename(map) }
                        .accessibilityAction(named: "Delete") { echo.deleteMap(map) }
                        .swipeActions(edge: .leading) {
                            Button("Rename", systemImage: "pencil") { startRename(map) }.tint(.blue)
                        }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { startRename(map) }
                            Button("View 3D scan", systemImage: "cube.transparent") { viewing = .saved(map) }
                            Button("Delete", systemImage: "trash", role: .destructive) { echo.deleteMap(map) }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { echo.savedMaps[$0] }.forEach(echo.deleteMap)
                    }
                } header: {
                    Text("Saved maps")
                } footer: {
                    Text(echo.savedMaps.isEmpty
                         ? "No saved maps yet. Save this one to keep the room, its places and QR codes."
                         : "Opening a map replaces the places found since the app opened. Stand where the map was scanned, then look around slowly.")
                }
            }
            .navigationTitle("Maps")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if !echo.savedMaps.isEmpty { EditButton() } }
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
        .sheet(isPresented: $saving) { SaveMapSheet(echo: echo, onOpened: { dismiss() }) }
        .alert("Rename Map", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Map name", text: $newName)
            Button("Rename") {
                if let map = renaming, !echo.renameMap(map, to: newName) {
                    echo.speak("Couldn't rename. That name is empty or already used.")
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Places and QR codes in the map stay.")
        }
        .fullScreenCover(item: $viewing) { target in
            switch target {
            case .live: ScanViewer { await echo.liveSnapshot() }
            case .saved(let map): ScanViewer { await EchoSession.snapshot(for: map) }
            }
        }
    }
}

// MARK: - Shared components

struct ARContainer: UIViewRepresentable {
    let arView: ARView
    func makeUIView(context: Context) -> ARView { arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

/// Large, high-contrast buttons, at least 72 pt tall (Apple asks for 44 pt; WCAG 2.5.8 for 24 px).
struct BigButton: View {
    let title: String
    let systemImage: String
    var selected = false
    var prominent = false
    /// The most-used action: taller, with bigger text.
    var large = false
    var hint: String = ""
    var inputLabels: [String] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BigLabel(title: title, systemImage: systemImage, selected: selected, prominent: prominent, large: large)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityInputLabels(([title] + inputLabels).map { Text($0) })
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Color meaning is consistent everywhere: yellow = selected/current, white = main action, dark = other.
struct BigLabel: View {
    let title: String
    let systemImage: String
    let selected: Bool
    var prominent = false
    var large = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    private var fill: Color { selected ? .yellow : prominent ? .white : Color(white: 0.16) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                HStack(spacing: 12) { icon; titleText.multilineTextAlignment(.leading); Spacer(minLength: 0) }
            } else {
                // Icon above the label, so short labels never break mid-word in half-width buttons.
                VStack(spacing: 6) { icon; titleText.multilineTextAlignment(.center) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: large ? 130 : 80)
        // Selection shown by a checkmark too, not by color alone (WCAG 1.4.1).
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(selected || prominent ? .black : .white)
        .background(fill, in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(selected ? Color.white : Color.white.opacity(contrast == .increased ? 1 : 0.7),
                        lineWidth: selected ? 3 : 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(large ? .largeTitle.weight(.bold) : .title2.weight(.bold))
            .accessibilityHidden(true)
    }

    private var titleText: some View {
        Text(title)
            .font(large ? .title.weight(.heavy) : .title3.weight(.bold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Compact buttons for rarely used controls: icon only, still 48 pt tall, above Apple's 44 pt minimum.
/// VoiceOver and Voice Control use the title; with large text, touch and hold shows it (Large Content Viewer).
struct SmallButton: View {
    let title: String
    let systemImage: String
    var selected = false
    var hint: String = ""
    var inputLabels: [String] = []
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.bold))
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(selected ? Color.yellow : Color.black.opacity(contrast == .increased ? 1 : 0.8),
                            in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(contrast == .increased ? 1 : 0.7), lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityInputLabels(([title] + inputLabels).map { Text($0) })
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }
}

/// Instant press feedback (Apple: respond on touch-down). No scaling with Reduce Motion.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct ReadableBackground<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        // Over the live camera, 80% black keeps text above 4.5:1 (WCAG 1.4.3).
        // Increase Contrast or Reduce Transparency makes it fully opaque.
        let solid = contrast == .increased || reduceTransparency
        content.background(Color.black.opacity(solid ? 1 : 0.8), in: shape)
    }
}

extension View {
    func readableBackground<S: Shape>(_ shape: S) -> some View {
        modifier(ReadableBackground(shape: shape))
    }
}
