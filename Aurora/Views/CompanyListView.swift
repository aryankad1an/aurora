import SwiftUI

/// Every company, favourites first, and a search.
struct CompanyListView: View {
    /// False while the app is still loading, when only the launch screen's
    /// word shows. Turning true sends it up to this screen's title.
    let isRevealed: Bool
    /// Whether the title, and the list under it, have taken its place.
    let showsContent: Bool

    @Environment(JobStore.self) private var jobStore
    @Environment(AppRouter.self) private var router

    @State private var query = ""
    /// Set once the title has taken the launch word's place.
    @State private var isCoverGone = false
    @State private var isAddingCompany = false
    @State private var isAddingContact = false
    /// A company held and given one of its menu's actions.
    @State private var addingContactAt: Job?
    @State private var editingCompany: Job?
    @State private var sendingTo: SendTarget?
    @State private var deletingCompany: PendingDelete?
    @State private var selection = ListSelection<String>()
    @State private var confirmingDelete = false
    /// Lists companies with nobody on file too.
    @State private var showsEmpty = false

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Anything other than every company with people on file.
    private var isFiltering: Bool { jobStore.catalogScope != .all || showsEmpty }

    /// Favourites, then the rest of the catalog with people on file. A search
    /// or a filter lists companies with nobody on file too: a company asked
    /// for by name, or by how it hires, is an answer even when it's empty.
    private var companies: [Job] {
        let scope = jobStore.catalogScope
        let favourites = jobStore.jobs.filter(scope.includes)
        guard let search = SearchQuery(trimmed) else {
            return favourites + jobStore.allCompanies.filter {
                (isFiltering || !$0.contacts.isEmpty) && !jobStore.isTracked($0.id)
            }
        }
        return favourites.filter { $0.matches(search) }
            + [Job].matching(trimmed, in: jobStore.allCompanies, jobStore.searchResults)
                .filter { !jobStore.isTracked($0.id) && scope.includes($0) }
    }

    /// Whether the list is the index of every company, filed under its
    /// letter, rather than only what has been loaded.
    private var showsIndex: Bool { trimmed.isEmpty && !isFiltering && !jobStore.catalog.isEmpty }

