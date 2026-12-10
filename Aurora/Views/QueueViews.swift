import SwiftUI

/// Where a batch has got to, as the queue screen and the shelf say it.
enum BatchPhase: Equatable {
    case sending
    /// Pause was tapped; the mail in flight is finishing.
    case stopping
    /// In line behind the batch that's sending.
    case waiting
    case paused
    /// Its time has come; it's waiting for the user's go-ahead.
    case due
    case scheduled(Date)
    case finished

    var label: String {
        switch self {
        case .sending: "Sending"
        case .stopping: "Pausing"
        case .waiting: "Next in line"
        case .paused: "Paused"
        case .due: "Ready to send"
        case .scheduled: "Scheduled"
        case .finished: "Done"
        }
    }

    var systemImage: String {
        switch self {
        case .sending, .stopping: "paperplane.fill"
        case .waiting: "hourglass"
        case .paused: "pause.fill"
        case .due: "bell.badge.fill"
        case .scheduled: "clock.fill"
        case .finished: "checkmark"
        }
    }

    var tint: Color {
        switch self {
        case .sending, .stopping, .due: .clay
        case .waiting, .scheduled: .statusWaiting
        case .paused: .kraft
        case .finished: .statusDone
        }
    }

    var isRunning: Bool { self == .sending || self == .stopping }

    /// The group Activity lists it under.
    var group: QueueGroup {
        switch self {
        case .due: .due
        case .waiting: .waiting
        case .scheduled: .scheduled
        case .sending, .stopping: .sending
        case .paused: .paused
        case .finished: .finished
        }
    }

    /// Waiting on the user: the card glows its colour.
    var needsUser: Bool { self == .due || self == .paused }
}

/// How Activity's Queued lane groups batches, in the order they're listed:
/// what's going now, what's waiting on you, what's next, what's done.
enum QueueGroup: Int, CaseIterable, Identifiable {
    case sending, due, paused, waiting, scheduled, finished
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .due: "Ready to send"
        case .waiting: "Next in line"
        case .scheduled: "Scheduled"
        case .sending: "Sending"
        case .paused: "Paused"
        case .finished: "Finished"
        }
    }

    var systemImage: String {
        switch self {
        case .due: "bell.badge.fill"
        case .waiting: "hourglass"
        case .scheduled: "clock.fill"
        case .sending: "paperplane.fill"
        case .paused: "pause.circle.fill"
        case .finished: "checkmark.circle.fill"
        }
    }
}

extension MailQueue {
    func phase(of batch: MailBatch) -> BatchPhase {
        if runningBatchID == batch.id { return isStopping ? .stopping : .sending }
        if batch.isFinished { return .finished }
        if batch.isPaused { return .paused }
        // A paused queue pauses everything in line.
        if isHeld, batch.isInLine { return .paused }
        if batch.isDue(at: clock) { return .due }
        if batch.isScheduled(at: clock), let date = batch.scheduledFor { return .scheduled(date) }
        return .waiting
    }
}

extension MailQueue.Step {
    /// The step as a line of text, counting down any wait in it.
    var text: Text {
        switch self {
        case .checkingSent(let name, let until?) where until > .now:
            Text("Checking Sent mail for \(name) in \(Text(timerInterval: Date.now...until, countsDown: true)), once Gmail's search has caught up")
        case .awaitingBounces(let until) where until > .now:
            Text("All sent · checking for bounces in \(Text(timerInterval: Date.now...until, countsDown: true))")
        default:
            Text(summary)
        }
    }
}

extension MailBatch {
    /// One line under the batch's name: where it's got to, in a few words.
    func status(in phase: BatchPhase) -> String {
        let mails = pending == 1 ? "1 mail" : "\(pending) mails"
        switch phase {
        case .sending: return "Sending · \(sent + failed) of \(self.mails.count) done"
        case .stopping: return "Pausing after the mail on its way"
        case .waiting: return "Next in line · \(mails)"
        case .paused:
            if let resumeAt { return "Paused · carries on \(resumeAt.queuePhrase)" }
            return "Paused · \(pending) to go"
        case .due: return "Ready to send · \(mails)"
        case .scheduled(let date): return "\(date.queueStamp) · \(mails)"
        case .finished:
            if failed == 0 { return sent == 1 ? "Sent" : "All \(sent) sent" }
            return "\(sent) sent · \(failed) failed"
        }
    }

    /// What the user should know before anything else: why it stopped, else
    /// why mail failed. One note, so the card says one thing.
    var note: String? {
        if isPaused, let pauseReason { return pauseReason }
        guard let summary = failureSummary else { return nil }
        return failed == 1 ? summary : "\(failed) failed: \(summary)"
    }

    /// Started: something has been sent or has failed.
    var hasProgress: Bool { sent + failed > 0 }
}

extension Date {
    /// "Today, 2:20 PM", "Tomorrow, 9:00 AM", "Thu 9 Oct, 2:20 PM".
    var queueStamp: String {
        let time = formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today, \(time)" }
        if calendar.isDateInTomorrow(self) { return "Tomorrow, \(time)" }
        return formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", " + time
    }

