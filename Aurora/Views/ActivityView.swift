import SwiftUI

/// Activity: every mail, from the moment it's queued to the answer.
///
/// Three lanes, in the order a mail moves through them:
///
/// - **Queued** — the mail queue: sending, paused, ready, scheduled and just
///   finished, with every control the queue has (the shelf and the Live
///   Activity open this lane);
/// - **Sent** — every mail sent, grouped by day, with the start of any reply.
///   A button beside the lanes cuts it down to the ones answered;
/// - **Bounced** — mail that came back, to fix or rule out, under the check
///   that looks for it.
///
/// Search narrows every lane; a strip above says how a check of Gmail for
/// replies is going while one runs. Any sent mail can be checked for a
/// bounce on its own, from its menu or its page.
struct ActivityView: View {
    @Environment(JobStore.self) private var jobStore
    /// Activity is where a user goes *looking* for an answer, so it owns a way to
    /// ask Gmail for one rather than waiting on the launch/foreground sync.
    @Environment(ReplySync.self) private var replySync
    @Environment(AppRouter.self) private var router

    enum Lane: String, Hashable, CaseIterable {
        case queued, sent, replied, bounced

        /// The lane it's part of: Replied is Sent, cut down to the answered.
        var home: Lane { self == .replied ? .sent : self }
    }

    /// The lane the switcher is on.
    @State private var lane: Lane = .sent
    /// The lane whose list is on screen: `lane`, a frame behind, so the list
    /// that's leaving already knows which way to go.
    @State private var shown: Lane = .sent
    /// Whether the last switch went to a lane further right.
    @State private var movesForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var summaryItem: ActivityEntry?
    /// A Mark Invalid from the Bounced lane, held until it's confirmed.
    @State private var pendingValidity: ValidityChange?
    /// Someone opened from their mail or their bounce, and where they work.
    @State private var openContact: Contact?
    @State private var openContactCompany = ""
    /// Asked for from a mail's sheet, opened once it has gone: two sheets
    /// can't be up at once.
    @State private var pendingContact: Contact?
    /// Whose company to go to, likewise.
    @State private var pendingCompany: Contact.ID?
    /// The timeline of reply checks, opened from the status line.
    @State private var showsCheckHistory = false
    @Environment(MailQueue.self) private var mailQueue
    private let notifications = NotificationRouter.shared
    /// A batch opened from a queue lane.
    @State private var openBatch: QueueRoute?
    /// A batch with mail still to go, waiting on a confirm to be removed.
    @State private var removingBatch: MailBatch?
    @State private var clearingQueue = false
    /// What a Check for Bounce found, to say in a notice.
    @State private var bounceCheck: BounceCheckResult?
    /// How many entries are built. The feed is attached 50 at a time: the next
    /// page when the end of the current one scrolls into view.
    @State private var limit = 50
    /// The switcher goes down with the search field over it.
    @State private var pull = ListPull()

