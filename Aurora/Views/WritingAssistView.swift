import SwiftUI

/// What the assistant is told about a company when asked to write a line for it.
struct DraftSubject {
    let company: String
    let sector: String?
    /// What the student studies or does, from their profile.
    var student: String?
}

/// The sparkles button: writing help through Aurora Writer (see `WritingAssistant`)
/// on the text it's bound to — quick fixes, the user's own instruction, and, for
/// a company line, a first draft — with every answer shown as a comparison and
/// applied only once approved. After a change is accepted, Undo sits beside the
/// button until the text is edited again.
struct WritingAssistButton: View {
    @Binding var text: String
    /// What the text is and where it goes, which the model is told.
    let place: WritingPlace
    /// Called when an approved change has been written into `text`.
    var onApplied: () -> Void = {}

    @State private var assistant = WritingAssistant()
    /// The open sheet's progress, kept here because the sheet's own state is
    /// thrown away when the app comes back from Shortcuts.
    @State private var session = WritingHelpSession()
    @State private var showing = false
    /// The text an accepted change left behind, to tell whether it has been
    /// edited since (after which Undo would throw those edits away).
    @State private var applied: String?

    var body: some View {
        HStack(spacing: 12) {
            if assistant.previous != nil {
                Button {
                    guard let old = assistant.undo() else { return }
                    Haptics.tap()
                    withAnimation(Theme.Motion.snappy) { text = old }
                    onApplied()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.clay.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.clay)
                }
                .buttonStyle(BouncyPress(scale: 0.92))
                .accessibilityLabel("Undo the writing help change")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Button {
                Haptics.tap()
                session = WritingHelpSession()
                showing = true
            } label: {
                Image(systemName: "sparkles")
                    .symbolEffect(.bounce, value: assistant.previous)
            }
            .accessibilityLabel("Writing help")
            .accessibilityHint("Proofread, rewrite, or tell it what to change")
        }
        .animation(Theme.Motion.snappy, value: assistant.previous != nil)
        .sheet(isPresented: $showing) {
            WritingAssistSheet(text: $text, place: place, assistant: assistant, session: session) {
                applied = text
                onApplied()
            }
        }
        .onChange(of: text) { _, now in
            if assistant.previous != nil, now != applied { assistant.forgetUndo() }
        }
    }
}

/// Where one opening of the writing-help sheet has got to. It lives with the
/// button rather than in the sheet: when Aurora comes back from Shortcuts the
/// system rebuilds the sheet's content with fresh state, which would drop the
/// request that's out and close the shortcut setup over it.
@MainActor @Observable
final class WritingHelpSession {
    enum Stage: Equatable { case compose, working, review }
    var stage = Stage.compose
    /// The text as the sheet opened, which every comparison is made against.
    var original = ""
    /// The answer under review.
    var candidate = ""
    /// What the answer was made from, and what was asked, for Try Again.
    var lastSource = ""
    var lastRequest: WritingRequest?
    /// How many times the same request has been asked again, so each Try Again
    /// varies more.
    var attempts = 0
    var prompt = ""
    var refinement = ""
    var tab = ChangeComparison.Tab.changes
    var job: Task<Void, Never>?
    var loaded = false
    var showingShortcutSetup = false
    let shortcutTest = ShortcutTest()
}

/// The writing-help sheet: ask → watch it work → review what changed → approve.
struct WritingAssistSheet: View {
    @Binding var text: String
    let place: WritingPlace
    let assistant: WritingAssistant
    @Bindable var session: WritingHelpSession
    let onApplied: () -> Void