    /// `queueStamp` for the middle of a sentence: "queued today, 2:20 PM".
    var queuePhrase: String {
        let calendar = Calendar.current
        return calendar.isDateInToday(self) || calendar.isDateInTomorrow(self)
            ? queueStamp.prefix(1).lowercased() + queueStamp.dropFirst() : queueStamp
    }
}

/// Activity's Queued lane, as list rows: the queue in figures, then every
/// batch as a line — sending, ready to send, paused, next in line,
/// scheduled, finished — grouped under the app's section labels, each opening
/// to its own screen.
///
/// Rows only: Activity owns the list, the navigation, the search and the
/// confirmations (`queueAlerts`).
/// A batch opened from the Queued lane — or, from Finished, one company's
/// part of it.
struct QueueRoute: Hashable {
    let batchID: UUID
    var company: String?
}

struct QueueLaneSections: View {
    let query: String
    let onOpen: (QueueRoute) -> Void
    let onRemove: (MailBatch) -> Void

    @Environment(MailQueue.self) private var queue

    var body: some View {
        let batches = Self.ordered(queue.batches).filter(matches)
        let grouped = Dictionary(grouping: batches) { queue.phase(of: $0).group }

        // Figures for the whole queue, once there's more in it than one line
        // says, or a queue to pause or resume.
        let live = batches.count { $0.isInLine || $0.id == queue.runningBatchID }
        let showsOverview = live > 1 || (live > 0 && (queue.isLineStopped || queue.isRunning))
        if showsOverview {
            QueueOverview(batches: batches)
                .plainRow(top: 8, bottom: 6)
        }

        if batches.isEmpty {
            empty
                .plainRow()
        }

        ForEach(QueueGroup.allCases) { group in
            if let items = grouped[group] {
                // Finished batches are listed one entry per company, each
                // named for it; the rest, one card per batch.
                let entries = group == .finished ? items.flatMap { Self.companyEntries($0) } : items.map { Entry(batch: $0) }
                // Finished carries its own Clear, where the things it clears are.
                GroupHeader(title: group.title, count: entries.count,
                            actionTitle: group == .finished ? "Clear" : nil) {
                    withAnimation(Theme.Motion.snappy) { queue.clearFinished() }
                }
                ForEach(entries) { entry in
                    BatchLine(batch: entry.shown, isSummedUp: showsOverview && live == 1,
                              onRemove: { remove(entry) })
                        .contentShape(.rect)
                        .onTapGesture {
                            Haptics.tap(0.5)
                            onOpen(QueueRoute(batchID: entry.batch.id, company: entry.company))
                        }
                        .plainRow()
                        .swipeActions(edge: .trailing) {
                            if queue.runningBatchID != entry.batch.id {
                                Button("Remove", systemImage: "trash") { remove(entry) }
                                    .tint(.danger)
                            }
                        }
                }
            }
        }
    }

    /// One line in the lane: a whole batch, or one company's part of it.
    struct Entry: Identifiable {
        let batch: MailBatch
        var company: String?
        var id: String { batch.id.uuidString + "|" + (company ?? "") }
        /// What the line shows: the part, named for its company, or the batch.
        var shown: MailBatch { company.map { batch.part(for: $0) } ?? batch }
    }

    static func companyEntries(_ batch: MailBatch) -> [Entry] {
        let companies = batch.companiesInOrder
        guard companies.count > 1 else { return [Entry(batch: batch, company: companies.first)] }
        return companies.map { Entry(batch: batch, company: $0) }
    }

    private func remove(_ entry: Entry) {
        if let company = entry.company, entry.batch.companiesInOrder.count > 1 {
            Haptics.thud()
            withAnimation(Theme.Motion.snappy) { queue.remove(company: company, from: entry.batch.id) }
        } else {
            onRemove(entry.batch)
        }
    }

    @ViewBuilder
    private var empty: some View {
        if !query.isEmpty {
            InlineEmptyState(title: "No results")
        } else {
            InlineEmptyState(title: "Nothing queued")
        }
    }

    private func matches(_ batch: MailBatch) -> Bool {
        guard let search = SearchQuery(query) else { return true }
        // The batch's own title, or any one mail in it — each word in that
        // mail, so "stripe priya" finds the batch holding Priya at Stripe.
        return search.matches(batch.title)
            || batch.mails.contains { search.matches($0.displayName, $0.company, $0.recipient, batch.title) }
    }

    /// Within each group: what's soonest first, and what's done newest first.
    static func ordered(_ batches: [MailBatch]) -> [MailBatch] {
        batches.sorted { lhs, rhs in
            if lhs.isFinished && rhs.isFinished { return lhs.createdAt > rhs.createdAt }
            return (lhs.scheduledFor ?? lhs.createdAt) < (rhs.scheduledFor ?? rhs.createdAt)
        }
    }
}

/// The queue's ways to empty itself, for Activity's ⋯ menu: smallest first.
/// Nothing here touches the batch sending right now, and nothing already sent
/// is unsent — only the queue's record of it goes, after it's written to the
/// history.
struct QueueClearItems: View {
    let onClearAll: () -> Void

    @Environment(MailQueue.self) private var queue

