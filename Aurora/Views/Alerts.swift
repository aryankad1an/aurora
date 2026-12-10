import SwiftUI

// MARK: - Asking and telling

/// What the app has to ask, or say, on top of everything else.
///
/// A question is a dark card that comes up from the bottom, over a dimmed
/// screen. News that needs no answer is a small pane that drops in at the top
/// and leaves by itself. Both are drawn in a window of their own, so they
/// come up over any screen or sheet, whatever else is opening or closing.
@Observable
final class PromptCenter {
    static let shared = PromptCenter()

    struct Prompt: Identifiable {
        let id = UUID()
        let title: String
        var message = ""
        var cancelLabel = "Cancel"
        let confirmLabel: String
        var isDestructive = false
        /// A line to fill in, by its placeholder, and what it starts as.
        var field: (placeholder: String, text: String)?
        /// Given the text typed, when there's a `field`.
        let onConfirm: (String) -> Void
        /// However it was answered.
        let onClose: () -> Void
    }

    struct Notice: Identifiable {
        enum Tone { case good, problem }

        let id = UUID()
        /// Whose news it is. A newer notice from the same place replaces it
        /// without closing it.
        let owner: UUID
        let title: String
        var message = ""
        var tone = Tone.problem
        var action: (label: String, perform: () -> Void)?
        let onClose: () -> Void
    }

    private(set) var prompt: Prompt?
    private(set) var notice: Notice?
    /// Where the notice is. Touches anywhere else go to the app.
    @ObservationIgnored var noticeFrame = CGRect.zero

    @ObservationIgnored private var window: PromptWindow?
    /// The window typing goes back to, after a question with a field.
    @ObservationIgnored private weak var typingWindow: UIWindow?

    private static var spring: Animation { .spring(duration: 0.42, bounce: 0.16).paced }

    func ask(_ new: Prompt) {
        guard raiseWindow() else { return }
        if let prompt { prompt.onClose() }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        window?.accessibilityViewIsModal = true
        withAnimation(Self.spring) { prompt = new }
        if new.field != nil {
            typingWindow = window?.windowScene?.keyWindow
            window?.makeKey()
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Answer the question up now. Nil is the way out of it.
    func answer(_ id: UUID, with text: String?) {
        guard let prompt, prompt.id == id else { return }
        close(id)
        if let text { prompt.onConfirm(text) }
        prompt.onClose()
    }

    /// Take a question away unanswered: what it was about has gone.
    func close(_ id: UUID) {
        guard prompt?.id == id else { return }
        window?.accessibilityViewIsModal = false
        withAnimation(Self.spring) { prompt = nil }
        typingWindow?.makeKey()
        typingWindow = nil
        lowerWindow()
    }

    func tell(_ new: Notice) {
        guard raiseWindow() else { return }
        if let notice, notice.owner != new.owner { notice.onClose() }
        withAnimation(Self.spring) { notice = new }
        UIAccessibility.post(notification: .announcement,
                             argument: [new.title, new.message].filter { !$0.isEmpty }.joined(separator: ". "))
    }

    func dismissNotice(_ id: UUID) {
        guard let notice, notice.id == id else { return }
        withAnimation(Self.spring) { self.notice = nil }
        notice.onClose()
        lowerWindow()
    }

    func dismissNotices(from owner: UUID) {
        guard let notice, notice.owner == owner else { return }
        dismissNotice(notice.id)
    }

    // MARK: The window

    /// False when the app has no scene to show it in.
    private func raiseWindow() -> Bool {
        if window?.windowScene == nil || window?.windowScene?.activationState == .unattached {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
                return false
            }
            let window = PromptWindow(windowScene: scene)
            window.windowLevel = .normal + 1
            window.overrideUserInterfaceStyle = .dark
            let host = UIHostingController(rootView: PromptStage(center: self))
            host.view.backgroundColor = .clear
            window.rootViewController = host
            self.window = window
        }
        window?.isHidden = false
        // Laid out before anything on it moves, or a first pane animates into
        // shape as it slides in.
        window?.layoutIfNeeded()
        return true
    }

    /// Put the window away once what was on it has left.
    private func lowerWindow() {
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            if prompt == nil, notice == nil { window?.isHidden = true }
        }
    }
}

