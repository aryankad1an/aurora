import SwiftUI

/// A person's page: who they are, how to reach them, and everything that has
/// passed between you, newest first.
///
/// This is also where someone is ruled in or out: a bounced address asks to be
/// fixed or given up on before anything else.
struct ContactDetailView: View {
    let contactID: Contact.ID
    let company: String
    /// Go to their company. Nil where that's the page behind this one.
    var onOpenCompany: (() -> Void)?
    /// As they were when the page opened, for someone the store doesn't hold.
    private let opened: Contact

    @Environment(JobStore.self) private var jobStore
    @Environment(ReplySync.self) private var replySync
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    /// Every mail to them, once loaded.
    @State private var history: [MailSend]?
    @State private var shownMail: ShownMail?
    @State private var composing: Contact?
    @State private var editing: Contact?
    /// The rule-in/rule-out tap, held until it's confirmed.
    @State private var pendingValidity: ValidityChange?
    @State private var confirmingDelete = false
    /// The line just copied, ticked for a moment.
    @State private var copied: String?
    /// Once their name has scrolled away, the bar says it.
    @State private var isNameGone = false
    /// Set once the page is up, which brings its parts in.
    @State private var hasArrived = false

    init(contact: Contact, company: String, onOpenCompany: (() -> Void)? = nil) {
        contactID = contact.id
        opened = contact
        self.company = company
        self.onOpenCompany = onOpenCompany
    }

    private struct ShownMail: Identifiable {
        let contact: Contact
        let sendID: String?
        let id = UUID()
    }

    private var person: Contact { jobStore.contact(id: contactID) ?? opened }

    private func bounce(of person: Contact) -> Bounce? {
        guard person.isValid, replySync.bounces[person.id] != nil else { return nil }
        return jobStore.bouncedContacts(from: replySync).first { $0.contact.id == person.id }?.bounce
    }

    var body: some View {
        let person = person
        let bounce = bounce(of: person)
        ScrollView {
            VStack(spacing: 34) {
                face(person, bounced: bounce != nil)
                    .modifier(Rise(order: 0, hasArrived: hasArrived))
                actions(person)
                    .modifier(Rise(order: 1, hasArrived: hasArrived))
                if let bounce {
                    bounceNotice(bounce, person)
                } else if !person.isValid {
                    invalidNotice(person)
                }
                details(person)
                    .modifier(Rise(order: 2, hasArrived: hasArrived))
                timeline(person)
                    .modifier(Rise(order: 3, hasArrived: hasArrived))
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, 28)
            .padding(.bottom, 32)
            .animation(Theme.Motion.snappy, value: person.isValid)
            .animation(Theme.Motion.snappy, value: bounce == nil)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .paperBottomEdge()
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 190 } action: { _, gone in
            isNameGone = gone
        }
        .paperScreen()
        .pageTitle(isNameGone ? person.displayName : "")
        .topBarActions(
            person.isOwned ? TopBarPrimary(title: "Edit", systemImage: "pencil") { editing = person } : nil
        ) {
            menu(person)
        }
        .task {
            hasArrived = true
            await loadHistory()
        }
        .sheet(item: $shownMail) { mail in
            MailSummaryView(contact: mail.contact, company: company, sendID: mail.sendID)
        }
        .sheet(item: $composing) { contact in
            SendMailView(title: company, recipients: [(contact, company)])
        }
        .sheet(item: $editing) { contact in
            ContactEditView(contact: contact) { updated in
                Task { await jobStore.updateContact(updated) }
            }
        }
        .validityAlert($pendingValidity) { change in
            Task {
                if change.isValid {
                    await jobStore.setValidity(change.ids, isValid: true)
                } else {
                    // Clears any bounce they had, too.
                    await jobStore.markBouncedInvalid(change.ids, sync: replySync)
                }
            }
        }
        .uniformDeleteAlert(title: "Delete “\(person.displayName)”?",
                            message: "Gone for good, for everyone you've shared them with.",
                            isPresented: $confirmingDelete) {
            dismiss()
            Task { await jobStore.deleteContact(person) }
        }
    }

    // MARK: - Who