    var body: some View {
        NavigationStack {
            Group {
                if jobStore.activity.isEmpty && mailQueue.batches.isEmpty {
                    // The feed builds in the background after launch: until it has,
                    // an empty list isn't "nothing sent", it's not here yet.
                    if jobStore.isLoadingActivity { LoadingState() } else { emptyState }
                } else {
                    content
                }
            }
            .paperScreen()
            .tabTitle(.activity)
            .barSearch($searchText)
            .onChange(of: lane) { old, new in
                let order = Lane.allCases
                // Cut down to the answered, it's the same list with less on it.
                let isSameList = old.home == new.home
                movesForward = order.firstIndex(of: new)! > order.firstIndex(of: old)!
                let change = isSameList ? Theme.Motion.fade : .page(duration: 0.4)
                Task { withAnimation(change) { shown = new } }
            }
            // Asking Gmail is what this screen is for; the glyph turns for as
            // long as the check runs, however it was started, and a tap then
            // shows how far it has got rather than doing nothing.
            .topBarActions(
                TopBarPrimary(title: replySync.isSyncing ? "Show Check Progress" : "Check for Replies",
                              systemImage: "arrow.clockwise", isBusy: replySync.isSyncing) {
                    if replySync.isSyncing {
                        showsCheckHistory = true
                    } else {
                        Task { await checkForReplies() }
                    }
                }
            ) {
                QueueClearItems { clearingQueue = true }
            } leading: {
                Button("Check History", systemImage: "clock.arrow.circlepath") { showsCheckHistory = true }
            }
            .sheet(item: $summaryItem, onDismiss: {
                openContact = pendingContact
                pendingContact = nil
                if let pendingCompany { showCompany(of: pendingCompany) }
                pendingCompany = nil
            }) { item in
                MailSummaryView(contact: item.contact, company: item.company, sendID: item.id,
                                onOpenContact: {
                                    openContactCompany = item.company
                                    pendingContact = item.contact
                                    summaryItem = nil
                                }, onOpenCompany: {
                                    pendingCompany = item.contact.id
                                    summaryItem = nil
                                })
            }
            .contactPage($openContact, company: openContactCompany) { showCompany(of: $0.id) }
            .navigationDestination(item: $openBatch) { route in
                BatchDetailView(batchID: route.batchID, company: route.company)
            }
            .queueAlerts(removing: $removingBatch, clearingAll: $clearingQueue)
            .messageAlert(bounceCheck?.title ?? "", message: bounceCheck?.message,
                          tone: bounceCheck?.isGood == true ? .good : .problem,
                          action: bounceCheck?.bounced == true ? ("Show", { lane = .bounced }) : nil) {
                bounceCheck = nil
            }
            // The shelf, the Live Activity and notifications open the queue here.
            .task(id: mailQueue.isOpenRequested) {
                guard mailQueue.isOpenRequested else { return }
                openBatch = nil
                openContact = nil
                lane = .queued
                mailQueue.isOpenRequested = false
            }
            // A check's notification or Live Activity opens what it found.
            .task(id: notifications.openedLane) {
                guard let opened = notifications.openedLane else { return }
                openBatch = nil
                openContact = nil
                lane = opened
                notifications.openedLane = nil
            }
            // A company's page, asking for its mail.
            .task(id: router.mailSearch) {
                guard let search = router.mailSearch else { return }
                openBatch = nil
                openContact = nil
                searchText = search
                lane = .sent
                router.mailSearch = nil
            }
            .validityAlert($pendingValidity) { change in
                Task { await jobStore.markBouncedInvalid(change.ids, sync: replySync) }
            }
            .sheet(isPresented: $showsCheckHistory) {
                ReplyCheckHistoryView(sync: replySync) {
                    Task { await jobStore.syncReplies(using: replySync, forceFullCheck: true) }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var content: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return ZStack {
            // Each lane is its own page, and the pages slide past as they lie
            // along the switcher: one movement, where changing the rows of a
            // single list moved every one of them by itself.
            ZStack {
                page(query: query)
                    .id(shown)
                    .transition(Self.crossing)
            }
            .id(shown.home)
            .transition(slide)
        }
        // Results settle into place as the search narrows.
        .animation(.smooth(duration: 0.35).paced, value: query)
        // Not a `safeAreaBar`: that blurs the rows passing under it, frame by
        // frame, where the switcher's own black hides them already.
        .safeAreaInset(edge: .top, spacing: 0) { switcher.modifier(FollowsPull(pull: pull)) }
        // A pull here means "is there anything new?", and the answer to that lives
        // in Gmail, not in the database.
        .refreshable { await checkForReplies() }
        // A new filter is a new feed: back to its first page.
        .onChange(of: shown) {
            limit = 50
            pull.distance = 0
        }
        .onChange(of: query) { limit = 50 }
    }

    private func page(query: String) -> some View {
        let entries = Self.feed(jobStore.activity, lane: shown, query: query)
        return PlainColumn(pull: pull) {
            // Only while a check runs, or when one couldn't: the bar's ↻ and
            // a pull ask for one, and ⋯ has the history.
            if replySync.isSyncing || replySync.hasProblem {
                ReplySyncBar(sync: replySync, onOpenHistory: { showsCheckHistory = true })
                    .padding(.horizontal, 4)
                    .plainRow(top: 6, bottom: 6)
            }

            // Always in Bounced; in the other lanes, while one runs.
            if shown == .bounced || replySync.isCheckingBounces {
                BounceCheckBar(sync: replySync) {
                    Task {
                        await jobStore.checkBounces(using: replySync)
                        if replySync.lastBounceCheck?.found ?? 0 > 0 { Haptics.thud() }
                    }
                }
                .padding(.horizontal, 4)
                .plainRow(top: 8, bottom: 12)
            }

            switch shown {
            case .queued:
                QueueLaneSections(query: query,
                                  onOpen: { openBatch = $0 },
                                  onRemove: { batch in mailQueue.remove(batch) { removingBatch = $0 } })
            case .bounced:
                BouncedLane(bounced: Self.bounced(bounced, matching: query),
                            total: bounced.count,
                            onOpen: { show($0.contact, at: $0.company) },
                            onOpenCompany: { showCompany(of: $0.contact.id) },
                            onMark: { pendingValidity = ValidityChange($0.map(\.contact), isValid: false) },
                            onDismiss: { item in
                                Haptics.tap(0.5)
                                withAnimation(Theme.Motion.snappy) { replySync.dismissBounce(item.contact.id) }
                            })
            case .sent, .replied:
                ActivityFeed(entries: entries, limit: limit,
                             isReplied: shown == .replied,
                             onOpen: { summaryItem = $0 },
                             onOpenContact: { show($0.contact, at: $0.company) },
                             onOpenCompany: { showCompany(of: $0.contact.id) },
                             onCheckBounce: { entry in Task { await checkBounce(entry) } },
                             onReachEnd: { limit += 50 })
            }
        }
    }

    /// Sent and Replied are one page: one goes out before the other comes in,
    /// as both at once would be two lists of names on top of each other.
    private static var crossing: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.2).delay(0.15).paced),
                    removal: .opacity.animation(.easeOut(duration: 0.15).paced))
    }

    private var slide: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .move(edge: movesForward ? .trailing : .leading),
                           removal: .move(edge: movesForward ? .leading : .trailing))
    }

    /// The lanes, under the search field and above whichever list is showing,
    /// so it stays put while they change.
    private var switcher: some View {
        HStack(spacing: 8) {
            SegmentedSelector(segments: [(.queued, "Queued"), (.sent, "Sent"), (.bounced, "Bounced")],
                              counts: [.queued: queuedCount, .bounced: bouncedCount],
                              selection: Binding(get: { lane.home }, set: { lane = $0 }))
            if lane.home == .sent {
                repliedFilter
                    .transition(.opacity)
            }
        }
            .animation(.page(duration: 0.3), value: lane.home)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 8)
            // Rows go out in the black under it, not behind its words.
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    Color.paper
                    LinearGradient(colors: [.paper, .paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                }
                .padding(.bottom, -16)
                // Up behind the search field too, short of the large title.
                .padding(.top, -50)
                .allowsHitTesting(false)
            }
    }

    /// Cuts Sent down to the mails answered.
    private var repliedFilter: some View {
        let isOn = lane == .replied
        return Button {
            Haptics.select()
            lane = isOn ? .sent : .replied
        } label: {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isOn ? Color.ink : .inkMuted)
                .frame(width: 40, height: 40)
                .background(isOn ? Color.statusDone : .paperRaised, in: .circle)
                .overlay { GlassRim(shape: Circle()) }
                .contentShape(.circle)
        }
        .buttonStyle(BouncyPress())
        .accessibilityLabel("Only replied")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The entries in `lane` matching `query`, newest first.
    private static func feed(_ entries: [ActivityEntry], lane: Lane, query: String) -> [ActivityEntry] {
        // Folded once for the whole feed, not once per entry.
        let search = SearchQuery(query)
        if search == nil, lane != .replied { return entries }
        return entries.filter { entry in
            if lane == .replied, !entry.contact.hasReplied { return false }
            guard let search else { return true }
            return search.matches(entry.company, entry.contact.name, entry.contact.email,
                                  entry.contact.position, entry.contact.sentSubject)
        }
    }

    private var bounced: [BouncedContact] { jobStore.bouncedContacts(from: replySync) }

    /// The bounces matching `query`, by the person or their company.
    private static func bounced(_ bounced: [BouncedContact], matching query: String) -> [BouncedContact] {
        guard let search = SearchQuery(query) else { return bounced }
        return bounced.filter { search.matches(folded: SearchQuery.haystack($0.contact.searchFields + [$0.company])) }
    }
    private var bouncedCount: Int { bounced.count }

    /// Batches in the queue with mail still to go, for the lane's count.
    private var queuedCount: Int { mailQueue.batches.count(where: \.hasWork) }

    /// Look for one mail's bounce now, and say what was found.
    private func checkBounce(_ entry: ActivityEntry) async {
        Haptics.tap(0.5)
        let result = await jobStore.checkBounce(sendID: entry.id, using: replySync)
        bounceCheck = BounceCheckResult(result, name: entry.contact.displayName)
        if case .bounced = result { Haptics.thud() }
    }

    private func show(_ contact: Contact, at company: String) {
        openContactCompany = company
        openContact = contact
    }

    /// The page of the company someone is at.
    private func showCompany(of contact: Contact.ID) {
        Task {
            if let id = await jobStore.companyID(ofContact: contact) { router.openCompany(id) }
        }
    }

    /// Reload, then ask Gmail what came back.
    private func checkForReplies() async {
        await jobStore.syncReplies(using: replySync, reloadingFirst: true)
    }

    private var emptyState: some View {
        EmptyScreen(title: "No mail sent yet")
    }
}

