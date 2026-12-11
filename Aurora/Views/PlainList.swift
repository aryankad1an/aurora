import SwiftUI

/// One item of a `PlainList`: a name, a quiet line under it, a status tag,
/// and a star where the list keeps favourites.
struct PlainRow: Identifiable, Equatable {
    let id: String
    let title: String
    var detail: String?
    var status: PlainStatus?
    /// What a company's mark shows. People have none: theirs is their letter,
    /// in a round mark.
    var symbol: String?
    /// Nil for an item that can't be a favourite.
    var isFavourite: Bool?
    /// The letter the A–Z slider files it under. Nil keeps it off the slider.
    var section: String?

    /// The slider's stop for favourites, above A.
    static let favourites = "★"
}

/// Where things stand with a person, as one short tag.
enum PlainStatus: String {
    case replied, sent, bounced, invalid
    /// On file, but with nowhere to send mail to.
    case noAddress = "no address"
    /// In the queue: waiting its turn, refused, or being looked for in Sent.
    case toGo = "to go"
    case failed, checking
    /// A template that would go out with broken text, or with gaps.
    case toFix = "to fix"
    case toCheck = "to check"

    var tint: Color {
        switch self {
        case .replied: .olive
        case .sent, .toGo: .inkMuted
        case .bounced, .failed: .statusInvalid
        case .checking, .toCheck: .kraft
        case .invalid, .toFix: .danger
        case .noAddress: .inkFaint
        }
    }
}

/// What a list says when there's nothing in it, and what can be done about it.
struct PlainEmpty {
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?
}

/// Something the list is cut down to, worn in its search field with a way out.
struct PlainFilter: Identifiable {
    let title: String
    let onClear: () -> Void
    var id: String { title }
}

/// The app's one list: the items, a search field in the bar over them, and an
/// A–Z slider down the right edge once there are enough of them to need one.
/// Companies, and the people at a company, are both this list. The screen it's
/// on gives it its title and buttons.
///
/// Items ease in as they scroll onto the screen and out as they leave it, and
/// holding one opens `rowMenu` for it. While `selection` is selecting, a tap
/// ticks instead of opening; two fingers drawn down the items tick them too.
struct PlainList<RowMenu: View>: View {
    let rows: [PlainRow]
    @Binding var query: String
    var isLoading = false
    /// The fewest items the A–Z slider shows for.
    var sliderMinimum = 20
    /// Whether the items come in one after another, rather than being there.
    var cascades = true
    /// Called as the last items come into view, for the next page.
    var onReachEnd: (() -> Void)?
    /// Told of each item as it comes on screen.
    var onShow: ((String) -> Void)?
    /// Called as the search field is opened.
    var onSearch: (() -> Void)?
    let onOpen: (String) -> Void
    var onFavourite: ((String) -> Void)?
    /// Shown above the items, scrolling with them. A search puts it away.
    var header: AnyView?
    var filter: PlainFilter?
    var empty: PlainEmpty?
    var selection: ListSelection<String>?
    /// An item as a card of its own, for a list of things worth a look inside,
    /// given whether it's ticked while selecting.
    var card: ((String, Bool?) -> AnyView)?
    @ViewBuilder var rowMenu: (String) -> RowMenu

    /// The item the slider is on.
    @State private var pick = IndexPick()
    /// Set once the items are on screen, which brings them in.
    @State private var hasArrived = false
    /// Where the rows are, for two fingers sweeping down them.
    @State private var sweep = SweepRows()
    /// What the items do, kept where an item can reach it without being drawn
    /// again whenever the screen hands over new closures.
    @State private var actions = PlainActions<RowMenu>()
    @FocusState private var isSearching: Bool

    private var isSelecting: Bool { selection?.isSelecting ?? false }

    /// The filter, as the search field's token. Deleting it clears the filter.
    private var tokens: Binding<[PlainFilter]> {
        Binding(get: { filter.map { [$0] } ?? [] },
                set: { if $0.isEmpty { filter?.onClear() } })
    }

