import SwiftUI

/// A mail that was sent, shown the way Mail shows a message: who it went to
/// and when, the subject set large, then the body exactly as it was delivered.
/// When they answered, the reply sits above it. Shown from Activity and a
/// contact's send history.
struct MailSummaryView: View {
    let contact: Contact
    let company: String
    /// The send this is, so it can be checked for a bounce on its own.
    var sendID: String? = nil
    /// Go to who it went to, and to their company. Nil where they're the
    /// screen behind this sheet.
    var onOpenContact: (() -> Void)? = nil
    var onOpenCompany: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(JobStore.self) private var jobStore
    @Environment(ReplySync.self) private var replySync
    @State private var isChecking = false
    @State private var checked: ReplySync.BounceCheck?

    /// "Sent 17 Sep 2026 at 3:55 PM".
    private var sentStamp: String {
        guard let sentAt = contact.sentAt else { return "Date not recorded" }
        return "Sent " + sentAt.formatted(date: .long, time: .shortened)
    }

    /// How long they took to answer, in whole days.
    private var turnaround: String? {
        guard let sent = contact.sentAt, let replied = contact.repliedAt,
              let days = Calendar.current.dateComponents([.day], from: sent, to: replied).day else {
            return nil
        }
        return days == 0 ? "Same day" : "After \(days) day\(days == 1 ? "" : "s")"
    }

    /// Who answered, when it wasn't the address the mail went to — the normal
    /// case for a shared inbox, so it's worth saying.
    private var otherReplier: String? {
        guard let from = contact.replyFrom, !from.isEmpty,
              !from.localizedCaseInsensitiveContains(contact.email) else { return nil }
        return from
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if contact.hasReplied { reply }
                    letter
                    if !contact.hasReplied, sendID != nil { delivery }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .paperScreen()
            .navigationTitle(contact.hasReplied ? "Replied" : "Sent Mail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Haptics.tap(0.5)
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: - The mail

    private var letter: some View {
        VStack(alignment: .leading, spacing: 0) {
            recipient
                .padding(14)

            if let onOpenCompany, !company.isEmpty {
                Divider().overlay(Color.hairline)
                way(to: onOpenCompany) {
                    Label(company, systemImage: "building.2")
                        .font(.subheadline)
                        .foregroundStyle(.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            }

            Divider().overlay(Color.hairline)

            VStack(alignment: .leading, spacing: 10) {
                let subject = contact.sentSubject.flatMap { $0.isEmpty ? nil : $0 }
                Text(subject ?? "No subject recorded")
                    .displayFont(20)
                    .foregroundStyle(subject == nil ? Color.inkFaint : Color.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sentStamp)
                    .font(.caption)
                    .foregroundStyle(.inkFaint)

                if let body = contact.sentBody, !body.isEmpty {
                    Text(body)
                        .font(.callout)
                        .foregroundStyle(Color.ink.opacity(0.88))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                } else {
                    Text("Message not recorded")
                        .font(.callout)
                        .foregroundStyle(.inkFaint)
                        .padding(.top, 4)
                }
            }
            .padding(14)
        }
        .panel(radius: Theme.Radius.hero)
    }

    /// Who it went to, which leads to them.
    @ViewBuilder
    private var recipient: some View {
        let face = HStack(alignment: .top, spacing: 12) {
            HaloMark(text: contact.displayName, size: Theme.Avatar.medium)
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.displayName)
                    .font(.headline)
                    .foregroundStyle(.ink)
                    .lineLimit(1)
                if !contact.email.isEmpty {
                    Text(contact.email)
                        .font(.subheadline)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                // The company has its own line when it can be opened.
                let role = [contact.position, onOpenCompany == nil ? company : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !role.isEmpty {
                    Text(role)
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let onOpenContact {
            way(to: onOpenContact) { face }
        } else {
            face
        }
    }

    /// A line that leads somewhere, with the chevron that says so.
    private func way(to action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                label()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.inkFaint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Delivery

    /// Whether it got there: a bounce already found, or what checking now finds.
    private var delivery: some View {
        let bounce = replySync.bounces[contact.id]
        let state = DeliveryState(bounce: bounce, checked: checked)
        return VStack(alignment: .leading, spacing: 10) {
            Label(state.title, systemImage: state.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state.tint)
                .contentTransition(.symbolEffect(.replace))
            if let detail = state.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await check() }
            } label: {
                HStack(spacing: 6) {
                    if isChecking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.uturn.backward.circle")
                    }
                    Text(isChecking ? "Checking…" : "Check for Bounce")
                }
                .font(.subheadline.weight(.semibold))
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(isChecking)
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelAccented(bounce != nil ? .statusInvalid : nil, radius: Theme.Radius.hero)
        .animation(Theme.Motion.snappy, value: checked)
    }

    private func check() async {
        guard let sendID else { return }
        Haptics.tap(0.5)
        isChecking = true
        let result = await jobStore.checkBounce(sendID: sendID, using: replySync)
        isChecking = false
        withAnimation(Theme.Motion.snappy) { checked = result }
        if case .bounced = result { Haptics.thud() }
    }

    // MARK: - The answer

    /// Only the opening lines of a reply are stored — enough to recognise it and
    /// decide whether to open Gmail, without the app keeping a copy of someone
    /// else's mail.
    private var reply: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("They replied", systemImage: "arrowshape.turn.up.left.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.statusDone)
                Spacer(minLength: 8)
                if let repliedAt = contact.repliedAt {
                    Text(repliedAt.activityLabel)
                        .font(.caption)
                        .foregroundStyle(.statusDone)
                }
            }

            if let snippet = contact.replyPreview {
                Text(snippet)
                    .font(.callout)
                    .foregroundStyle(.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let details = [turnaround, otherReplier.map { "from \($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
            if !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.inkMuted)
            }

            Button {
                Haptics.tap()
                openGmail()
            } label: {
                Label("Open Gmail", systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold))
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(accent: .statusDone, radius: Theme.Radius.hero)
    }

    /// The Gmail app when it's installed, the web inbox when it isn't.
    private func openGmail() {
        guard let app = URL(string: "googlegmail://"),
              let web = URL(string: "https://mail.google.com/mail/") else { return }
        openURL(app) { opened in
            if !opened { openURL(web) }
        }
    }
}

/// What the delivery card says.
private struct DeliveryState {
    let title: String
    let detail: String?
    let systemImage: String
    let tint: Color

    init(bounce: Bounce?, checked: ReplySync.BounceCheck?) {
        if let bounce {
            title = "Bounced · \(bounce.reason.label)"
            detail = bounce.reason.explanation
            systemImage = "arrow.uturn.backward.circle.fill"
            tint = .statusInvalid
            return
        }
        switch checked {
        case .replied:
            title = "Delivered"
            detail = "They replied, so it reached them."
            systemImage = "checkmark.circle.fill"
            tint = .statusDone
        case .clear:
            title = "No bounce found"
            detail = "Checked just now. Some servers take a day to say."
            systemImage = "checkmark.circle.fill"
            tint = .statusDone
        case .failed(let reason):
            title = "Couldn't check"
            detail = reason
            systemImage = "exclamationmark.circle.fill"
            tint = .kraft
        case .bounced, nil:
            title = "No bounce seen yet"
            detail = nil
            systemImage = "envelope.badge"
            tint = .inkMuted
        }
    }
}