    var body: some View {
        let finished = queue.batches.count(where: \.isFinished)
        let failed = queue.batches.filter { $0.id != queue.runningBatchID }.reduce(0) { $0 + $1.failed }
        let clearable = queue.batches.count { $0.id != queue.runningBatchID }
        Menu("Clear Queue", systemImage: "tray.and.arrow.up") {
            Button("Clear Finished", systemImage: "checkmark.circle") {
                Haptics.tap(0.5)
                withAnimation(Theme.Motion.snappy) { queue.clearFinished() }
            }
            .disabled(finished == 0)
            Button(failed == 0 ? "Clear Failed Mails" : "Clear \(failed) Failed Mail\(failed == 1 ? "" : "s")",
                   systemImage: "exclamationmark.triangle") {
                Haptics.thud()
                withAnimation(Theme.Motion.snappy) { queue.clearFailed() }
            }
            .disabled(failed == 0)
            Divider()
            Button("Clear All…", systemImage: "trash", role: .destructive, action: onClearAll)
                .disabled(clearable == 0)
        }
        .disabled(queue.batches.isEmpty)
    }
}

extension View {
    /// The confirmations removing from the queue asks for: a batch with mail
    /// still to go, and Clear All.
    func queueAlerts(removing: Binding<MailBatch?>, clearingAll: Binding<Bool>) -> some View {
        modifier(QueueAlerts(removing: removing, clearingAll: clearingAll))
    }
}

private struct QueueAlerts: ViewModifier {
    @Binding var removing: MailBatch?
    @Binding var clearingAll: Bool

    @Environment(MailQueue.self) private var queue

    func body(content: Content) -> some View {
        content
            .uniformDeleteAlert(item: $removing,
                                title: { _ in "Remove this batch?" },
                                message: removing.map { batch in
                                    "The \(batch.pending) mail\(batch.pending == 1 ? "" : "s") still to go won't be sent."
                                } ?? "",
                                confirmLabel: "Remove") { batch in
                withAnimation(Theme.Motion.snappy) { queue.remove(batch.id) }
            }
            .uniformDeleteAlert(title: "Clear the queue?",
                                message: clearAllMessage,
                                confirmLabel: "Clear All",
                                isPresented: $clearingAll) {
                withAnimation(Theme.Motion.snappy) { queue.clearAll() }
            }
    }

    private var clearAllMessage: String {
        let waiting = queue.batches.filter { $0.id != queue.runningBatchID }.reduce(0) { $0 + $1.pending }
        let base = waiting == 0
            ? "Mail already sent stays sent."
            : "\(waiting) mail\(waiting == 1 ? "" : "s") still to go won't be sent."
        return queue.isRunning ? base + " The one sending now will finish." : base
    }
}

extension MailQueue {
    /// Removing a batch: at once when nothing's left to send, else after a
    /// confirm (`ask`).
    func remove(_ batch: MailBatch, ask: (MailBatch) -> Void) {
        if batch.pending > 0 {
            ask(batch)
        } else {
            Haptics.thud()
            withAnimation(Theme.Motion.snappy) { remove(batch.id) }
        }
    }
}

// MARK: - Overview

/// The whole queue: what it's doing, how far it's got, and its one button.
private struct QueueOverview: View {
    let batches: [MailBatch]

    @Environment(MailQueue.self) private var queue

    var body: some View {
        // What's in line: not what's finished, or waiting for its day.
        let live = batches.filter { $0.isInLine || $0.id == queue.runningBatchID }
        let total = live.reduce(0) { $0 + $1.mails.count }
        let sent = live.reduce(0) { $0 + $1.sent }
        let failed = live.reduce(0) { $0 + $1.failed }
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(queue.headline)
                        .displayFont(20)
                        .foregroundStyle(.ink)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                    HStack(spacing: 6) {
                        Text("\(sent) of \(total) sent")
                            .foregroundStyle(.inkMuted)
                        if failed > 0 {
                            Text("· \(failed) failed").foregroundStyle(.statusInvalid)
                        }
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                QueueTransport()
            }
            QueueMeter(sent: sent, failed: failed, total: total)
        }
        .padding(16)
        .panel()
        .animation(Theme.Motion.snappy, value: queue.headline)
        .accessibilityElement(children: .contain)
    }
}

/// The queue's one button, round as a music player's: Pause while it sends,
/// Play while it's stopped, Skip while all that's left is a look for bounces,
/// and a spinner for the moment it takes to pause.
struct QueueTransport: View {
    var size: CGFloat = 48

    @Environment(MailQueue.self) private var queue

    private enum Act { case play, pause, skip, stopping }

    private var act: Act? {
        if queue.isStopping { return .stopping }
        if queue.isSettling { return .skip }
        if queue.isLineStopped { return .play }
        return queue.isRunning ? .pause : nil
    }

    var body: some View {
        if let act {
            Button {
                switch act {
                case .play:
                    Haptics.press()
                    queue.playQueue()
                case .pause:
                    Haptics.thud()
                    queue.pauseQueue()
                case .skip:
                    Haptics.tap()
                    queue.skipCheck()
                case .stopping: break
                }
            } label: {
                ZStack {
                    Circle().fill(act == .play ? Color.clay : Color.ink.opacity(0.12))
                    if act == .stopping {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: act == .play ? "play.fill" : act == .pause ? "pause.fill" : "forward.end.fill")
                            .font(.system(size: size * 0.36, weight: .semibold))
                            .foregroundStyle(.ink)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: size, height: size)
                .contentShape(.circle)
            }
            .buttonStyle(BouncyPress())
            .disabled(act == .stopping)
            .animation(Theme.Motion.snappy, value: act)
            .accessibilityLabel(act == .play ? "Resume Queue" : act == .pause ? "Pause Queue"
                                : act == .skip ? "Skip the Check for Bounces" : "Pausing")
        }
    }
}