    var body: some View {
        list
            .paperScreen()
            .searchable(text: $query, tokens: tokens, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search") { filter in
                Text(filter.title)
            }
            .searchFocused($isSearching)
            .onChange(of: isSearching) { if isSearching { onSearch?() } }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func open(_ id: String) {
        guard let selection, selection.isSelecting else { return onOpen(id) }
        withAnimation(Theme.Motion.quick) {
            if selection.ids.remove(id) == nil { selection.ids.insert(id) }
        }
    }

    /// The item whose arrival asks for the next page: ten from the end, so the
    /// page lands before the list runs out.
    private var endID: String? {
        guard onReachEnd != nil else { return nil }
        return rows.dropLast(10).last?.id ?? rows.last?.id
    }

    /// The slider's stops, or none when a search, or a short list, has no use
    /// for it. All of A to Z is there: a letter nothing files under goes to
    /// the next one that has something.
    private var stops: [IndexSlider.Stop] {
        guard query.isEmpty, rows.count >= sliderMinimum else { return [] }
        var first: [String: String] = [:]
        for row in rows {
            if let section = row.section, first[section] == nil { first[section] = row.id }
        }
        guard first.count > 1 else { return [] }
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
        // Past the last letter there's nothing ahead: the last one it is.
        var next = first["#"] ?? letters.last { first[$0] != nil }.flatMap { first[$0] }
        var stops: [IndexSlider.Stop] = []
        for letter in letters.reversed() {
            next = first[letter] ?? next
            if let next { stops.append(.init(label: letter, rowID: next, isEmpty: first[letter] == nil)) }
        }
        if let id = first[PlainRow.favourites] { stops.append(.init(label: PlainRow.favourites, rowID: id)) }
        stops.reverse()
        if let id = first["#"] { stops.append(.init(label: "#", rowID: id)) }
        return stops
    }

    private var list: some View {
        let stops = stops
        let ids = rows.map(\.id)
        actions.open = open
        actions.favourite = onFavourite
        actions.card = card
        actions.menu = rowMenu
        return ScrollViewReader { proxy in
            ScrollView {
                items
                    .padding(.leading, Theme.Space.gutter)
                    // The stars stay clear of the slider.
                    .padding(.trailing, Theme.Space.gutter + (stops.isEmpty ? 0 : 16))
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    // Results settle into place as the search narrows, and a new
                    // favourite glides to the top.
                    .animation(.smooth(duration: 0.35).paced, value: ids)
                    .contentShape(.rect)
                    .sweepSelect(selection, ids: ids, in: sweep)
            }
            .scrollIndicators(stops.isEmpty ? .automatic : .hidden)
            .scrollDismissesKeyboard(.immediately)
            // Items fade into black beneath the queue's shelf or a toolbar.
            .paperBottomEdge()
            // Once it's drawn: set as it appears, inside a tab not yet on
            // screen, the change could be lost and the items never came in.
            .task {
                guard !hasArrived else { return }
                try? await Task.sleep(for: .milliseconds(1))
                hasArrived = true
            }
            .overlay(alignment: .trailing) {
                if !stops.isEmpty {
                    IndexSlider(stops: stops) { id in
                        pick.rowID = id
                        if let id { proxy.scrollTo(id, anchor: .top) }
                    }
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.3), value: stops.isEmpty)
        }
        .overlay {
            if rows.isEmpty && !isLoading {
                if !query.isEmpty {
                    InlineEmptyState(title: "No results")
                } else if let empty {
                    InlineEmptyState(title: empty.title, actionTitle: empty.actionTitle, action: empty.action)
                }
            }
        }
    }

    private var items: some View {
        // The first screenful comes in one after another; the rest are there.
        let order = Dictionary(rows.prefix(10).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let endID = endID
        return LazyVStack(spacing: card == nil ? 8 : 14) {
            if let header, query.isEmpty, !isSelecting {
                header
                    .modifier(Cascade(order: 0, hasArrived: hasArrived || !cascades))
                    .transition(.opacity)
            }
            ForEach(rows) { row in
                PlainCell(row: row, order: order[row.id], hasArrived: hasArrived || !cascades,
                          isTicked: isSelecting ? selection?.contains(row.id) : nil,
                          isCard: card != nil, pick: pick, sweep: sweep, actions: actions)
                    .equatable()
                    .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity),
                                            removal: .opacity))
                    .onAppear {
                        if row.id == endID { onReachEnd?() }
                        onShow?(row.id)
                    }
            }
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
        }
    }
}

