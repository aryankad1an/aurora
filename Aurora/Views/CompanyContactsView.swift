import SwiftUI

/// Identifies one request to write to people at a company, so each opens a
/// fresh compose sheet.
private struct ComposeRequest: Identifiable {
    let id = UUID()
    let preselect: Set<Contact.ID>?
}

/// The people at one company: the app's list, with the company's own menu.
/// Over them, what the company is, your line for it, and who wrote back.
struct CompanyContactsView: View {
    let companyID: String

    @Environment(JobStore.self) private var jobStore
    @Environment(ReplySync.self) private var replySync
    @Environment(AppRouter.self) private var router

    @State private var query = ""
    @State private var detailContact: Contact?
    @State private var composeRequest: ComposeRequest?
    @State private var sendingTo: SendTarget?
    @State private var isAdding = false
    @State private var editingCompany: Job?
    /// The company whose personalised line is being written.
    @State private var editingLine: Job?
    @State private var showingDetails = false
    @State private var isResolving = true
    @State private var selection = ListSelection<String>()
    @State private var confirmingDelete = false
    @State private var pendingDelete: Contact?
    /// A Mark Invalid / Valid waiting to be confirmed: it changes the shared
    /// row for every user.
    @State private var pendingValidity: ValidityChange?

    private var job: Job? { jobStore.company(id: companyID) }

    /// The people who can be mailed, by name, then the ones ruled out.
    private func contacts(_ job: Job) -> [Contact] {
        let matched: [Contact]
        if let search = SearchQuery(query) {
            matched = job.contacts.filter { search.matches(folded: SearchQuery.haystack($0.searchFields)) }
        } else {
            matched = job.contacts
        }
        let sorted = matched.sortedByName()
        var lettered: [Contact] = [], unlettered: [Contact] = []
        for contact in sorted where contact.isValid {
            if CatalogEntry.letter(of: contact.displayName) == "#" { unlettered.append(contact) } else { lettered.append(contact) }
        }
        // Names with no letter to file under come last, as on the slider.
        return lettered + unlettered + sorted.filter { !$0.isValid }
    }

    private func rows(_ job: Job) -> [PlainRow] {
        contacts(job).map { contact in
            let role = contact.position.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = !role.isEmpty ? role : (contact.name.isEmpty ? nil : contact.email)
            return PlainRow(id: contact.id, title: contact.displayName,
                            detail: detail.flatMap { $0.isEmpty ? nil : $0 },
                            status: status(of: contact),
                            section: contact.isValid ? CatalogEntry.letter(of: contact.displayName) : nil)
        }
    }

    /// Where things stand with this person.
    private func status(of contact: Contact) -> PlainStatus? {
        if !contact.isValid { return .invalid }
        if isBounced(contact) { return .bounced }
        if contact.hasReplied { return .replied }
        if contact.isSent { return .sent }
        return contact.isMailable ? nil : .noAddress
    }

    private func isBounced(_ contact: Contact) -> Bool {
        contact.isValid && replySync.bounces[contact.id] != nil
    }

    private var bounced: [Contact] { job?.contacts.filter(isBounced) ?? [] }
    private var picked: [Contact] { job?.contacts.filter { selection.contains($0.id) } ?? [] }

