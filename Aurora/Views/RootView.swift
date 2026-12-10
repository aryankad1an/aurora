import SwiftUI

/// The app's root: signing in, unlocking, then the app itself (`AppTabs`).
/// Owns the shared stores and injects them into the environment.
struct RootView: View {
    /// Applied once, before the first bar is drawn. The Taptic Engine is primed
    /// at the same time so the first knock of a session isn't the late one.
    init() {
        AppAppearance.apply()
        Haptics.prepare()
    }

    @State private var jobStore = JobStore()
    @State private var profileStore = ProfileStore()
    @State private var templateStore = TemplateStore()
    @State private var personalisedLines = PersonalisedLineStore()
    /// Shared with checks the phone runs by itself (`AppServices`).
    @State private var gmailAuth = AppServices.gmailAuth
    @State private var mailQueue = MailQueue()
    @State private var replySync = AppServices.replySync
    @State private var selectionChrome = SelectionChrome()
    @State private var vaultStore = VaultStore()
    @State private var router = AppRouter()
    /// Taps on scheduled-mail notifications, which can arrive before the app
    /// has finished opening.
    private let notifications = NotificationRouter.shared
    @Environment(\.scenePhase) private var scenePhase

    /// False until every store this app opens with has answered. Until then the
    /// list shows only its title, centred: the launch screen.
    @State private var isBooted = false

    /// The floor on how long the word stays alone on screen. A warm launch can
    /// finish its loads in a couple of hundred milliseconds, and a launch screen
    /// that appears and vanishes inside one is a flicker, not a screen.
    private static let minimumLaunch: Duration = .milliseconds(900)
    /// And on a launch, long enough for the word to finish arriving.
    private static let arrival: TimeInterval = 1.8

    /// How stale a check has to be before returning to the app runs another.
    /// Without a floor, every glance at the home screen and back would spend a
    /// request per outstanding thread.
    private static let resyncAfter: TimeInterval = 15 * 60