/// The item the A–Z slider is on, held apart from the list so that sliding
/// redraws the items on screen and not the whole of it.
@Observable
private final class IndexPick {
    var rowID: String?
}

/// What a list's items do when they're touched.
private final class PlainActions<RowMenu: View> {
    var open: (String) -> Void = { _ in }
    var favourite: ((String) -> Void)?
    var card: ((String, Bool?) -> AnyView)?
    var menu: ((String) -> RowMenu)?
}

/// An item and everything the list puts on it. Drawn again only when what it
/// shows has changed, so one star in a list of thousands redraws one row.
private struct PlainCell<RowMenu: View>: View, Equatable {
    let row: PlainRow
    let order: Int?
    let hasArrived: Bool
    /// While selecting, whether this one is ticked.
    let isTicked: Bool?
    let isCard: Bool
    let pick: IndexPick
    let sweep: SweepRows
    let actions: PlainActions<RowMenu>

    static func == (a: Self, b: Self) -> Bool {
        // A card draws more than its row says.
        !a.isCard && !b.isCard && a.row == b.row && a.isTicked == b.isTicked
            && a.order == b.order && a.hasArrived == b.hasArrived
    }

    var body: some View {
        PlainItem(row: row, pick: pick, isTicked: isTicked,
                  onOpen: { actions.open($0) },
                  onFavourite: actions.favourite == nil ? nil : { actions.favourite?($0) },
                  card: actions.card)
            .modifier(Cascade(order: order, hasArrived: hasArrived))
            .contentShape(.contextMenuPreview, .rect(cornerRadius: isCard ? Theme.Radius.hero : 14, style: .continuous))
            .contextMenu { PlainMenu(id: row.id, actions: actions) }
            .sweepRow(row.id, in: sweep)
            .scrollsInAndOut()
    }
}

/// What holding an item offers, put together as it's held.
private struct PlainMenu<RowMenu: View>: View {
    let id: String
    let actions: PlainActions<RowMenu>

    var body: some View { actions.menu?(id) }
}

/// Brings an item up into place a beat after the one above it. Without an
/// `order` it's simply there.
private struct Cascade: ViewModifier {
    let order: Int?
    let hasArrived: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isIn = hasArrived || order == nil
        content
            .opacity(isIn ? 1 : 0)
            .offset(y: isIn || reduceMotion ? 0 : 44)
            .scaleEffect(isIn || reduceMotion ? 1 : 0.94)
            .animation(.spring(duration: 0.6, bounce: 0.22).delay(Double(order ?? 0) * 0.055).paced, value: isIn)
    }
}

/// The A–Z down the right edge, as in Contacts. Sliding a finger along it
/// swells the letters near it, raises a glass track under them, and
/// carries the letter beside the finger in a bead of glass.
private struct IndexSlider: View {
    struct Stop: Identifiable, Equatable {
        let label: String
        let rowID: String
        /// Nothing files under it: shown faintly, and goes to the next letter.
        var isEmpty = false
        var id: String { label }
    }

    let stops: [Stop]
    /// Given the row to bring to the top, and nil once the finger lifts.
    let onPick: (String?) -> Void