    private func face(_ person: Contact, bounced: Bool) -> some View {
        VStack(spacing: 18) {
            HaloMark(text: person.displayName, size: 104)
                .saturation(person.isValid ? 1 : 0)
                .opacity(person.isValid ? 1 : 0.5)
            VStack(spacing: 5) {
                Text(person.displayName)
                    .displayFont(32)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                let role = [person.position, company].filter { !$0.isEmpty }.joined(separator: " · ")
                if !role.isEmpty {
                    Text(role)
                        .font(.subheadline)
                        .foregroundStyle(.inkMuted)
                }
                if let status = status(of: person, bounced: bounced) {
                    StatusTag(status: status).padding(.top, 5)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func status(of person: Contact, bounced: Bool) -> PlainStatus? {
        if !person.isValid { return .invalid }
        if bounced { return .bounced }
        if person.hasReplied { return .replied }
        if person.isSent { return .sent }
        return person.isMailable ? nil : .noAddress
    }

    private func actions(_ person: Contact) -> some View {
        HStack(alignment: .top, spacing: 4) {
            action("Mail", "paperplane.fill", tint: .clay, isEnabled: person.isMailable) {
                Haptics.press()
                composing = person
            }
            action("Copy", copied == person.email ? "checkmark" : "doc.on.doc", isEnabled: !person.email.isEmpty) {
                copy(person.email)
            }
            if let url = person.linkedInURL {
                action("LinkedIn", "link") { openURL(url) }
            }
            if let onOpenCompany {
                action("Company", "building.2") {
                    Haptics.tap()
                    onOpenCompany()
                }
            }
        }
    }

    private func action(_ title: String, _ systemImage: String, tint: Color = .ink, isEnabled: Bool = true,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 8) {
                GlassBead(systemImage: systemImage, tint: isEnabled ? tint : .inkFaint, size: 54)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isEnabled ? Color.inkMuted : Color.inkFaint)
                    .lineLimit(1)
            }
            .frame(minWidth: 80)
            .contentShape(.rect)
        }
        .buttonStyle(BouncyPress(scale: 0.92))
        .disabled(!isEnabled)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        withAnimation(Theme.Motion.pop) { copied = text }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Theme.Motion.pop) { if copied == text { copied = nil } }
        }
    }

    // MARK: - What's wrong

    private func bounceNotice(_ bounce: Bounce, _ person: Contact) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Label(bounce.reason.label, systemImage: "arrow.uturn.backward.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.statusInvalid)
                Text(bounce.at.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote)
                    .foregroundStyle(.inkFaint)
                if let message = bounce.serverMessage, !message.isEmpty {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.inkMuted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }
            WrappingHStack(spacing: 8, lineSpacing: 8) {
                if person.isOwned {
                    pill("Fix Address", tint: .ink) { editing = person }
                }
                pill("Mark Invalid", tint: .statusInvalid) {
                    pendingValidity = ValidityChange([person], isValid: false)
                }
                pill("Not a Bounce", tint: .ink) {
                    Haptics.tap(0.5)
                    withAnimation(Theme.Motion.snappy) { replySync.dismissBounce(person.id) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(accent: .statusInvalid, radius: Theme.Radius.hero)
    }

    private func invalidNotice(_ person: Contact) -> some View {
        HStack(spacing: 12) {
            Label("Marked invalid", systemImage: "nosign")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            pill("Mark Valid", tint: .statusDone) {
                pendingValidity = ValidityChange([person], isValid: true)
            }
        }
        .padding(.leading, 16)
        .padding([.vertical, .trailing], 10)
        .panel(radius: Theme.Radius.hero)
    }

    private func pill(_ title: String, tint: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Color.ink.opacity(0.09), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(BouncyPress(scale: 0.95))
    }

    // MARK: - On file

    private func details(_ person: Contact) -> some View {
        VStack(spacing: 0) {
            if person.email.isEmpty {
                line("envelope", "No address yet", isMissing: true,
                     perform: person.isOwned ? { editing = person } : nil)
            } else {
                line("envelope", person.email, isTicked: copied == person.email) { copy(person.email) }
            }
            if let phone = person.phone, !phone.isEmpty {
                line("phone", phone, isTicked: copied == phone) { copy(phone) }
            }
            if let location = person.location, !location.isEmpty {
                line("mappin.and.ellipse", location)
            }
            line("hand.wave", person.isNameDetected ? "Hi \(person.greeting)," : "Hi,",
                 isMissing: !person.isNameDetected,
                 perform: person.isOwned ? { editing = person } : nil)
        }
    }

    private func line(_ systemImage: String, _ text: String, isMissing: Bool = false, isTicked: Bool = false,
                      perform: (() -> Void)? = nil) -> some View {
        Button { perform?() } label: {
            HStack(spacing: 14) {
                Image(systemName: isTicked ? "checkmark" : systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isTicked ? Color.statusDone : Color.inkFaint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(isMissing ? Color.inkFaint : Color.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(perform != nil)
    }

    // MARK: - What's passed between you

    private struct Moment: Identifiable {
        let id: String
        let isReply: Bool
        let date: Date?
        let title: String
        let text: String?
        let mail: ShownMail
    }

    /// Each mail, and each answer, newest first. Until the history is in, the
    /// latest one the app already holds.
    private func moments(_ person: Contact) -> [Moment] {
        var moments: [Moment] = []
        func add(_ contact: Contact, sendID: String?) {
            let mail = ShownMail(contact: contact, sendID: sendID)
            let key = sendID ?? "latest"
            if contact.hasReplied {
                moments.append(Moment(id: key + "-reply", isReply: true, date: contact.repliedAt,
                                      title: "Replied", text: contact.replyPreview, mail: mail))
            }
            let subject = contact.sentSubject.flatMap { $0.isEmpty ? nil : $0 }
            moments.append(Moment(id: key, isReply: false, date: contact.sentAt,
                                  title: "Sent", text: subject, mail: mail))
        }
        if let history {
            for send in history { add(carrying(send, person), sendID: send.id) }
        } else if person.isSent {
            add(person, sendID: nil)
        }
        return moments.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    @ViewBuilder
    private func timeline(_ person: Contact) -> some View {
        let moments = moments(person)
        if !moments.isEmpty {
            VStack(spacing: 0) {
                ForEach(moments) { moment in
                    row(moment, isFirst: moment.id == moments.first?.id, isLast: moment.id == moments.last?.id)
                }
            }
            .transition(.opacity)
        }
    }

    /// One mail or answer, strung on the line that runs down through them.
    private func row(_ moment: Moment, isFirst: Bool, isLast: Bool) -> some View {
        let tint: Color = moment.isReply ? .statusDone : .inkFaint
        return Button {
            Haptics.tap()
            shownMail = moment.mail
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .fill(tint)
                    .frame(width: 9, height: 9)
                    .background { Circle().fill(tint).blur(radius: 6).opacity(moment.isReply ? 1 : 0) }
                    .frame(width: 36, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(moment.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(moment.isReply ? Color.statusDone : Color.ink)
                        Spacer(minLength: 8)
                        Text(moment.date?.activityLabel ?? "")
                            .font(.caption)
                            .foregroundStyle(.inkFaint)
                    }
                    if let text = moment.text {
                        Text(text)
                            .font(.subheadline)
                            .foregroundStyle(.inkMuted)
                            .lineLimit(moment.isReply ? 3 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.vertical, 12)
            .background(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? Color.clear : Color.hairline).frame(height: 23)
                    Rectangle().fill(isLast ? Color.clear : Color.hairline)
                }
                .frame(width: 1)
                .padding(.leading, 17.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the mail")
    }

    /// This person carrying one mail of theirs, as the mail's own sheet wants it.
    private func carrying(_ send: MailSend, _ person: Contact) -> Contact {
        var contact = person
        contact.sentAt = send.sentAt
        contact.sentSubject = send.subject
        contact.sentBody = send.body
        contact.repliedAt = send.repliedAt
        contact.replyFrom = send.replyFrom
        contact.replySnippet = send.replySnippet
        return contact
    }

    private func loadHistory() async {
        guard let email = jobStore.userEmail else { return }
        guard let sends = try? await SupabaseAPI.fetchSendHistory(userEmail: email, contactID: contactID) else { return }
        withAnimation(Theme.Motion.snappy) { history = sends }
    }

    @ViewBuilder
    private func menu(_ person: Contact) -> some View {
        Section {
            Button {
                pendingValidity = ValidityChange([person], isValid: !person.isValid)
            } label: {
                Label(person.isValid ? "Mark Invalid" : "Mark Valid",
                      systemImage: person.isValid ? "xmark.circle" : "checkmark.circle")
            }
        }
        if person.isDeletable {
            Section {
                Button(role: .destructive) {
                    Haptics.warning()
                    confirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }
}

/// Brings a part of the page up into place, a beat after the one above it.
private struct Rise: ViewModifier {
    let order: Int
    let hasArrived: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: hasArrived || reduceMotion ? 0 : CGFloat(14 + order * 16))
            .animation(.spring(duration: 0.55, bounce: 0.18).paced, value: hasArrived)
    }
}

/// Where a person's details are changed.
private struct ContactEditView: View {
    let contact: Contact
    let onSave: (Contact) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var email: String
    @State private var name: String
    @State private var phone: String
    @State private var position: String
    @State private var greetingName: String
    @State private var linkedIn: String
    @State private var location: String

    init(contact: Contact, onSave: @escaping (Contact) -> Void) {
        self.contact = contact
        self.onSave = onSave
        _email = State(initialValue: contact.email)
        _name = State(initialValue: contact.name)
        _phone = State(initialValue: contact.phone ?? "")
        _position = State(initialValue: contact.position)
        _greetingName = State(initialValue: contact.greetingName ?? "")
        _linkedIn = State(initialValue: contact.linkedIn ?? "")
        _location = State(initialValue: contact.location ?? "")
    }

    /// The form as it would be stored.
    private var draft: Contact {
        var draft = contact
        draft.takeDetails(from: Contact(email: email.lowercased(), name: name,
                                        phone: phone.isEmpty ? nil : phone, position: position,
                                        greetingName: greetingName.isEmpty ? nil : greetingName,
                                        linkedIn: ContactFields.trimmed(linkedIn),
                                        location: ContactFields.trimmed(location)))
        return draft
    }

    /// Someone on file without an address can be saved without one, but an
    /// address once on file can be corrected, not cleared: their sends and
    /// replies are matched by it.
    private var canSave: Bool {
        ContactFields.isValid(email: email, name: name) && !(email.isEmpty && !contact.email.isEmpty)
    }

    /// Compared the way saving would store it, so a field that only differs in
    /// what saving tidies away (an address's case) doesn't count as an edit.
    private var hasChanges: Bool { fields(of: draft) != fields(of: contact) }

    private func fields(of contact: Contact) -> [String?] {
        [contact.email.lowercased(), contact.name, contact.phone, contact.position, contact.greetingName,
         contact.linkedIn, contact.location]
    }

    var body: some View {
        NavigationStack {
            PaperForm {
                ContactFields(email: $email, name: $name, position: $position, phone: $phone,
                              greetingName: $greetingName, linkedIn: $linkedIn, location: $location,
                              replyFrom: contact.replyFrom)
            }
            .navigationTitle("Edit Contact")
            .navigationBarTitleDisplayMode(.inline)
            .discardableEdits(hasChanges)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Haptics.success()
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!canSave || !hasChanges)
                }
            }
        }
    }
}

// MARK: - Getting there

extension View {
    /// Pushes a person's page while `contact` is set. `onOpenCompany` is the
    /// way to their company, from a screen that isn't it.
    func contactPage(_ contact: Binding<Contact?>, company: String,
                     onOpenCompany: ((Contact) -> Void)? = nil) -> some View {
        navigationDestination(item: Binding(get: { contact.wrappedValue.map(PersonRoute.init) },
                                            set: { contact.wrappedValue = $0?.contact })) { route in
            ContactDetailView(contact: route.contact, company: company,
                              onOpenCompany: onOpenCompany.map { open in { open(route.contact) } })
        }
    }
}

/// A person's page, as somewhere to push: the same one for as long as it's
/// the same person.
private struct PersonRoute: Hashable {
    let contact: Contact

    static func == (a: Self, b: Self) -> Bool { a.contact.id == b.contact.id }
    func hash(into hasher: inout Hasher) { hasher.combine(contact.id) }
}
