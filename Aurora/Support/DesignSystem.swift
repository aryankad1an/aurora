import SwiftUI

/// The app's visual vocabulary: surfaces, numbers, headers, chips and the motion
/// that ties them together. Colours and type live in `Palette.swift`, the mark
/// every company, person and state wears in `HaloMark.swift`, and the list of
/// companies and people in `PlainList.swift`.
///
/// The rules these pieces encode:
///
/// - **Black, and glass on it.** Everything raised is one dark pane with light
///   along its upper rim. Buttons and marks are real Liquid Glass; panes are
///   drawn to match it, because a long list of live ones would cost the scroll.
/// - **Colour is light.** A mark glows its colour onto the black. A pane glows
///   only when its colour means something (a reply, a warning), from the edge
///   the eye enters by.
/// - **Serif for figures and titles.** A serif numeral among sans labels reads as
///   a headline without having to be large.
/// - **Few words.** A screen says what's on it, not how to use it.

extension Theme {
    /// Corner radii, largest to smallest: generous, as glass is.
    enum Radius {
        static let hero: CGFloat = 26
        static let card: CGFloat = 22
        static let inner: CGFloat = 14
    }

    enum Space {
        /// The margin every screen's content sits inside. 14, down from 18:
        /// on a phone the four points either side went to every card's text.
        static let gutter: CGFloat = 14
    }

    /// The app's springs, so everything that moves shares one tempo.
    ///
    /// The two originals — `snappy` for things that travel, `quick` for things
    /// that only respond — are joined by three that overshoot. Bounce is used the
    /// same way colour is: it means "this thing is a physical object you just
    /// acted on". A card that dips and springs back is a card you pressed; a
    /// count that settles past its target and returns is a count that *changed*
    /// rather than one that was always that number.
    ///
    /// All at the speed set in Settings → Animation.
    ///
    /// Nothing here bounces for longer than it takes to read the thing that
    /// bounced. `extraBounce` above ~0.3 starts to read as a wobble the user has
    /// to wait out, which is the difference between lively and slow.
    enum Motion {
        static var snappy: Animation { Animation.snappy(duration: 0.26, extraBounce: 0.01).paced }
        /// One thing giving way to another in the same place.
        static var fade: Animation { Animation.easeInOut(duration: 0.3).paced }
        static var quick: Animation { Animation.snappy(duration: 0.16).paced }

        /// Things that arrive or leave: a bar sliding up, a card popping into a
        /// list, a lane swapping. Big enough travel to earn a real overshoot.
        static var bouncy: Animation { Animation.snappy(duration: 0.4, extraBounce: 0.24).paced }

        /// Small things that react: a chip, a badge, a checkmark, a pressed card.
        /// Fast, with the springiest return in the app — it's over before it can
        /// get in the way.
        static var pop: Animation { Animation.spring(response: 0.3, dampingFraction: 0.56).paced }

        /// Figures and meters settling into place — a ring drawing itself, a
        /// number counting up. Slow enough to watch, and it lands twice.
        static var settle: Animation { Animation.snappy(duration: 0.62, extraBounce: 0.3).paced }

        /// Glass surfaces forming, morphing and dissolving. Longer and softer than
        /// `bouncy`, with just enough overshoot to read as surface tension.
        static var liquid: Animation { Animation.spring(duration: 0.55, bounce: 0.2).paced }
    }
}

// MARK: - Scaling serif

/// The editorial serif at a point size that follows Dynamic Type. `Font.display`
/// is a fixed size, which suits figures and logos but left a heading small beside
/// the body text around it at large sizes. Capped at twice its size, so a title
/// stays a title.
private struct DisplayFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let base: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        base = size
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.display(min(size, base * 2), weight: weight))
    }
}

extension View {
    /// A serif heading that scales with the reader's text size.
    func displayFont(_ size: CGFloat, weight: Font.Weight = .semibold,
                     relativeTo style: Font.TextStyle = .title3) -> some View {
        modifier(DisplayFont(size: size, weight: weight, relativeTo: style))
    }
}

// MARK: - Surfaces