    var body: some View {
        Group {
            if let email = gmailAuth.connectedEmail {
                Group {
                    // Nothing loads until this account's keys are open: every
                    // contact and most of the mail history is sealed under them.
                    if vaultStore.isReady {
                        signedInContent
                            // One launch, for the whole app. Re-runs if the connected
                            // account changes, which is a new launch as far as the data
                            // is concerned.
                            .task(id: email) { await boot(email: email) }
                    } else {
                        VaultGateView()
                    }
                }
                .task(id: email) { await vaultStore.start(email: email) }
            } else {
                LoginView()
            }
        }
        // The window's own background is black; paper behind everything means no
        // transition, scale or blur anywhere can ever reveal it.
        .background(Color.paper.ignoresSafeArea())
        // One appearance: the palette is dark, so every piece of
        // system chrome (sheets, alerts, keyboards, glass) is told to match it.
        .preferredColorScheme(.dark)
        // System controls take the app's accent.
        .tint(Color.clay)
        .environment(jobStore)
        .environment(profileStore)
        .environment(templateStore)
        .environment(personalisedLines)
        .environment(gmailAuth)
        .environment(mailQueue)
        .environment(replySync)
        .environment(selectionChrome)
        .environment(vaultStore)
        .environment(router)
        // Signed out: the keys leave memory with the account, and the widgets
        // forget it.
        .onChange(of: gmailAuth.connectedEmail) { _, email in
            if email == nil {
                vaultStore.signOut()
                WidgetShelf.signOut()
            }
        }
        // Leaving the app: the phone checks for replies by itself until it's back.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { BackgroundCheck.schedule() }
        }
        // A failed write is the one thing on this screen the user has to act on,
        // so it announces itself before the alert has finished animating in.
        .sensoryFeedback(trigger: activeError != nil) { _, hasError in
            hasError ? .error : nil
        }
        // Any write or load that failed, from any screen: all three stores
        // report here. Try Again reloads everything the launch loads.
        .messageAlert("Something went wrong", message: activeError,
                      action: ("Try Again", { retryLoads() }), onDismiss: clearErrors)
    }

    /// Fetch again what the launch fetches, after a failure.
    private func retryLoads() {
        guard let email = gmailAuth.connectedEmail else { return }
        Task {
            async let profile: Void = profileStore.load(email: email)
            async let templates: Void = templateStore.load(email: email)
            async let companies: Void = jobStore.load()
            _ = await (profile, templates, companies)
        }
    }

    private var activeError: String? {
        jobStore.errorMessage ?? templateStore.errorMessage ?? profileStore.errorMessage
    }

    private func clearErrors() {
        jobStore.clearError()
        templateStore.clearError()
        profileStore.clearError()
    }

    /// Signed-in flow: the word "Aurora" while everything loads, which then
    /// becomes the list's title; first-time users are onboarded instead.
    @ViewBuilder
    private var signedInContent: some View {
        if isBooted && !profileStore.hasProfile {
            OnboardingView()
                .transition(.opacity)
        } else {
            main
                // The home-screen and Lock Screen widgets' copy of the account.
                .background { WidgetPublisher() }
                // Replies arrive while the app is closed, so coming back is
                // exactly when the answer on screen is most likely to be stale.
                .onChange(of: scenePhase) { _, phase in
                    guard isBooted, phase == .active else { return }
                    // Back in the app: a scheduled batch may have come due.
                    mailQueue.tick()
                    // A check run while the app was closed recorded replies.
                    if replySync.hasUnloadedChanges {
                        replySync.hasUnloadedChanges = false
                        Task { await jobStore.reloadSends() }
                    }
                    guard !replySync.isSyncing else { return }
                    let last = replySync.lastSyncedAt ?? .distantPast
                    guard Date().timeIntervalSince(last) > Self.resyncAfter else { return }
                    Task { await jobStore.syncReplies(using: replySync) }
                }
        }
    }

    // MARK: - Launch

    /// Load everything this account opens with, at once, behind the launch title.
    ///
    /// The three loads are independent requests to two different services, so
    /// they run concurrently: launch costs the slowest of them rather than their
    /// sum. They used to run one after another *and* in two places — profile and
    /// templates here, companies in the screens' own tasks — which is why the app used
    /// to appear before it had anything to show.
    ///
    /// Reply syncing is deliberately left out. It is a Gmail request per
    /// outstanding thread, so it can run for seconds on a busy account; it starts
    /// once the app is on screen and reports itself on Activity.
    private func boot(email: String) async {
        isBooted = false
        jobStore.userEmail = email
        // An import added or removed, or a key changed: the lists are fetched
        // again through the vaults this account now reads.
        vaultStore.onAccessChanged = { [jobStore] in await jobStore.accessChanged() }
        connectMailQueue()
        mailQueue.load(account: email)
        personalisedLines.load(account: email)
        // A renamed company keeps its personalised line, which is filed by name.
        jobStore.onRename = { [personalisedLines] old, new in personalisedLines.move(from: old, to: new) }
        replySync.loadBounces(account: email)
        MailboxNames.shared.load(account: email)

        let started = ContinuousClock.now
        async let profile: Void = profileStore.load(email: email)
        async let templates: Void = templateStore.load(email: email)
        async let companies: Void = jobStore.load()
        _ = await (profile, templates, companies)

        // Hold the floor from the moment the launch began, so a slow load spends
        // none of it and a fast one still gets a whole screen rather than a blink.
        let elapsed = ContinuousClock.now - started
        if elapsed < Self.minimumLaunch {
            try? await Task.sleep(for: Self.minimumLaunch - elapsed)
        }
        if !UIAccessibility.isReduceMotionEnabled, LaunchClock.time < Self.arrival {
            try? await Task.sleep(for: .seconds(Self.arrival - LaunchClock.time))
        }
        // The word rises to the title's place and the list comes in under it.
        withAnimation(.spring(duration: 0.6, bounce: 0.1)) { isBooted = true }

        // The alternate icons went with the themes: anyone still on one goes
        // back to the app's own.
        if UIApplication.shared.alternateIconName != nil {
            UIApplication.shared.setAlternateIconName(nil) { _ in }
        }

        // A notification tapped to open the app: its batch is asked about now,
        // or the lane its check's news is in opened.
        openTappedBatch()
        // Replies and bounces found while the app is closed are told in
        // notifications; asked once.
        Task { await ScheduledMailNotifier.requestPermission() }
        BackgroundCheck.schedule()
        // Settle anything the last session left mid-send: whether each mail cut
        // off went out, and any send not yet in the history. Not awaited — a
        // mail cut off moments ago is given a few seconds to show up in Sent.
        Task { await mailQueue.reconcile() }

        // Contacts with only an address to greet them by: what does this
        // account's own mail call them? Not awaited — it's a few Gmail reads
        // per address, once.
        Task { await jobStore.lookUpNames() }

        // Only mail since this account's last check (its `ReplyCheckpoint`, kept
        // per account, so another account's can't stand in for it); an
        // account's first check reads it all.
        await jobStore.syncReplies(using: replySync)
    }

    /// Hand the queue the two things it deliberately doesn't own: how to deliver a
    /// mail, and what to do with the sends once a run finishes.
    private func connectMailQueue() {
        mailQueue.sender = { recipient, subject, body, fromName in
            do {
                let message = try await gmailAuth.send(to: recipient, subject: subject,
                                                       body: body, fromName: fromName)
                return message.map { MailQueue.Delivery(messageID: $0.id, threadID: $0.threadID) }
            } catch let error as GmailAuthError where error.needsReconnect {
                // The shelf says "Reconnect Gmail in Settings"; make sure
                // Settings is offering it.
                replySync.noteReconnectNeeded()
                throw error
            }
        }
        mailQueue.verifier = { recipient, since in
            try await gmailAuth.findSent(to: recipient, since: since)
                .map { MailQueue.Delivery(messageID: $0.id, threadID: $0.threadID) }
        }
        mailQueue.onRecord = { records in
            await jobStore.markContactsSent(records)
        }
        mailQueue.onChange = { queue in
            // The background task first: while it holds the queue, its own
            // card on the Lock Screen is the run's one Live Activity.
            SendBackgroundTask.shared.sync(with: queue)
            SendLiveActivity.shared.sync(with: queue)
        }
        mailQueue.onBounceCheck = { since in
            await jobStore.checkBouncesWhileSending(using: replySync, since: since)
        }
        MailboxNames.shared.reader = { path, query in
            try await gmailAuth.gmailGET(path: path, query: query)
        }
    }

    /// Ask about the batch whose notification was tapped.
    private func openTappedBatch() {
        guard let id = notifications.openedBatchID else { return }
        notifications.openedBatchID = nil
        mailQueue.unsnooze(id)
    }

    /// The app, and what reaches it from outside: links, notifications and
    /// a scheduled batch coming due.
    private var main: some View {
        AppTabs(isRevealed: isBooted)
            .dueBatchSummary(isEnabled: isBooted)
            .onOpenURL { url in
                guard url.scheme == "aurora" else { return }
                // The Live Activity's Send Now on a scheduled batch whose time
                // has come: aurora://queue/send/<batch id>. Only ever a batch
                // still waiting on its time, so a link — from a card left stale
                // after the batch started — can't play a queue that was paused.
                let parts = url.pathComponents.filter { $0 != "/" }
                if url.host() == "queue", parts.count == 2, parts[0] == "send",
                   let id = UUID(uuidString: parts[1]), let batch = mailQueue.batch(id),
                   batch.scheduledFor != nil, batch.startedAt == nil {
                    mailQueue.sendNow(id)
                    mailQueue.isOpenRequested = true
                } else if url.host() == "activity", let lane = parts.first.flatMap(ActivityView.Lane.init(rawValue:)),
                          lane == .replied || lane == .bounced {
                    // A reply check's Live Activity: aurora://activity/replied.
                    notifications.openedLane = lane
                } else if url.host() == "activity" {
                    mailQueue.isOpenRequested = true
                } else if url.host() == "writing" {
                    // The Aurora Writer shortcut's answer: aurora://writing/<request id>/done?result=…
                    ShortcutsWriter.shared.receive(url)
                }
            }
            .onChange(of: notifications.openedBatchID) { openTappedBatch() }
            // The queue's shelf arriving: a real object coming on screen, and
            // the one event here the user didn't just tap for.
            .sensoryFeedback(trigger: mailQueue.isActive) { _, active in
                active ? .impact(weight: .medium, intensity: 0.6) : nil
            }
    }
}

#Preview {
    RootView()
}