    private typealias Stage = WritingHelpSession.Stage
    private typealias Tab = ChangeComparison.Tab

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ProfileStore.self) private var profileStore

    // The session's fields under their own names, so the views below read plainly.
    private var stage: Stage { get { session.stage } nonmutating set { session.stage = newValue } }
    private var original: String { get { session.original } nonmutating set { session.original = newValue } }
    private var candidate: String { get { session.candidate } nonmutating set { session.candidate = newValue } }
    private var lastSource: String { get { session.lastSource } nonmutating set { session.lastSource = newValue } }
    private var lastRequest: WritingRequest? { get { session.lastRequest } nonmutating set { session.lastRequest = newValue } }
    private var attempts: Int { get { session.attempts } nonmutating set { session.attempts = newValue } }
    private var prompt: String { get { session.prompt } nonmutating set { session.prompt = newValue } }
    private var refinement: String { get { session.refinement } nonmutating set { session.refinement = newValue } }
    private var tab: Tab { get { session.tab } nonmutating set { session.tab = newValue } }
    private var job: Task<Void, Never>? { get { session.job } nonmutating set { session.job = newValue } }

    /// Read here so the sheet redraws when Aurora Writer is connected or not.
    @AppStorage(ShortcutsWriter.enabledKey) private var isConnected = false
    /// One column for the icons of the things it can do.
    @ScaledMetric(relativeTo: .body) private var iconWidth = 26.0
    @FocusState private var promptFocused: Bool
    @FocusState private var refineFocused: Bool

    /// The company a line is for, with what the student studies or does, so a
    /// line written from nothing can say why them.
    private var subject: DraftSubject? {
        guard var subject = place.draftSubject else { return nil }
        let profile = profileStore.profile
        var about: [String] = []
        if profile.isStudying, !profile.college.isEmpty { about.append("studies at \(profile.college)") }
        if profile.isWorking, !profile.company.isEmpty {
            about.append("works at \(profile.company)" + (profile.position.isEmpty ? "" : " as \(profile.position)"))
        }
        subject.student = about.isEmpty ? nil : about.joined(separator: "; ")
        return subject
    }
    private var isTemplate: Bool { place.isTemplate }
    private var known: [String] { isTemplate ? MailPlaceholder.allCases.map(\.token) : [] }

    /// The sender's real details, for a mail that is already filled in: "mention
    /// my college" has nothing to stand for the college there but the college.
    private var senderFacts: String? {
        let profile = profileStore.profile
        var facts: [String] = []
        if !profile.name.isEmpty { facts.append("name: \(profile.name)") }
        if profile.isStudying, !profile.college.isEmpty { facts.append("studies at \(profile.college)") }
        if profile.isWorking, !profile.company.isEmpty {
            facts.append("works at \(profile.company)" + (profile.position.isEmpty ? "" : " as \(profile.position)"))
        }
        if !profile.resumeLink.isEmpty { facts.append("resume link: \(profile.resumeLink)") }
        return facts.isEmpty ? nil : facts.joined(separator: "; ")
    }
    private var hasText: Bool { !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                switch stage {
                case .compose: compose.transition(Self.stageTransition)
                case .working: working.transition(Self.stageTransition)
                case .review: review.transition(Self.stageTransition)
                }
            }
            .animation(.easeInOut(duration: 0.2).paced, value: stage)
            .paperScreen()
            .navigationTitle("Writing Help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { close() } label: { Image(systemName: "xmark") }
                        .tint(.ink)
                        .accessibilityLabel("Close")
                }
            }
            .onAppear {
                guard !session.loaded else { return }
                session.loaded = true
                original = text
            }
            .messageAlert("Writing Help", message: assistant.failure) { assistant.failure = nil }
            .sheet(isPresented: $session.showingShortcutSetup) { ShortcutSetupView(test: session.shortcutTest) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Out of compose, a swipe would leave a change undecided: it's Accept
        // or Discard (or the close button, which discards).
        .interactiveDismissDisabled(stage != .compose)
    }

    /// One stage leaves quickly and the next arrives just behind it, so the two
    /// are never on screen as overlapping ghosts.
    private static var stageTransition: AnyTransition { .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.97))
            .animation(.easeOut(duration: 0.3).delay(0.12).paced),
        removal: .opacity.animation(.easeIn(duration: 0.12).paced)) }

    // MARK: - Ask

    /// The first thing on offer: a company line written whole from everything
    /// the model is told, or other text polished for where it goes. Nil when
    /// there's nothing to work on.
    private var emptyRequest: WritingRequest? {
        if subject != nil { return .draft(notes: nil) }
        return hasText ? .polish : nil
    }

    private var emptyLabel: String {
        subject == nil ? "Polish" : (hasText ? "Write a new one" : "Write it for me")
    }

    private var composePlaceholder: String {
        hasText ? "Say what to change" : subject != nil ? "Anything to mention?" : "Nothing to change yet"
    }

    private var compose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                heading

                if !isConnected {
                    connect
                } else if hasText || subject != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        composer(text: $session.prompt, focus: $promptFocused, placeholder: composePlaceholder) {
                            // With nothing written yet, what's typed is what the line should
                            // say, not an instruction about text that doesn't exist.
                            run(hasText ? .custom(typed(prompt)) : .draft(notes: typed(prompt)), from: original)
                        }
                        suggestions
                    }
                    actions
                } else {
                    Text(composePlaceholder).foregroundStyle(.inkFaint)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func typed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What the text is, and who it's for.
    private var heading: some View {
        let summary = place.summary
        return PlainLine(title: summary.title, detail: summary.kind) {
            HaloMark(symbol: summary.systemImage)
        } trailing: {}
            .accessibilityElement(children: .combine)
    }

    /// The way to Aurora Writer's setup, until it's connected.
    private var connect: some View {
        Button {
            Haptics.tap()
            session.showingShortcutSetup = true
        } label: {
            Label("Connect \(ShortcutsWriter.shortcutName)", systemImage: "sparkles")
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .primaryButton()
    }

    /// What it can do without being told how, one to a line.
    private var actions: some View {
        VStack(spacing: 0) {
            if let emptyRequest {
                actionRow(emptyLabel, "sparkles") { run(emptyRequest, from: original) }
            }
            if hasText {
                ForEach(WritingAction.allCases) { action in
                    actionRow(action.shortTitle, action.systemImage) { run(.preset(action), from: original) }
                }
            }
        }
    }

    private func actionRow(_ title: String, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .foregroundStyle(.clay)
                    .frame(width: iconWidth)
                Text(title).foregroundStyle(.ink)
                Spacer(minLength: 0)
            }
            .font(.body)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(CardPress())
    }

    /// Prompts written out in full: a tap puts one in the box to send as it is or
    /// reword first.
    private var suggestions: some View {
        let ideas = PromptIdeas.ideas(for: place.ideaKind, text: original, profile: profileStore.profile)
            .map { MailPlaceholder.worded($0) }
        return AdaptiveFlow(spacing: 8) {
            ForEach(ideas, id: \.self) { idea in
                let isPicked = prompt == idea
                Button {
                    Haptics.select()
                    withAnimation(Theme.Motion.snappy) { prompt = idea }
                    promptFocused = true
                } label: {
                    Text(idea)
                        .font(.footnote)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background((isPicked ? Color.clay : .white).opacity(isPicked ? 0.16 : 0.08),
                                    in: .rect(cornerRadius: 17, style: .continuous))
                        .foregroundStyle(isPicked ? Color.clay : Color.inkMuted)
                }
                .buttonStyle(BouncyPress(scale: 0.96))
                .accessibilityHint("Puts this in the box to edit or send")
            }
        }
    }

    /// Where an instruction is typed, its send button at the end of it.
    private func composer(text: Binding<String>, focus: FocusState<Bool>.Binding, placeholder: String,
                          onSend: @escaping () -> Void) -> some View {
        let isReady = !typed(text.wrappedValue).isEmpty
        return HStack(alignment: .bottom, spacing: 10) {
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(1...5)
                .foregroundStyle(.ink)
                .focused(focus)
                .submitLabel(.send)
                .onSubmit { if isReady { onSend() } }
                .padding(.vertical, 6)
            if isReady {
                Button {
                    Haptics.tap()
                    onSend()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.clay, in: .circle)
                }
                .buttonStyle(BouncyPress(scale: 0.92))
                .accessibilityLabel("Send")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25, style: .continuous))
        .animation(Theme.Motion.snappy, value: isReady)
    }

    // MARK: - Working

    private var working: some View {
        // Scrolls, held to the bottom, so a long answer streams in where it can
        // be read.
        ScrollView {
            Group {
                if assistant.streamed.isEmpty {
                    ChipText(lastSource, style: .body).aiShimmer()
                } else {
                    ChipText(assistant.streamed, style: .body)
                }
            }
            .lineSpacing(4)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 12)
        }
        .defaultScrollAnchor(assistant.streamed.isEmpty ? .top : .bottom)
        .safeAreaInset(edge: .bottom) {
            HStack {
                writing
                Spacer(minLength: 12)
                Button("Stop") {
                    Haptics.tap()
                    job?.cancel()
                    stage = .compose
                }
                .secondaryButton()
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 12)
            .background(Color.paper)
        }
        .animation(Theme.Motion.snappy, value: assistant.streamed.isEmpty)
    }

    /// "Writing", with the launch screen's light drifting through it.
    private var writing: some View {
        let word = Text(assistant.isInShortcuts ? "Writing in Shortcuts" : "Writing").displayFont(24)
        return word
            .foregroundStyle(.ink)
            .overlay {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                    word.foregroundStyle(LaunchTitle.aurora(at: context.date.timeIntervalSinceReferenceDate))
                }
                .accessibilityHidden(true)
            }
    }

    // MARK: - Review

    private var diff: TextDiff { TextDiff(from: original, to: candidate) }

    private var review: some View {
        let diff = diff
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ChangeComparison(before: original, after: candidate, tab: $session.tab)
                composer(text: $session.refinement, focus: $refineFocused, placeholder: "Not quite? Say what to change") {
                    run(.custom(typed(refinement)), from: candidate)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) { reviewBar(diff) }
    }

    private func reviewBar(_ diff: TextDiff) -> some View {
        HStack(spacing: 10) {
            roundButton("Discard", "xmark") {
                Haptics.tap()
                withAnimation { stage = .compose }
            }
            roundButton("Try again", "arrow.clockwise") {
                if let lastRequest { run(lastRequest, from: lastSource) }
            }
            Button { accept() } label: {
                Text("Accept")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .primaryButton()
            .disabled(!diff.hasChanges)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, 8)
    }

    private func roundButton(_ title: String, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .foregroundStyle(.ink)
            .frame(width: 48, height: 48)
            .contentShape(.circle)
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
    }

    // MARK: - Actions

    private func run(_ request: WritingRequest, from source: String) {
        promptFocused = false
        refineFocused = false
        guard !(request.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else { return }
        attempts = (request == lastRequest && source == lastSource) ? attempts + 1 : 0
        lastRequest = request
        lastSource = source
        let attempt = attempts
        withAnimation { stage = .working }
        job?.cancel()
        job = Task {
            let result = await assistant.perform(request, on: source, subject: subject, known: known,
                                                 senderFacts: isTemplate ? nil : senderFacts,
                                                 brief: place.brief(senderName: profileStore.profile.name),
                                                 attempt: attempt)
            guard !Task.isCancelled else { return }
            if let result {
                candidate = result
                tab = .changes
                prompt = ""
                refinement = ""
                Haptics.arrival()
                withAnimation { stage = .review }
            } else {
                Haptics.warning()
                withAnimation { stage = candidate.isEmpty ? .compose : .review }
            }
        }
    }

    /// Writes the change in and closes.
    private func accept() {
        Haptics.success()
        assistant.accepted(replacing: original)
        text = candidate
        onApplied()
        dismiss()
    }

    private func close() {
        job?.cancel()
        dismiss()
    }
}