/// A raised surface: a dark pane lit along its upper rim and, when the card's
/// state is worth saying in colour, glowing it from the leading edge.
struct Panel: ViewModifier {
    var accent: Color?
    var radius: CGFloat = Theme.Radius.card

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(Color.paperRaised)
                    shape.fill(RadialGradient(colors: [(accent ?? .clear).opacity(0.26), .clear],
                                              center: .leading, startRadius: 0, endRadius: 240))
                }
            }
            .clipShape(shape)
            .overlay { GlassRim(shape: shape, tint: accent) }
    }
}

/// The light along a pane's edge: bright where it catches from above, nearly
/// gone at the bottom.
struct GlassRim<S: InsettableShape>: View {
    let shape: S
    var tint: Color?

    var body: some View {
        let light = tint?.mix(with: .white, by: 0.4) ?? .white
        shape
            .strokeBorder(LinearGradient(colors: [light.opacity(0.22), light.opacity(0.06)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

extension View {
    /// A plain raised surface.
    func panel(radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(Panel(accent: nil, radius: radius))
    }

    /// A recessed block inside a panel: a group of related facts set apart
    /// from the rest of the card, the way the link tiles are.
    func insetPanel() -> some View {
        background(Color.paperSunken, in: .rect(cornerRadius: Theme.Radius.inner, style: .continuous))
    }

    /// A raised surface whose glow states the row's condition.
    func panel(accent: Color, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(Panel(accent: accent, radius: radius))
    }

    /// A surface whose glow is conditional: nil means an unlit card. One
    /// modifier either way, so a card gaining or losing its glow stays the same
    /// view and the glow fades in, rather than the card being rebuilt.
    func panelAccented(_ accent: Color?, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(Panel(accent: accent, radius: radius))
    }

    /// The app's standard arrival: scale up from slightly small while fading in.
    /// Paired with `Theme.Motion.bouncy` it reads as the view springing into the
    /// space rather than being cross-faded into it.
    func popIn(anchor: UnitPoint = .center) -> some View {
        transition(LiquidMaterialize(scale: 0.86, anchor: anchor))
    }
}

/// A card dips and springs back while it's held.
///
/// No haptic. The system's controls don't knock on touch-down, and a knock on
/// press fired whenever a scroll happened to start on a card — every flick
/// through a feed buzzed. Haptics in the app mark things that *happened* (a
/// send, a delete, a selection), not fingers landing.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressBody(isPressed: configuration.isPressed,
                  scale: 0.972, dim: 0.82) {
            configuration.label
        }
    }
}

/// The same idea at small-control scale: a deeper dip.
struct BouncyPress: ButtonStyle {
    var scale: CGFloat = 0.88

    func makeBody(configuration: Configuration) -> some View {
        PressBody(isPressed: configuration.isPressed,
                  scale: scale, dim: 1) {
            configuration.label
        }
    }
}

/// The shared body behind both press styles.
///
/// It exists as a `View` rather than living in `makeBody` because a `ButtonStyle`
/// can't read the environment directly, and Reduce Motion has to be honoured here
/// above anywhere else in the app: this is the one treatment that fires on
/// essentially every tap. With it on, the dip is dropped and the button reports
/// itself through opacity alone — the *feedback* is kept, only the movement is
/// spent.
private struct PressBody<Label: View>: View {
    let isPressed: Bool
    let scale: CGFloat
    let dim: Double
    @ViewBuilder var label: Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .opacity(isPressed ? dim : 1)
            // Not the springy `pop`: a card wobbling under a held finger reads
            // as lag. The system's highlight is quick and flat.
            .animation(reduceMotion ? Theme.Motion.quick : Theme.Motion.snappy, value: isPressed)
    }
}

// MARK: - Buttons

extension View {
    /// The one filled action on a surface: clay (or `tint`) glass, white label.
    ///
    /// The white is stated, not inherited. Prominent glass draws a label's *icon*
    /// in the tint colour unless told otherwise, which is how the plus on a clay
    /// "Add Contact" button vanished into the clay behind it.
    func primaryButton(_ tint: Color = .clay) -> some View {
        buttonStyle(.glassProminent)
            .tint(tint)
            .foregroundStyle(.white)
    }