extension MailQueue {
    /// What the queue is doing, in a few words.
    var headline: String {
        if isStopping { return isSettling ? "Finishing" : "Pausing" }
        if cooldown != nil { return "Waiting on Gmail" }
        if isRunning {
            switch step {
            case .checkingBounces, .awaitingBounces: return "Checking for bounces"
            case .checkingSent: return "Checking Sent mail"
            case .sending(let name): return "Sending to \(name)"
            case .pacing, nil: return "Sending"
            }
        }
        if isLineStopped { return "Paused" }
        let waiting = batches.reduce(0) { $0 + $1.pending }
        return waiting == 1 ? "1 mail waiting" : "\(waiting) mails waiting"
    }
}

/// How far mail has got, as one bar: sent, then failed, then what's to go.
struct QueueMeter: View {
    let sent: Int
    let failed: Int
    let total: Int
    var height: CGFloat = 6

    var body: some View {
        SegmentMeter(segments: [(sent, .statusDone), (failed, .statusInvalid)],
                     total: total, height: height)
    }
}

/// A batch's state as the tile beside its name, in the phase's colour.
private struct PhaseTile: View {
    let phase: BatchPhase
    let tint: Color

    var body: some View {
        HaloMark(symbol: phase.systemImage, tint: tint)
            .symbolEffect(.pulse, isActive: phase == .sending)
    }
}

/// Something the user should read: why a batch stopped, or why mail failed.
private struct QueueNote: View {
    let text: Text
    var systemImage = "exclamationmark.circle.fill"

    init(text: String, systemImage: String = "exclamationmark.circle.fill") {
        self.text = Text(text)
        self.systemImage = systemImage
    }

    init(_ text: Text, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.statusInvalid)
            text
                .foregroundStyle(Color.ink.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetPanel()
    }
}

/// Gmail asked the run to slow down: what it said, and a countdown to the
/// retry. The same mail is tried again then; nothing has been lost.
private struct CooldownNote: View {
    let cooldown: MailQueue.Cooldown

    var body: some View {
        QueueNote(Text("Gmail asked to slow down, so nothing was sent. Trying again in \(Text(cooldown.until, style: .timer).monospacedDigit())\(cooldown.attempt > 1 ? " (wait \(cooldown.attempt) of \(MailQueue.rateLimitBackoff.count))" : "").\n\(cooldown.reason)"),
                  systemImage: "hourglass")
    }
}

extension MailBatch {
    /// The tile's colour: a finished batch with failures isn't a clean tick.
    func tint(in phase: BatchPhase) -> Color {
        phase == .finished && failed > 0 ? .statusInvalid : phase.tint
    }
}

// MARK: - Controls

/// One thing that can be done with a batch right now. The card shows the
/// first two as buttons, the batch's own screen all of them, and holding a
/// card lists them in its menu — one list, so the three never disagree.
private struct BatchControl: Identifiable {
    let title: String
    let systemImage: String
    var isProminent = false
    /// Pauses or plays the whole queue: on the queue's own panel and shelf,
    /// so not repeated on every card.
    var isQueueWide = false
    let action: () -> Void
    var id: String { title }
}

extension MailQueue {
    /// What can be done with `batch` now, most likely first.
    fileprivate func controls(for batch: MailBatch, phase: BatchPhase,
                              askSend: @escaping () -> Void,
                              askLater: @escaping () -> Void) -> [BatchControl] {
        let id = batch.id
        let retryFailed = {
            Haptics.press()
            self.retryFailed(id)
        }
        let retry = BatchControl(title: "Retry Failed", systemImage: "arrow.clockwise", action: retryFailed)
        // Pause and Resume are the whole queue's: one batch paused doesn't
        // hand its turn to the next.
        let pause = BatchControl(title: "Pause Queue", systemImage: "pause.fill", isQueueWide: true) {
            Haptics.thud()
            self.pauseQueue()
        }
        switch phase {
        case .sending where isSettling:
            return [BatchControl(title: "Skip Check", systemImage: "forward.end.fill", isQueueWide: true) {
                Haptics.tap()
                self.skipCheck()
            }]
        case .sending, .waiting:
            return [pause]
        case .stopping:
            return []
        case .paused:
            return [BatchControl(title: "Resume Queue", systemImage: "play.fill", isProminent: true, isQueueWide: true) {
                Haptics.press()
                self.playQueue()
            }]
            // "Retry": beside Resume and Later, and under the failures it means.
            + (batch.failed > 0 ? [BatchControl(title: "Retry", systemImage: "arrow.clockwise") {
                retryFailed()
                self.playQueue()
            }] : [])
            + [BatchControl(title: "Later", systemImage: "clock", action: askLater)]
        case .due:
            return [BatchControl(title: "Send Now", systemImage: "paperplane.fill", isProminent: true, action: askSend),
                    BatchControl(title: "Later", systemImage: "clock", action: askLater)]
        case .scheduled:
            return [BatchControl(title: "Send Now", systemImage: "paperplane.fill", action: askSend),
                    BatchControl(title: "Reschedule", systemImage: "clock", action: askLater)]
        case .finished:
            guard batch.failed > 0 else { return [] }
            return [retry]
        }
    }
}