// MARK: - Bounced

/// Mail that came back, a row per address, under a label that can mark them
/// all invalid. A row opens the contact, where a bounce can be fixed, ruled
/// out or dismissed.
private struct BouncedLane: View {
    let bounced: [BouncedContact]
    /// Before the search narrowed it.
    let total: Int
    let onOpen: (BouncedContact) -> Void
    let onOpenCompany: (BouncedContact) -> Void
    let onMark: ([BouncedContact]) -> Void
    let onDismiss: (BouncedContact) -> Void

    var body: some View {
        if total == 0 {
            InlineEmptyState(title: "No bounced mail")
                .plainRow()
        } else {
            if bounced.isEmpty {
                InlineEmptyState(title: "No results")
                    .plainRow()
            } else {
                GroupHeader(title: "To fix", count: bounced.count,
                            actionTitle: bounced.count > 1 ? "Mark All Invalid" : nil) { onMark(bounced) }
            }
            ForEach(bounced) { item in
                BounceListRow(item: item,
                              onOpen: { onOpen(item) },
                              onOpenCompany: { onOpenCompany(item) },
                              onMark: { onMark([item]) },
                              onDismiss: { onDismiss(item) })
                    .plainRow(top: 4, bottom: 4)
                    .swipeActions(edge: .trailing) {
                        Button { onMark([item]) } label: {
                            Label("Invalid", systemImage: "person.crop.circle.badge.xmark")
                        }
                        .tint(.statusInvalid)
                    }
                    .swipeActions(edge: .leading) {
                        Button { onDismiss(item) } label: {
                            Label("Dismiss", systemImage: "arrow.uturn.backward")
                        }
                        .tint(.slate)
                    }
            }
        }
    }
}