    /// A secondary action beside or below a primary one: clear glass.
    func secondaryButton() -> some View {
        buttonStyle(.glass)
    }

    /// A filled action that sits *on* a glass bar or capsule. Solid rather than
    /// glass: glass on glass is two panes rendering at once, and the inner one
    /// visibly trailed the bar whenever it moved.
    ///
    /// - Parameter label: the label's colour. White suits clay; on a light fill
    ///   such as kraft white reads at about 2:1 and fails contrast, so those
    ///   pass `.paper` instead.
    func filledButton(_ tint: Color = .clay, label: Color = .white) -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(tint)
            .foregroundStyle(label)
    }
}

// MARK: - Screens and lists

extension View {
    /// The ground behind a whole screen, edge to edge: plain black, with nothing
    /// drawn on it. Every state of a screen sits on it — a spinner, an empty
    /// state, a list — so none of them can show the bare window instead.
    func paperScreen() -> some View {
        background {
            Color.paper
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    /// A `List` laid out as a column of cards. It paints no ground of its own, so
    /// the screen's black shows between the cards.
    func cardList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modifier(CardListEdges())
            // Rows are as tall as their cards, not padded up to the system's 44pt
            // minimum — a day label in Activity is shorter than that.
            .environment(\.defaultMinListRowHeight, 0)
    }

    /// One card in a `cardList`: no separator, no row fill, the gutter either side.
    ///
    /// Apply it to each row, never to a `Section`. Set on a section it reaches
    /// the rows through the list's traits, and a row the list rebuilds in place
    /// (its content changed while on screen) can come back without it — its
    /// card then runs almost to the screen's edges.
    func cardRow(top: CGFloat = 4, bottom: CGFloat = 4) -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: Theme.Space.gutter,
                                      bottom: bottom, trailing: Theme.Space.gutter))
    }

}

/// How a `cardList` meets the bars floating over it.
///
/// Cards scrolling under the bottom bar, or under the search field while it's
/// in use, stayed sharp and legible there: a company name printed across the
/// search text. On this black ground the system's soft fade barely shows, so
/// the bottom dissolves into `PaperFloor`, and the top goes hard only while
/// searching, when the field sits there with results running under it.
private struct CardListEdges: ViewModifier {
    @Environment(\.isSearching) private var isSearching

    func body(content: Content) -> some View {
        content
            .paperBottomEdge()
            .scrollEdgeEffectStyle(isSearching ? .hard : .automatic, for: .top)
    }
}

extension View {
    /// Content scrolling under the bottom bar dissolves into black,
    /// in place of the system's scroll-edge backdrop, which on this ground
    /// is a plain dark band. Apply it to the scroll view; `cardList`,
    /// `PaperForm` and `PaperList` already have it.
    func paperBottomEdge() -> some View {
        scrollEdgeEffectHidden(true, for: .bottom)
            .overlay(alignment: .bottom) { PaperFloor() }
    }
}