    /// The stop under the finger. Nil while nobody is touching it.
    @State private var picked: Int?
    /// Where VoiceOver's swipes up and down have got to.
    @State private var spoken = 0

    private let width: CGFloat = 28
    private let inset: CGFloat = 8
    private let beadSize: CGFloat = 56

    var body: some View {
        GeometryReader { space in
            let step = min(17, (space.size.height - inset * 2) / CGFloat(max(stops.count, 1)))
            track(step: step)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                // No room to hit a letter, as over the keyboard: better gone.
                .opacity(step < 9 ? 0 : 1)
                .allowsHitTesting(step >= 9)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Section index")
        .accessibilityValue(stops.indices.contains(spoken) ? stops[spoken].label : "")
        .accessibilityAdjustableAction { direction in
            let next = spoken + (direction == .increment ? 1 : -1)
            guard stops.indices.contains(next) else { return }
            spoken = next
            onPick(stops[next].rowID)
            onPick(nil)
        }
    }

    private func track(step: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                let swell = swell(at: index)
                label(stop, size: min(11, step * 0.7))
                    .foregroundStyle(index == picked ? Color.clay : .inkMuted)
                    .opacity(stop.isEmpty && index != picked ? 0.35 : 1)
                    .scaleEffect(1 + swell * 0.4)
                    .frame(width: width, height: step)
            }
        }
        .padding(.vertical, inset)
        .background {
            if picked != nil {
                Color.clear
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 3)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let picked, stops.indices.contains(picked) {
                label(stops[picked], size: 26)
                    .foregroundStyle(.ink)
                    .frame(width: beadSize, height: beadSize)
                    .glassEffect(.regular.tint(Color.clay.opacity(0.35)), in: .circle)
                    // Clear of the stars.
                    .offset(x: -(width + 40),
                            y: inset + step * (CGFloat(picked) + 0.5) - beadSize / 2)
                    .transition(.scale(scale: 0.3, anchor: .trailing).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { pick(at: $0.location.y, step: step) }
                .onEnded { _ in
                    picked = nil
                    onPick(nil)
                }
        )
        .animation(.snappy(duration: 0.2), value: picked)
    }

    @ViewBuilder
    private func label(_ stop: Stop, size: CGFloat) -> some View {
        if stop.label == PlainRow.favourites {
            Image(systemName: "star.fill").font(.system(size: size * 0.82, weight: .semibold))
        } else {
            Text(stop.label).font(.system(size: size, weight: .semibold))
        }
    }

    /// How much a letter swells: 1 under the finger, 0 three away.
    private func swell(at index: Int) -> CGFloat {
        guard let picked else { return 0 }
        return max(0, 1 - CGFloat(abs(index - picked)) / 3)
    }

    private func pick(at y: CGFloat, step: CGFloat) {
        guard !stops.isEmpty, step > 0 else { return }
        let index = min(max(Int((y - inset) / step), 0), stops.count - 1)
        guard index != picked else { return }
        picked = index
        spoken = index
        Haptics.select()
        onPick(stops[index].rowID)
    }
}

/// How far a list is pulled down past its top, held apart from the screen it's
/// on so that pulling redraws only what follows it.
@Observable
final class ListPull {
    var distance: CGFloat = 0
}

/// Goes down with a list pulled past its top, as the bar over it does.
struct FollowsPull: ViewModifier {
    let pull: ListPull

    func body(content: Content) -> some View {
        content.offset(y: pull.distance)
    }
}

/// The same list for rows that aren't all alike, such as Activity's: groups
/// under labels, each row set in place by `plainRow`.
struct PlainColumn<Content: View>: View {
    /// Told how far it's been pulled down past its top.
    var pull: ListPull?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) { content }
                .padding(.bottom, 24)
        }
        .onScrollGeometryChange(for: CGFloat.self) {
            max(0, -($0.contentOffset.y + $0.contentInsets.top))
        } action: { _, distance in
            pull?.distance = distance
        }
        .swipeActionsContainer()
        .scrollDismissesKeyboard(.immediately)
        // Rows fade into the black under the bar, with no line across them.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .paperBottomEdge()
    }
}