/// The window questions and notices are in: all of it while there's a
/// question to answer, only the notice itself otherwise.
private final class PromptWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let center = PromptCenter.shared
        if center.prompt != nil { return super.hitTest(point, with: event) }
        guard center.notice != nil, center.noticeFrame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

private struct PromptStage: View {
    let center: PromptCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if let prompt = center.prompt {
                Color.black.opacity(0.62)
                    .ignoresSafeArea()
                    .onTapGesture { center.answer(prompt.id, with: nil) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                PromptCard(prompt: prompt) { center.answer(prompt.id, with: $0) }
                    // Its words and its pane move as one.
                    .geometryGroup()
                    .id(prompt.id)
                    .transition(reduceMotion ? .opacity : .offset(y: 420))
            }
        }
        .overlay(alignment: .top) {
            if let notice = center.notice {
                NoticePane(notice: notice, center: center)
                    .geometryGroup()
                    .id(notice.id)
                    .transition(reduceMotion ? .opacity : .offset(y: -240))
            }
        }
        .tint(.clay)
    }
}

/// A question: what it's about in serif, a line on what it means, and two
/// capsules to answer with. A swipe down, or a tap outside, is a no.
private struct PromptCard: View {
    let prompt: PromptCenter.Prompt
    let onAnswer: (String?) -> Void

    @State private var text: String
    @State private var drag: CGFloat = 0
    @FocusState private var isTyping: Bool

    init(prompt: PromptCenter.Prompt, onAnswer: @escaping (String?) -> Void) {
        self.prompt = prompt
        self.onAnswer = onAnswer
        _text = State(initialValue: prompt.field?.text ?? "")
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .panel(radius: 34)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: 480)
        .offset(y: max(drag, 0))
        .gesture(
            DragGesture()
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.predictedEndTranslation.height > 140 {
                        onAnswer(nil)
                    } else {
                        withAnimation(Theme.Motion.snappy) { drag = 0 }
                    }
                }
        )
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { onAnswer(nil) }
        .task {
            guard prompt.field != nil else { return }
            try? await Task.sleep(for: .milliseconds(150))
            isTyping = true
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.title)
                .displayFont(24)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !prompt.message.isEmpty {
                Text(prompt.message)
                    .font(.subheadline)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let field = prompt.field {
                TextField(field.placeholder, text: $text)
                    .textInputAutocapitalization(.words)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit { onAnswer(text) }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Color.ink.opacity(0.08), in: .capsule)
                    .padding(.top, 8)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 26, leading: 24, bottom: 18, trailing: 24))
        .contentShape(.rect)
    }

    @ViewBuilder
    private var buttons: some View {
        button(prompt.cancelLabel, fill: .ink.opacity(0.1)) { onAnswer(nil) }
        button(prompt.confirmLabel, fill: prompt.isDestructive ? .danger : .clay) { onAnswer(text) }
    }

    private func button(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(fill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(BouncyPress(scale: 0.96))
    }
}

/// A line of news at the top of the screen. It leaves by itself, or with a
/// swipe up.
private struct NoticePane: View {
    let notice: PromptCenter.Notice
    let center: PromptCenter
    @State private var drag: CGFloat = 0