/// The strip of black under the bottom bar: as tall as the bar's safe area,
/// fading in over its top few points and opaque below, like the
/// ground it covers.
private struct PaperFloor: View {
    private static let fade: CGFloat = 24

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.safeAreaInsets.bottom
            if height > Self.fade {
                Color.paper
                    .frame(width: proxy.size.width, height: height)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: Self.fade / height),
                            .init(color: .black, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .offset(y: proxy.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A whole screen that's still loading: a spinner, on black.
struct LoadingState: View {
    var label: String?

    var body: some View {
        Group {
            if let label { ProgressView(label) } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperScreen()
        .transition(.opacity)
    }
}

/// A spinner as the last row of a list, while its next page loads.
struct LoadingRow: View {
    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
    }
}

/// A list's multi-select mode: whether it's on, and what's ticked.
///
/// Every list with a Select mode used to carry its own copy of the same three
/// functions — enter, enter-by-holding-a-row, exit — with the same haptics and
/// the same spring. This is that, once.
///
/// A class, not a struct, on purpose. A mutating method on a `@State` struct
/// writes the new value back only *after* it returns — outside its own
/// `withAnimation` — so entering and leaving the mode quietly stopped animating.
/// Here the state changes inside the animation, where it belongs.
///
/// The mode is stored as the `List`'s own `EditMode`, handed to it as a real
/// binding by `listRows`, rather than derived into a `.constant`. That's what
/// lets the list switch it on by itself: a two-finger drag down the rows starts
/// the multi-select *and* the mode in one stroke, as it does in Files and Mail.
@Observable
final class ListSelection<ID: Hashable> {
    var editMode: EditMode = .inactive
    var ids = Set<ID>()

    var isSelecting: Bool { editMode.isEditing }
    var count: Int { ids.count }
    func contains(_ id: ID) -> Bool { ids.contains(id) }

    /// From a menu: the mode opens with nothing picked.
    func enter() {
        ids = []
        Haptics.press()
        withAnimation(Theme.Motion.liquid) { editMode = .active }
    }

    /// From a row's context menu: the mode opens with those rows already picked,
    /// which is the whole reason to have asked from *that* row.
    func begin(with ids: Set<ID>) {
        withAnimation(Theme.Motion.liquid) {
            self.ids = ids
            editMode = .active
        }
    }

    func exit() {
        Haptics.tap(0.5)
        withAnimation(Theme.Motion.liquid) {
            editMode = .inactive
            ids = []
        }
    }
}

extension View {
    /// The row interaction every card list in the app shares, done the way the
    /// system's own lists (Files, Mail, Notes) do it — by the `List`, not by
    /// gestures on the rows:
    ///
    /// - a tap opens the row (`open`), and in selection mode ticks it instead;
    /// - a hold lifts the row into its context menu (`menu`), with the list's
    ///   own preview and haptics — or, in selection mode, the menu for
    ///   everything ticked;
    /// - a two-finger drag down the rows enters selection mode and sweeps a
    ///   range into it;
    /// - swipe actions and scrolling are never contested by a row gesture.
    ///
    /// Rows used to be `Button`s with a simultaneous long-press on top. Every
    /// touch that started a scroll pressed the card (a dip, a knock), the
    /// long-press sat in the scroll view's way, a hold raced the context menu
    /// where a row had one, and the mode's `.constant` edit mode left the
    /// two-finger gesture nothing to switch on. Here the rows are plain views
    /// and the cell does all of it.
    ///
    /// Only tagged rows take part (a `ForEach` over the selection's IDs tags its
    /// rows itself), so a header card or a disclosure row in the same `List` is
    /// neither opened, menu'd, nor selectable.
    func listRows<ID: Hashable, MenuContent: View>(
        _ selection: ListSelection<ID>,
        open: @escaping (ID) -> Void,
        @ViewBuilder menu: @escaping (Set<ID>) -> MenuContent
    ) -> some View {
        environment(\.editMode, Binding { selection.editMode } set: { selection.editMode = $0 })
            .contextMenu(forSelectionType: ID.self, menu: menu) { ids in
                // A tap is one row; a primary action on a multi-row set (a
                // keyboard Return over a selection) has no single thing to open.
                guard !selection.isSelecting, ids.count == 1, let id = ids.first else { return }
                open(id)
            }
    }
}

/// A row's one action as a 36pt bead of glass: a contact's send, a bounce's
/// Mark Invalid. Never a text capsule beside wrapping text: at large sizes the
/// word took the room the row's own name needed.
struct CircleIconButton: View {
    let systemImage: String
    var tint: Color = .ink
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { GlassBead(systemImage: systemImage, tint: tint) }
            .buttonStyle(BouncyPress(scale: 0.82))
            .accessibilityLabel(accessibilityLabel)
    }
}

/// The face of a round glass button, for the ones that aren't a plain
/// `Button`: a menu's label, a link.
struct GlassBead: View {
    let systemImage: String
    var tint: Color = .ink
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
            .contentTransition(.symbolEffect(.replace))
    }
}

// MARK: - Numbers

/// Parts of a whole as one rounded bar: each segment in its colour, in order,
/// over a sunken track standing for whatever's left. A queue's sent and
/// failed mail, a company's replied and contacted people.
struct SegmentMeter: View {
    let segments: [(count: Int, color: Color)]
    let total: Int
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let unit = total > 0 ? proxy.size.width / CGFloat(total) : 0
            HStack(spacing: 0) {
                ForEach(segments.indices, id: \.self) { index in
                    Rectangle()
                        .fill(segments[index].color)
                        .frame(width: unit * CGFloat(max(segments[index].count, 0)))
                }
                Spacer(minLength: 0)
            }
            .background(Color.paperSunken)
            .clipShape(.capsule)
        }
        .frame(height: height)
        .animation(Theme.Motion.settle, value: segments.map(\.count))
        .animation(Theme.Motion.settle, value: total)
        .accessibilityHidden(true)
    }
}


