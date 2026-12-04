import RealityKit
import SwiftUI

struct ContentView: View {
    @StateObject private var echo = EchoSession()
    @State private var showMark = false
    @State private var showPoints = false
    @State private var showOnboarding = false
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            // The camera picture carries no information for VoiceOver; everything it shows is spoken or in the readout.
            ARContainer(arView: echo.arView)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(spacing: 12) {
                header.accessibilitySortPriority(2)
                Spacer(minLength: 0)
                if echo.supportsLiDAR { controls.accessibilitySortPriority(1) }
            }
            .padding()
        }
        // VoiceOver Magic Tap (two-finger double-tap): the most-used action.
        .accessibilityAction(.magicTap) { echo.describeAhead() }
        .onAppear {
            if hasOnboarded { echo.start() } else { showOnboarding = true }
        }
        .onChange(of: showOnboarding) { _, shown in echo.paused = shown }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView(echo: echo) {
                hasOnboarded = true
                showOnboarding = false
                echo.paused = false
                echo.start()
            }
        }
        .sheet(isPresented: $showMark) { MarkSheet(echo: echo) }
        .sheet(isPresented: $showPoints) { PointsSheet(echo: echo) }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 8) {
            Text(echo.status)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .readableBackground(Capsule())
                .accessibilityLabel("Status: \(echo.status)")
            if !echo.readout.isEmpty {
                Text(echo.readout)
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .readableBackground(RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel(echo.readout.spokenForm)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    // MARK: - Controls

    @ViewBuilder private var controls: some View {
        if typeSize.isAccessibilitySize {
            // Very large text: two columns that scroll, so nothing is cut off or shrunk (WCAG 1.4.4, 1.4.10).
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    modeButtons
                    actionButtons
                }
            }
            .frame(maxHeight: 440)
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) { modeButtons }
                HStack(spacing: 10) { actionButtons }
            }
        }
    }

    @ViewBuilder private var modeButtons: some View {
        ForEach(Mode.allCases) { m in
            BigButton(title: m.rawValue, systemImage: m.symbol, selected: echo.mode == m,
                      hint: m.hint, inputLabels: [m.rawValue, "\(m.rawValue) mode"]) {
                echo.select(m)
            }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        BigButton(title: "What's ahead?", systemImage: "eye.fill",
                  hint: "Says what is in front of the camera and how far away it is.",
                  inputLabels: ["What's ahead", "Ahead", "Describe"]) {
            echo.describeAhead()
        }
        BigButton(title: "Mark", systemImage: "mappin.and.ellipse",
                  hint: "Saves the place you are pointing at or standing in, with a name.",
                  inputLabels: ["Mark", "Save point"]) {
            echo.prepareMark()
            showMark = true
        }
        BigButton(title: "Points", systemImage: "list.bullet",
                  hint: "Lists saved points. Choose one to be guided there.",
                  inputLabels: ["Points", "Saved points"]) {
            showPoints = true
        }
        Menu {
            Button(echo.feedbackPaused ? "Resume sound and vibration" : "Pause sound and vibration",
                   systemImage: echo.feedbackPaused ? "play.fill" : "pause.fill") { echo.togglePause() }
            Button("Save map", systemImage: "square.and.arrow.down") { echo.saveMap() }
            Button("Load saved map", systemImage: "arrow.clockwise") { echo.loadMap() }
                .disabled(!echo.hasSavedMap)
            Toggle("Show scan mesh", isOn: $echo.showScan)
            Button("How it works", systemImage: "questionmark.circle") { showOnboarding = true }
            if echo.target != nil {
                Button("Stop guiding", systemImage: "xmark") { echo.stopGuiding() }
            }
        } label: {
            BigLabel(title: echo.feedbackPaused ? "Paused" : "More",
                     systemImage: echo.feedbackPaused ? "pause.circle.fill" : "ellipsis.circle",
                     selected: false)
        }
        .accessibilityLabel(echo.feedbackPaused ? "More, paused" : "More")
        .accessibilityHint("Pause, save or load the map, scan display, and how it works.")
        .accessibilityInputLabels([Text("More"), Text("Menu"), Text("Pause"), Text("Resume")])
    }
}