    /// Long enough to read it, and longer with something to decide.
    private var stay: Duration {
        let words = (notice.title + " " + notice.message).split(separator: " ").count
        let seconds = min(3 + Double(words) * 0.3, 12)
        return .seconds((notice.action == nil ? seconds : max(seconds, 10)) * (UIAccessibility.isVoiceOverRunning ? 3 : 1))
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.tone == .good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(notice.tone == .good ? Color.statusDone : Color.kraft)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                if !notice.message.isEmpty {
                    Text(notice.message)
                        .font(.footnote)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action = notice.action {
                Button(action.label) {
                    Haptics.tap()
                    center.dismissNotice(notice.id)
                    action.perform()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.clay)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, notice.action == nil ? 14 : 8)
        .panel(radius: 26)
        .contentShape(.rect)
        .frame(maxWidth: 480)
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { center.noticeFrame = $0 }
        .offset(y: min(drag, 0))
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.predictedEndTranslation.height < -40 {
                        center.dismissNotice(notice.id)
                    } else {
                        withAnimation(Theme.Motion.snappy) { drag = 0 }
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { center.dismissNotice(notice.id) }
        .task {
            try? await Task.sleep(for: stay)
            if !Task.isCancelled { center.dismissNotice(notice.id) }
        }
    }
}

/// Puts a question up while `isPresented`, and takes it away with the screen
/// that asked.
private struct PromptPresenter: ViewModifier {
    @Binding var isPresented: Bool
    /// The question, as things stand when it's asked, given what to do once
    /// it's closed.
    let make: (_ onClose: @escaping () -> Void) -> PromptCenter.Prompt
    @State private var shown: UUID?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, isPresented in
                if isPresented {
                    let prompt = make { self.isPresented = false; shown = nil }
                    shown = prompt.id
                    PromptCenter.shared.ask(prompt)
                } else if let shown {
                    PromptCenter.shared.close(shown)
                    self.shown = nil
                }
            }
            .onDisappear {
                guard let shown else { return }
                PromptCenter.shared.close(shown)
                self.shown = nil
                isPresented = false
            }
    }
}

/// Puts a notice up while there's a message to say.
private struct NoticePresenter: ViewModifier {
    let title: String
    let message: String?
    let tone: PromptCenter.Notice.Tone
    let action: (label: String, perform: () -> Void)?
    let onClose: () -> Void
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content.onChange(of: message, initial: true) { _, message in
            if let message {
                PromptCenter.shared.tell(.init(owner: owner, title: title, message: message, tone: tone,
                                               action: action, onClose: onClose))
            } else {
                PromptCenter.shared.dismissNotices(from: owner)
            }
        }
    }
}

// MARK: - For any screen

extension View {
    /// The app's confirmation: a question with a way out and one other button.
    ///
    /// - Parameter role: `.destructive` for anything that throws something away;
    ///   nil for a step that's merely final (sending mail).
    func confirmAlert(
        _ title: String,
        message: String = "",
        confirmLabel: String,
        cancelLabel: String = "Cancel",
        role: ButtonRole? = nil,
        isPresented: Binding<Bool>,
        onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(PromptPresenter(isPresented: isPresented) { onClose in
            .init(title: title, message: message, cancelLabel: cancelLabel, confirmLabel: confirmLabel,
                  isDestructive: role == .destructive, onConfirm: { _ in onConfirm() }, onClose: onClose)
        })
    }

    /// The confirmation every delete in the app asks with.
    /// - Parameter confirmLabel: the destructive button's title, for actions that
    ///   destroy something without being called "delete" (a merge).
    func uniformDeleteAlert(
        title: String,
        message: String,
        confirmLabel: String = "Delete",
        isPresented: Binding<Bool>,
        onDelete: @escaping () -> Void
    ) -> some View {
        confirmAlert(title, message: message, confirmLabel: confirmLabel, role: .destructive,
                     isPresented: isPresented, onConfirm: onDelete)
    }

    /// The same question, driven by the item it's about: up while `item` is
    /// set, and `item` is cleared however it's answered.
    func uniformDeleteAlert<Item>(
        item: Binding<Item?>,
        title: @escaping (Item) -> String,
        message: String,
        confirmLabel: String = "Delete",
        onDelete: @escaping (Item) -> Void
    ) -> some View {
        uniformDeleteAlert(
            title: item.wrappedValue.map(title) ?? "",
            message: message,
            confirmLabel: confirmLabel,
            isPresented: item.isSet()
        ) {
            if let value = item.wrappedValue { onDelete(value) }
        }
    }