/// A metric set the way every metric in the app is set: serif figures over a
/// sans caption, monospaced so digits don't jitter when they change.
///
/// Usually a count; `text` takes a figure that isn't one — "3d ago", "—".
struct Metric: View {
    let text: String
    var caption: String
    var tint: Color = .ink
    var size: CGFloat = 26
    var alignment: HorizontalAlignment = .center

    init(value: Int, caption: String, tint: Color = .ink, size: CGFloat = 26,
         alignment: HorizontalAlignment = .center) {
        self.init(text: "\(value)", caption: caption, tint: tint, size: size, alignment: alignment)
    }

    init(text: String, caption: String, tint: Color = .ink, size: CGFloat = 26,
         alignment: HorizontalAlignment = .center) {
        self.text = text
        self.caption = caption
        self.tint = tint
        self.size = size
        self.alignment = alignment
    }

    /// Drives the kick. Held for a beat and released, so the figure overshoots
    /// on the way out and springs back rather than easing to a new size.
    @State private var kicked = false
    /// Whether this metric has already rendered once. `task(id:)` fires on first
    /// appearance as well as on every change, and a screen where every figure
    /// kicks as it loads reads as a glitch rather than as an update.
    @State private var settled = false

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(text)
                .font(.display(size))
                .lineLimit(1)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(tint)
                // Only the figure kicks, not the caption — scaling the pair would
                // move the baseline of every metric in a row of them.
                .scaleEffect(kicked ? 1.16 : 1)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: alignment == .center ? .infinity : nil,
               alignment: alignment == .center ? .center : .leading)
        .animation(Theme.Motion.settle, value: text)
        .task(id: text) {
            guard settled else { settled = true; return }
            withAnimation(Theme.Motion.pop) { kicked = true }
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(Theme.Motion.pop) { kicked = false }
        }
    }
}

/// A thin vertical rule between metrics.
struct MetricDivider: View {
    var height: CGFloat = 28

    var body: some View {
        Rectangle()
            .fill(Color.hairline)
            .frame(width: 1, height: height)
    }
}

// MARK: - Headers

/// A section header with an optional count, small and muted so it reads as a
/// label rather than as content.
struct SectionLabel: View {
    let title: String
    var count: Int?
    var tint: Color = .inkMuted

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            if let count {
                Text("\(count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
    }
}

/// The label over a group in a list of plain rows, with the one thing that can
/// be done to all of it at the end of the line.
struct GroupHeader: View {
    let title: String
    var count: Int?
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            SectionLabel(title: title, count: count)
            if let actionTitle {
                Button(actionTitle) {
                    Haptics.tap(0.5)
                    action()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.clay)
                .buttonStyle(.plain)
            }
        }
        .plainRow(top: 14, bottom: 2)
    }
}

// MARK: - Selector

/// The app's segmented control: a capsule of words, a pill of light behind
/// the one picked. It slides to the next, and only it: nothing here is live
/// glass, which re-rendered on every switch.
///
/// A segment can carry a count, as a badge beside its word. The system's
/// control can only show text, which ran the number into the word.
struct SegmentedSelector<Value: Hashable>: View {
    let segments: [(value: Value, title: String)]
    /// How many of something a segment holds. None, or zero, shows nothing.
    var counts: [Value: Int] = [:]
    @Binding var selection: Value

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(segments, id: \.value) { segment($0.value, $0.title) }
        }
        .padding(3)
        .background(Color.paperRaised, in: .capsule)
        .overlay { GlassRim(shape: Capsule()) }
        // Equal parts of one line: past this the words would be cut short.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ value: Value, _ title: String) -> some View {
        let isPicked = value == selection
        let count = counts[value] ?? 0
        return Button {
            withAnimation(.page(duration: 0.3)) { selection = value }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(isPicked ? .semibold : .medium))
                    .minimumScaleFactor(0.8)
                if count > 0 { CountBadge(count: count) }
            }
            .lineLimit(1)
            .foregroundStyle(isPicked ? Color.ink : .inkMuted)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background {
                if isPicked {
                    Capsule().fill(Color.ink.opacity(0.14))
                        .matchedGeometryEffect(id: "picked", in: namespace)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// A number on a small round ground: how many of something are waiting.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.ink)
            .contentTransition(.numericText())
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.clay, in: .capsule)
            .fixedSize()
    }
}

