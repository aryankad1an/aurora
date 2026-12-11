import Foundation
import Observation

/// The app's data layer. Companies and contacts are a shared catalog in
/// Supabase; each Gmail user tracks a subset of companies (by id) and has their
/// own per-user "sent" state, overlaid onto the catalog at load time.
///
/// A change is shown the instant it's made and written to the database in the
/// background, put back if the database refuses it. It used to write and then
/// reload everything behind a "Saving…" veil — over a second per change, with
/// the whole app frozen.
@Observable
final class JobStore {
    /// The user's favourites, with contacts and sent state. "Tracked" is what
    /// the database calls them.
    private(set) var jobs: [Job] = [] {
        didSet { trackedIDs = Set(jobs.map(\.id)) }
    }
    /// `jobs`' ids, so "is this tracked?" — asked by every row of the catalog —
    /// is a lookup rather than a scan.
    private var trackedIDs = Set<String>()
    /// Every company in the shared catalog, with contacts and this user's sent
    /// state overlaid, as far as it's been paged in.
    private(set) var allCompanies: [Job] = []
    /// Every company with people on file, A to Z: what the main list shows.
    /// Fetched behind each load, and empty until the first one is in, or when
    /// it couldn't be fetched, which leaves the list to the pages.
    private(set) var catalog: [CatalogEntry] = [] {
        didSet { catalogText = nil }
    }
    /// Each of `catalog`'s names, folded for search.
    @ObservationIgnored private var catalogText: [String]?
    @ObservationIgnored private var catalogTask: Task<Void, Never>?
    /// Companies opened directly (a deep link, an Activity row) that sit beyond
    /// the catalog pages loaded so far. Kept apart from `allCompanies` so the
    /// paged, name-sorted list never has rows spliced into the middle of it.
    private var detachedCompanies: [String: Job] = [:]
    /// The Activity feed: every contact the user has sent to, newest first.
    /// Loaded from the send history, so it's independent of which companies are
    /// favourites.
    private(set) var activity: [ActivityEntry] = [] {
        didSet { activityText = nil }
    }
    /// What a search finds each of `activity` by, folded as the first letter
    /// is typed and kept until the feed changes: a history of thousands is too
    /// much to fold again on every keystroke.
    @ObservationIgnored private var activityText: [String]?
    /// True while the feed is being built. It's the slowest part of a load — a
    /// request per fifty people mailed, six seconds on a long history — and only the
    /// Activity shows it, so it's built after the rest has been shown.
    private(set) var isLoadingActivity = false
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    /// This user's raw send rows, kept so reply syncing can work out which sends
    /// still need a thread id or a reply check.
    private(set) var sends: [MailSend] = []
    /// Sends just recorded here, in case a read of the history that set off
    /// before them lands after.
    @ObservationIgnored private var justRecorded: [MailSend] = []
    private(set) var isLoading = false
    /// True when the last full load failed, so an empty list can say it couldn't
    /// be fetched rather than that there's nothing in it.
    private(set) var lastLoadFailed = false
    /// True once a full load has finished for this account, so a summary of
    /// it (the widgets') isn't taken from the empty lists before the first.
    private(set) var hasLoaded = false
    var errorMessage: String?

    // MARK: - Catalog paging
    //
    // Only the catalog is paged. The send history is always fetched whole:
    // reply counts and the "already mailed" checks are only right when they
    // see every send.

    private(set) var hasMoreCompanies = true
    private(set) var isLoadingMoreCompanies = false
    /// The scope switch whose first page the spinner is waiting on. Only that
    /// switch turns it off: a quicker pick of another, or a page that was
    /// already loading, would otherwise end it while the new list is still empty.
    private var scopeLoad: UUID?
    /// How many catalog rows have been paged in from the server.
    private var companyOffset = 0

    /// Which slice of the catalog the main list shows. Changing it pages
    /// the catalog in again from the server (see `setScope`).
    private(set) var catalogScope = CatalogScope.all
    /// How many companies each scope holds, for the Show menu. Missing until
    /// counted; best-effort, so a failed count leaves its item without a figure.
    private(set) var scopeCounts: [CatalogScope: Int] = [:]
    /// The first pages of each scope already fetched, so picking one shows its
    /// list the same frame instead of waiting on the network. Always refreshed
    /// behind the scenes after it's shown (see `setScope`).
    private struct CatalogPage {
        var companies: [Job]
        var offset: Int
        var hasMore: Bool
    }
    @ObservationIgnored private var scopePages: [CatalogScope: CatalogPage] = [:]

    // MARK: - Hiring sources

    /// Each company's hiring sources, once its screen has asked for them. Loaded
    /// per company rather than with the catalog: a company can have a hundred,
    /// and the lists only ever need the company's own fields.
    private(set) var sources: [String: [CompanySource]] = [:]
    /// Companies whose sources are being fetched right now.
    private(set) var loadingSources: Set<String> = []

    // MARK: - Company links (sealed, per vault)

    /// Each company's LinkedIn, X and Facebook pages, once its screen has
    /// asked for them. They live in the vault rather than the catalog (see
    /// `SupabaseAPI.fetchCompanyLinks`), so each account sees its own.
    private(set) var companyLinks: [String: SupabaseAPI.CompanyLinksOnFile] = [:]

    // MARK: - Server search

    /// Catalog matches from the server for `searchQuery`, covering companies on
    /// pages that haven't been loaded yet.
    private(set) var searchResults: [Job] = []
    private(set) var isSearchingServer = false
    /// Bumped by each search, so only the latest one turns the spinner off.
    private var searchGeneration = 0
    private var searchQuery = ""

    /// The connected Gmail address whose data we show. Set on sign-in.
    var userEmail: String? {
        didSet { if userEmail != oldValue { justRecorded = [] } }
    }

    // MARK: - Contact directory

    /// Every contact this account can read, with the company it's filed
    /// under. The server holds contacts sealed, so finding one by name,
    /// address or domain happens here. Fetched on first need (a search, an
    /// address typed) and dropped whenever the contacts change.
    @ObservationIgnored private var directory: Task<[(companyID: String, contact: Contact)], Error>?

    /// The directory folded for search (`SearchQuery`), built off the main
    /// thread once per directory fetch rather than re-folded per keystroke.
    @ObservationIgnored private var directoryIndex: (source: Task<[(companyID: String, contact: Contact)], Error>,
                                                     index: Task<[(companyID: String, text: String)], Never>)?

    // MARK: - Companies on their way

    /// Companies on screen in the list, fetched before they're tapped so one
    /// opens at once. Only until anything changes.
    @ObservationIgnored private var warmed: [String: (company: Job, fetched: Date)] = [:]
    @ObservationIgnored private var warming: [String] = []
    @ObservationIgnored private var warmTask: Task<Void, Never>?
    /// Bumped as `warmed` is emptied: one fetched before that stays out of it.
    @ObservationIgnored private var warmGeneration = 0

    /// Told the old and new name when a company is renamed (an edit, or the undo
    /// of one), so what's filed under the name — the personalised line — follows.
    @ObservationIgnored var onRename: ((_ from: String, _ to: String) -> Void)?

    // MARK: - Favourites (synced per account)

    /// Which companies are favourites lives server-side in `tracked_companies`,
    /// keyed by account email, so they follow the user across devices.
    /// This on-device copy is a cache: it lets the list show them instantly
    /// and survive an offline launch, but the server is the source of truth and
    /// overwrites it on every successful load.
    private let trackedFile = JSONFile<[String: [String]]>(name: "home_companies.json")
    private var trackedByEmail: [String: [String]]

    init() {
        trackedByEmail = trackedFile.load() ?? [:]
    }

    /// Mutate and persist the current user's cached tracked ids (local only — the
    /// matching server write is fired separately by the caller).
    private func mutateTracked(_ transform: (inout [String]) -> Void) {
        guard let email = userEmail else { return }
        var ids = trackedByEmail[email] ?? []
        transform(&ids)
        trackedByEmail[email] = ids
        trackedFile.save(trackedByEmail)
    }

    /// Push a membership change to the server in the background so the UI never
    /// waits on the network. Best-effort: a failed push is surfaced, and the next
    /// full load reconciles against the server either way.
    private func pushTracked(add: Bool, companyID: String, email: String) {
        Task {
            do {
                if add {
                    try await SupabaseAPI.addTracked(userEmail: email, companyID: companyID)
                } else {
                    try await SupabaseAPI.removeTracked(userEmail: email, companyID: companyID)
                }
            } catch {
                report(error)
            }
        }
    }