    /// A question answered by typing something.
    func textPrompt(_ title: String, message: String = "", placeholder: String, text: String = "",
                    cancelLabel: String = "Cancel", confirmLabel: String = "Save",
                    isPresented: Binding<Bool>, onSave: @escaping (String) -> Void) -> some View {
        modifier(PromptPresenter(isPresented: isPresented) { onClose in
            .init(title: title, message: message, cancelLabel: cancelLabel, confirmLabel: confirmLabel,
                  field: (placeholder, text), onConfirm: onSave, onClose: onClose)
        })
    }

    /// A notice that's up while `message` is set: a failure or a result to
    /// report. `onDismiss` clears the message.
    func messageAlert(_ title: String, message: String?, tone: PromptCenter.Notice.Tone = .problem,
                      action: (label: String, perform: () -> Void)? = nil,
                      onDismiss: @escaping () -> Void) -> some View {
        modifier(NoticePresenter(title: title, message: message, tone: tone, action: action, onClose: onDismiss))
    }
}

extension Binding {
    /// Whether this optional is set. Turning it off clears it.
    func isSet<Item>() -> Binding<Bool> where Value == Item? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

/// Contacts about to be ruled in or out, waiting on the user's say-so. Validity
/// lives on the shared contact row, so the change lands for every user.
struct ValidityChange: Identifiable {
    let id = UUID()
    let ids: [Contact.ID]
    /// The one name to put in the title when there's a single contact.
    let name: String?
    let isValid: Bool

    init(_ contacts: [Contact], isValid: Bool) {
        ids = contacts.map(\.id)
        name = contacts.count == 1 ? contacts.first?.displayName : nil
        self.isValid = isValid
    }

    var title: String {
        let who = name.map { "“\($0)”" } ?? "\(ids.count) contacts"
        return isValid ? "Mark \(who) valid?" : "Mark \(who) invalid?"
    }

    var message: String {
        isValid ? "Everyone who has them can mail them again."
                : "Nobody who has them can mail them. Sent mail is kept."
    }
}

extension View {
    /// Asks before ruling contacts in or out — every screen that offers Mark
    /// Invalid or Mark Valid routes it through here, so none of them can change
    /// the shared catalog on a single tap (or a full swipe).
    ///
    /// `perform` runs only on confirm, and does the write; the haptic for the
    /// act itself is played here, so it lands on the decision rather than on the
    /// tap that asked.
    func validityAlert(_ change: Binding<ValidityChange?>,
                       perform: @escaping (ValidityChange) -> Void) -> some View {
        let pending = change.wrappedValue
        let isValid = pending?.isValid ?? true
        return confirmAlert(pending?.title ?? "", message: pending?.message ?? "",
                            confirmLabel: isValid ? "Mark Valid" : "Mark Invalid",
                            role: isValid ? nil : .destructive,
                            isPresented: change.isSet()) {
            guard let pending else { return }
            if isValid { Haptics.success() } else { Haptics.thud() }
            perform(pending)
        }
    }

    /// The Cancel of a sheet that edits something. With nothing changed it
    /// closes at once; with changes it asks before throwing them away — as
    /// Calendar, Reminders and Contacts do — and the sheet can't be swiped
    /// down with unsaved work in it. Every editing sheet in the app uses this
    /// instead of a bare Cancel, which lost a half-written template or a
    /// hand-edited batch of mails to one mistaken tap.
    func discardableEdits(_ hasChanges: Bool, message: String = "") -> some View {
        modifier(DiscardableEdits(hasChanges: hasChanges, message: message))
    }
}

private struct DiscardableEdits: ViewModifier {
    let hasChanges: Bool
    let message: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges {
                            Haptics.warning()
                            confirming = true
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .confirmAlert("Discard your changes?", message: message, confirmLabel: "Discard",
                          cancelLabel: "Keep Editing", role: .destructive, isPresented: $confirming) { dismiss() }
    }
}
