import SwiftUI
import UIKit

/// Two fingers drawn down a list tick every row they pass, as in Mail and
/// Files: it starts a selection if there isn't one, and near the top or bottom
/// the list scrolls to meet it. Starting on a ticked row unticks instead.
///
/// The app's lists are stacks rather than `List`s, so the gesture is its own.
/// Rows mark where they are with `sweepRow`.
struct SweepSelect: UIGestureRecognizerRepresentable {
    let selection: ListSelection<String>
    /// Every row, in the order they're listed.
    let ids: [String]
    let rows: SweepRows

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let sweep = context.coordinator
        switch pan.state {
        case .began: sweep.begin(pan, list: self)
        case .changed: sweep.move(list: self)
        case .ended, .cancelled, .failed: sweep.end()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var pan: UIPanGestureRecognizer?
        private weak var scroll: UIScrollView?
        private var list: SweepSelect?
        private var anchor: Int?
        /// What was ticked before the sweep, which it adds to or takes from.
        private var base = Set<String>()
        private var ticks = true
        private var scroller: CADisplayLink?

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.y) > abs(speed.x)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func begin(_ pan: UIPanGestureRecognizer, list: SweepSelect) {
            self.pan = pan
            // From where the fingers came down, not where the pan was noticed.
            var start = pan.location(in: nil)
            start.y -= pan.translation(in: nil).y
            guard let first = list.rows.id(at: start), let index = list.ids.firstIndex(of: first) else { return }
            anchor = index
            base = list.selection.ids
            ticks = !base.contains(first)
            // The list stays where it is while two fingers are on it.
            scroll = list.rows.scrollView
            scroll?.panGestureRecognizer.isEnabled = false
            if !list.selection.isSelecting {
                Haptics.press()
                list.selection.begin(with: [first])
            }
            let link = CADisplayLink(target: self, selector: #selector(scrollAlong))
            link.add(to: .main, forMode: .common)
            scroller = link
            move(list: list)
        }

        func move(list: SweepSelect) {
            self.list = list
            guard let anchor, let pan, let current = list.rows.id(at: pan.location(in: nil)),
                  let index = list.ids.firstIndex(of: current) else { return }
            let swept = Set(list.ids[min(anchor, index)...max(anchor, index)])
            let now = ticks ? base.union(swept) : base.subtracting(swept)
            guard now != list.selection.ids else { return }
            withAnimation(Theme.Motion.quick) { list.selection.ids = now }
        }

        func end() {
            scroller?.invalidate()
            scroller = nil
            scroll?.panGestureRecognizer.isEnabled = true
            scroll = nil
            anchor = nil
            list = nil
        }

        /// Scroll while the fingers are near an edge, faster the nearer.
        @objc private func scrollAlong(_ link: CADisplayLink) {
            guard let pan, let scroll, let list, let window = scroll.window else { return }
            let area = scroll.convert(scroll.bounds, to: window).inset(by: scroll.adjustedContentInset)
            let y = pan.location(in: window).y
            let edge: CGFloat = 70
            let push = y < area.minY + edge ? (y - area.minY - edge) / edge
                : y > area.maxY - edge ? (y - area.maxY + edge) / edge : 0
            guard push != 0 else { return }
            let top = -scroll.adjustedContentInset.top
            let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            let step = min(max(push, -1.5), 1.5) * 600 * (link.targetTimestamp - link.timestamp)
            let next = min(max(scroll.contentOffset.y + step, top), bottom)
            guard next != scroll.contentOffset.y else { return }
            scroll.contentOffset.y = next
            move(list: list)
        }
    }
}

/// Where a list's rows are, asked only while one is being swept.
final class SweepRows {
    private let probes = NSHashTable<Probe>.weakObjects()

    final class Probe: UIView {
        var rowID = ""
    }

    func add(_ probe: Probe) { probes.add(probe) }

    /// The row at `point` in the window, or the nearest above or below it:
    /// the gaps between rows count as part of one.
    func id(at point: CGPoint) -> String? {
        var nearest: (id: String, distance: CGFloat)?
        for probe in probes.allObjects where probe.window != nil {
            let frame = probe.convert(probe.bounds, to: nil)
            let distance = max(frame.minY - point.y, point.y - frame.maxY, 0)
            if distance < nearest?.distance ?? .infinity { nearest = (probe.rowID, distance) }
        }
        return nearest?.id
    }

    var scrollView: UIScrollView? {
        var view: UIView? = probes.allObjects.first { $0.window != nil }
        while let up = view?.superview {
            if let scroll = up as? UIScrollView { return scroll }
            view = up
        }
        return nil
    }
}

private struct SweepProbe: UIViewRepresentable {
    let id: String
    let rows: SweepRows

    func makeUIView(context: Context) -> SweepRows.Probe {
        let probe = SweepRows.Probe()
        probe.isUserInteractionEnabled = false
        rows.add(probe)
        return probe
    }

    func updateUIView(_ probe: SweepRows.Probe, context: Context) { probe.rowID = id }
}

extension View {
    /// A row two fingers can sweep over.
    func sweepRow(_ id: String, in rows: SweepRows) -> some View {
        background { SweepProbe(id: id, rows: rows) }
    }

    @ViewBuilder
    func sweepSelect(_ selection: ListSelection<String>?, ids: [String], in rows: SweepRows) -> some View {
        if let selection {
            gesture(SweepSelect(selection: selection, ids: ids, rows: rows))
        } else {
            self
        }
    }
}