    var body: some View {
        PlainList(rows: job.map(rows) ?? [], query: $query,
                  isLoading: job == nil && (isResolving || jobStore.isLoading), sliderMinimum: 2, cascades: false,
                  onOpen: { id in detailContact = job?.contacts.first { $0.id == id } },
                  header: job.map { AnyView(header($0)) },
                  empty: job == nil
                      ? PlainEmpty(title: "Company not found")
                      : PlainEmpty(title: "No one here yet", actionTitle: "Add Contact") { isAdding = true },
                  selection: selection) { id in
            if let contact = job?.contacts.first(where: { $0.id == id }) { contactMenu(contact) }
        }
        .refreshable { await jobStore.load() }
        .pageTitle(jobStore.companyName(id: companyID) ?? "")
        .topBarActions(nil, isHidden: job == nil || selection.isSelecting) {
            if let job { menu(job) }
        }
        .navigationDestination(isPresented: $showingDetails) {
            CompanyDetailsView(companyID: companyID)
        }
        .selectionActions(
            selection,
            all: selection.isSelecting ? job.map { contacts($0).map(\.id) } ?? [] : [],
            noun: SelectionNoun(singular: "contact", plural: "contacts"),
            confirmingDelete: $confirmingDelete,
            deleteMessage: "Gone for good, for everyone you've shared them with. Sent and imported ones are kept.",
            deletableCount: picked.filter(\.isDeletable).count,
            sendableCount: picked.filter(\.isMailable).count,
            onSend: {
                let chosen = selection.ids
                selection.exit()
                composeRequest = ComposeRequest(preselect: chosen)
            },
            bulkAction: validityAction,
            onDelete: {
                let toDelete = picked
                selection.exit()
                Task { await jobStore.deleteContacts(toDelete) }
            }
        )
        .contactPage($detailContact, company: job?.company ?? "")
        .sheet(item: $editingLine) { job in
            PersonalisedLineSheet(company: job.company, job: job)
        }
        .sheet(item: $composeRequest) { request in
            if let job { SendMailView(job: job, preselect: request.preselect) }
        }
        .sendChooser(for: $sendingTo) {}
        .uniformDeleteAlert(
            item: $pendingDelete,
            title: { "Delete “\($0.displayName)”?" },
            message: "Gone for good, for everyone you've shared them with."
        ) { contact in
            Task { await jobStore.deleteContact(contact) }
        }
        .validityAlert($pendingValidity) { change in
            // Cancelling leaves a selection as it was.
            if selection.isSelecting { selection.exit() }
            Task {
                if change.isValid {
                    await jobStore.setValidity(change.ids, isValid: true)
                } else {
                    // Clears any bounce they had, too.
                    await jobStore.markBouncedInvalid(change.ids, sync: replySync)
                }
            }
        }
        .addContactSheet(isPresented: $isAdding, initialCompany: job)
        .companyEditor(for: $editingCompany)
        .task(id: companyID) {
            async let links: Void = jobStore.loadCompanyLinks(companyID: companyID)
            await jobStore.loadCompanyIfNeeded(id: companyID)
            isResolving = false
            await links
        }
    }

    private func header(_ job: Job) -> some View {
        VStack(spacing: 10) {
            CompanyInfo(job: job, links: jobStore.companyLinks[companyID]?.links)
            let bounced = bounced
            if !bounced.isEmpty {
                let items = bounced.compactMap { contact in
                    replySync.bounces[contact.id].map { BouncedContact(bounce: $0, contact: contact, company: job.company) }
                }
                BounceSummaryCard(items: items) { detailContact = $0 } onMarkAll: {
                    pendingValidity = ValidityChange(bounced, isValid: false)
                }
            }
            PersonalisedLineCard(company: job.company) { editingLine = job }
            let replied = job.contacts.filter(\.hasReplied)
            if !replied.isEmpty {
                CompanyRepliesCard(replied: replied) { detailContact = $0 }
            }
        }
        .padding(.bottom, 6)
    }

    private var validityAction: SelectionBulkAction? {
        let picked = picked
        let allInvalid = !picked.isEmpty && picked.allSatisfy { !$0.isValid }
        return SelectionBulkAction(
            title: allInvalid ? "Mark Valid" : "Mark Invalid",
            systemImage: allInvalid ? "checkmark.circle" : "xmark.circle",
            tint: allInvalid ? Color.statusDone : Color.statusInvalid
        ) {
            pendingValidity = ValidityChange(picked, isValid: allInvalid)
        }
    }