// MARK: - The feed

/// The mails, grouped by day. Built 50 at a time: the next page is attached
/// when the end of the current one scrolls into view.
private struct ActivityFeed: View {
    let entries: [ActivityEntry]
    let limit: Int
    /// Whether it's cut down to the mails answered.
    let isReplied: Bool
    let onOpen: (ActivityEntry) -> Void
    let onOpenContact: (ActivityEntry) -> Void
    let onOpenCompany: (ActivityEntry) -> Void
    let onCheckBounce: (ActivityEntry) -> Void
    let onReachEnd: () -> Void

    var body: some View {
        if entries.isEmpty {
            InlineEmptyState(title: isReplied ? "No replies" : "Nothing here")
                .plainRow()
        } else {
            ForEach(Self.lines(entries.prefix(limit))) { line in
                switch line {
                case .day(let day):
                    GroupHeader(title: Self.label(day))
                case .mail(let entry):
                    FeedRow(entry: entry, showsSubject: isReplied) { onOpen(entry) }
                        .plainRow()
                        .contextMenu {
                            Button("Open Mail", systemImage: "envelope.open") { onOpen(entry) }
                            Button("Open Contact", systemImage: "person.text.rectangle") { onOpenContact(entry) }
                            Button("Open Company", systemImage: "building.2") { onOpenCompany(entry) }
                            Button("Check for Bounce", systemImage: "arrow.uturn.backward.circle") { onCheckBounce(entry) }
                        }
                }
            }
            if entries.count > limit {
                LoadingRow()
                    .plainRow()
                    .onAppear(perform: onReachEnd)
            }
        }
    }