    private var rows: [PlainRow] {
        guard showsIndex else { return found }
        // A company held in full is newer than its line in the index.
        let held = Dictionary(jobStore.allCompanies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return jobStore.jobs.map { row($0, section: PlainRow.favourites) }
            + jobStore.catalog.compactMap { entry in
                guard !jobStore.isTracked(entry.id) else { return nil }
                if let job = held[entry.id] {
                    return job.contacts.isEmpty ? nil : row(job, section: entry.letter)
                }
                return row(entry, section: entry.letter)
            }
    }

    /// What a search or a filter finds. A search looks through the index too:
    /// its names are all here, so they show while the server is still looking.
    private var found: [PlainRow] {
        let held = companies.map { row($0) }
        guard let search = SearchQuery(trimmed), jobStore.catalogScope == .all else { return held }
        let shown = Set(held.map(\.id))
        let index = jobStore.catalog(matching: search)
            .filter { !shown.contains($0.id) && !jobStore.isTracked($0.id) }
        guard !index.isEmpty else { return held }
        return held.filter { $0.isFavourite == true }
            + (held.filter { $0.isFavourite != true } + index.map { row($0) })
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func row(_ entry: CatalogEntry, section: String? = nil) -> PlainRow {
        PlainRow(id: entry.id, title: entry.name, detail: entry.summary, symbol: entry.symbol,
                 isFavourite: false, section: section)
    }

    private func row(_ job: Job, section: String? = nil) -> PlainRow {
        // Found by another of its names: says which, or it looks like a mistake.
        let otherName = job.otherName(matching: trimmed).map { "Also known as \($0)" }
        return PlainRow(id: job.id, title: job.company,
                 detail: otherName ?? CatalogEntry.summary(people: job.validContacts.count,
                                                           replied: job.repliedContacts.count),
                 symbol: CompanySymbol.name(sector: job.sector, company: job.company),
                 isFavourite: jobStore.isTracked(job.id), section: section)
    }

    private var isLoading: Bool {
        jobStore.isLoadingMoreCompanies || jobStore.isSearchingServer
            || (jobStore.isLoading && jobStore.allCompanies.isEmpty)
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            Group {
                if showsContent {
                    PlainList(rows: rows, query: $query, isLoading: isLoading,
                              onReachEnd: trimmed.isEmpty && !showsIndex ? { Task { await jobStore.loadMoreCompanies() } } : nil,
                              onShow: jobStore.warm, onSearch: jobStore.prepareSearch,
                              onOpen: { router.path.append($0) },
                              onFavourite: toggleFavourite,
                              filter: filter, empty: empty, selection: selection) { id in
                        companyMenu(id)
                    }
                    .refreshable { await jobStore.load() }
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .paperScreen()
            .tabTitle(.companies)
            .toolbar(showsContent ? .visible : .hidden, for: .navigationBar)
            .topBarActions(
                TopBarPrimary(title: "Add Company", systemImage: "plus") { isAddingCompany = true },
                isHidden: selection.isSelecting
            ) {
                menu
            } leading: {
                Menu { filterMenu } label: {
                    Label("Filter", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill"
                                                             : "line.3.horizontal.decrease")
                }
                SelectButton { selection.enter() }
            }
            .selectionActions(
                selection,
                // Every company there is isn't something to act on in one tap.
                all: showsIndex || !selection.isSelecting ? [] : rows.map(\.id),
                noun: SelectionNoun(singular: "company", plural: "companies"),
                confirmingDelete: $confirmingDelete,
                deleteMessage: Self.deleteWarning(many: true),
                onSend: { withCompanies(selection.ids) { sendingTo = SendTarget(companies: $0) } },
                bulkAction: favouriteAction,
                onDelete: deleteSelected
            )
            .navigationDestination(for: String.self) { id in
                CompanyContactsView(companyID: id)
            }
            .navigationDestination(for: CompanyDetailsRoute.self) { route in
                CompanyDetailsView(companyID: route.id)
            }
        }
        // Over the bar rather than under it: the bar arriving mustn't push it.
        .overlay {
            if !isCoverGone { LaunchCover(isRevealed: isRevealed) }
        }
        .task(id: showsContent) {
            if showsContent { try? await Task.sleep(for: LaunchCover.overlap) }
            isCoverGone = showsContent
        }
        // Typing restarts this, which is what debounces it.
        .task(id: trimmed) { await jobStore.searchCompanies(query: trimmed) }
        .onChange(of: trimmed.isEmpty) { _, isEmpty in
            // People are matched on the phone: have them ready for the next letter.
            if !isEmpty { jobStore.prepareSearch() }
        }
        .sheet(isPresented: $isAddingCompany) {
            CompanyFormView(title: "New Company", confirmLabel: "Add") { details in
                Task {
                    await jobStore.createCompany(details)
                    // Nobody's on file there yet, so the list wouldn't show it.
                    query = details.trimmed.name
                }
            }
        }
        .addContactSheet(isPresented: $isAddingContact)
        .addContactSheet(isPresented: Binding(get: { addingContactAt != nil },
                                              set: { if !$0 { addingContactAt = nil } }),
                         initialCompany: addingContactAt)
        .companyEditor(for: $editingCompany)
        .sendChooser(for: $sendingTo) { selection.exit() }
        .uniformDeleteAlert(item: $deletingCompany, title: { "Delete “\($0.name)”?" },
                            message: Self.deleteWarning(many: false)) { company in
            Task { await jobStore.deleteCompanies([company.id]) }
        }
        // A template looking for who to go to.
        .onChange(of: router.isChoosing, initial: true) { _, isChoosing in
            guard isChoosing else { return }
            router.isChoosing = false
            selection.enter()
        }
    }

    private func toggleFavourite(_ id: String) {
        if jobStore.isTracked(id) {
            withAnimation(Theme.Motion.snappy) { jobStore.untrack(companyID: id) }
        } else {
            withCompany(id) { job in
                withAnimation(Theme.Motion.snappy) { jobStore.track(companyID: job.id) }
            }
        }
    }

    /// Act on a company in full. Most of the list is only its line in the
    /// index, so one that hasn't been loaded is fetched first.
    private func withCompany(_ id: String, _ action: @escaping (Job) -> Void) {
        if let job = jobStore.company(id: id) {
            action(job)
        } else {
            Task {
                if let job = await jobStore.loadCompanyIfNeeded(id: id) { action(job) }
            }
        }
    }

    /// The same, for several, in the list's order.
    private func withCompanies(_ ids: Set<String>, _ action: @escaping ([Job]) -> Void) {
        Task {
            let jobs = await jobStore.loadCompanies(ids)
            if !jobs.isEmpty { action(jobs) }
        }
    }

    private var favouriteAction: SelectionBulkAction {
        let ids = selection.ids
        let areFavourites = !ids.isEmpty && ids.allSatisfy(jobStore.isTracked)
        return SelectionBulkAction(title: areFavourites ? "Unfavourite" : "Favourite",
                                   systemImage: areFavourites ? "star.slash" : "star") {
            selection.exit()
            withCompanies(ids) { areFavourites ? unfavourite($0) : favourite($0) }
        }
    }

    private func favourite(_ companies: [Job]) {
        let new = companies.filter { !jobStore.isTracked($0.id) }
        Haptics.cascade(new.count)
        withAnimation(Theme.Motion.snappy) { jobStore.trackCompanies(new.map(\.id)) }
    }

    private func unfavourite(_ companies: [Job]) {
        Haptics.thud()
        withAnimation(Theme.Motion.snappy) {
            for company in companies { jobStore.untrack(companyID: company.id) }
        }
        let store = jobStore
        UndoCoordinator.shared.stage(message: companies.count == 1
                                     ? "Unfavourited \(companies[0].company)"
                                     : "Unfavourited \(companies.count) companies") {
            for company in companies { store.restoreJob(company) }
        }
    }

    private func deleteSelected() {
        let ids = Array(selection.ids)
        Haptics.thud()
        selection.exit()
        Task { await jobStore.deleteCompanies(ids) }
    }

    private static func deleteWarning(many: Bool) -> String {
        many ? "Gone for good, with your contacts there, for every user. Ones with other people's contacts are kept."
             : "Gone for good, with your contacts there, for every user. It's kept if other people have contacts there."
    }

    // MARK: - Filter

    private var filter: PlainFilter? {
        guard isFiltering else { return nil }
        return PlainFilter(title: jobStore.catalogScope == .all ? "Empty too" : jobStore.catalogScope.title,
                           onClear: clearFilter)
    }

    private func clearFilter() {
        showsEmpty = false
        Task { await jobStore.setScope(.all) }
    }

    /// Nothing to list, and whether that's because it couldn't be fetched: a
    /// failed load isn't an empty account.
    private var empty: PlainEmpty {
        if jobStore.lastLoadFailed {
            return PlainEmpty(title: "Couldn't load your companies", actionTitle: "Try Again") {
                Task { await jobStore.load() }
            }
        }
        if isFiltering { return PlainEmpty(title: "Nothing here", actionTitle: "Show All", action: clearFilter) }
        return PlainEmpty(title: "No companies yet", actionTitle: "Add Company") { isAddingCompany = true }
    }

    @ViewBuilder
    private var filterMenu: some View {
        // Offered once the database can filter by how a company hires.
        if !SupabaseAPI.fresherColumnsMissing {
            Section {
                ForEach(CatalogScope.allCases) { scope in
                    // Toggles rather than a picker: a menu drops a picker
                    // item's subtitle, and the count is the point of it.
                    Toggle(isOn: Binding(get: { jobStore.catalogScope == scope }, set: { isOn in
                        guard isOn else { return }
                        Haptics.select()
                        Task { await jobStore.setScope(scope) }
                    })) {
                        Label(scope.title, systemImage: scope.systemImage)
                        if let count = jobStore.scopeCounts[scope] { Text(count.formatted()) }
                    }
                }
            }
        }
        Section {
            Toggle(isOn: $showsEmpty.animation(Theme.Motion.snappy)) {
                Label("Empty Companies", systemImage: "tray")
            }
            // A filter lists its empty ones already.
            .disabled(jobStore.catalogScope != .all)
        }
    }

    // MARK: - Menus

    /// What holding a company offers.
    @ViewBuilder
    private func companyMenu(_ id: String) -> some View {
        let isFavourite = jobStore.isTracked(id)
        Section {
            Button { toggleFavourite(id) } label: {
                Label(isFavourite ? "Unfavourite" : "Favourite",
                      systemImage: isFavourite ? "star.slash" : "star")
            }
            Button { withCompany(id) { sendingTo = SendTarget(companies: [$0]) } } label: {
                Label("Send…", systemImage: "paperplane")
            }
            .disabled(jobStore.company(id: id)?.validContacts.isEmpty == true)
        }
        Section {
            Button { withCompany(id) { addingContactAt = $0 } } label: {
                Label("Add Contact", systemImage: "person.crop.circle.badge.plus")
            }
            Button { withCompany(id) { editingCompany = $0 } } label: {
                Label("Edit Company", systemImage: "pencil")
            }
            Button { router.path.append(CompanyDetailsRoute(id: id)) } label: {
                Label("Details", systemImage: "info.circle")
            }
        }
        Section {
            if !selection.isSelecting {
                Button { selection.begin(with: [id]) } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }
            Button(role: .destructive) {
                Haptics.warning()
                deletingCompany = PendingDelete(id: id, name: rows.first { $0.id == id }?.title ?? "")
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button { isAddingCompany = true } label: {
            Label("Add Company", systemImage: "building.2")
        }
        Button { isAddingContact = true } label: {
            Label("Add Contact", systemImage: "person.crop.circle.badge.plus")
        }
    }
}

/// A company about to be deleted, for the alert that asks.
private struct PendingDelete {
    let id: String
    let name: String
}

/// A company's details, pushed from a held item.
struct CompanyDetailsRoute: Hashable {
    let id: String
}
