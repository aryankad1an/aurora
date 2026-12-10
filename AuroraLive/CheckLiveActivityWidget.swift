import ActivityKit
import SwiftUI
import WidgetKit

/// A reply check on the Lock Screen and in the Dynamic Island: what it's
/// reading and how far through the whole check, then what it found. Tapping it
/// opens Activity on the lane with news: Replied, or Bounced when only
/// bounces came.
struct CheckLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CheckActivityAttributes.self) { context in
            LiveCard(face: context.state.face(isStale: context.isStale)) {
                if let figure = context.state.figure { LiveFigure(value: figure) }
            }
            .widgetURL(Self.url(context.state))
        } dynamicIsland: { context in
            let state = context.state
            return liveIsland(state.face(isStale: context.isStale), url: Self.url(state)) {
                if let figure = state.figure { LiveFigure(value: figure) }
            } compact: {
                if let figure = state.figure { Text(figure) } else { Image(systemName: "checkmark") }
            }
        }
    }

    static func url(_ state: CheckActivityAttributes.ContentState) -> URL? {
        URL(string: state.replies == 0 && state.bounced > 0 ? "aurora://activity/bounced" : "aurora://activity/replied")
    }
}

private extension CheckActivityAttributes.ContentState {
    /// How far through, while checking; then how many it found.
    var figure: String? {
        switch phase {
        case .checking: "\(Int((overall * 100).rounded()))%"
        case .done, .stopped: replies + bounced > 0 ? "\(replies > 0 ? replies : bounced)" : nil
        }
    }

    func face(isStale: Bool) -> LiveFace {
        switch phase {
        case .checking where isStale:
            // The app stopped saying so: suspended mid-check.
            return LiveFace(glyph: .symbol("pause.fill"), tint: .kraft, title: Text("Check paused"),
                            line: Text("Open Aurora to finish it"), lineTint: .kraft,
                            meter: [.init(share: overall, tint: .kraft)])
        case .checking:
            return LiveFace(glyph: .symbol("envelope.fill"), title: Text("Checking mail"),
                            line: Text(detail ?? label), meter: [.init(share: overall, tint: .clay)])
        case .done:
            let onlyBounced = bounced > 0 && replies == 0
            return LiveFace(glyph: .symbol(replies > 0 ? "arrowshape.turn.up.left.fill"
                                           : bounced > 0 ? "arrow.uturn.backward" : "checkmark"),
                            tint: onlyBounced ? .kraft : .olive, title: Text(label), line: detail.map { Text($0) })
        case .stopped:
            return LiveFace(glyph: .symbol("pause.fill"), tint: .kraft, title: Text(label),
                            line: note.map { Text($0) }, lineTint: .kraft)
        }
    }
}
