import SwiftUI

/// Writing help: Generate with AI, and a field to make what it writes specific. The
/// answer goes straight into `text`, with `WritingUndoButton` to take it back.
private struct WritingHelpPanel: View {
    @Binding var text: String
    let place: WritingPlace
    @Bindable var help: WritingHelp
    /// Called when an answer has been written into `text`.
    var onWritten: () -> Void = {}

    @Environment(ProfileStore.self) private var profileStore
    /// Read here so the button changes when Aurora Writer is connected.
    @AppStorage(ShortcutsWriter.enabledKey) private var isConnected = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            TextField("Make it specific (optional)", text: $help.detail, axis: .vertical)
                .lineLimit(1...4)
                .foregroundStyle(.ink)
                .focused($isFocused)
                .disabled(help.isWorking)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .frame(minHeight: 50)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25, style: .continuous))

            Button(action: act) {
                HStack(spacing: 8) {
                    if help.isWorking { ProgressView().tint(.white) }
                    Text(label)
                        .fontWeight(.semibold)
                        .contentTransition(.opacity)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background { AuroraFill().clipShape(.capsule) }
                .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1) }
                .contentShape(.capsule)
            }
            .buttonStyle(BouncyPress(scale: 0.97))
            .accessibilityLabel(help.isWorking ? "Stop writing" : label)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, 10)
        .animation(Theme.Motion.snappy, value: help.isWorking)
        .onChange(of: help.answer) { _, answer in
            guard let answer else { return }
            text = answer.text
            onWritten()
        }
        .messageAlert("Writing Help", message: help.failure) { help.failure = nil }
        .sheet(isPresented: $help.showingSetup) { ShortcutSetupView(test: help.setupTest) }
    }

    private var label: String {
        if help.isWorking { return "Stop" }
        return isConnected ? "Generate with AI" : "Connect \(ShortcutsWriter.shortcutName)"
    }

    private func act() {
        Haptics.tap()
        isFocused = false
        if help.isWorking {
            help.stop()
        } else if isConnected {
            help.generate(text, for: place, profile: profileStore.profile)
        } else {
            help.showingSetup = true
        }
    }
}

/// Takes back what writing help last wrote, until the text is edited.
private struct WritingUndoButton: View {
    @Binding var text: String
    let help: WritingHelp

    var body: some View {
        ZStack {
            if help.previous != nil {
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    guard let old = help.undo() else { return }
                    Haptics.tap()
                    withAnimation(Theme.Motion.snappy) { text = old }
                }
                .labelStyle(.iconOnly)
                .accessibilityLabel("Undo the writing help change")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.snappy, value: help.previous != nil)
        .onChange(of: text) { _, now in help.edited(now) }
    }
}

/// The sparkles button beside an editor: it opens writing help in a small sheet,
/// which closes when the answer is in.
struct WritingHelpButton: View {
    @Binding var text: String
    let place: WritingPlace
    var onWritten: () -> Void = {}

    @State private var help = WritingHelp()
    @State private var isOpen = false
    @State private var height = 160.0

    var body: some View {
        HStack(spacing: 14) {
            WritingUndoButton(text: $text, help: help)
            Button("Writing help", systemImage: "sparkles") {
                Haptics.tap()
                isOpen = true
            }
            .labelStyle(.iconOnly)
        }
        .sheet(isPresented: $isOpen) {
            WritingHelpPanel(text: $text, place: place, help: help) {
                isOpen = false
                onWritten()
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            .padding(.top, 22)
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height + 30)])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: isOpen) { _, open in
            if !open { help.stop() }
        }
    }
}