    /// Whether this account's pre-sync, on-device selection has been lifted up to
    /// the server yet. Tracked in UserDefaults so it runs exactly once per account.
    private func hasMigrated(_ email: String) -> Bool {
        UserDefaults.standard.bool(forKey: "home.synced.\(email)")
    }

    private func markMigrated(_ email: String) {
        UserDefaults.standard.set(true, forKey: "home.synced.\(email)")
    }

    func clearError() { errorMessage = nil }

    // MARK: - Lookups

    /// A company by id, from the full catalog first (most complete) and then the
    /// tracked list — so a detail screen works whether or not it's tracked.
    func company(id: String) -> Job? {
        allCompanies.first { $0.id == id } ?? jobs.first { $0.id == id }
            ?? detachedCompanies[id] ?? searchResults.first { $0.id == id }
    }

    /// A contact by id, from any company held in memory. Walks the sources in
    /// place rather than through `knownCompanies`, which copies and de-duplicates
    /// every company on each call — and screens ask this from their body.
    func contact(id: Contact.ID) -> Contact? {
        for source in [allCompanies, jobs, Array(detachedCompanies.values), searchResults] {
            for company in source {
                if let match = company.contacts.first(where: { $0.id == id }) { return match }
            }
        }
        return nil
    }

    /// The company a contact is at, asked of the server when it isn't one
    /// held in memory.
    func companyID(ofContact id: Contact.ID) async -> String? {
        for source in [allCompanies, jobs, Array(detachedCompanies.values), searchResults] {
            if let company = source.first(where: { $0.contacts.contains { $0.id == id } }) { return company.id }
        }
        return try? await SupabaseAPI.companyID(ofContact: id)
    }

    /// Load a specific company by id from Supabase if it isn't already in memory.
    @discardableResult
    func loadCompanyIfNeeded(id: String) async -> Job? {
        if let existing = company(id: id) { return existing }
        let fetched: Job
        if let held = warmed[id], held.fetched > .now.addingTimeInterval(-300) {
            fetched = held.company
        } else if let found = try? await SupabaseAPI.fetchCompany(id: id) {
            fetched = found
        } else {
            return nil
        }
        let company = Self.overlaying(latestSendByContact, onto: fetched)
        detachedCompanies[id] = company
        return company
    }

    /// The companies with these ids, by name, the ones not in memory fetched
    /// together. Ones that can't be are left out.
    func loadCompanies(_ ids: Set<String>) async -> [Job] {
        let missing = ids.filter { company(id: $0) == nil }
        let fetched = await Self.refetch(missing) ?? [:]
        if !fetched.isEmpty {
            let byContact = latestSendByContact
            detachedCompanies.merge(fetched.mapValues { Self.overlaying(byContact, onto: $0) }) { _, new in new }
        }
        return ids.compactMap(company(id:)).sortedByName()
    }

    /// A company has come on screen in the list: have it ready to open. The
    /// ones there as the scrolling stops are fetched together.
    func warm(_ id: String) {
        guard warmed[id] == nil, company(id: id) == nil else { return }
        warming.removeAll { $0 == id }
        warming = warming.suffix(19) + [id]
        warmTask?.cancel()
        warmTask = Task {
            guard await Task.debounce(.milliseconds(200)) else { return }
            let ids = Set(warming)
            warming = []
            let generation = warmGeneration
            // Apart from this task, which the next one to come on screen ends.
            Task {
                guard let found = try? await SupabaseAPI.companies(ids: ids), warmGeneration == generation else { return }
                if warmed.count > 200 { warmed = [:] }
                for company in found { warmed[company.id] = (company, .now) }
            }
        }
    }

    /// Something changed: what was fetched ahead may be out of date.
    private func dropWarm() {
        warmGeneration &+= 1
        warmed = [:]
    }

    /// What a company is called, as soon as the list knows it.
    func companyName(id: String) -> String? {
        company(id: id)?.company ?? catalog.first { $0.id == id }?.name
    }

    /// Every company with people on file whose name `search` finds, A to Z, the
    /// first `limit` of them: what a search shows while the server looks.
    func catalog(matching search: SearchQuery, limit: Int = SupabaseAPI.defaultPageSize) -> [CatalogEntry] {
        let entries = catalog
        let text = catalogText ?? entries.map(\.name.searchFolded)
        catalogText = text
        return Array(zip(entries, text).lazy.filter { search.matches(folded: $1) }.map(\.0).prefix(limit))
    }

    /// Search the full catalog on Supabase for companies matching `query` (by name,
    /// sector, or another name), and the companies of the contacts it matches
    /// here, overlaying user send state onto any returned items.
    ///
    /// Meant to be driven from `.task(id: query)`: typing cancels the previous
    /// call, and the short sleep up front debounces keystrokes so only a pause
    /// in typing reaches the server.
    func searchCompanies(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration &+= 1
        let generation = searchGeneration
        guard !trimmed.isEmpty else {
            searchQuery = ""
            searchResults = []
            isSearchingServer = false
            return
        }

        isSearchingServer = true
        // A newer search keeps the spinner; one cancelled because the search
        // went away (the screen closed) must not leave it spinning.
        defer { if searchGeneration == generation { isSearchingServer = false } }
        guard await Task.debounce(.milliseconds(150)) else { return }

        do {
            var results = try await serverSearch(trimmed)
            guard !Task.isCancelled else { return }
            overlaySends(latestSendByContact, into: &results)
            searchQuery = trimmed
            searchResults = results
        } catch {
            // A failed search leaves the in-memory matches on screen; it isn't
            // worth an alert over a keystroke.
        }
    }

    /// Companies matching `query` by their own fields or a contact's, for a
    /// picker: the main list's search is left as it is.
    func companiesMatching(_ query: String) async throws -> [Job] {
        try await serverSearch(query)
    }

    /// The server's matches by the company's own fields, and the companies of
    /// the contacts matched here. The two run at once: the server answers by
    /// name while the phone checks the contacts, instead of the name search
    /// waiting on the whole directory first.
    private func serverSearch(_ query: String) async throws -> [Job] {
        async let byFields = SupabaseAPI.searchCompanies(query: query)
        let matched = await companyIDs(withContactsMatching: query)
        var results = try await byFields
        let missing = matched.subtracting(results.map(\.id))
        guard !missing.isEmpty else { return results }
        results += try await SupabaseAPI.companies(ids: Set(missing.sorted().prefix(SupabaseAPI.defaultPageSize)))
        return results.sortedByName()
    }

    /// Fetch and fold the contact directory ahead of a search — called when a
    /// search field opens, so the first letter typed doesn't wait on it.
    func prepareSearch() {
        Task { _ = try? await directorySearchIndex() }
    }

    /// Whether the company is one of this user's favourites.
    func isTracked(_ id: String) -> Bool {
        trackedIDs.contains(id)
    }


    // MARK: - Loading

