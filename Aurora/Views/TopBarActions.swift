import SwiftUI

/// The screen's main verb: the glyph at the front of the top bar's capsule.
struct TopBarPrimary {
    let title: String
    let systemImage: String
    /// Working on it: the glyph turns in place. Still tappable — the action
    /// decides what a tap means meanwhile (Activity's shows the check's
    /// progress), since a control that ignores taps reads as broken.
    var isBusy = false
    let action: () -> Void
}

extension View {
    /// The top bar every list shares: one Liquid Glass capsule at the
    /// trailing edge holding the screen's main verb and the `⋯` menu with
    /// everything else. It's hidden while the screen is selecting, when
    /// `selectionActions` owns the bar, with Select All and Done.
    ///
    /// The capsule greets each arrival: its glyphs bounce in one after the other,
    /// a ripple running along the glass. Items in the `⋯` go in the same order
    /// everywhere: things to add, Select, a divider, then view options. Select
    /// stays listed, disabled, when there's nothing to select, so a menu never
    /// changes shape or opens empty.
    func topBarActions<More: View>(
        _ primary: TopBarPrimary?,
        isHidden: Bool = false,
        @ViewBuilder more: () -> More
    ) -> some View {
        topBarActions(primary, isHidden: isHidden, more: more) { EmptyView() }
    }

    /// The same, with more buttons at the leading edge, over a tab's title:
    /// what changes what's listed, rather than adding to it.
    func topBarActions<More: View, Leading: View>(
        _ primary: TopBarPrimary?,
        isHidden: Bool = false,
        @ViewBuilder more: () -> More,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        modifier(TopBarActions(primary: primary, isHidden: isHidden, more: more(), leading: leading()))
    }
}

private struct TopBarActions<More: View, Leading: View>: ViewModifier {
    let primary: TopBarPrimary?
    let isHidden: Bool
    let more: More
    let leading: Leading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bumped on every arrival; each glyph bounces when its own count changes,
    /// the menu's a beat after the verb's, so the ripple travels.
    @State private var primaryArrival = 0
    @State private var moreArrival = 0

    /// The gap between the verb's bounce and the dots', long enough to read as a
    /// wave and short enough to finish before the eye has left the bar.
    private static var ripple: Duration { .milliseconds(90) }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if !isHidden {
                    if Leading.self != EmptyView.self {
                        ToolbarItemGroup(placement: .topBarLeading) { leading.tint(.ink) }
                    }
                    if let primary {
                        ToolbarItem(placement: .topBarTrailing) { primaryButton(primary) }
                    }
                    ToolbarItem(placement: .topBarTrailing) { moreMenu }
                }
            }
            .onAppear(perform: arrive)
    }

    private func primaryButton(_ primary: TopBarPrimary) -> some View {
        Button {
            Haptics.tap()
            primary.action()
        } label: {
            Image(systemName: primary.systemImage)
                .foregroundStyle(.ink)
                .symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: primaryArrival)
                .symbolEffect(.rotate.byLayer, options: .repeat(.continuous), isActive: primary.isBusy)
        }
        .accessibilityLabel(primary.title)
    }

    private var moreMenu: some View {
        Menu {
            more
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.ink)
                .symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: moreArrival)
        }
        .accessibilityLabel("More actions")
    }

    private func arrive() {
        guard !reduceMotion else { return }
        Task {
            primaryArrival += 1
            try? await Task.sleep(for: primary == nil ? .zero : Self.ripple)
            moreArrival += 1
        }
    }
}

/// Starts a selection, from the leading edge of the top bar.
struct SelectButton: View {
    let action: () -> Void

    var body: some View {
        Button("Select", systemImage: "checkmark.circle", action: action)
    }
}
