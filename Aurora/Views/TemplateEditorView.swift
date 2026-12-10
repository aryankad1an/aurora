import SwiftUI

/// Add or edit a mail template: a blank page with its name, its subject and
/// the mail, and nothing else.
///
/// A template is never wrong on its own. It's wrong against *your* profile and
/// *your* contacts, and that shows only after the mail has gone to a hundred
/// people. So the page counts what's off at its foot, and the eye shows the
/// mail as a real person would get it, with every gap marked.
struct TemplateEditorView: View {
    let existing: MailTemplate?
    let onSave: (MailTemplate) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(JobStore.self) private var jobStore
    @Environment(ProfileStore.self) private var profileStore
    @Environment(PersonalisedLineStore.self) private var personalisedLines
    @Environment(GmailAuthStore.self) private var gmail

    @State private var name: String
    @State private var subject: String
    @State private var content: String
    @State private var typist = TemplateTypist()
    @State private var isPreviewing = false
    @State private var showingIssues = false
    /// Every contact in the catalog with their company, gathered once when the
    /// editor opens: the preview's random pick draws from it and the checks
    /// count against it.
    @State private var catalog: [(contact: Contact, company: String)] = []
    @State private var coverage = RecipientCoverage.none
    /// The contact the preview is for, once one has been picked.
    @State private var pickedSample: (contact: Contact, company: String)?
    @State private var confirmingTestSend = false
    @State private var confirmingSave = false
    /// Bumped when an approved AI change lands in the message, to ring it in colour.
    @State private var aiFlash = 0
    @State private var testResult: TestResult?
    @State private var isTestSending = false
    @State private var editingLine = false
    @FocusState private var isNaming: Bool
    /// Which of the two parts has the keyboard.
    @State private var writing: TemplatePart?

    private struct TestResult {
        let message: String
        let isGood: Bool
    }

    init(existing: MailTemplate?, onSave: @escaping (MailTemplate) -> Void) {
        self.existing = existing
        self.onSave = onSave
        let t = existing ?? MailTemplate(name: "", subject: "", content: "")
        _name = State(initialValue: t.name)
        _subject = State(initialValue: t.subject)
        _content = State(initialValue: t.content)
    }

    /// Anything typed that the sheet would lose on Cancel.
    private var hasChanges: Bool {
        let original = existing ?? MailTemplate(name: "", subject: "", content: "")
        return name != original.name || subject != original.subject || content != original.content
    }