    /// What holding a person offers.
    @ViewBuilder
    private func contactMenu(_ contact: Contact) -> some View {
        let isBounced = isBounced(contact)
        Section {
            Button { composeRequest = ComposeRequest(preselect: [contact.id]) } label: {
                Label("Write…", systemImage: "square.and.pencil")
            }
            .disabled(!contact.isMailable)
            if !contact.email.isEmpty {
                Button { UIPasteboard.general.string = contact.email } label: {
                    Label("Copy Address", systemImage: "doc.on.doc")
                }
            }
            Button { detailContact = contact } label: {
                Label(isBounced ? "Why It Bounced" : "Open",
                      systemImage: isBounced ? "arrow.uturn.backward.circle" : "person.text.rectangle")
            }
        }
        Section {
            if isBounced {
                Button {
                    Haptics.tap(0.5)
                    withAnimation(Theme.Motion.snappy) { replySync.dismissBounce(contact.id) }
                } label: {
                    Label("Not a Bounce", systemImage: "arrow.uturn.backward")
                }
            }
            Button {
                pendingValidity = ValidityChange([contact], isValid: !contact.isValid)
            } label: {
                Label(contact.isValid ? "Mark Invalid" : "Mark Valid",
                      systemImage: contact.isValid ? "xmark.circle" : "checkmark.circle")
            }
        }
        Section {
            if !selection.isSelecting {
                Button { selection.begin(with: [contact.id]) } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }
            // Sent mails are a permanent record and an imported contact is its
            // owner's, so neither can be deleted.
            if contact.isDeletable {
                Button(role: .destructive) {
                    Haptics.warning()
                    pendingDelete = contact
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func menu(_ job: Job) -> some View {
        Section {
            let isFavourite = jobStore.isTracked(job.id)
            Button {
                Haptics.select()
                if isFavourite {
                    jobStore.untrack(companyID: job.id)
                } else {
                    jobStore.track(companyID: job.id)
                }
            } label: {
                Label(isFavourite ? "Unfavourite" : "Favourite",
                      systemImage: isFavourite ? "star.slash" : "star")
            }
            Button { sendingTo = SendTarget(companies: [job]) } label: {
                Label("Send…", systemImage: "paperplane")
            }
            .disabled(job.validContacts.isEmpty)
            Button { router.openMail(at: job.company) } label: {
                Label("Sent Mail", systemImage: "tray.full")
            }
            .disabled(!job.contacts.contains(where: \.isSent))
        }
        Section {
            Button { isAdding = true } label: {
                Label("Add Contact", systemImage: "person.crop.circle.badge.plus")
            }
            Button { editingCompany = job } label: {
                Label("Edit Company", systemImage: "pencil")
            }
            Button { showingDetails = true } label: {
                Label("Details", systemImage: "info.circle")
            }
        }
        Section {
            Button { selection.enter() } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            .disabled(job.contacts.isEmpty)
        }
    }
}

// MARK: - The company's card

/// What a company is, in a few quiet lines above its people: its sector and
/// mail domain, its links, and how far the outreach has got.
private struct CompanyInfo: View {
    let job: Job
    let links: KeyRing.CompanyLinks?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CompanyLogo(job: job, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    if let sector = job.sector, !sector.isEmpty {
                        Text(sector).font(.subheadline.weight(.medium)).foregroundStyle(.ink)
                    }
                    if !job.mailDomain.isEmpty {
                        Text(job.mailDomain).font(.footnote).foregroundStyle(.inkMuted)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(pages, id: \.name) { page in
                    Link(destination: page.url) { GlassBead(systemImage: page.symbol) }
                        .accessibilityLabel(page.name)
                }
            }
            OutreachStats(job: job, size: 17)
        }
        .padding(14)
        .panel()
    }

    private var pages: [(name: String, symbol: String, url: URL)] {
        [("Website", "globe", job.websiteLink),
         ("Careers", "briefcase", job.careersLink),
         ("LinkedIn", "link", CompanyLink.url(links?.linkedIn))]
            .compactMap { name, symbol, url in url.map { (name, symbol, $0) } }
    }
}

/// Where outreach at a company stands, as four figures: valid people mailed,
/// valid people not mailed yet, replies, and when the latest valid mail went
/// out. Invalid contacts are left out of all but the replies: a bounced mail
/// reached nobody, so it neither counts as contact nor starts a wait.
///
/// One row of four columns; two rows of two from the largest standard text
/// size up, rather than shrinking the captions into each other. Decided by
/// text size, not `ViewThatFits`: the row's total width still fit there, but
/// split into equal columns "To contact" overran its own.
struct OutreachStats: View {
    let job: Job
    /// Figure size.
    var size: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let contacted = job.contactedContacts.count
        let uncontacted = job.uncontactedContacts.count
        let replied = job.repliedContacts.count
        let last = job.lastSentAt

        let contactedMetric = Metric(value: contacted, caption: "Contacted",
                                     tint: contacted == 0 ? .inkFaint : .ink, size: size)
        let uncontactedMetric = Metric(value: uncontacted, caption: "To contact",
                                       tint: uncontacted == 0 ? .inkFaint : .ink, size: size)
        let repliedMetric = Metric(value: replied, caption: "Replied",
                                   tint: replied == 0 ? .inkFaint : .statusDone, size: size)
        let lastMetric = Metric(text: last?.agoLabel ?? "—", caption: "Last sent",
                                tint: last == nil ? .inkFaint : .ink, size: size)

        Group {
            if typeSize < .xxxLarge {
                HStack(spacing: 0) {
                    contactedMetric
                    MetricDivider()
                    uncontactedMetric
                    MetricDivider()
                    repliedMetric
                    MetricDivider()
                    lastMetric
                }
            } else {
                Grid(horizontalSpacing: 0, verticalSpacing: 10) {
                    GridRow {
                        contactedMetric
                        uncontactedMetric
                    }
                    GridRow {
                        repliedMetric
                        lastMetric
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