/// A batch's buttons: equal widths in a row while every label fits whole,
/// a column when one wouldn't — never a squeezed or truncated label.
private struct BatchButtons: View {
    let controls: [BatchControl]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(controls) { button($0) }
            }
            VStack(spacing: 8) {
                ForEach(controls) { button($0) }
            }
        }
    }

    @ViewBuilder
    private func button(_ control: BatchControl) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: control.systemImage)
                .imageScale(.small)
            Text(control.title)
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)

        if control.isProminent {
            Button(action: control.action) { label }
                .filledButton()
                .controlSize(.small)
        } else {
            Button(action: control.action) { label }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(.ink)
                .controlSize(.small)
        }
    }
}

/// The confirm before a batch is sent early, and the sheet that moves it.
private struct BatchPrompts: ViewModifier {
    let batch: MailBatch
    @Binding var confirmingSend: Bool
    @Binding var rescheduling: Bool

    @Environment(MailQueue.self) private var queue

    func body(content: Content) -> some View {
        content
            .confirmAlert(batch.pending == 1 ? "Send this mail now?" : "Send \(batch.pending) mails now?",
                          message: "They can't be unsent.",
                          confirmLabel: "Send",
                          isPresented: $confirmingSend) {
                Haptics.cascade(batch.pending)
                queue.sendNow(batch.id)
            }
            .sheet(isPresented: $rescheduling) {
                ScheduleSendSheet(count: batch.pending, initial: batch.scheduledFor, confirmLabel: "Reschedule") { date in
                    queue.reschedule(batch.id, to: date)
                }
            }
    }
}

// MARK: - Batch line

/// One batch in the queue, set on the line every list uses: its state as a
/// mark, its name, where it's got to — then, only when there's something to
/// show, how far that is, why it stopped, and the two things most worth doing,
/// all under the name.
private struct BatchLine: View {
    let batch: MailBatch
    /// The panel above is about this batch alone, and has its meter.
    let isSummedUp: Bool
    let onRemove: () -> Void

    @Environment(MailQueue.self) private var queue
    @State private var confirmingSend = false
    @State private var rescheduling = false

    var body: some View {
        let phase = queue.phase(of: batch)
        let controls = queue.controls(for: batch, phase: phase,
                                      askSend: { Haptics.press(); confirmingSend = true },
                                      askLater: { rescheduling = true })
        let cooldown = queue.cooldown?.batchID == batch.id ? queue.cooldown : nil
        // What's up next goes by itself; its controls are a hold or a tap
        // away. Pause and Resume are on the queue's panel, right above.
        let buttons = phase == .waiting || phase.group == .scheduled ? [] : controls.filter { !$0.isQueueWide }
        // A finished batch's status already says how far it got.
        let showsMeter = !isSummedUp && phase != .finished && (batch.hasProgress || phase.isRunning)

        VStack(alignment: .leading, spacing: 10) {
            PlainLine(title: batch.companiesLabel, liveDetail: status(phase, isCoolingDown: cooldown != nil)) {
                HaloMark(symbol: cooldown != nil ? "hourglass" : phase.systemImage,
                         tint: cooldown != nil ? .kraft : batch.tint(in: phase), size: Theme.Avatar.large)
                    .symbolEffect(.pulse, isActive: phase == .sending && cooldown == nil)
            } trailing: {}

            VStack(alignment: .leading, spacing: 10) {
                if showsMeter {
                    QueueMeter(sent: batch.sent, failed: batch.failed, total: batch.mails.count)
                }
                if let cooldown {
                    CooldownNote(cooldown: cooldown)
                } else if let note = batch.note {
                    QueueNote(text: note)
                }
                if !buttons.isEmpty {
                    BatchButtons(controls: Array(buttons.prefix(2)))
                }
            }
            .padding(.leading, Theme.Avatar.large + 14)
        }
        .padding(.vertical, 12)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14, style: .continuous))
        .scrollsInAndOut()
        .animation(Theme.Motion.snappy, value: phase)
        .contextMenu {
            ForEach(controls) { control in
                Button(control.title, systemImage: control.systemImage, action: control.action)
            }
            if !phase.isRunning {
                if !controls.isEmpty { Divider() }
                Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
            }
        }
        .modifier(BatchPrompts(batch: batch, confirmingSend: $confirmingSend, rescheduling: $rescheduling))
    }

    private func status(_ phase: BatchPhase, isCoolingDown: Bool) -> Text {
        let done = "\(batch.sent + batch.failed) of \(batch.mails.count) done"
        if isCoolingDown { return Text("Waiting on Gmail · \(done)") }
        if phase == .sending, let step = queue.step {
            switch step {
            // All gone: the panel above says the check is on, so this says how it went.
            case .awaitingBounces, .checkingBounces: return Text(batch.status(in: .finished))
            default: return Text("\(done) · \(step.text)")
            }
        }
        return Text(batch.status(in: phase))
    }
}