    private var isValid: Bool {
        ![name, subject, content].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: - Preview subject

    /// A stand-in when the account has no contacts yet, so Preview is never a
    /// blank screen — you can still see the shape of the mail before anyone is
    /// on file.
    private static let demoContact = (
        contact: Contact(id: "preview-demo", email: "priya.raghavan@example.com",
                         name: "Priya Raghavan", position: "University Recruiter"),
        company: "Acme Robotics"
    )

    private var sample: (contact: Contact, company: String) {
        pickedSample ?? catalog.first ?? Self.demoContact
    }

    private var sampleContext: MailContext {
        MailContext.make(contact: sample.contact, company: sample.company,
                         profile: profileStore.profile,
                         personalised: personalisedLines.line(for: sample.company))
    }

    var body: some View {
        let findings = TemplateDiagnostics.analyze(subject: subject, content: content,
                                                   profile: profileStore.profile, recipients: coverage)
        let errorCount = findings.count { $0.severity == .error }
        NavigationStack {
            Group {
                if isPreviewing {
                    previewPage
                        .transition(.move(edge: .trailing))
                } else {
                    writingPage
                        .safeAreaInset(edge: .bottom, spacing: 0) { foot(findings, errorCount: errorCount) }
                        .transition(.move(edge: .leading))
                }
            }
            .paperScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isPreviewing ? "Edit" : "Preview", systemImage: isPreviewing ? "pencil" : "eye") {
                        Haptics.select()
                        putAwayKeyboard()
                        withAnimation(.smooth(duration: 0.35).paced) { isPreviewing.toggle() }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    .disabled(subject.isEmpty && content.isEmpty)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(errorCount: errorCount) }
                        .disabled(!isValid)
                }
            }
            .confirmAlert("Send yourself a test?",
                          message: "As \(sample.contact.displayName) would get it.",
                          confirmLabel: "Send",
                          isPresented: $confirmingTestSend) { Task { await sendTest() } }
            .confirmAlert("Save with \(errorCount) \(errorCount == 1 ? "problem" : "problems")?",
                          message: "It would go out exactly as written.",
                          confirmLabel: "Save Anyway", cancelLabel: "Keep Editing",
                          isPresented: $confirmingSave, onConfirm: commit)
            .discardableEdits(hasChanges)
            .messageAlert(testResult?.isGood == true ? "Test sent" : "Couldn't send the test",
                          message: testResult?.message,
                          tone: testResult?.isGood == true ? .good : .problem) { testResult = nil }
            // The result lands after the eye has left the button.
            .sensoryFeedback(trigger: testResult != nil) { _, landed in
                landed ? .success : nil
            }
            .sheet(isPresented: $showingIssues) { IssuesSheet(findings: findings, onFix: replace) }
            .sheet(isPresented: $editingLine) {
                PersonalisedLineSheet(company: sample.company,
                                      sector: jobStore.allCompanies.first { $0.company == sample.company }?.sector)
            }
            .onAppear(perform: gatherCatalog)
        }
    }

    /// Take the catalog in once, and start Preview on a favourite — the
    /// people this template is most likely about to go to.
    private func gatherCatalog() {
        guard catalog.isEmpty else { return }
        catalog = jobStore.allCompanies.flatMap { company in
            company.contacts.map { (contact: $0, company: company.company) }
        }
        coverage = RecipientCoverage(catalog.lazy.map(\.contact))
        coverage.companies = jobStore.jobs.count
        coverage.companiesWithoutLine = jobStore.jobs.count { personalisedLines.line(for: $0.company).isEmpty }
        if pickedSample == nil,
           let job = jobStore.jobs.first(where: { $0.validContacts.contains { !$0.position.isEmpty } }),
           let contact = job.validContacts.first(where: { !$0.position.isEmpty }) {
            pickedSample = (contact, job.company)
        }
    }

    // MARK: - Writing

    private var writingPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The name steps aside while the mail is being written: the keyboard
            // leaves little room as it is.
            if writing != .content {
                TextField("Name", text: $name, axis: .vertical)
                    .focused($isNaming)
                    .displayFont(30, weight: .bold, relativeTo: .largeTitle)
                    .lineLimit(1...2)
                    .onChange(of: name) { _, now in
                        // Wraps like a heading, but holds one line.
                        guard now.contains("\n") else { return }
                        name = now.replacingOccurrences(of: "\n", with: "")
                        writing = .subject
                    }
                    .padding(.bottom, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            TemplateField(part: .subject, text: $subject, focus: $writing, typist: typist,
                          maxLines: writing == .content ? 2 : 4)
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .topLeading) { prompt("Subject", isShown: subject.isEmpty) }
                .padding(.bottom, 6)
            Color.hairline.frame(height: 1)

            TemplateField(part: .content, text: $content, focus: $writing, typist: typist)
                .overlay(alignment: .topLeading) { prompt("Write your mail", isShown: content.isEmpty) }
                .padding(.top, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aiAppliedFlash(trigger: aiFlash, cornerRadius: 14,
                                inset: EdgeInsets(top: 2, leading: -10, bottom: 2, trailing: -10))
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, 4)
        .animation(Theme.Motion.snappy, value: writing == .content)
    }

    @ViewBuilder
    private func prompt(_ words: String, isShown: Bool) -> some View {
        if isShown {
            Text(words)
                .foregroundStyle(.inkFaint)
                .padding(.top, 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func putAwayKeyboard() {
        isNaming = false
        writing = nil
    }

    /// What's off, and the writing help. While typing, the placeholders ride
    /// above them.
    private func foot(_ findings: [TemplateFinding], errorCount: Int) -> some View {
        let isTyping = writing != nil
        return VStack(spacing: 0) {
            if isTyping { placeholders }
            HStack(spacing: 10) {
                if !findings.isEmpty {
                    Button {
                        Haptics.tap()
                        putAwayKeyboard()
                        showingIssues = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle")
                            Text("\(findings.count) to check")
                                .contentTransition(.numericText())
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(errorCount > 0 ? Color.danger : Color.kraft)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(findings.count) to check")
                }

                Spacer(minLength: 0)

                // What the writing help changes comes up for review before it's kept.
                WritingAssistButton(text: $content, place: .template(subject: subject)) { aiFlash += 1 }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.inkMuted)
                    .frame(minWidth: 36, minHeight: 40)

                if isTyping {
                    Button("Done", systemImage: "keyboard.chevron.compact.down") { putAwayKeyboard() }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.inkMuted)
                        .frame(minWidth: 36, minHeight: 40)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
        }
        .padding(.vertical, 4)
        // Solid: the mail scrolling by underneath would make it hard to read.
        .background(Color.paper)
        .animation(Theme.Motion.snappy, value: findings.count)
    }

    private var placeholders: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(MailPlaceholder.allCases) { placeholder in
                    Button {
                        // The knock says it went in, wherever the caret is.
                        Haptics.tap()
                        typist.insert(placeholder)
                    } label: {
                        Text(placeholder.shortLabel)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 36)
                            .background(PlaceholderChip.tint(placeholder).opacity(0.16), in: .capsule)
                            .foregroundStyle(PlaceholderChip.tint(placeholder))
                    }
                    .buttonStyle(BouncyPress(scale: 0.9))
                    .accessibilityLabel("Insert \(placeholder.shortLabel)")
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Theme.Space.gutter, for: .scrollContent)
        .padding(.top, 4)
    }

    // MARK: - Preview

    private var previewPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                samplePicker
                    .padding(.bottom, 22)
                if (subject + content).contains(MailPlaceholder.companyPersonalised.token), !catalog.isEmpty {
                    PersonalisedLineCard(company: sample.company) { editingLine = true }
                        .padding(.bottom, 22)
                }
                Text(rendered(subject))
                    .displayFont(22)
                    .padding(.bottom, 14)
                Color.hairline.frame(height: 1)
                Text(rendered(content))
                    .font(.body)
                    .lineSpacing(3)
                    .padding(.top, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 8)
        }
        .paperBottomEdge()
        .safeAreaInset(edge: .bottom) {
            // Without Gmail there's nowhere to send one.
            if gmail.isConnected {
                Button {
                    Haptics.press()
                    confirmingTestSend = true
                } label: {
                    HStack(spacing: 8) {
                        if isTestSending { ProgressView().controlSize(.small) }
                        Text(isTestSending ? "Sending…" : "Send yourself a test")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10)
                }
                .secondaryButton()
                .controlSize(.large)
                .disabled(!isValid || isTestSending)
                .padding(.bottom, 8)
            }
        }
    }

    /// Who the preview is for: people at favourites, company by company, and
    /// a random pick from everyone, the quick way to meet the ones with gaps.
    private var samplePicker: some View {
        Menu {
            Button("Random Contact", systemImage: "shuffle") {
                Haptics.select()
                pickedSample = catalog.randomElement()
            }
            Section("Favourites") {
                // A submenu per company keeps the menu one line per company,
                // however many people each has on file.
                ForEach(jobStore.jobs.filter { !$0.validContacts.isEmpty }.prefix(25)) { job in
                    Menu(job.company) {
                        ForEach(job.validContacts.sortedByName()) { contact in
                            Button(contact.displayName) {
                                Haptics.select()
                                pickedSample = (contact, job.company)
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                HaloMark(text: sample.contact.displayName, size: Theme.Avatar.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(sample.contact.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.ink)
                    Text(sample.company)
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                }
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.inkFaint)
            }
        }
        .disabled(catalog.isEmpty)
    }

    /// Render a template string the way the contact will receive it, but with
    /// the seams left visible: substituted values are tinted, and anything that
    /// resolves to nothing becomes a labelled red marker instead of collapsing
    /// into an invisible gap. The marker is the whole point — an empty position
    /// silently turns "as a {Receiver-Position} at Acme" into "as a  at Acme",
    /// which is impossible to notice in a plain render.
    private func rendered(_ text: String) -> AttributedString {
        let context = sampleContext
        let ns = text as NSString
        var out = AttributedString()
        var cursor = 0

        for match in TemplateDiagnostics.bracedRun.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let literal = ns.substring(with: match.range)
            let placeholder = MailPlaceholder(rawValue: literal)
            let value = placeholder.flatMap { context.values[$0] } ?? ""

            // No name it can trust isn't a gap: the mail goes out as "Hi,", so
            // show exactly that.
            if placeholder == .receiverName, value.isEmpty {
                out += AttributedString(String(before.reversed().drop { $0 == " " || $0 == "\t" }.reversed()))
                cursor = match.range.location + match.range.length
                continue
            }
            out += AttributedString(before)

            if let placeholder {
                if value.trimmingCharacters(in: .whitespaces).isEmpty {
                    out += marker("⟨\(placeholder.blankLabel) missing⟩")
                } else {
                    var filled = AttributedString(value)
                    filled.backgroundColor = Color.clay.opacity(0.18)
                    out += filled
                }
            } else {
                out += marker(literal)
            }
            cursor = match.range.location + match.range.length
        }

        out += AttributedString(ns.substring(from: cursor))
        return out
    }

    private func marker(_ text: String) -> AttributedString {
        var chunk = AttributedString(text)
        chunk.backgroundColor = .danger.opacity(0.18)
        chunk.foregroundColor = .danger
        return chunk
    }

    // MARK: - Editing

    private func replace(_ token: String, with suggestion: String) {
        subject = subject.replacingOccurrences(of: token, with: suggestion)
        content = content.replacingOccurrences(of: token, with: suggestion)
    }

    /// Text that isn't a real placeholder goes out as written, so a template
    /// with some in it asks first.
    private func save(errorCount: Int) {
        guard errorCount > 0 else {
            Haptics.success()
            return commit()
        }
        Haptics.warning()
        putAwayKeyboard()
        confirmingSave = true
    }

    private func commit() {
        onSave(MailTemplate(
            id: existing?.id ?? UUID(),
            name: name.sanitizedLineSeparators,
            subject: subject.sanitizedLineSeparators,
            content: content.sanitizedLineSeparators
        ))
        dismiss()
    }

    /// Send the previewed render to the signed-in account. Nothing else in the
    /// app shows what actually lands — line breaks, subject truncation, whether
    /// the resume link is clickable — until it's already gone to a contact.
    private func sendTest() async {
        guard let address = gmail.connectedEmail else { return }
        isTestSending = true
        defer { isTestSending = false }

        let context = sampleContext
        do {
            try await gmail.send(
                to: address,
                subject: "[Test] " + context.fill(subject),
                body: context.fill(content),
                fromName: profileStore.profile.name
            )
            testResult = TestResult(message: "It's in \(address).", isGood: true)
        } catch {
            testResult = TestResult(message: error.localizedDescription, isGood: false)
        }
    }
}

/// What's off about a template, each with its fix where there is one.
private struct IssuesSheet: View {
    let findings: [TemplateFinding]
    let onFix: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(findings) { finding in
                        HStack(alignment: .top, spacing: 14) {
                            Circle()
                                .fill(finding.severity == .error ? Color.danger : Color.kraft)
                                .frame(width: 8, height: 8)
                                .padding(.top, 7)
                            VStack(alignment: .leading, spacing: 3) {
                                ChipText(finding.title, weight: .medium)
                                ChipText(finding.detail, style: .subheadline)
                                    .lineSpacing(3)
                                    .foregroundStyle(.inkMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let token = finding.token, let suggestion = finding.suggestion {
                                Button("Fix") {
                                    Haptics.success()
                                    withAnimation(Theme.Motion.snappy) { onFix(token, suggestion) }
                                }
                                .secondaryButton()
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, 12)
            }
            .paperScreen()
            .navigationTitle("To check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: findings.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
    }
}

#Preview {
    TemplateEditorView(existing: nil) { _ in }
        .environment(JobStore())
        .environment(ProfileStore())
        .environment(GmailAuthStore())
}
