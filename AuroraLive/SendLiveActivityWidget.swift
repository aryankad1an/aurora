import ActivityKit
import SwiftUI
import WidgetKit

/// The mail queue on the Lock Screen and in the Dynamic Island: which company
/// it's sending to and who there, how far it's got, and — when the run is
/// waiting on Gmail or on a connection — a countdown to when it carries on. A
/// scheduled batch shows when it goes; once its time has come, a Send button.
/// Tapping anywhere else opens Activity's Queued lane.
struct SendLiveActivityWidget: Widget {
    static let openURL = URL(string: "aurora://activity/queued")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SendActivityAttributes.self) { context in
            LiveCard(face: context.state.face(isStale: context.isStale)) {
                Trailing(state: context.state, isStale: context.isStale)
            }
            .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            let state = context.state, isStale = context.isStale
            return liveIsland(state.face(isStale: isStale), url: Self.openURL) {
                Trailing(state: state, isStale: isStale)
            } compact: {
                Compact(state: state, isStale: isStale)
            }
        }
    }
}

private extension SendActivityAttributes.ContentState {
    /// A scheduled batch whose time has come: the activity went stale at it.
    func isReady(isStale: Bool) -> Bool {
        guard phase == .scheduled else { return false }
        return isStale || (startsAt.map { $0 <= .now } ?? true)
    }

    /// Saying the queue is at work, but the app stopped saying so: it was
    /// suspended or closed mid-run, and nothing goes until it's opened.
    func isFrozen(isStale: Bool) -> Bool {
        guard isStale else { return false }
        switch phase {
        case .sending, .waiting, .pausing, .checking: return true
        case .paused, .done, .scheduled: return false
        }
    }

    var sendNowURL: URL? {
        batchID.flatMap { URL(string: "aurora://queue/send/\($0)") }
    }

    func face(isStale: Bool) -> LiveFace {
        let frozen = isFrozen(isStale: isStale)
        var face = LiveFace(glyph: glyph(frozen: frozen), title: Text(title), line: line(isStale: isStale))
        switch phase {
        case .waiting, .paused: face.tint = .kraft
        case .done: face.tint = .olive
        case .sending, .pausing, .checking, .scheduled: face.tint = frozen ? .kraft : .clay
        }
        if face.tint == .kraft { face.lineTint = .kraft }
        if phase != .scheduled, total > 0 {
            let unit = 1 / Double(total)
            face.meter = [.init(share: unit * Double(sent), tint: phase == .done ? .olive : .clay),
                          .init(share: unit * Double(failed), tint: .kraft)]
        }
        return face
    }

    private func glyph(frozen: Bool) -> LiveFace.Glyph {
        if frozen { return .symbol("pause.fill") }
        return switch phase {
        case .sending: .mark
        case .waiting: .symbol("arrow.clockwise")
        case .pausing, .paused: .symbol("pause.fill")
        case .checking: .symbol("magnifyingglass")
        case .done: .symbol("checkmark")
        case .scheduled: .symbol("clock.fill")
        }
    }

    private func line(isStale: Bool) -> Text {
        if isFrozen(isStale: isStale) { return Text("Open Aurora to carry on") }
        switch phase {
        case .sending:
            if let note { return Text(note) }
            return Text(recipient.map { "To \($0)" } ?? "Sending")
        case .waiting:
            let why = note ?? "Waiting"
            guard let until = resumesAt, until > .now else { return Text("\(why) · retrying") }
            return Text("\(why) · \(Text(timerInterval: Date.now...until, countsDown: true))")
        case .checking:
            return Text(note ?? "Checking for bounces")
        case .pausing:
            return Text("Pausing after this mail")
        case .paused:
            return Text(note.map { "Paused · \($0)" } ?? "Paused")
        case .done:
            var parts = [failed == 0 ? "All sent" : "\(failed) failed"]
            if let bounced { parts.append(bounced == 0 ? "no bounces" : "\(bounced) bounced") }
            return Text(parts.joined(separator: " · "))
        case .scheduled:
            if isReady(isStale: isStale) { return Text("Ready to send") }
            guard let startsAt else { return Text("Scheduled") }
            return Text("Sends at \(startsAt, style: .time)")
        }
    }
}

/// "4/11", or a scheduled batch's mails — once it's time, the button that
/// sends them.
private struct Trailing: View {
    let state: SendActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if state.isReady(isStale: isStale), let url = state.sendNowURL {
            Link(destination: url) {
                Text("Send \(state.total)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.clay, in: .capsule)
            }
        } else if state.phase == .scheduled {
            LiveFigure(value: "\(state.total)")
        } else {
            LiveFigure(value: "\(state.done)", of: "\(state.total)")
        }
    }
}

/// The compact island's right side: the count, a countdown while waiting, or
/// a scheduled batch's time.
private struct Compact: View {
    let state: SendActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if state.phase == .waiting, let until = state.resumesAt, until > .now {
            Text(timerInterval: Date.now...until, countsDown: true)
                .frame(maxWidth: 44)
        } else if state.phase == .scheduled {
            if state.isReady(isStale: isStale) {
                Text("Send").foregroundStyle(.clay)
            } else if let at = state.startsAt {
                Text(at, style: .time)
            }
        } else {
            Text("\(state.done)/\(state.total)")
                .contentTransition(.numericText(value: Double(state.done)))
        }
    }
}