// MARK: - Batch detail

/// One batch, person by person. Each mail is written only when it's opened:
/// the list shows who and where it's got to, never the text.
struct BatchDetailView: View {
    let batchID: UUID
    /// Set when opened from one company's entry under Finished: only that
    /// company's mails.
    var company: String?

    @Environment(MailQueue.self) private var queue
    @Environment(JobStore.self) private var jobStore
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    enum Filter: Hashable { case all, waiting, sent, failed }
    @State private var filter: Filter = .all
    @State private var previewing: QueuedMail?
    /// Whose company to go to, once the mail's sheet has gone.
    @State private var pendingCompany: QueuedMail?
    @State private var confirmingRemove = false
    @State private var viewingTemplate: MailTemplate.ID?

    var body: some View {
        Group {
            if let whole = queue.batch(batchID),
               company == nil || whole.mails.contains(where: { $0.company == company }) {
                content(company.map { whole.part(for: $0) } ?? whole)
            } else {
                EmptyScreen(title: "Removed from the queue")
            }
        }
        .paperScreen()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ batch: MailBatch) -> some View {
        let phase = queue.phase(of: batch)
        let mails = batch.mails.filter { mail in
            switch filter {
            case .all: true
            case .waiting: mail.status.isWaiting
            case .sent: mail.status.isSent
            case .failed: mail.status.isFailed
            }
        }
        let showsCompany = batch.companies.count > 1
        return PlainColumn {
            BatchHeader(batch: batch)
                .plainRow(top: 4, bottom: 6)

            SavedTemplatesSection(batch: batch) { viewingTemplate = $0 }

            Group {
                GroupHeader(title: "Mails", count: batch.mails.count)
                SegmentedSelector(segments: [
                    (.all, "All"), (.waiting, "To Go"), (.sent, "Sent"), (.failed, "Failed")
                ], counts: [.failed: batch.failed], selection: $filter)
                    .plainRow(top: 2, bottom: 6)

                ForEach(mails) { mail in
                    QueuedMailRow(mail: mail, showsCompany: showsCompany,
                                  isSending: isInFlight(mail, phase: phase))
                        .contentShape(.rect)
                        .onTapGesture {
                            Haptics.tap(0.5)
                            previewing = mail
                        }
                        .plainRow(top: 4, bottom: 4)
                        // Taking one person out: they won't be mailed. Not for
                        // mail that's gone, or may have (cut off mid-send).
                        .swipeActions(edge: .trailing) {
                            if mail.status.isRemovable && !phase.isRunning {
                                Button("Remove", systemImage: "trash") {
                                    Haptics.thud()
                                    withAnimation(Theme.Motion.snappy) { queue.removeMails([mail.id], from: batchID) }
                                }
                                .tint(.danger)
                            }
                        }
                }

                if mails.isEmpty {
                    InlineEmptyState(title: filter == .failed ? "Nothing failed" : "Nothing here")
                        .plainRow()
                }
            }
        }
        .animation(Theme.Motion.snappy, value: batch.mails.map(\.id))
        .navigationTitle(batch.companiesLabel)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if batch.failed > 0 {
                        Button("Retry Failed", systemImage: "arrow.clockwise") {
                            Haptics.press()
                            queue.retryFailed(batchID)
                        }
                        .disabled(phase.isRunning)
                        Button(batch.failed == 1 ? "Remove Failed Mail" : "Remove \(batch.failed) Failed Mails",
                               systemImage: "exclamationmark.triangle") {
                            Haptics.thud()
                            let failed = Set(batch.mails.filter(\.status.isFailed).map(\.id))
                            withAnimation(Theme.Motion.snappy) { queue.removeMails(failed, from: batchID) }
                        }
                        .disabled(phase.isRunning)
                        Divider()
                    }
                    Button("Remove Batch", systemImage: "trash", role: .destructive) { confirmingRemove = true }
                        .disabled(phase.isRunning)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.ink)
                }
                .accessibilityLabel("More actions")
            }
        }
        .uniformDeleteAlert(title: batch.pending > 0 ? "Remove this batch?" : "Remove from the queue?",
                            message: batch.pending > 0
                                ? "The \(batch.pending) mail\(batch.pending == 1 ? "" : "s") still to go won't be sent."
                                : "Mail already sent stays sent; only this record of the batch goes.",
                            confirmLabel: "Remove",
                            isPresented: $confirmingRemove) {
            // From one company's entry under Finished: just that company.
            if let company, (queue.batch(batchID)?.companiesInOrder.count ?? 0) > 1 {
                queue.remove(company: company, from: batchID)
            } else {
                queue.remove(batchID)
            }
            dismiss()
        }
        .sheet(item: $previewing, onDismiss: {
            if let pendingCompany { showCompany(of: pendingCompany) }
            pendingCompany = nil
        }) { mail in
            QueuedMailPreview(mail: mail, batch: batch) {
                pendingCompany = mail
                previewing = nil
            }
        }
        .navigationDestination(item: $viewingTemplate) { id in
            SavedTemplateView(batch: batch, templateID: id)
        }
    }

    /// The page of the company a mail is going to.
    private func showCompany(of mail: QueuedMail) {
        Task {
            if let id = await jobStore.companyID(ofContact: mail.id) { router.openCompany(id) }
        }
    }

    /// The one mail being handed to Gmail right now.
    private func isInFlight(_ mail: QueuedMail, phase: BatchPhase) -> Bool {
        guard phase.isRunning, case .sending = mail.status else { return false }
        return true
    }
}