extension View {
    /// One row of a `PlainColumn`, the gutter either side.
    func plainRow(top: CGFloat = 4, bottom: CGFloat = 4) -> some View {
        frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: top, leading: Theme.Space.gutter,
                                bottom: bottom, trailing: Theme.Space.gutter))
    }

    /// A list item's way in and out with the scroll: near either edge it sinks
    /// back and fades, and it comes forward as it arrives.
    func scrollsInAndOut() -> some View {
        scrollTransition(.interactive, axis: .vertical) { item, phase in
            item
                .opacity(phase.isIdentity ? 1 : 0.2)
                .scaleEffect(phase.isIdentity ? 1 : 0.88, anchor: phase.value < 0 ? .bottom : .top)
                .offset(y: phase.value * 14)
        }
    }
}

/// The line every row of people, companies, mail and batches is set on: its
/// mark, its name, a quiet detail under it, and whatever it ends with.
struct PlainLine<Mark: View, Trailing: View>: View {
    let title: String
    var detail: String?
    /// The detail when it's more than words, such as a countdown. It may wrap.
    var liveDetail: Text?
    /// A third line, quieter still: the start of a reply, why a mail failed.
    var note: String?
    @ViewBuilder let mark: Mark
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let lines = typeSize.isAccessibilitySize ? 2 : 1
        HStack(spacing: 14) {
            mark
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.ink)
                    .lineLimit(lines)
                if let liveDetail {
                    liveDetail
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(lines)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.inkFaint)
                        .lineLimit(lines)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

/// Where things stand, as the one-word tag a row wears.
struct StatusTag: View {
    let status: PlainStatus

    var body: some View {
        Text(status.rawValue)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.tint.opacity(0.16), in: .capsule)
            .fixedSize()
    }
}

/// One item: a mark of glass that glows its colour onto the black, the name
/// and its quiet line, a status tag, and the star.
private struct PlainItem: View {
    let row: PlainRow
    let pick: IndexPick
    /// While selecting, whether this one is ticked.
    let isTicked: Bool?
    let onOpen: (String) -> Void
    let onFavourite: ((String) -> Void)?
    let card: ((String, Bool?) -> AnyView)?

    var body: some View {
        Group {
            if let card { card(row.id, isTicked) } else { line }
        }
        .contentShape(.rect)
        .onTapGesture { onOpen(row.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isTicked == true ? [.isButton, .isSelected] : .isButton)
    }

    private var line: some View {
        PlainLine(title: row.title, detail: row.detail) {
            PlainMark(row: row, pick: pick)
                // Ruled out: still on the list, no longer lit.
                .saturation(row.status == .invalid ? 0 : 1)
                .opacity(row.status == .invalid ? 0.45 : 1)
        } trailing: {
            if let status = row.status { StatusTag(status: status) }

            if let isTicked {
                Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isTicked ? Color.clay : Color.inkFaint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 44)
                    .transition(.scale.combined(with: .opacity))
            } else if let isFavourite = row.isFavourite, let onFavourite {
                Button {
                    Haptics.select()
                    onFavourite(row.id)
                } label: {
                    Image(systemName: isFavourite ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isFavourite ? Color.clay : Color.inkFaint)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: isFavourite)
                        .frame(width: 40, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavourite ? "Remove from favourites" : "Add to favourites")
            }
        }
        .padding(.vertical, 12)
    }
}

/// An item's mark, apart from its line so the A–Z slider going by lights it up
/// without drawing the rest again.
private struct PlainMark: View {
    let row: PlainRow
    let pick: IndexPick

    var body: some View {
        HaloMark(text: row.title, symbol: row.symbol, isPicked: pick.rowID == row.id)
    }
}