struct ARContainer: UIViewRepresentable {
    let arView: ARView
    func makeUIView(context: Context) -> ARView { arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

// MARK: - Buttons

/// Large, high-contrast buttons (at least 68 pt tall; Apple asks for 44 pt, WCAG 2.5.8 for 24 px).
struct BigButton: View {
    let title: String
    let systemImage: String
    var selected = false
    var hint: String = ""
    var inputLabels: [String] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BigLabel(title: title, systemImage: systemImage, selected: selected)
        }
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityInputLabels(inputLabels.isEmpty ? [Text(title)] : inputLabels.map { Text($0) })
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct BigLabel: View {
    let title: String
    let systemImage: String
    let selected: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.title2)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 68)
        .foregroundStyle(selected ? .black : .white)
        .readableBackground(RoundedRectangle(cornerRadius: 16), fill: selected ? .yellow : nil)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(selected ? Color.white : Color.white.opacity(contrast == .increased ? 1 : 0.7),
                        lineWidth: selected ? 3 : 1.5)
        )
        // Selection is shown by a checkmark and a thicker border, not by color alone (WCAG 1.4.1).
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.black, .white)
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Mark sheet

struct MarkSheet: View {
    @ObservedObject var echo: EchoSession
    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""
    @State private var standingHere = false

    private let presets = ["Door", "Exit", "Stairs", "Elevator", "Restroom", "Seat",
                           "Desk", "Exhibit 1", "Exhibit 2", "Exhibit 3"]

    var body: some View {
        NavigationStack {
            Form {
                // Inline list with checkmarks: no truncation at large text sizes, unlike a segmented control.
                Picker("Save the location of", selection: $standingHere) {
                    Text("What I'm pointing at").tag(false)
                    Text("Where I'm standing").tag(true)
                }
                .pickerStyle(.inline)

                Section("Choose a name") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                        ForEach(presets, id: \.self) { name in
                            Button { save(name) } label: {
                                Text(name).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .tint(.yellow)
                            .foregroundStyle(.black)
                            .accessibilityHint("Saves this point as \(name).")
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Or type a name") {
                    TextField("Point name", text: $custom)
                        .submitLabel(.done)
                        .onSubmit { if !trimmed.isEmpty { save(trimmed) } }
                    Button("Save point") { save(trimmed) }
                        .disabled(trimmed.isEmpty)
                }
            }
            .navigationTitle("Mark a point")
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

// MARK: - Points sheet

struct PointsSheet: View {
    @ObservedObject var echo: EchoSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if echo.points.isEmpty {
                    Text("No points yet. Point at something and choose Mark.")
                        .foregroundStyle(.secondary)
                }
                ForEach(echo.points) { p in
                    let distance = echo.distanceText(to: p)
                    let isTarget = echo.target?.id == p.id
                    Button {
                        echo.guide(to: p)
                        dismiss()
                    } label: {
                        HStack {
                            Text(p.name).font(.title3.weight(.semibold))
                            Spacer()
                            Text(distance).foregroundStyle(.secondary)
                            if isTarget {
                                Image(systemName: "location.fill")
                                    .foregroundStyle(.yellow)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityLabel("\(p.name), \(distance.spokenForm)\(isTarget ? ", current destination" : "")")
                    .accessibilityHint("Guides you here.")
                    // Delete without a swipe gesture (WCAG 2.5.1, VoiceOver actions rotor).
                    .accessibilityAction(named: "Delete") { echo.remove(p) }
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { echo.remove(p) }
                    }
                }
                .onDelete { offsets in
                    offsets.map { echo.points[$0] }.forEach(echo.remove)
                }
            }
            .navigationTitle("Saved points")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if !echo.points.isEmpty { EditButton() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Helpers

private struct ReadableBackground<S: Shape>: ViewModifier {
    let shape: S
    let fill: Color?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        // Over a live camera picture, 80% black keeps white and yellow text above 4.5:1 (WCAG 1.4.3).
        // Increase Contrast or Reduce Transparency makes it fully opaque.
        let solid = contrast == .increased || reduceTransparency
        content.background(fill ?? Color.black.opacity(solid ? 1 : 0.8), in: shape)
    }
}

extension View {
    func readableBackground<S: Shape>(_ shape: S, fill: Color? = nil) -> some View {
        modifier(ReadableBackground(shape: shape, fill: fill))
    }
}

extension String {
    /// "Door · 3.2 m · left" → "Door, 3.2 meters, left" so VoiceOver doesn't say "m" or "middle dot".
    var spokenForm: String {
        replacingOccurrences(of: #"(\d) m\b"#, with: "$1 meters", options: .regularExpression)
            .replacingOccurrences(of: " · ", with: ", ")
    }
}
