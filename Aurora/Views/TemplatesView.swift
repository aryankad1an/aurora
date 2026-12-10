import SwiftUI

/// Templates: your reusable mails, each a card with the start of its letter.
///
/// Tap one to edit it; hold it to send it, copy it, pick several or delete it.
struct TemplatesView: View {
    @Environment(TemplateStore.self) private var store
    @Environment(ProfileStore.self) private var profileStore
    @Environment(AppRouter.self) private var router

    /// The template the next mail starts on.
    @AppStorage("compose.lastTemplateID") private var lastTemplateID = ""

    @State private var isAdding = false
    @State private var editingTemplate: MailTemplate?
    @State private var selection = ListSelection<String>()
    @State private var confirmingDelete = false
    @State private var pendingDelete: MailTemplate?
    @State private var searchText = ""

    /// Templates matching the search, by name, subject, or body: the body
    /// counts because "the one that mentions the referral" is how a template
    /// written weeks ago is remembered.
    private var rows: [PlainRow] {
        let search = SearchQuery(searchText)
        return store.templates
            .filter { search?.matches($0.name, $0.subject, $0.content) ?? true }
            .map { template in
                PlainRow(id: template.id.uuidString, title: template.name)
            }
    }

    /// Whether it's ready to send, by the checks the editor runs. Recipients
    /// aren't asked about here: that needs the whole catalog.
    private func status(of template: MailTemplate) -> PlainStatus? {
        let findings = TemplateDiagnostics.analyze(subject: template.subject, content: template.content,
                                                   profile: profileStore.profile)
        if findings.isEmpty { return nil }
        return findings.contains { $0.severity == .error } ? .toFix : .toCheck
    }

    private func template(_ id: String) -> MailTemplate? {
        store.templates.first { $0.id.uuidString == id }
    }

    var body: some View {
        let rows = rows
        NavigationStack {
            PlainList(rows: rows, query: $searchText,
                      isLoading: store.isLoading && store.templates.isEmpty,
                      onOpen: { editingTemplate = template($0) },
                      empty: PlainEmpty(title: "No templates yet", actionTitle: "New Template") { isAdding = true },
                      selection: selection,
                      card: { id, isTicked in
                          AnyView(template(id).map {
                              TemplateCard(template: $0, status: status(of: $0), isTicked: isTicked)
                          })
                      }) { id in
                rowMenu(id)
            }
            // Templates are per account, not per device: a pull brings in
            // whatever another signed-in device has saved.
            .refreshable { await store.refresh() }
            .tabTitle(.templates)
            .topBarActions(
                TopBarPrimary(title: "New Template", systemImage: "plus") { isAdding = true },
                isHidden: selection.isSelecting
            ) {
                Button { selection.enter() } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
                .disabled(store.templates.isEmpty)
                if store.templates.isEmpty {
                    Button { Task { await store.save(.starter) } } label: {
                        Label("Add an Example", systemImage: "doc.badge.plus")
                    }
                }
            }
            .selectionActions(
                selection,
                all: rows.map(\.id),
                noun: SelectionNoun(singular: "template", plural: "templates"),
                confirmingDelete: $confirmingDelete,
                onDelete: deleteSelected
            )
            .uniformDeleteAlert(item: $pendingDelete, title: { "Delete “\($0.name)”?" },
                                message: "It goes from all your devices.") { template in
                Task { await store.delete([template]) }
            }
            .sheet(isPresented: $isAdding) {
                TemplateEditorView(existing: nil) { new in
                    Task { await store.save(new) }
                }
            }
            .sheet(item: $editingTemplate) { template in
                TemplateEditorView(existing: template) { updated in
                    Task { await store.save(updated) }
                }
            }
        }
    }

    @ViewBuilder
    private func rowMenu(_ id: String) -> some View {
        if let template = template(id) {
            Section {
                Button("Send…", systemImage: "paperplane") {
                    lastTemplateID = id
                    router.chooseCompanies()
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    Task { await store.duplicate(template) }
                }
            }
            Section {
                if !selection.isSelecting {
                    Button("Select", systemImage: "checkmark.circle") { selection.begin(with: [id]) }
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Haptics.warning()
                    pendingDelete = template
                }
            }
        }
    }

    private func deleteSelected() {
        Haptics.thud()
        let doomed = store.templates.filter { selection.contains($0.id.uuidString) }
        selection.exit()
        Task { await store.delete(doomed) }
    }
}

/// A template in the list: its name, its subject, and the letter as it
/// starts, fading out where the card ends.
private struct TemplateCard: View {
    let template: MailTemplate
    let status: PlainStatus?
    /// While selecting, whether it's ticked.
    let isTicked: Bool?

    @ScaledMetric(relativeTo: .subheadline) private var letterHeight = 118.0

    /// Its paragraphs, close together.
    private var letter: String {
        template.content.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\n\\s*", with: "\n", options: .regularExpression)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(template.name)
                    .displayFont(21)
                    .foregroundStyle(.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let status { StatusTag(status: status) }
                if let isTicked {
                    Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isTicked ? Color.clay : Color.inkFaint)
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            ChipText(template.subject.isEmpty ? "No subject" : template.subject, style: .subheadline, weight: .medium)
                .foregroundStyle(template.subject.isEmpty ? Color.inkFaint : .ink)
                .lineSpacing(4)
                .padding(.top, 8)
            Color.hairline.frame(height: 1)
                .padding(.vertical, 14)
            ChipText(letter, style: .subheadline)
                .foregroundStyle(.inkMuted)
                .lineSpacing(5)
                // Cut off by the card, with no "…" to it.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: letterHeight, alignment: .topLeading)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .black.opacity(0.1), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .multilineTextAlignment(.leading)
        .padding(20)
        .panel(radius: Theme.Radius.hero)
    }
}

extension MailTemplate {
    /// A worked example for an empty account: a short, specific cold mail that
    /// shows every kind of placeholder in use.
    static var starter: MailTemplate {
        MailTemplate(
            name: "Intro — referral ask",
            subject: "{Sender-Position} at {Sender-College} — quick question about {Receiver-Company}",
            content: """
            Hi {Receiver-Name},

            I'm {Sender-Name}, a {Sender-Position} at {Sender-College}. I've been following {Receiver-Company}'s work and would love to be considered for an internship on your team.

            My resume is here: {Resume-Link}. Would you be open to a short chat, or pointing me to the right person?

            Thanks for your time,
            {Sender-Name}
            """
        )
    }
}

#Preview {
    TemplatesView()
        .environment(TemplateStore())
        .environment(ProfileStore())
}