/// The top of a batch's screen, set like the scheduled-mail sheet: its state,
/// three figures, the meter, every reason it stopped or failed, and every
/// button. The name is already the screen's title, so it isn't repeated.
private struct BatchHeader: View {
    let batch: MailBatch

    @Environment(MailQueue.self) private var queue
    @State private var confirmingSend = false
    @State private var rescheduling = false

    var body: some View {
        let phase = queue.phase(of: batch)
        let tint = batch.tint(in: phase)
        let controls = queue.controls(for: batch, phase: phase,
                                      askSend: { Haptics.press(); confirmingSend = true },
                                      askLater: { rescheduling = true })
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                PhaseTile(phase: phase, tint: tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(phase == .finished && batch.failed > 0 ? "Done, with failures" : phase.label)
                        .font(.headline)
                        .foregroundStyle(tint)
                    Text(stamp(phase))
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    Metric(value: batch.sent, caption: "sent", tint: .statusDone, size: 24)
                    MetricDivider()
                    Metric(value: batch.failed, caption: "failed",
                           tint: batch.failed > 0 ? .statusInvalid : .inkFaint, size: 24)
                    MetricDivider()
                    Metric(value: batch.pending, caption: "to go", size: 24)
                }
                QueueMeter(sent: batch.sent, failed: batch.failed, total: batch.mails.count)
            }

            let reasons = batch.failureReasons
            if (batch.isPaused && batch.pauseReason != nil) || !reasons.isEmpty {
                VStack(spacing: 6) {
                    if batch.isPaused, let reason = batch.pauseReason {
                        QueueNote(text: reason, systemImage: "pause.circle.fill")
                    }
                    ForEach(reasons, id: \.reason) { item in
                        QueueNote(text: "\(item.count) failed: \(item.reason)", systemImage: "xmark.octagon.fill")
                    }
                }
            }

            if !controls.isEmpty {
                BatchButtons(controls: controls)
            }
        }
        .padding(16)
        .panel(radius: Theme.Radius.hero)
        .animation(Theme.Motion.snappy, value: phase)
        .modifier(BatchPrompts(batch: batch, confirmingSend: $confirmingSend, rescheduling: $rescheduling))
    }

    private func stamp(_ phase: BatchPhase) -> String {
        switch phase {
        case .scheduled(let date): "Goes \(date.queuePhrase)"
        case .sending: "\(batch.sent + batch.failed) of \(batch.mails.count) done"
        default: "Queued \(batch.createdAt.queuePhrase)"
        }
    }
}

/// One person in a batch, and where their mail has got to.
private struct QueuedMailRow: View {
    let mail: QueuedMail
    /// The batch spans companies, so each row says whose.
    let showsCompany: Bool
    let isSending: Bool

    var body: some View {
        PlainLine(title: mail.displayName,
                  detail: showsCompany ? "\(mail.recipient) · \(mail.company)" : mail.recipient,
                  note: failure) {
            HaloMark(text: mail.displayName)
        } trailing: {
            if mail.override != nil {
                Image(systemName: "pencil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.inkFaint)
                    .accessibilityLabel("Written by hand")
            }
            status
        }
        .padding(.vertical, 12)
        .scrollsInAndOut()
    }

    private var failure: String? {
        guard case .failed(let reason) = mail.status else { return nil }
        return QueuedMail.explain(reason)
    }

    @ViewBuilder
    private var status: some View {
        switch mail.status {
        case .pending:
            StatusTag(status: .toGo)
        case .sending:
            if isSending {
                ProgressView().controlSize(.small)
            } else {
                // Cut off mid-send: it's checked in Sent mail before it's retried.
                StatusTag(status: .checking)
            }
        case .sent:
            StatusTag(status: .sent)
        case .failed:
            StatusTag(status: .failed)
        }
    }
}

/// One queued mail, written out now — the first time its text exists.
private struct QueuedMailPreview: View {
    let mail: QueuedMail
    let batch: MailBatch
    let onOpenCompany: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let text = mail.rendered(in: batch)
        NavigationStack {
            PaperList {
                Section("To") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mail.displayName)
                            .font(.subheadline.weight(.semibold))
                        Text(mail.recipient)
                            .font(.caption)
                            .foregroundStyle(.inkMuted)
                    }
                    Button(action: onOpenCompany) {
                        HStack {
                            Label(mail.company, systemImage: "building.2")
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.inkFaint)
                        }
                        .foregroundStyle(.ink)
                    }
                }
                Section("Status") {
                    Label(statusLine, systemImage: mail.status.isFailed ? "exclamationmark.triangle.fill" : "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(mail.status.isFailed ? Color.statusInvalid : Color.inkMuted)
                }
                Section("Written from") {
                    if mail.override == nil, let id = mail.templateID, let name = batch.templateName(for: mail) {
                        NavigationLink {
                            SavedTemplateView(batch: batch, templateID: id)
                        } label: {
                            Label("\(name) · saved copy", systemImage: "doc.text")
                        }
                    } else {
                        Label("Written by hand on the compose screen", systemImage: "pencil")
                            .foregroundStyle(.inkMuted)
                    }
                }
                if let text {
                    Section("Subject") {
                        Text(text.subject).textSelection(.enabled)
                    }
                    Section("Message") {
                        Text(text.body)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                } else {
                    Section {
                        Text("The template this mail was written from is missing.")
                            .foregroundStyle(.inkMuted)
                    }
                }
            }
            .navigationTitle(mail.override == nil ? "Mail" : "Mail · Written by Hand")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var statusLine: String {
        switch mail.status {
        case .pending: "Waiting to go"
        case .sending: "Was being sent when the app closed — it's checked in Sent mail before anything else"
        case .sent(let at, _, _, let recorded):
            "Sent " + at.formatted(date: .abbreviated, time: .shortened) + (recorded ? "" : " · saving to history")
        case .failed(let reason):
            QueuedMail.explain(reason) == reason
                ? "Couldn't send: \(reason)"
                : "Couldn't send. \(QueuedMail.explain(reason))"
                    + (reason.trimmingCharacters(in: .whitespaces).hasPrefix("{") ? "" : "\nGmail said: \(reason)")
        }
    }
}