    private static func label(_ day: Date) -> String {
        if day == .distantPast { return "Earlier" }
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// A line of the feed: one flat run of them, so the list only builds the
    /// ones on screen.
    private enum Line: Identifiable {
        case day(Date)
        case mail(ActivityEntry)

        var id: AnyHashable {
            switch self {
            case .day(let day): day
            case .mail(let entry): entry.id
            }
        }
    }

    private static func lines(_ entries: ArraySlice<ActivityEntry>) -> [Line] {
        let calendar = Calendar.current
        var order: [Date] = []
        var byDay: [Date: [ActivityEntry]] = [:]
        for entry in entries {
            let key = entry.date.map { calendar.startOfDay(for: $0) } ?? .distantPast
            if byDay[key] == nil { order.append(key) }
            byDay[key, default: []].append(entry)
        }
        return order.flatMap { day in [Line.day(day)] + (byDay[day] ?? []).map(Line.mail) }
    }
}

/// One mail, as the app's lists set a line: who, where, when, and what they
/// said if they answered, or what was sent to them.
private struct FeedRow: View {
    let entry: ActivityEntry
    let showsSubject: Bool
    let action: () -> Void

    private var hasReplied: Bool { entry.contact.hasReplied }

    var body: some View {
        let said = showsSubject ? entry.contact.sentSubject : entry.contact.replyPreview
        PlainLine(title: entry.contact.displayName,
                  detail: entry.company.isEmpty ? entry.contact.email : entry.company,
                  note: said.flatMap { $0.isEmpty ? nil : $0 }) {
            HaloMark(text: entry.contact.displayName)
        } trailing: {
            VStack(alignment: .trailing, spacing: 5) {
                Text(entry.date?.formatted(date: .omitted, time: .shortened) ?? "")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.inkFaint)
                if hasReplied { StatusTag(status: .replied) }
            }
            .fixedSize()
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .onTapGesture(perform: action)
        .scrollsInAndOut()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the mail that was sent")
    }
}

#Preview {
    ActivityView()
        .environment(JobStore())
        .environment(ReplySync())
        .environment(AppRouter())
}

/// What a Check for Bounce found, said in a notice.
struct BounceCheckResult {
    let title: String
    let message: String
    var bounced = false
    var isGood = false

    init(_ check: ReplySync.BounceCheck, name: String) {
        switch check {
        case .bounced(let reason):
            title = "It bounced"
            message = "The mail to \(name) came back: \(reason)."
            bounced = true
        case .replied:
            title = "Delivered"
            message = "\(name) answered it."
            isGood = true
        case .clear:
            title = "No bounce found"
            message = "The mail to \(name) seems to have got there."
            isGood = true
        case .failed(let reason):
            title = "Couldn't check"
            message = reason
        }
    }
}