// MARK: - Forms

/// The app's form chrome, in one place: black ground, dark rows.
///
/// Every editor in the app is a `Form` — the system's row layout, keyboard
/// handling and field semantics are worth keeping — but the default grouped
/// background is the neutral grey the rest of the app was moved off. Wrapping
/// rather than modifying is what makes the row colour reachable: `listRowBackground`
/// has to be applied to the rows, so the content is the thing that carries it.
///
/// Use this in place of `Form` everywhere, so a new editor can't quietly ship in
/// the system palette.
struct PaperForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            content
                .listRowBackground(Color.paperRaised)
        }
        .scrollContentBackground(.hidden)
        .paperBottomEdge()
        .paperScreen()
    }
}

/// The one action a form leads to: a full-width button under its rows, with a
/// spinner in place of its title while it works.
struct FormButton: View {
    let title: String
    var isBusy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .fontWeight(.semibold)
                    .opacity(isBusy ? 0 : 1)
                if isBusy {
                    // The large button would draw it larger than its title,
                    // and grow to fit.
                    ProgressView().controlSize(.regular).tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .primaryButton()
        .controlSize(.large)
        // The system's disabled glass is still bright enough to look tappable.
        .opacity(isEnabled || isBusy ? 1 : 0.45)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        .accessibilityLabel(title)
    }
}

/// The same treatment for the read-only `List`s (a sent mail, a send history).
struct PaperList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            content
                .listRowBackground(Color.paperRaised)
        }
        .scrollContentBackground(.hidden)
        .paperBottomEdge()
        .paperScreen()
    }
}

// MARK: - Titles

extension View {
    /// A tab's title: its name, in large serif, under the buttons, scrolling
    /// up out of the way with the page. The first tab's is the app's, which is
    /// what the launch screen's word turns into.
    func tabTitle(_ tab: AppTab) -> some View {
        navigationTitle(tab == .companies ? "Aurora" : tab.title)
            .toolbarTitleDisplayMode(.large)
    }

    /// The title of a screen opened from another: small, in the middle of the
    /// bar, beside the way back.
    func pageTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// The search field under a title, there the whole time.
    func barSearch(_ text: Binding<String>) -> some View {
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
    }
}

// MARK: - Empty state

/// Nothing here: said in a few quiet words, with a button when there's
/// something to do about it. A message is for a state that isn't simply empty,
/// such as a load that failed.
struct InlineEmptyState: View {
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.inkMuted)
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.inkFaint)
            }
            if let actionTitle, let action {
                Button(actionTitle) {
                    Haptics.tap()
                    action()
                }
                .secondaryButton()
                .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 20)
        .popIn()
    }
}

/// The same, as a whole screen.
struct EmptyScreen: View {
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        InlineEmptyState(title: title, message: message, actionTitle: actionTitle, action: action)
            .frame(maxHeight: .infinity)
            .paperScreen()
    }
}

// MARK: - Wrapping layout

/// Lays its children out left to right, wrapping onto a new line when the next
/// one won't fit — for chips, whose count and widths aren't known up front. A
/// horizontal scroll view hid everything past the edge; this shows it all.
struct WrappingHStack: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = Self.size(of: subviews[index], within: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    /// A subview's size, one line wide if it fits and otherwise as wide as the row
    /// with the height it then needs. Measuring a too-wide item at its one-line
    /// height let a chip that wraps spill over the row beneath it.
    private static func size(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > width, width.isFinite else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = Self.size(of: subviews[index], within: width)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
