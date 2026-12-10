import ActivityKit
import SwiftUI
import WidgetKit

/// Writing help waiting on the Aurora Writer shortcut, in the Dynamic Island and
/// on the Lock Screen: what was asked and how long it's been writing. Tapping it
/// opens Aurora.
struct WritingLiveActivityWidget: Widget {
    static let openURL = URL(string: "aurora://writing")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WritingActivityAttributes.self) { context in
            LiveCard(face: Self.face(context.state, isStale: context.isStale)) {
                if !context.isStale { Elapsed(since: context.state.startedAt, size: 22, width: 64) }
            }
            .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            let state = context.state, isStale = context.isStale
            return liveIsland(Self.face(state, isStale: isStale), url: Self.openURL) {
                if !isStale { Elapsed(since: state.startedAt, size: 22, width: 64) }
            } compact: {
                if isStale {
                    Image(systemName: "exclamationmark")
                } else {
                    Elapsed(since: state.startedAt, size: 14, width: 44)
                }
            }
        }
    }

    /// Stale once the request has been out longer than Aurora waits.
    private static func face(_ state: WritingActivityAttributes.ContentState, isStale: Bool) -> LiveFace {
        LiveFace(glyph: .symbol("sparkles"), tint: isStale ? .kraft : .clay, title: Text(state.request),
                 line: Text(isStale ? "Stopped waiting" : "Writing with Apple Intelligence"),
                 lineTint: isStale ? .kraft : .inkMuted)
    }
}

/// How long it's been writing, counting up: "0:12".
private struct Elapsed: View {
    let since: Date
    let size: CGFloat
    let width: CGFloat

    var body: some View {
        Text(timerInterval: since...Date.distantFuture, countsDown: false)
            .font(.display(size))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.ink)
            .lineLimit(1)
            .frame(maxWidth: width, alignment: .trailing)
    }
}
