import SwiftUI

/// One run of the Aurora Writer shortcut to check it answers. Held outside the
/// setup screen, whose own state doesn't survive the trip to Shortcuts.
@MainActor @Observable
final class ShortcutTest {
    enum State: Equatable {
        case idle, running, passed(String), failed(String)
    }
    private(set) var state = State.idle
    private var job: Task<Void, Never>?

    func run() {
        job?.cancel()
        state = .running
        job = Task {
            do {
                let answer = try await ShortcutsWriter.shared.ask("Reply with exactly one word: Ready",
                                                                  title: "Testing the shortcut")
                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                Haptics.success()
                withAnimation {
                    state = .passed(trimmed.count > 40 ? String(trimmed.prefix(40)) + "…" : trimmed)
                    UserDefaults.standard.set(true, forKey: ShortcutsWriter.enabledKey)
                }
            } catch let failure as ShortcutsWriter.Failure {
                Haptics.warning()
                withAnimation { state = .failed(failure.message) }
            } catch {
                withAnimation { state = .idle }
            }
        }
    }

    func cancel() {
        job?.cancel()
    }
}

/// Connecting the Aurora Writer shortcut (see `ShortcutsWriter`), which all
/// writing help goes through: how to make it, a test that runs it
/// once, and the switch that connects it.
struct ShortcutSetupView: View {
    let test: ShortcutTest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(ShortcutsWriter.enabledKey) private var isEnabled = false

    private static let steps: [String] = [
        "In Shortcuts, make a shortcut named \(ShortcutsWriter.shortcutName).",
        "Add **Use Model** and set its model to **Cloud**.",
        "Set its request to **Shortcut Input**.",
        "If “Receive input” appears, allow **Text** only, and **Stop and Respond** when there's none.",
        "Add **Stop and Output** with the model's **Response**.",
    ]

    /// What each thing that goes wrong means, and what fixes it.
    private static let fixes: [(problem: String, fix: String)] = [
        ("Could not find the shortcut", "Check its name: \(ShortcutsWriter.shortcutName), capitals and all."),
        ("Didn't send an answer back", "It has to end with Stop and Output."),
        ("Asks to open Aurora", "Tap Allow."),
        ("No Use Model, or no Cloud", "Turn on Apple Intelligence in Settings."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text("\(index + 1)")
                                    .displayFont(20)
                                    .foregroundStyle(.clay)
                                    .frame(minWidth: 18)
                                Text(LocalizedStringKey(step))
                                    .foregroundStyle(.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        Button {
                            Haptics.tap()
                            openURL(ShortcutsWriter.newShortcutURL)
                        } label: {
                            Text("Open Shortcuts").frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .primaryButton()

                        Button {
                            Haptics.tap()
                            test.run()
                        } label: {
                            Text(test.state == .running ? "Waiting…" : "Test").frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .secondaryButton()
                        .disabled(test.state == .running)
                    }

                    testResult

                    Toggle("Connected", isOn: $isEnabled.animation(Theme.Motion.snappy))
                        .tint(Color.clay)

                    VStack(alignment: .leading, spacing: 14) {
                        SectionLabel(title: "Not working?")
                        ForEach(Self.fixes, id: \.problem) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.problem).foregroundStyle(.ink)
                                Text(item.fix)
                                    .font(.subheadline)
                                    .foregroundStyle(.inkMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .paperScreen()
            .navigationTitle("Writing Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { close() }
                }
            }
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch test.state {
        case .idle, .running:
            EmptyView()
        case .passed(let answer):
            Label("It works. It answered “\(answer)”.",
                  systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Color.olive)
                .transition(.opacity)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Color.danger)
                .transition(.opacity)
        }
    }

    private func close() {
        test.cancel()
        dismiss()
    }
}