    /// Load the user's tracked companies and the full catalog (both with contacts
    /// + sent state), plus the Activity feed.
    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            try await reloadAll()
            lastLoadFailed = false
        } catch {
            if !error.isCancellation { lastLoadFailed = true }
            report(error)
        }
        isLoading = false
    }

    /// Ask Gmail what came back, then reload only if it found something.
    ///
    /// The reload is conditional because a sync that turns up nothing new has
    /// nothing to show, and refetching the whole catalog would flash every screen
    /// for no reason.
    ///
    /// The same check names the people mailed who have no name on file: the
    /// name they signed a reply with, or what the account's own mail calls
    /// them ("Aryan Kadian <kdaryan@acme.com>"), is saved to their contact.
    ///
    /// `reloadingFirst` reloads everything before reading Gmail, for a check
    /// someone asked for. The reload and the fetch of who has no name are part
    /// of the check, so it shows as running from the tap.
    func syncReplies(using sync: ReplySync, forceFullCheck: Bool = false, reloadingFirst: Bool = false) async {
        var unnamed: [Contact] = []
        let outcome = await sync.run(forceFullCheck: forceFullCheck) {
            if reloadingFirst { await load() }
            // Older sends' addresses come from the feed.
            await activityTask?.value
            unnamed = await mailedContactsWithoutNames()
            return ReplySync.Inputs(sends: sends,
                                    emailByContact: emailByContact,
                                    excludingContactIDs: Set(knownCompanies.flatMap(\.invalidContacts).map(\.id)),
                                    lookingUpNames: unnamed.map(\.email),
                                    people: peopleByContact)
        }
        // Deliberately `reloadSendsOnly()`: re-fetching the entire companies catalog
        // is unnecessary when only per-user sent/reply records have changed.
        if outcome.changedAnything {
            do {
                try await reloadSendsOnly()
            } catch {
                report(error)
            }
        }
        // Run after the reload, so a reply found just now can name them too.
        if await nameFromMail(unnamed) > 0 {
            do {
                try await reloadAll()
            } catch {
                report(error)
            }
        }
    }

    /// The send history again, after a check run with the app closed
    /// recorded replies in it (`ReplySync.hasUnloadedChanges`).
    func reloadSends() async {
        do {
            try await reloadSendsOnly()
        } catch {
            report(error)
        }
    }

    /// Look for bounces to a batch's mail while it's still sending, from
    /// `since` (when the run began). Quiet: see `ReplySync.checkBouncesWhileSending`.
    func checkBouncesWhileSending(using sync: ReplySync, since: Date) async -> Int {
        // The run's mails were just recorded, and the feed that knows their
        // addresses is rebuilt after each few: until it's done, a notice for
        // someone at a company not on screen would match no one.
        var awaited: Task<Void, Never>?
        while isLoadingActivity, let task = activityTask, task != awaited {
            awaited = task
            await task.value
        }
        return await sync.checkBouncesWhileSending(sends: sends, emailByContact: emailByContact, since: since)
    }

    /// The contacts this account has mailed whose name field gives no name:
    /// empty, or the mailbox copied over. Fetched by id, since a mailed
    /// contact's company may not be loaded.
    private func mailedContactsWithoutNames() async -> [Contact] {
        func isUnnamed(_ contact: Contact) -> Bool {
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return contact.isMailable && (name.isEmpty || RecipientName.isMailboxCopy(name, of: contact.email))
        }
        // The feed knows nearly everyone's name already: only the rest are fetched.
        let named = Set(activity.lazy.map(\.contact).filter { !isUnnamed($0) }.map(\.id))
        let ids = Set(sends.map(\.contactID)).subtracting(named).sorted()
        guard !ids.isEmpty, let contacts = try? await SupabaseAPI.fetchContacts(ids: ids) else { return [] }
        return contacts.filter(isUnnamed)
    }

    /// Save a name to each of `contacts` that their own reply or this account's
    /// mail gives them. Returns how many were named. Only this account's own
    /// contacts are written; an imported one is its owner's to change.
    private func nameFromMail(_ contacts: [Contact]) async -> Int {
        var replyFrom: [Contact.ID: String] = [:]
        for send in sends where send.replyFrom != nil && replyFrom[send.contactID] == nil {
            replyFrom[send.contactID] = send.replyFrom
        }
        var named: [Contact] = []
        for contact in contacts where contact.isOwned {
            let entries = [replyFrom[contact.id], MailboxNames.shared.entry(for: contact.email)].compactMap { $0 }
            guard let name = entries.lazy.compactMap({ RecipientName.fullName(in: $0, for: contact.email) }).first
            else { continue }
            var renamed = contact
            renamed.name = name
            do {
                try await SupabaseAPI.updateContact(renamed)
                named.append(renamed)
            } catch {
                continue  // tried again on the next check
            }
        }
        fileInDirectory(named)
        return named.count
    }

    /// Check every recent mail for a bounce (`ReplySync.checkBounces`).
    func checkBounces(using sync: ReplySync) async {
        await sync.checkBounces {
            // Older sends' addresses come from the feed.
            await activityTask?.value
            return ReplySync.Inputs(sends: sends, emailByContact: emailByContact,
                                    excludingContactIDs: Set(knownCompanies.flatMap(\.invalidContacts).map(\.id)))
        }
    }

    /// Look for one sent mail's bounce now (`ReplySync.checkBounce`).
    func checkBounce(sendID: String, using sync: ReplySync) async -> ReplySync.BounceCheck {
        guard let send = sends.first(where: { $0.id == sendID }),
              let address = emailByContact[send.contactID] else {
            return .failed("This mail isn't in your send history, so there's nothing to check it against.")
        }
        return await sync.checkBounce(of: send, address: address, sends: sends, emailByContact: emailByContact)
    }

    // MARK: - Favouriting (syncs per account)

    /// Favourite a company. Optimistic: it appears among the favourites
    /// immediately (reusing the full catalog row we already have), with the
    /// server write fired in the background.
    func track(companyID: String) {
        guard let email = userEmail else { return }
        guard !isTracked(companyID) else { return }
        mutateTracked { if !$0.contains(companyID) { $0.append(companyID) } }
        if let company = company(id: companyID) {
            insertSorted(company)
        }
        pushTracked(add: true, companyID: companyID, email: email)
    }

    /// Unfavourite a company. Instant + background push; the shared catalog (and
    /// anyone else's favourites) is untouched.
    func untrack(companyID: String) {
        guard let email = userEmail else { return }
        mutateTracked { $0.removeAll { $0 == companyID } }
        jobs.removeAll { $0.id == companyID }
        pushTracked(add: false, companyID: companyID, email: email)
    }

    /// Favourite several companies at once.
    func trackCompanies(_ ids: [String]) {
        for id in ids { track(companyID: id) }
    }

    /// Favourite a company again after it was just removed — powers Undo.
    func restoreJob(_ job: Job) {
        guard let email = userEmail else { return }
        mutateTracked { if !$0.contains(job.id) { $0.append(job.id) } }
        pushTracked(add: true, companyID: job.id, email: email)
        insertSorted(job)
    }

    /// Insert a job keeping the favourites in alphabetical order.
    private func insertSorted(_ job: Job) {
        guard !isTracked(job.id) else { return }
        jobs = (jobs + [job]).sortedByName()
    }

    // MARK: - Catalog mutations (shared, upstream — change the DB for everyone)

    /// Create a company with everything the form was given.
    func createCompany(_ details: CompanyDetails) async {
        let details = details.trimmed
        guard !details.name.isEmpty else { return }
        let id: String
        do {
            id = try await SupabaseAPI.addCompany(details)
        } catch {
            report(error)
            return
        }
        if !details.links.isEmpty { await writeCompanyLinks(companyID: id, links: details.links) }
        await showNewCompany(id)
        warnIfDomainsDropped(details.domains)
        warnIfFresherDetailsDropped(details, previous: nil)
    }

    /// Show a company just created. It belongs in the sorted catalog, which only
    /// a reload can place, so that follows behind.
    private func showNewCompany(_ id: String) async {
        await loadCompanyIfNeeded(id: id)
        Task { await reloadQuietly() }
    }

    /// Save a catalog company's details (upstream, for everyone), with a short
    /// window to undo it. The new details show at once.
    func updateCompany(id: String, details: CompanyDetails) async {
        let details = details.trimmed
        guard !details.name.isEmpty else { return }
        let previous = company(id: id)
        // The links go to the vault, the rest to the catalog: each is written
        // only when it changed. Links never loaded were never editable.
        let previousLinks = companyLinks[id]?.links
        let linksChanged = previousLinks.map { details.links != $0.normalized } ?? false
        var catalog = details
        catalog.links = KeyRing.CompanyLinks()
        let catalogChanged = previous.map { catalog != $0.details.trimmed } ?? true

        var undoesCatalog = false
        if catalogChanged || !linksChanged {
            guard await saveCompany(id: id, details: catalog, sending: previous) else { return }
            if catalog.domains != previous?.domains { warnIfDomainsDropped(catalog.domains) }
            warnIfFresherDetailsDropped(catalog, previous: previous)
            undoesCatalog = previous != nil
        }
        var undoesLinks: KeyRing.CompanyLinks?
        if linksChanged, let previousLinks, await writeCompanyLinks(companyID: id, links: details.links) {
            undoesLinks = previousLinks
        }
        // Only a write that landed has anything to undo.
        guard undoesCatalog || undoesLinks != nil else { return }
        UndoCoordinator.shared.stage(message: "Company details updated") { [weak self] in
            if undoesCatalog, let previous {
                // Restored as it was — including where its links came from.
                await self?.saveCompany(id: id, details: previous.details, sending: nil, restoringLinksOf: previous)
            }
            if let undoesLinks { await self?.writeCompanyLinks(companyID: id, links: undoesLinks) }
        }
    }

    /// Fetch a company's links. Quiet on failure, like its sources: the
    /// screen leaves them out.
    func loadCompanyLinks(companyID: String) async {
        guard !KeyRing.shared.readableVaults.isEmpty else { return }
        if let found = try? await SupabaseAPI.fetchCompanyLinks(companyID: companyID) {
            companyLinks[companyID] = found
        }
    }

    /// Show `links` on the company now and seal them into this account's own
    /// vault, putting back what was shown if the write fails.
    @discardableResult
    private func writeCompanyLinks(companyID: String, links: KeyRing.CompanyLinks) async -> Bool {
        let before = companyLinks[companyID]
        companyLinks[companyID] = SupabaseAPI.CompanyLinksOnFile(links: links, ownRowID: before?.ownRowID,
                                                                 hasImported: before?.hasImported == true)
        do {
            // Cleared over an imported vault's links: an empty row of its own
            // keeps them from coming back.
            let rowID = try await SupabaseAPI.saveCompanyLinks(companyID: companyID, links: links,
                                                               rowID: before?.ownRowID,
                                                               keepEmpty: before?.hasImported == true)
            companyLinks[companyID]?.ownRowID = rowID
            return true
        } catch {
            companyLinks[companyID] = before
            report(error)
            return false
        }
    }

    /// Show `details` on the company now, write them, and put the company back as
    /// it was if the database refuses. A rename moves the company in the sorted
    /// lists, which only a reload can do; anything else needs just this company
    /// fetched again, for what the server worked out itself.
    ///
    /// - Parameter sending: what `SupabaseAPI.updateCompany` compares against to
    ///   mark edited links as edited. An undo sends nil and restores the links'
    ///   sources itself. Rolling back always uses the copy on screen.
    @discardableResult
    private func saveCompany(id: String, details: CompanyDetails, sending previous: Job?,
                             restoringLinksOf original: Job? = nil) async -> Bool {
        let shownBefore = company(id: id)
        let oldName = shownBefore?.company
        if var shown = shownBefore {
            shown.apply(details)
            replaceCompany(shown)
        }
        do {
            try await SupabaseAPI.updateCompany(id: id, details: details, previous: previous)
            if let original {
                try await SupabaseAPI.restoreLinkSources(id: id, website: original.websiteSource,
                                                         careers: original.careersSource)
            }
        } catch {
            if let shownBefore { replaceCompany(shownBefore) }
            report(error)
            return false
        }
        if let oldName, oldName != details.name {
            onRename?(oldName, details.name)
            Task { await reloadQuietly() }
        } else {
            await refreshCompanies([id])
        }
        return true
    }

    /// Fresher details that couldn't be stored (the database predates their
    /// columns) are a partial save, and say so.
    private func warnIfFresherDetailsDropped(_ details: CompanyDetails, previous: Job?) {
        guard SupabaseAPI.fresherColumnsMissing, details.hasFresherDetails || previous?.details.hasFresherDetails == true
        else { return }
        errorMessage = "The company was saved, but its links, logo and fresher-hiring details weren't: the database needs a one-time update first. Run the fresher-hiring migration from the README in the Supabase SQL editor."
    }

    /// A company saved without the domains it was given (the database predates
    /// the column) is a partial save, and has to say so — the form closed as if
    /// everything had landed.
    private func warnIfDomainsDropped(_ domains: [String]) {
        guard !domains.isEmpty, SupabaseAPI.domainsColumnMissing else { return }
        errorMessage = "The company was saved, but its mail domains weren't: the database needs a one-time update first. Run the “companies.domains” migration from the README in the Supabase SQL editor."
    }

    /// Delete catalog companies (upstream, for everyone) in one request. They leave
    /// every list at once; the reload after reconciles the favourites and the
    /// filter counts against the server.
    ///
    /// A company holding contacts this account doesn't own — someone else's,
    /// imported or private — isn't deleted: they'd go with it.
    func deleteCompanies(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        do {
            guard let own = KeyRing.shared.ownVaultID else { throw VaultError.notSetUp }
            let others = try await VaultAPI.count("recruiters", [
                URLQueryItem(name: "company_id", value: "in.(\(ids.joined(separator: ",")))"),
                URLQueryItem(name: "or", value: "(vault_id.is.null,vault_id.neq.\(own))")
            ])
            guard others == 0 else { throw VaultError.othersContacts }
        } catch {
            report(error)
            return
        }
        removeCompanies(Set(ids))
        do {
            try await SupabaseAPI.deleteCompanies(ids: ids)
        } catch {
            report(error)
        }
        await reloadQuietly()
    }

    /// Every company already on file for a mail domain, with this user's sent
    /// state overlaid — what the contact form suggests while an address is typed.
    func companies(forDomain domain: String) async throws -> [Job] {
        var found = try await SupabaseAPI.companies(forDomain: domain,
                                                    contactCompanyIDs: await companyIDs(withContactsAt: domain))
        overlaySends(latestSendByContact, into: &found)
        return found.sortedByName()
    }

    // MARK: - Contact mutations

    /// Where a new contact goes: a company already in the catalog, or a new one
    /// created for them in the same step.
    enum ContactDestination {
        case existing(Job)
        case new(name: String)
    }

    /// Add a contact, and teach the catalog their mail domain.
    ///
    /// A work address the company doesn't list yet is added to its domains —
    /// unless another company already uses it, which is a question for the
    /// person (the form shows it), not something to settle silently. That's how
    /// the domain list fills in on its own, and why a later contact at the same
    /// domain gets pointed at the right company instead of starting a duplicate.
    ///
    /// The new contact needs the id the database gives it, so it can't be shown
    /// before the write lands; once it has, only that company is fetched again.
    func addContact(_ contact: Contact, to destination: ContactDestination) async {
        let domain = MailDomain.work(fromEmail: contact.email)
        do {
            switch destination {
            case .existing(let job):
                // The database can't see addresses any more, so it can't refuse
                // a second copy of one; this account's view of the company can.
                let address = contact.email.lowercased()
                if !address.isEmpty, let held = try await SupabaseAPI.fetchCompany(id: job.id)?.contacts,
                   held.contains(where: { $0.email.lowercased() == address }) {
                    throw SupabaseError.duplicateContact
                }
                let id = try await SupabaseAPI.addContact(companyID: job.id, contact: contact)
                fileInDirectory(contact, id: id, companyID: job.id)
                await refreshCompanies([job.id])
                if let domain, !job.domains.contains(domain) {
                    let owners = try await SupabaseAPI.companies(forDomain: domain,
                                                                 contactCompanyIDs: await companyIDs(withContactsAt: domain))
                    if owners.allSatisfy({ $0.id == job.id }) {
                        try await SupabaseAPI.setDomains(companyID: job.id, domains: job.domains + [domain])
                        if !SupabaseAPI.domainsColumnMissing {
                            forHeld(where: { $0.id == job.id }) { if !$0.domains.contains(domain) { $0.domains.append(domain) } }
                        }
                    }
                }
            case .new(let name):
                let id = try await SupabaseAPI.addCompany(name: name, sector: nil,
                                                          domains: domain.map { [$0] } ?? [])
                let contactID = try await SupabaseAPI.addContact(companyID: id, contact: contact)
                fileInDirectory(contact, id: contactID, companyID: id)
                await showNewCompany(id)
            }
        } catch {
            report(error)
        }
    }

    /// Save an edited contact upstream, with a short window to undo it.
    func updateContact(_ contact: Contact) async {
        let previous = self.contact(id: contact.id)
        // Whose it is comes from the contact as held, not from the edit.
        var contact = contact
        contact.vaultID = previous?.vaultID ?? contact.vaultID
        guard contact.isOwned else {
            report(VaultError.notOwner)
            return
        }
        let saved = await saveContact(contact, replacing: previous)
        guard saved, let previous else { return }
        UndoCoordinator.shared.stage(message: "Contact details updated") { [weak self] in
            await self?.saveContact(previous, replacing: contact)
        }
    }

    /// Show `contact` everywhere it's held, write it, and put `previous` back if
    /// the database refuses.
    @discardableResult
    private func saveContact(_ contact: Contact, replacing previous: Contact?) async -> Bool {
        changeContacts([contact.id]) { $0.takeDetails(from: contact) }
        do {
            try await SupabaseAPI.updateContact(contact)
            fileInDirectory([contact])
            dropWarm()
            return true
        } catch {
            if let previous { changeContacts([contact.id]) { $0.takeDetails(from: previous) } }
            report(error)
            return false
        }
    }

    /// Mark contacts valid or invalid in the shared catalog (upstream, for every
    /// user — a bounced address is bounced for everyone). Invalid ones can no
    /// longer be mailed, but they're kept, with their send
    /// history, so the company screen can still show who was ruled out and why.
    /// Fully reversible, which is why it's offered instead of deleting.
    ///
    /// Shown at once; the write follows in the background. Nothing is reloaded,
    /// because nothing else changed.
    @discardableResult
    func setValidity(_ ids: [Contact.ID], isValid: Bool) async -> Bool {
        guard !ids.isEmpty else { return false }
        let touched = Set(ids)
        let before = heldContacts(touched)
        changeContacts(touched) { $0.isValid = isValid }
        do {
            try await SupabaseAPI.setContactValidity(ids: ids, isValid: isValid)
            dropWarm()
            return true
        } catch {
            changeContacts(touched) { if let old = before[$0.id] { $0.isValid = old.isValid } }
            report(error)
            return false
        }
    }

    /// Delete a contact. Sent ones are kept as a record and can't be removed.
    func deleteContact(_ contact: Contact) async {
        await deleteContacts([contact])
    }

    /// Delete several contacts in one request, skipping any that have been
    /// mailed or that came with an import. They leave the screen at once; if
    /// the database refuses, the reload that follows brings them back.
    func deleteContacts(_ contacts: [Contact]) async {
        let ids = contacts.filter(\.isDeletable).map(\.id)
        guard !ids.isEmpty else { return }
        let doomed = Set(ids)
        removeContacts(doomed)
        changeDirectory { $0.removeAll { doomed.contains($0.contact.id) } }
        do {
            try await SupabaseAPI.deleteContacts(ids: ids)
            dropWarm()
        } catch {
            directory = nil
            report(error)
            await reloadQuietly()
        }
    }

    /// Append a send to this user's history for each contact. Does nothing
    /// when no Gmail is connected — you can't send without it.
    ///
    /// Deliberately not routed through `perform`: this is called by `MailQueue`
    /// every few mails of a background run, which can be minutes after the user
    /// left the send screen. Raising the app-wide "Saving…" block there would freeze
    /// whatever they'd moved on to, for a write they didn't ask for and aren't
    /// waiting on — the exact thing sending in the background is meant to avoid.
    ///
    /// - Returns: whether the sends were recorded. A reload that fails afterwards
    ///   doesn't count against it — recording them again would duplicate them.
    @discardableResult
    func markContactsSent(_ records: [Contact.ID: SentMail]) async -> Bool {
        guard !records.isEmpty, let email = userEmail else { return false }
        let recorded: [MailSend]
        do {
            recorded = try await SupabaseAPI.recordSends(userEmail: email, records: records, at: Date())
        } catch {
            report(error)
            return false
        }
        // Added to the history as it stands: reading all of it again came with
        // every few mails of a background run.
        if hasLoaded {
            add(recorded: recorded)
            return true
        }
        do {
            try await reloadSendsOnly()
        } catch {
            report(error)
        }
        return true
    }

    /// Put sends just recorded at the top of the history and the feed, and on
    /// the contacts they went to.
    private func add(recorded: [MailSend]) {
        justRecorded += recorded
        sends = recorded + sends
        let byContact = Dictionary(recorded.map { ($0.contactID, $0) }, uniquingKeysWith: { latest, _ in latest })
        forHeld(where: { $0.contacts.contains { byContact[$0.id] != nil } }) {
            $0 = Self.overlaying(byContact, onto: $0)
        }
        let held = heldInfo(Set(byContact.keys))
        // A feed being built was begun without these, and someone held nowhere
        // has to be fetched: it's built again, with them.
        guard !isLoadingActivity, held.count == byContact.count else { return rebuildActivity(from: sends, keepingFeed: true) }
        activity = recorded.compactMap { send in held[send.contactID].map { SupabaseAPI.entry(for: send, to: $0) } } + activity
    }

    // MARK: - Hiring sources (shared, upstream)

    /// Fetch a company's sources. Quiet on failure: the company screen still
    /// shows everything else, and says the sources couldn't be loaded.
    func loadSources(companyID: String) async {
        loadingSources.insert(companyID)
        defer { loadingSources.remove(companyID) }
        do {
            sources[companyID] = try await SupabaseAPI.fetchSources(companyID: companyID)
        } catch {
            if !error.isCancellation && sources[companyID] == nil { sources[companyID] = [] }
        }
    }

    /// Mark sources valid or invalid, for every user, with a short window to
    /// undo it. An invalid source stops counting toward the stated package. The
    /// switch shows at once.
    func setSourceValidity(_ changed: [CompanySource], isValid: Bool) async {
        let ids = changed.map(\.id)
        guard let companyID = changed.first?.companyID, !ids.isEmpty else { return }
        showSourceValidity(Set(ids), isValid, in: companyID)
        let saved = await performOnSources(companyID) {
            try await SupabaseAPI.setSourceValidity(ids: ids, isValid: isValid)
        }
        guard saved else { return }
        let noun = ids.count == 1 ? "Source" : "\(ids.count) sources"
        UndoCoordinator.shared.stage(message: "\(noun) marked \(isValid ? "valid" : "invalid")") { [weak self] in
            self?.showSourceValidity(Set(ids), !isValid, in: companyID)
            await self?.performOnSources(companyID) {
                try await SupabaseAPI.setSourceValidity(ids: ids, isValid: !isValid)
            }
        }
    }

    private func showSourceValidity(_ ids: Set<String>, _ isValid: Bool, in companyID: String) {
        guard var held = sources[companyID] else { return }
        for index in held.indices where ids.contains(held[index].id) { held[index].isValid = isValid }
        sources[companyID] = held
    }

    /// Add a source, or save an edited one. Returns whether it landed.
    @discardableResult
    func saveSource(_ source: CompanySource) async -> Bool {
        await performOnSources(source.companyID) {
            if source.id.isEmpty {
                try await SupabaseAPI.addSource(source)
            } else {
                try await SupabaseAPI.updateSource(source)
            }
        }
    }

    /// Delete sources for good. Marking one invalid is the reversible way.
    func deleteSources(_ doomed: [CompanySource]) async {
        guard let companyID = doomed.first?.companyID else { return }
        await performOnSources(companyID) {
            try await SupabaseAPI.deleteSources(ids: doomed.map(\.id))
        }
    }

    /// Run a write to one company's sources, then refetch just those — not the
    /// whole catalog, which a source never changes.
    @discardableResult
    private func performOnSources(_ companyID: String, _ operation: () async throws -> Void) async -> Bool {
        do {
            try await operation()
        } catch {
            report(error)
            await loadSources(companyID: companyID)  // puts back what was shown early
            return false
        }
        await loadSources(companyID: companyID)
        return true
    }

    // MARK: - Export

    /// Everything the database holds that this account can see, opened: the
    /// shared catalog (companies, hiring sources), the contacts of every vault
    /// it reads, and this account's own rows (sends, templates, profile,
    /// the favourites). Other people's sends and templates are theirs, and
    /// stay out; sealed fields are written out as plain text.
    func exportSnapshot() async throws -> DataExport {
        guard let email = userEmail else { throw ExportError.signedOut }
        let mine = [URLQueryItem(name: "user_email", value: "eq.\(email)")]
        // One table after another: an export is a few seconds once, and the
        // rows are raw JSON objects, which can't be handed between tasks.
        let companies = try await SupabaseAPI.fetchRows("companies", order: "name")
        let contacts = try await SupabaseAPI.fetchContactDirectory().map { entry -> [String: Any] in
            let contact = entry.contact
            return ["id": contact.id, "company_id": entry.companyID, "name": contact.name, "email": contact.email,
                    "position": contact.position, "phone": contact.phone ?? NSNull(),
                    "greeting_name": contact.greetingName ?? NSNull(),
                    "linkedin": contact.linkedIn ?? NSNull(), "location": contact.location ?? NSNull(),
                    "is_valid": contact.isValid,
                    "vault_id": contact.vaultID ?? NSNull(), "owned": contact.isOwned]
        }.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
        let sources = try await Self.optionalRows("company_sources", order: "id")
        let sends = try await SupabaseAPI.fetchRows("mail_sends", filters: mine, order: "sent_at.desc").map { row in
            var row = Self.unsealing(row, column: "sealed", context: (row["id"] as? String).map(Sealing.sendContext))
            row = Self.unsealing(row, column: "sealed_reply", context: (row["id"] as? String).map(Sealing.replyContext),
                                 renaming: ["from": "reply_from", "snippet": "reply_snippet"])
            return row
        }
        let templates = try await SupabaseAPI.fetchRows("templates", filters: mine, order: "name").map {
            Self.unsealing($0, column: "sealed", context: ($0["id"] as? String).map(Sealing.templateContext))
        }
        let profile = try await SupabaseAPI.fetchRows("profiles", filters: [URLQueryItem(name: "email", value: "eq.\(email)")],
                                                      order: "email").map {
            Self.unsealing($0, column: "sealed", context: Sealing.profileContext(email: email))
        }
        let tracked = try await SupabaseAPI.fetchRows("tracked_companies", filters: mine, order: "company_id")
        return DataExport(account: email, exportedAt: Date(), companies: companies, contacts: contacts,
                          sources: sources, sends: sends, templates: templates, profile: profile,
                          tracked: tracked)
    }

    /// `row` with its sealed `column` opened under the account key and spread
    /// back into plain columns (`renaming` maps a sealed field to its column).
    /// One that won't open is left out rather than exported as cipher text.
    private static func unsealing(_ row: [String: Any], column: String, context: String?,
                                  renaming: [String: String] = [:]) -> [String: Any] {
        var row = row
        guard let sealed = row[column] as? String, let context, let key = KeyRing.shared.accountKey,
              let data = try? Sealing.open(sealed, with: key, context: context),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            row.removeValue(forKey: column)
            return row
        }
        for (field, value) in fields { row[renaming[field] ?? field] = value }
        row.removeValue(forKey: column)
        return row
    }

    /// A table that may not exist yet (its migration pending) reads as empty.
    private static func optionalRows(_ path: String, order: String) async throws -> [[String: Any]] {
        do {
            return try await SupabaseAPI.fetchRows(path, order: order)
        } catch SupabaseError.schemaOutOfDate {
            return []
        }
    }

    // MARK: - Helpers

    /// Fetch this user's tracked companies and the full catalog, overlay their
    /// sent records, and rebuild the Activity feed.
    private func reloadAll() async throws {
        guard let email = userEmail else {
            directory = nil
            jobs = []; allCompanies = []; detachedCompanies = [:]; searchResults = []
            activity = []; sends = []; sources = [:]; companyLinks = [:]; scopeCounts = [:]; catalogScope = .all
            companyOffset = 0; hasMoreCompanies = true; scopePages = [:]
            catalogTask?.cancel(); catalog = []
            hasLoaded = false
            return
        }

        // One-time per account: lift any pre-sync, on-device selection up to the
        // server so it isn't lost now that the server owns the favourites.
        if !hasMigrated(email) {
            let serverIDs = Set(try await SupabaseAPI.fetchTrackedIDs(userEmail: email))
            for id in (trackedByEmail[email] ?? []) where !serverIDs.contains(id) {
                try await SupabaseAPI.addTracked(userEmail: email, companyID: id)
            }
            markMigrated(email)
        }

        // Every read below is independent of the others, so they're all in
        // flight at once: a reload — which every write in the app ends with,
        // behind the "Saving…" veil — costs the slowest request rather than the
        // sum of six or more round trips.
        //
        // The catalog refetches as many rows as were already paged in, not just
        // the first page. Collapsing the list back to page one would yank the
        // user out of wherever they'd scrolled — and drop the company they were
        // editing out of memory.
        let pageLimit = max(companyOffset, SupabaseAPI.defaultPageSize)
        let query = searchQuery
        let previousSearch = searchResults
        async let tracked = SupabaseAPI.fetchTrackedCompanies(userEmail: email)
        let scope = catalogScope
        async let catalog = SupabaseAPI.fetchAllCompanies(limit: pageLimit, offset: 0, scope: scope)
        async let counts = Self.countScopes()
        // The first time, the list waits for its index: turning up later, it
        // would swap the scroll bar for the letters under the user's eyes.
        let needsIndex = self.catalog.isEmpty
        async let index = needsIndex ? try? SupabaseAPI.fetchCatalogIndex() : nil
        async let history = SupabaseAPI.fetchSends(userEmail: email, limit: 0)
        let detachedIDs = Set(detachedCompanies.keys)
        async let detached = Self.refetch(detachedIDs)
        async let search: [Job] = query.isEmpty
            ? [] : ((try? await SupabaseAPI.searchCompanies(query: query,
                                                             contactCompanyIDs: await companyIDs(withContactsMatching: query)))
                    ?? previousSearch)

        let companies = try await tracked
        let all = try await catalog
        let sends = try await history
        // Detached companies the catalog pages now cover are dropped from the
        // side table; one that didn't come back was deleted (e.g. merged away).
        let catalogIDs = Set(all.map(\.id))
        let refreshedDetached = await detached
        let refreshedSearch = await search
        let refreshedCounts = await counts
        let firstIndex: [CatalogEntry]? = if let rows = await index { await Self.list(rows, sends: sends) } else { nil }

        // Server is the source of truth for membership; mirror it into the cache.
        trackedByEmail[email] = companies.map(\.id)
        trackedFile.save(trackedByEmail)
        companyOffset = all.count
        hasMoreCompanies = all.count == pageLimit

        // Assign everything together at the end, so no screen ever renders a
        // half-reloaded mix of new companies and old sent state.
        dropWarm()
        jobs = companies
        allCompanies = all
        // One opened meanwhile isn't among those fetched again: it stays.
        if let refreshedDetached {
            for id in detachedIDs { detachedCompanies[id] = refreshedDetached[id] }
        }
        for id in catalogIDs { detachedCompanies[id] = nil }
        // Another search may have been made meanwhile.
        if searchQuery == query { searchResults = refreshedSearch }
        if !refreshedCounts.isEmpty { scopeCounts = refreshedCounts }
        apply(sends: sends)
        if let firstIndex {
            self.catalog = firstIndex
        }
        rebuildActivity(from: self.sends)
        lastLoadFailed = false
        hasLoaded = true
        warmScopes()
        if firstIndex == nil { refreshCatalog() }
    }

    /// The index in the list's order, sorted off the main thread.
    nonisolated private static func list(_ rows: [CatalogRow], sends: [MailSend]) async -> [CatalogEntry] {
        await Task.detached(priority: .userInitiated) {
            // Each contact's latest send is its first: they come newest first.
            let latest = Dictionary(sends.map { ($0.contactID, $0) }, uniquingKeysWith: { latest, _ in latest })
            return CatalogEntry.list(rows, replied: Set(latest.filter { $0.value.hasReplied }.keys))
        }.value
    }

    /// Fetch the A–Z index again in the background. Best-effort: a failed
    /// fetch leaves the last one showing.
    private func refreshCatalog() {
        catalogTask?.cancel()
        let sends = sends
        catalogTask = Task {
            guard let rows = try? await SupabaseAPI.fetchCatalogIndex() else { return }
            let entries = await Self.list(rows, sends: sends)
            guard !Task.isCancelled else { return }
            if catalog != entries { catalog = entries }
        }
    }

    /// Fetch the first page of every scope not yet held, in the background, so
    /// the chips switch instantly. Best-effort: a scope that fails just loads
    /// when tapped.
    private func warmScopes() {
        let missing = CatalogScope.allCases.filter { $0 != catalogScope && scopePages[$0] == nil }
        guard !missing.isEmpty, !SupabaseAPI.fresherColumnsMissing else { return }
        Task {
            await withTaskGroup(of: (CatalogScope, [Job]?).self) { group in
                for scope in missing {
                    group.addTask {
                        (scope, try? await SupabaseAPI.fetchAllCompanies(limit: SupabaseAPI.defaultPageSize,
                                                                         offset: 0, scope: scope))
                    }
                }
                for await case let (scope, page?) in group where scopePages[scope] == nil {
                    scopePages[scope] = CatalogPage(companies: page, offset: page.count,
                                                    hasMore: page.count == SupabaseAPI.defaultPageSize)
                }
            }
        }
    }

    /// Every scope's count, all at once. Empty when the database has no
    /// fresher columns yet, or the counts fail — the chips just go without.
    private static func countScopes() async -> [CatalogScope: Int] {
        await withTaskGroup(of: (CatalogScope, Int?).self) { group in
            for scope in CatalogScope.allCases {
                group.addTask { (scope, try? await SupabaseAPI.countCompanies(scope: scope)) }
            }
            var counts: [CatalogScope: Int] = [:]
            for await case let (scope, count?) in group { counts[scope] = count }
            return counts
        }
    }

    /// List another slice of the catalog. The pages loaded so far belong to the
    /// old scope, so the list starts again from the top of the new one.
    ///
    /// A scope seen before (or warmed in the background) shows at once and is
    /// refreshed behind the scenes; one not held yet clears the list, so the
    /// screen shows its spinner rather than the old scope's rows under the new
    /// name.
    func setScope(_ scope: CatalogScope) async {
        guard scope != catalogScope else { return }
        scopePages[catalogScope] = CatalogPage(companies: allCompanies, offset: companyOffset,
                                               hasMore: hasMoreCompanies)
        catalogScope = scope
        let held = scopePages[scope]
        if var held {
            overlaySends(latestSendByContact, into: &held.companies)
            allCompanies = held.companies
            companyOffset = held.offset
            hasMoreCompanies = held.hasMore
            // The list is on screen already: nothing for a spinner to wait on.
            if scopeLoad != nil {
                scopeLoad = nil
                isLoadingMoreCompanies = false
            }
        } else {
            allCompanies = []
            companyOffset = 0
            hasMoreCompanies = true
            isLoadingMoreCompanies = true
        }
        let load = held == nil ? UUID() : nil
        if let load { scopeLoad = load }
        defer {
            if let load, scopeLoad == load {
                scopeLoad = nil
                isLoadingMoreCompanies = false
            }
        }
        do {
            let limit = max(held?.offset ?? 0, SupabaseAPI.defaultPageSize)
            var page = try await SupabaseAPI.fetchAllCompanies(limit: limit, offset: 0, scope: scope)
            // A quicker tap on another chip already replaced this one.
            guard scope == catalogScope else { return }
            overlaySends(latestSendByContact, into: &page)
            allCompanies = page
            companyOffset = page.count
            hasMoreCompanies = page.count == limit
        } catch {
            guard scope == catalogScope, held == nil else { return }
            allCompanies = []
            companyOffset = 0
            hasMoreCompanies = false
            if case SupabaseError.schemaOutOfDate = error {
                errorMessage = "Filtering by fresher hiring needs a one-time database update. Run the fresher-hiring migration from the README in the Supabase SQL editor."
            } else {
                report(error)
            }
        }
    }

    /// Refresh only sent records and reply state, without re-downloading the entire
    /// shared companies catalog from Supabase.
    private func reloadSendsOnly() async throws {
        guard let email = userEmail else { return }
        let sends = try await SupabaseAPI.fetchSends(userEmail: email, limit: 0)
        apply(sends: sends)
        rebuildActivity(from: self.sends, keepingFeed: true)
    }

    /// The feed's mails that `search` finds, newest first.
    func activity(matching search: SearchQuery) -> [ActivityEntry] {
        let entries = activity
        let text = activityText ?? entries.map { entry in
            SearchQuery.haystack([entry.company, entry.contact.name, entry.contact.email,
                                  entry.contact.position, entry.contact.sentSubject])
        }
        activityText = text
        return zip(entries, text).compactMap { search.matches(folded: $1) ? $0 : nil }
    }

    /// Build the Activity feed from the send history in the background. A newer
    /// build replaces one still running, and a failed one leaves the feed as it was.
    ///
    /// - Parameter keepingFeed: when only sends changed, so the people already in
    ///   the feed needn't be fetched again either.
    private func rebuildActivity(from sends: [MailSend], keepingFeed: Bool = false) {
        activityTask?.cancel()
        isLoadingActivity = true
        // Contacts already in memory aren't fetched again.
        var held: [String: SupabaseAPI.HeldContact] = [:]
        for source in [jobs, allCompanies, Array(detachedCompanies.values)] {
            for company in source {
                for contact in company.contacts where held[contact.id] == nil {
                    held[contact.id] = SupabaseAPI.HeldContact(contact, company: company.company)
                }
            }
        }
        if keepingFeed {
            for entry in activity where held[entry.contact.id] == nil {
                held[entry.contact.id] = SupabaseAPI.HeldContact(entry.contact, company: entry.company)
            }
        }
        activityTask = Task { [weak self, held] in
            let entries = try? await SupabaseAPI.fetchActivity(sends: sends, held: held)
            guard !Task.isCancelled, let self else { return }
            // Activity is built from the send history (not the tracked list), so
            // unfavouriting a company leaves its sent records here untouched, and
            // every send — including repeats to the same contact — is its own row.
            if let entries { self.activity = entries }
            self.isLoadingActivity = false
        }
    }

    /// What the feed shows of each of these contacts held in memory.
    private func heldInfo(_ ids: Set<Contact.ID>) -> [Contact.ID: SupabaseAPI.HeldContact] {
        var found: [Contact.ID: SupabaseAPI.HeldContact] = [:]
        for source in [jobs, allCompanies, Array(detachedCompanies.values)] {
            for company in source {
                for contact in company.contacts where ids.contains(contact.id) && found[contact.id] == nil {
                    found[contact.id] = SupabaseAPI.HeldContact(contact, company: company.company)
                }
            }
        }
        for entry in activity where ids.contains(entry.contact.id) && found[entry.contact.id] == nil {
            found[entry.contact.id] = SupabaseAPI.HeldContact(entry.contact, company: entry.company)
        }
        return found
    }

    /// Fresh copies of companies held outside the catalog pages, fetched
    /// together. Ones that no longer exist are left out; nil when they couldn't
    /// be fetched.
    private static func refetch(_ ids: Set<String>) async -> [String: Job]? {
        guard let found = try? await SupabaseAPI.companies(ids: ids) else { return nil }
        return Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Install a fresh send history: overlay it onto every company held in
    /// memory.
    private func apply(sends: [MailSend]) {
        justRecorded.removeAll { ($0.sentAt ?? .distantPast) < .now.addingTimeInterval(-120) }
        if justRecorded.isEmpty {
            self.sends = sends
        } else {
            let known = Set(sends.map(\.id))
            self.sends = justRecorded.filter { !known.contains($0.id) } + sends
        }
        let byContact = latestSendByContact
        overlaySends(byContact, into: &jobs)
        overlaySends(byContact, into: &allCompanies)
        overlaySends(byContact, into: &searchResults)
        detachedCompanies = detachedCompanies.mapValues { Self.overlaying(byContact, onto: $0) }
    }

    /// Look up, in the account's own mail, the tracked companies' contacts that
    /// have nothing better than an address to be greeted by. Each address is
    /// looked up once; what's found greets them from then on.
    func lookUpNames() async {
        let emails = jobs.flatMap(\.contacts).filter(\.needsNameLookup).map(\.email)
        await MailboxNames.shared.lookUp(emails, accepting: RecipientName.isPersonEntry)
    }

    // MARK: - Catalog paging

    /// Load the next page of the shared catalog.
    func loadMoreCompanies() async {
        guard !isLoadingMoreCompanies, hasMoreCompanies, !isLoading else { return }
        isLoadingMoreCompanies = true
        // A scope switch that started meanwhile owns the spinner now.
        defer { if scopeLoad == nil { isLoadingMoreCompanies = false } }

        do {
            let scope = catalogScope
            var page = try await SupabaseAPI.fetchAllCompanies(
                limit: SupabaseAPI.defaultPageSize,
                offset: companyOffset,
                scope: scope
            )
            // The scope changed while this page was on its way: it belongs to
            // a list that's gone.
            guard scope == catalogScope else { return }
            companyOffset += page.count
            hasMoreCompanies = page.count == SupabaseAPI.defaultPageSize
            guard !page.isEmpty else { return }

            overlaySends(latestSendByContact, into: &page)
            // Rows can shift across a page boundary when the catalog changes
            // between loads; never show one twice.
            let existingIDs = Set(allCompanies.map(\.id))
            allCompanies.append(contentsOf: page.filter { !existingIDs.contains($0.id) })
            for company in page { detachedCompanies[company.id] = nil }
        } catch {
            report(error)
        }
    }

    /// This user's latest send per contact. Sends come newest-first, so the first
    /// row per contact is their latest.
    private var latestSendByContact: [String: MailSend] {
        Dictionary(sends.map { ($0.contactID, $0) }, uniquingKeysWith: { latest, _ in latest })
    }

    /// Every company held in memory, each once: the catalog pages, then the favourites
    /// list, companies opened directly, and search hits.
    private var knownCompanies: [Job] {
        var seen = Set<String>()
        return (allCompanies + jobs + Array(detachedCompanies.values) + searchResults)
            .filter { seen.insert($0.id).inserted }
    }

    /// Overlay this user's per-contact sent state onto a set of companies.
    private func overlaySends(_ byContact: [String: MailSend], into companies: inout [Job]) {
        companies = companies.map { Self.overlaying(byContact, onto: $0) }
    }

    /// One company with this user's latest send to each of its contacts laid over it.
    private static func overlaying(_ byContact: [String: MailSend], onto company: Job) -> Job {
        var company = company
        for index in company.contacts.indices {
            guard let send = byContact[company.contacts[index].id] else { continue }
            company.contacts[index].isSent = true
            company.contacts[index].sentAt = send.sentAt
            company.contacts[index].sentSubject = send.subject
            company.contacts[index].sentBody = send.body
            company.contacts[index].repliedAt = send.repliedAt
            company.contacts[index].replyFrom = send.replyFrom
            company.contacts[index].replySnippet = send.replySnippet
        }
        return company
    }

    /// Where each contact's mail was addressed, for recovering the thread id of
    /// a send made before the app captured one.
    /// Each contact mailed, by name and company, for saying who answered.
    var peopleByContact: [String: ReplySync.Person] {
        var result: [String: ReplySync.Person] = [:]
        for company in knownCompanies {
            for contact in company.contacts {
                result[contact.id] = .init(name: contact.displayName, company: company.company)
            }
        }
        for entry in activity {
            result[entry.contact.id] = .init(name: entry.contact.displayName, company: entry.company)
        }
        return result
    }

    var emailByContact: [String: String] {
        var result: [String: String] = [:]
        for company in knownCompanies {
            for contact in company.contacts where !contact.email.isEmpty {
                result[contact.id] = contact.email
            }
        }
        for entry in activity where !entry.contact.email.isEmpty {
            result[entry.contact.id] = entry.contact.email
        }
        return result
    }

    // MARK: - Local-first changes
    //
    // Every copy of a company the store holds — favourites, the catalog pages, search
    // hits, companies opened directly, each scope's cached page, and the contacts
    // inside the Activity feed — is changed together, each array assigned once
    // (assigning `jobs` rebuilds the tracked-id set, and every assignment redraws
    // what reads it).

    /// Run `change` on every held company that `matches`.
    private func forHeld(where matches: (Job) -> Bool, _ change: (inout Job) -> Void) {
        dropWarm()
        func rewrite(_ companies: [Job]) -> [Job]? {
            guard companies.contains(where: matches) else { return nil }
            return companies.map { company in
                guard matches(company) else { return company }
                var copy = company
                change(&copy)
                return copy
            }
        }
        if let changed = rewrite(jobs) { jobs = changed }
        if let changed = rewrite(allCompanies) { allCompanies = changed }
        if let changed = rewrite(searchResults) { searchResults = changed }
        for (id, company) in detachedCompanies where matches(company) {
            var copy = company
            change(&copy)
            detachedCompanies[id] = copy
        }
        for scope in Array(scopePages.keys) {
            guard var page = scopePages[scope], let changed = rewrite(page.companies) else { continue }
            page.companies = changed
            scopePages[scope] = page
        }
    }

    /// Run `change` on every held copy of the contacts with these ids.
    private func changeContacts(_ ids: Set<Contact.ID>, _ change: (inout Contact) -> Void) {
        forHeld(where: { $0.contacts.contains { ids.contains($0.id) } }) { company in
            for index in company.contacts.indices where ids.contains(company.contacts[index].id) {
                change(&company.contacts[index])
            }
        }
        if activity.contains(where: { ids.contains($0.contact.id) }) {
            activity = activity.map { entry in
                guard ids.contains(entry.contact.id) else { return entry }
                var copy = entry
                change(&copy.contact)
                return copy
            }
        }
    }

    /// Take these contacts out of every held company.
    private func removeContacts(_ ids: Set<Contact.ID>) {
        forHeld(where: { $0.contacts.contains { ids.contains($0.id) } }) { company in
            company.contacts.removeAll { ids.contains($0.id) }
        }
    }

    /// One held copy of each contact with these ids, to put back if a write fails.
    private func heldContacts(_ ids: Set<Contact.ID>) -> [Contact.ID: Contact] {
        var found: [Contact.ID: Contact] = [:]
        for company in jobs + allCompanies + searchResults + Array(detachedCompanies.values) {
            for contact in company.contacts where ids.contains(contact.id) && found[contact.id] == nil {
                found[contact.id] = contact
            }
            if found.count == ids.count { return found }
        }
        for entry in activity where ids.contains(entry.contact.id) && found[entry.contact.id] == nil {
            found[entry.contact.id] = entry.contact
        }
        return found
    }

    /// Replace the company with this id wherever it's held.
    private func replaceCompany(_ company: Job) {
        forHeld(where: { $0.id == company.id }) { $0 = company }
        // A rename can change where it sits among the favourites.
        if jobs.contains(where: { $0.id == company.id }) { jobs = jobs.sortedByName() }
    }

    /// Take these companies out of every held list, favourites included.
    private func removeCompanies(_ ids: Set<String>) {
        dropWarm()
        jobs.removeAll { ids.contains($0.id) }
        allCompanies.removeAll { ids.contains($0.id) }
        searchResults.removeAll { ids.contains($0.id) }
        catalog.removeAll { ids.contains($0.id) }
        for id in ids { detachedCompanies[id] = nil }
        for scope in Array(scopePages.keys) {
            scopePages[scope]?.companies.removeAll { ids.contains($0.id) }
        }
    }

    /// Fetch just these companies again and put them in place, with this user's
    /// sends laid over. For a change that touched nothing else.
    private func refreshCompanies(_ ids: Set<String>) async {
        let fresh = await Self.refetch(ids) ?? [:]
        guard !fresh.isEmpty else { return }
        let byContact = latestSendByContact
        for company in fresh.values { replaceCompany(Self.overlaying(byContact, onto: company)) }
    }

    /// The vaults this account reads changed (an import added or removed, a
    /// key changed): everything is fetched again through the new set.
    func accessChanged() async {
        directory = nil
        dropWarm()
        catalogTask?.cancel()
        catalog = []
        searchResults = []
        detachedCompanies = [:]
        scopePages = [:]
        await load()
    }

    /// The contact directory, fetched once and shared by every caller until
    /// the contacts change. A failed fetch is tried again on the next ask.
    private func contactDirectory() async throws -> [(companyID: String, contact: Contact)] {
        let task = directory ?? Task { try await SupabaseAPI.fetchContactDirectory() }
        directory = task
        do {
            return try await task.value
        } catch {
            if directory == task { directory = nil }
            throw error
        }
    }

    /// Change the directory where it's held, rather than fetch thousands of
    /// contacts again for one.
    private func changeDirectory(_ change: @escaping @Sendable (inout [(companyID: String, contact: Contact)]) -> Void) {
        guard let held = directory else { return }
        directory = Task.detached(priority: .userInitiated) {
            var entries = try await held.value
            change(&entries)
            return entries
        }
    }

    /// File a contact just added.
    private func fileInDirectory(_ contact: Contact, id: Contact.ID, companyID: String) {
        var contact = contact
        contact.id = id
        contact.vaultID = KeyRing.shared.ownVaultID
        let added = contact
        changeDirectory { entries in
            // Read after it was written, it's there already.
            guard !entries.contains(where: { $0.contact.id == id }) else { return }
            entries.append((companyID, added))
        }
    }

    /// File contacts as they've just been saved.
    private func fileInDirectory(_ saved: [Contact]) {
        guard !saved.isEmpty else { return }
        let byID = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        changeDirectory { entries in
            for index in entries.indices {
                if let contact = byID[entries[index].contact.id] { entries[index].contact.takeDetails(from: contact) }
            }
        }
    }

    /// The companies of the contacts whose name, address or position holds
    /// `query`. Empty when the directory can't be fetched: the search still
    /// finds companies by their own fields.
    private func companyIDs(withContactsMatching query: String) async -> Set<String> {
        guard let search = SearchQuery(query), let index = try? await directorySearchIndex() else { return [] }
        // Thousands of contacts: matched off the main thread, so typing stays smooth.
        return await Task.detached(priority: .userInitiated) {
            Set(index.lazy.filter { search.matches(folded: $0.text) }.map(\.companyID))
        }.value
    }

    /// The contact directory as folded search text, one entry per contact.
    /// Built once per directory fetch; a newer fetch builds it again.
    private func directorySearchIndex() async throws -> [(companyID: String, text: String)] {
        let entries = try await contactDirectory()
        guard let source = directory else { return Self.fold(entries.map { ($0.companyID, $0.contact.searchFields) }) }
        if let cached = directoryIndex, cached.source == source { return await cached.index.value }
        let index = Task.detached(priority: .userInitiated) {
            Self.fold(entries.map { ($0.companyID, $0.contact.searchFields) })
        }
        directoryIndex = (source, index)
        return await index.value
    }

    nonisolated private static func fold(_ fields: [(String, [String?])]) -> [(companyID: String, text: String)] {
        fields.map { (companyID: $0.0, text: SearchQuery.haystack($0.1)) }
    }

    /// The companies with a contact at `domain`.
    private func companyIDs(withContactsAt domain: String) async -> Set<String> {
        let suffix = "@" + domain.lowercased()
        guard let entries = try? await contactDirectory() else { return [] }
        return Set(entries.lazy.filter { $0.contact.email.lowercased().hasSuffix(suffix) }.map(\.companyID))
    }

    /// A full reload with no veil over the screen, for the few changes that can't
    /// be shown locally (a new company, a rename). Failures are reported.
    private func reloadQuietly() async {
        do {
            try await reloadAll()
        } catch {
            report(error)
        }
    }

    /// Surface an error, ignoring cancellations from interrupted view reloads.
    private func report(_ error: Error) {
        if !error.isCancellation { errorMessage = error.localizedDescription }
    }
}
