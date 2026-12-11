import SwiftUI

/// The user's personalised line for a company, on the company's page: what
/// `{Company-Personalised}` writes into mails to people there. Tap to write or
/// change it.
struct PersonalisedLineCard: View {
    let company: String
    let onEdit: () -> Void
    @Environment(PersonalisedLineStore.self) private var lines

    var body: some View {
        let line = lines.line(for: company)
        Button {
            Haptics.press()
            onEdit()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Your line")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.inkMuted)
                    Spacer(minLength: 0)
                    Image(systemName: line.isEmpty ? "plus" : "pencil")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.inkMuted)
                }
                if !line.isEmpty {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .panel()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(line.isEmpty ? "Add a personalised line for \(company)" : "Personalised line for \(company): \(line)")
        .accessibilityHint("Opens the editor")
    }
}

/// Where the line is written: by hand in the box, or by Generate under it.
struct PersonalisedLineSheet: View {
    let company: String
    /// What's known about it, for writing help.
    var job: Job?

    @Environment(PersonalisedLineStore.self) private var lines
    @Environment(TemplateStore.self) private var templates
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saved = ""
    @State private var loaded = false
    @State private var aiFlash = 0
    @State private var help = WritingHelp()

    /// Where the line goes: the first template with a place for it, so the
    /// model can write it to fit there.
    private var place: WritingPlace {
        let token = MailPlaceholder.companyPersonalised.token
        let template = templates.templates.first { $0.content.contains(token) }
        let about = WritingPlace.Company(name: company, sector: job?.sector, alsoKnownAs: job?.alsoKnownAs ?? [],
                                         kind: job?.companyType, roles: job?.fresherRoles ?? [],
                                         domain: job?.domains.first)
        return .companyLine(about, template: template?.content, others: lines.others(than: company, limit: 4))
    }

    private var hasChanges: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines) != saved }

    var body: some View {
        NavigationStack {
            PaperForm {
                Section {
                    TextEditor(text: $text)
                        .writingToolsBehavior(.disabled)
                        .frame(minHeight: 180)
                        .aiAppliedFlash(trigger: aiFlash, cornerRadius: 8,
                                        inset: EdgeInsets(top: -4, leading: -4, bottom: -4, trailing: -4))
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("e.g. I've been following your work on the Atlas launch.")
                                    .foregroundStyle(Color.inkFaint)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                } header: {
                    HStack {
                        Text("Your line")
                        Spacer()
                        WritingUndoButton(text: $text, help: help)
                            .font(.body.weight(.semibold))
                            .textCase(nil)
                    }
                } footer: {
                    Text("Fills the Company line in a template. Kept on this phone.")
                }
            }
            .safeAreaBar(edge: .bottom) {
                WritingHelpPanel(text: $text, place: place, help: help) { aiFlash += 1 }
            }
            .onDisappear { help.stop() }
            .navigationTitle(company)
            .navigationBarTitleDisplayMode(.inline)
            .discardableEdits(hasChanges)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Haptics.success()
                        lines.set(text, for: company)
                        dismiss()
                    }
                    .disabled(!hasChanges)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                saved = lines.line(for: company)
                text = saved
            }
        }
    }
}