// MARK: - Saved templates

extension MailBatch {
    /// The name of the saved template `mail` is written from; nil when it was
    /// written by hand.
    func templateName(for mail: QueuedMail) -> String? {
        guard mail.override == nil, let id = mail.templateID else { return nil }
        return templates[id]?.name ?? "Missing template"
    }
}

/// The templates a batch is written from, as it saved them — each opens to the
/// exact text its mails are written from, and says when the one in Templates
/// has been changed since.
private struct SavedTemplatesSection: View {
    let batch: MailBatch
    let onOpen: (MailTemplate.ID) -> Void

    @Environment(TemplateStore.self) private var templateStore

    var body: some View {
        let used = Dictionary(grouping: batch.mails.filter { $0.override == nil }, by: \.templateID)
        let ids = batch.templates.keys.filter { used[$0] != nil }.sorted { name($0) < name($1) }
        let byHand = batch.mails.count { $0.override != nil }
        if !ids.isEmpty || byHand > 0 {
            Group {
                GroupHeader(title: "Written from", count: ids.count)
                ForEach(ids, id: \.self) { id in
                    Button {
                        Haptics.tap(0.5)
                        onOpen(id)
                    } label: {
                        row(id, count: used[id]?.count ?? 0)
                    }
                    .buttonStyle(CardPress())
                    .plainRow(top: 4, bottom: 4)
                }
                if byHand > 0 {
                    Label(byHand == 1 ? "1 mail written by hand" : "\(byHand) mails written by hand", systemImage: "pencil")
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                        .padding(.horizontal, 4)
                        .plainRow(top: 2, bottom: 4)
                }
            }
        }
    }

    private func row(_ id: MailTemplate.ID, count: Int) -> some View {
        PlainLine(title: name(id),
                  detail: "\(count) mail\(count == 1 ? "" : "s") · saved \(batch.createdAt.activityPhrase)",
                  note: SavedTemplateView.change(of: batch.templates[id],
                                                 live: templateStore.templates.first { $0.id == id })) {
            HaloMark(symbol: "doc.text.fill", size: Theme.Avatar.large)
        } trailing: {}
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    private func name(_ id: MailTemplate.ID) -> String { batch.templates[id]?.name ?? "" }
}

/// One of a batch's templates exactly as it was saved when the batch was
/// confirmed — the text every mail on it is written from, placeholders and all.
private struct SavedTemplateView: View {
    let batch: MailBatch
    let templateID: MailTemplate.ID

    @Environment(TemplateStore.self) private var templateStore

    var body: some View {
        let saved = batch.templates[templateID]
        let change = Self.change(of: saved, live: templateStore.templates.first { $0.id == templateID })
        PaperList {
            Section {
                Label("Saved " + batch.createdAt.formatted(date: .abbreviated, time: .shortened)
                      + ", when this batch was confirmed. Its mails are written from this copy as they go.",
                      systemImage: "doc.on.doc")
                    .font(.footnote)
                    .foregroundStyle(.inkMuted)
                if let change {
                    Label(change == "Deleted since"
                          ? "Deleted from Templates since. This batch still sends the copy below."
                          : "Edited in Templates since. This batch still sends the copy below, not the new text.",
                          systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.kraft)
                }
            }
            if let saved {
                Section("Subject") {
                    ChipText(saved.subject.isEmpty ? "No subject" : saved.subject)
                        .textSelection(.enabled)
                }
                Section("Message") {
                    ChipText(saved.content, style: .callout)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(saved?.name ?? "Template")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// How the template in Templates differs from the saved copy, if it does.
    static func change(of saved: MailBatch.TemplateSnapshot?, live: MailTemplate?) -> String? {
        guard let saved else { return nil }
        guard let live else { return "Deleted since" }
        return live.subject == saved.subject && live.content == saved.content ? nil : "Edited since"
    }
}
