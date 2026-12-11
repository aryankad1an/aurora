import SwiftUI

/// The app's four places, along the bar at the bottom.
enum AppTab: String, CaseIterable, Identifiable {
    case companies, activity, templates, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .companies: "Companies"
        case .activity: "Activity"
        case .templates: "Templates"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .companies: "building.2"
        case .activity: "tray.full"
        case .templates: "doc.plaintext"
        case .settings: "gearshape"
        }
    }
}

/// Where the app is, and how a screen in one place leads to another: a mail
/// to its company, a company to its mail, a template to who it's for.
@Observable
final class AppRouter {
    var tab: AppTab = .companies {
        willSet { TabSlide.slide(from: tab, to: newValue) }
    }
    /// What's pushed over the list of companies.
    var path = NavigationPath()
    /// A search for Activity to open on. Taken once it has.
    var mailSearch: String?
    /// Asks the list of companies to start a selection. Taken once it has.
    var isChoosing = false

    func openCompany(_ id: String) {
        path = NavigationPath([id])
        tab = .companies
    }

    /// Every mail sent to the people at `company`.
    func openMail(at company: String) {
        mailSearch = company
        tab = .activity
    }

    /// Pick companies to send to.
    func chooseCompanies() {
        path = NavigationPath()
        tab = .companies
        isChoosing = true
    }

    func reset() {
        tab = .companies
        TabSlide.forget()
        path = NavigationPath()
        mailSearch = nil
        isChoosing = false
    }
}

/// The app, with its bar. The bar shrinks out of the way as a list scrolls,
/// and makes room for a selection's toolbar. Mail going out, or waiting, sits
/// on a shelf above it.
struct AppTabs: View {
    /// False while the app is still loading, when the word "Aurora" is all
    /// there is.
    let isRevealed: Bool

    @Environment(AppRouter.self) private var router
    @Environment(JobStore.self) private var jobStore
    @Environment(MailQueue.self) private var mailQueue
    @Environment(ReplySync.self) private var replySync
    @Environment(SelectionChrome.self) private var chrome
    private let notifications = NotificationRouter.shared

    /// Follows `isRevealed` a beat behind: the launch screen's word rises and
    /// goes first, then the title, the list and the bar come in.
    @State private var showsContent: Bool

    init(isRevealed: Bool) {
        self.isRevealed = isRevealed
        _showsContent = State(initialValue: isRevealed)
    }

    private var showsBar: Bool { showsContent && !chrome.isSelecting }

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            ForEach(AppTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    screen(tab)
                        .undoBanner()
                        .toolbarVisibility(showsBar ? .visible : .hidden, for: .tabBar)
                }
                // Addresses waiting to be fixed or ruled out.
                .badge(tab == .activity ? jobStore.bouncedContacts(from: replySync).count : 0)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: showsBar && mailQueue.isActive) {
            SendQueueBar {
                mailQueue.acknowledge()
                mailQueue.isOpenRequested = true
            }
            // The shelf is as tall as the system makes it.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .task(id: isRevealed) {
            guard isRevealed else {
                showsContent = false
                router.reset()
                return
            }
            guard !showsContent else { return }
            try? await Task.sleep(for: LaunchCover.exit)
            withAnimation(.easeOut(duration: 0.3)) { showsContent = true }
        }
        .task(id: showsContent) {
            guard showsContent else { return }
            // Once the launch has settled.
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { await TabSlide.prepare() }
        }
        // The queue, a notification or a Live Activity asking for Activity.
        .onChange(of: mailQueue.isOpenRequested, initial: true) { _, requested in
            if requested { router.tab = .activity }
        }
        .onChange(of: notifications.openedLane, initial: true) { _, lane in
            if lane != nil { router.tab = .activity }
        }
    }

    @ViewBuilder
    private func screen(_ tab: AppTab) -> some View {
        switch tab {
        case .companies: CompanyListView(isRevealed: isRevealed, showsContent: showsContent)
        case .activity: ActivityView()
        case .templates: TemplatesView()
        case .settings: SettingsView()
        }
    }
}

/// Slides from one tab to another the way they're laid along the bar, running
/// through the ones between, with a smear as long as the movement is fast.
/// The title bar stays where it is: the titles cross, and the glass its
/// buttons are on flows from one tab's into the next's.
///
/// What moves is pictures, kept from the last time each tab was on screen:
/// only the tab arrived at is live, under its own picture until it has landed.
enum TabSlide {
    /// A tab as it was last seen.
    private struct Page {
        let picture: UIView
        /// The same again, for its title bar: a view can only be in one place.
        let top: UIView
        let bar: Bar
    }

    /// Where a tab's title bar ends, and the glass in it.
    private struct Bar {
        var bottom: CGFloat = 0
        /// Whether the list runs on up behind it.
        var isOverList = false
        var pills: [(frame: CGRect, picture: UIView)] = []
    }

    private static var kept: [AppTab: Page] = [:]
    private static weak var running: UIView?

    /// Call as the tab changes, before the change has been drawn.
    static func slide(from old: AppTab, to new: AppTab) {
        let interrupted = running != nil
        let last = running
        defer { last?.removeFromSuperview() }
        guard old != new, !UIAccessibility.isReduceMotionEnabled,
              let from = AppTab.allCases.firstIndex(of: old), let to = AppTab.allCases.firstIndex(of: new),
              let tabs, tabs.presentedViewController == nil, let window = tabs.view.window,
              let pages = tabs.view.subviews.first else { return }
        let area = pageArea(of: tabs)

        // The old tab is out of the app by now, though it's still what's on
        // screen. The picture stops short of the bar and the shelf, which
        // stay put.
        guard let leaving = page(at: from, of: tabs, seenIn: window, area: area) else { return }
        let others = kept
        // Caught half way through a slide, it's a picture of two tabs.
        if !interrupted { kept[old] = leaving }
        let arriving = others[new].flatMap { $0.picture.bounds.width == area.width ? $0 : nil }

        let stage = Stage(frame: tabs.view.bounds)
        stage.page = area
        let travel = CGFloat(to - from) * area.width
        let length = PageMotion.length(abs(to - from))
        stage.landing = CACurrentMediaTime() + length
        let passing = (min(from, to)...max(from, to)).compactMap { index -> (index: Int, page: Page)? in
            guard let page = index == from ? leaving : others[AppTab.allCases[index]],
                  page.picture.bounds.width == area.width else { return nil }
            return (index, page)
        }
        // What stays still ends where the shortest of the title bars does. Any
        // lower and it would cut across the top of that one's page; what a
        // taller bar has below there goes with its page.
        // A little short of it, so as not to leave a sliver of what's below it behind.
        let shortest = passing.map(\.page.bar.bottom).min() ?? 0
        let edge = max(shortest - 4, 0)
        let bars = cross(leaving, arriving, width: area.width, height: edge, in: stage, over: length)

        let blur = ExposureView(frame: stage.bounds)
        blur.expose()
        let moving = UIView(frame: stage.bounds)
        moving.addSubview(blur)
        stage.insertSubview(moving, at: 1)
        let strip = UIView(frame: blur.bounds)
        blur.addSubview(strip)
        var landed = bars
        for (index, page) in passing {
            let box = UIView(frame: CGRect(x: CGFloat(index - from) * area.width, y: edge,
                                           width: area.width, height: area.height - edge))
            box.clipsToBounds = true
            page.picture.frame.origin = CGPoint(x: 0, y: -edge)
            box.addSubview(page.picture)
            let isSoft = page.bar.isOverList && page.bar.bottom - shortest < 1
            if isSoft { box.layer.mask = softTop(box.bounds) }
            strip.addSubview(box)
            if index == to, isSoft {
                // The tab itself would show through, sliced where the picture
                // isn't: it's kept behind until it has landed.
                let ground = UIView(frame: CGRect(x: 0, y: edge, width: area.width, height: softness))
                ground.backgroundColor = UIColor(Color.paper)
                moving.insertSubview(ground, at: 0)
                landed.append(moving)
            } else if index == to { box.layer.add(reveal(over: abs(to - from)), forKey: "reveal") }
        }
        tabs.view.insertSubview(stage, aboveSubview: pages)
        running = stage

        strip.layer.transform = CATransform3DMakeTranslation(-travel, 0, 0)
        strip.layer.add(PageMotion.slide(from: 0, to: -travel, over: abs(to - from)), forKey: "slide")
        UIView.animate(withDuration: 0.15, delay: PageMotion.landing(abs(to - from)), options: .curveEaseInOut) {
            for view in landed { view.alpha = 0 }
        } completion: { _ in
            stage.removeFromSuperview()
        }

        // A tap has the new tab in place already. Otherwise it comes in a
        // moment, behind the pictures.
        guard !enter(at: to, of: tabs, from: travel) else { return }
        DispatchQueue.main.async { _ = enter(at: to, of: tabs, from: travel) }
    }

    /// Crosses from one title bar to the other, in place. Gives back what it
    /// put up, to take down once the tab is in.
    private static func cross(_ old: Page, _ new: Page?, width: CGFloat, height: CGFloat,
                              in stage: UIView, over length: TimeInterval) -> [UIView] {
        let cover = UIView(frame: stage.bounds)
        stage.addSubview(cover)
        for page in [new, old].compactMap(\.self) {
            let box = UIView(frame: CGRect(x: 0, y: 0, width: width, height: height))
            box.clipsToBounds = true
            cover.addSubview(box)
            page.top.layer.removeAllAnimations()
            page.top.alpha = 1
            page.top.frame.origin = .zero
            box.addSubview(page.top)
            // Its glass is drawn over it, moving.
            for patch in page.top.subviews where patch is GlassPatch { patch.removeFromSuperview() }
            guard new != nil else { continue }
            for pill in page.bar.pills {
                let patch = GlassPatch(frame: pill.frame.insetBy(dx: -3, dy: -3))
                patch.backgroundColor = UIColor(Color.paper)
                page.top.addSubview(patch)
            }
        }
        UIView.animate(withDuration: length * 0.6, delay: 0, options: .curveEaseInOut) { old.top.alpha = 0 }

        // Not been to yet: nothing is known of its buttons.
        guard let new else { return [cover] }
        var put = [cover]
        for leading in [true, false] {
            func side(_ page: Page) -> [(frame: CGRect, picture: UIView)] {
                page.bar.pills.filter { ($0.frame.midX < width / 2) == leading }
            }
            let (was, will) = (side(old), side(new))
            for index in 0..<max(was.count, will.count) {
                let pill = flow(from: was.indices.contains(index) ? was[index] : nil,
                                to: will.indices.contains(index) ? will[index] : nil, over: length)
                stage.addSubview(pill)
                put.append(pill)
            }
        }
        return put
    }

    /// A piece of glass taking another's shape, its symbols dissolving into
    /// the other's. With only one of them, it forms or melts away.
    private static func flow(from old: (frame: CGRect, picture: UIView)?, to new: (frame: CGRect, picture: UIView)?,
                             over length: TimeInterval) -> UIView {
        let start = old?.frame ?? new?.frame ?? .zero, end = new?.frame ?? start
        let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        glass.overrideUserInterfaceStyle = .dark
        glass.frame = start
        glass.cornerConfiguration = .capsule()
        glass.clipsToBounds = true
        let small = CGAffineTransform(scaleX: 0.6, y: 0.6)
        func place(_ view: UIView?, _ pill: CGRect, in box: CGRect) {
            view?.center = CGPoint(x: box.width / 2, y: box.height / 2)
            view?.bounds.size = pill.size
        }
        for view in [old?.picture, new?.picture].compactMap(\.self) {
            view.transform = .identity
            view.alpha = 1
            view.layer.removeAllAnimations()
            view.clipsToBounds = true
            view.layer.cornerRadius = view.bounds.height / 2
            glass.contentView.addSubview(view)
        }
        if let old { place(old.picture, old.frame, in: start) }
        if let new {
            place(new.picture, new.frame, in: start)
            new.picture.alpha = 0
            new.picture.transform = small
        }
        if old == nil {
            glass.transform = small
            glass.alpha = 0
        }
        UIView.animate(springDuration: length, bounce: 0.3) {
            glass.bounds.size = end.size
            glass.center = CGPoint(x: end.midX, y: end.midY)
            if let old { place(old.picture, old.frame, in: end) }
            if let new { place(new.picture, new.frame, in: end) }
            new?.picture.transform = .identity
            old?.picture.transform = small
            glass.transform = new == nil ? small : .identity
        }
        UIView.animate(withDuration: length * 0.5) {
            old?.picture.alpha = 0
            glass.alpha = new == nil ? 0 : 1
        }
        UIView.animate(withDuration: length * 0.5, delay: length * 0.25) { new?.picture.alpha = 1 }
        return glass
    }

    private static let softness: CGFloat = 40

    /// Fades in what's just under a title bar, so that a row half behind it
    /// doesn't slide off sliced in two.
    private static func softTop(_ bounds: CGRect) -> CALayer {
        let mask = CAGradientLayer()
        mask.frame = bounds
        mask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        mask.locations = [0, NSNumber(value: softness / max(bounds.height, softness))]
        return mask
    }

    /// What the pictures are on. It takes no touches: the first one on the tab
    /// clears it away, as the tab under it is about to move.
    private final class Stage: UIView {
        var page = CGRect.zero
        /// When the tab under it is in place.
        var landing: CFTimeInterval = 0

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            if event?.type == .touches, page.contains(point) {
                UIView.animate(withDuration: 0.1, delay: max(landing - CACurrentMediaTime(), 0)) { self.alpha = 0 }
            }
            return false
        }
    }

    /// Hides the buttons in a picture of a title bar.
    private final class GlassPatch: UIView {}

    /// Draws the tabs not opened yet, out of sight, so there's a picture of
    /// each to run past (and the first visit to one doesn't wait on it).
    static func prepare() async {
        for (index, tab) in AppTab.allCases.enumerated() where kept[tab] == nil {
            await scrollingStops()
            guard let tabs, tabs.view.window != nil, tabs.tabs.indices.contains(index),
                  let page = tabs.tabs[index].viewController, page.viewIfLoaded?.window == nil else { continue }
            page.view.frame = tabs.view.bounds
            // Laid out as it will be once it's shown: told it's appearing,
            // or its bar doesn't clear the status bar.
            page.beginAppearanceTransition(true, animated: false)
            tabs.view.insertSubview(page.view, at: 0)
            page.endAppearanceTransition()
            try? await Task.sleep(for: .seconds(0.4))
            guard page.view.superview === tabs.view else { continue }
            // Not having been seen, it can be resting part way down, its title
            // put away: pulled past the top, the title comes out again.
            for past in [100.0, 0] {
                for scroll in scrolls(in: page.view) {
                    scroll.contentOffset.y = -scroll.adjustedContentInset.top - past
                }
                page.view.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(0.1))
            }
            guard page.view.superview === tabs.view else { continue }
            if kept[tab] == nil, !Task.isCancelled {
                kept[tab] = Self.page(at: index, of: tabs, seenIn: page.view, area: pageArea(of: tabs))
            }
            page.beginAppearanceTransition(false, animated: false)
            page.view.removeFromSuperview()
            page.endAppearanceTransition()
            if Task.isCancelled { return }
        }
    }

    /// Waits out a scroll: drawing a tab takes a few frames, which would show.
    private static func scrollingStops() async {
        await withCheckedContinuation { done in
            RunLoop.main.perform(inModes: [.default]) { done.resume() }
        }
    }

    /// The lists in a tab that scroll down.
    private static func scrolls(in view: UIView) -> [UIScrollView] {
        if let scroll = view as? UIScrollView, scroll.contentSize.width <= scroll.bounds.width { return [scroll] }
        return view.subviews.flatMap { scrolls(in: $0) }
    }

    /// Pictures of a tab, as it looks in `view`.
    private static func page(at index: Int, of tabs: UITabBarController, seenIn view: UIView, area: CGRect) -> Page? {
        func picture(_ rect: CGRect) -> UIView? {
            view.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
        }
        guard let whole = picture(area), var top = picture(area) else { return nil }
        whole.frame = area
        top.frame = area
        var bar = Bar()
        if tabs.tabs.indices.contains(index), let controller = tabs.tabs[index].viewController,
           let root = controller.viewIfLoaded, let navigation = navigation(in: controller),
           !navigation.isNavigationBarHidden {
            let view = navigation.navigationBar
            bar.bottom = view.convert(view.bounds, to: root).maxY
            // Scrolled, and with nothing pinned under the bar for it to go behind.
            if let list = scrolls(in: root).max(by: { $0.bounds.height < $1.bounds.height }) {
                let inset = list.adjustedContentInset.top
                bar.isOverList = inset < bar.bottom + 20 && list.contentOffset.y + inset > 4
                if bar.isOverList, let field = searchField(in: view) {
                    top = top.covering(field, at: field.convert(field.bounds, to: root), downTo: bar.bottom)
                }
            }
            bar.pills = glass(in: view).compactMap { pill in
                let frame = pill.convert(pill.bounds, to: root)
                return picture(frame).map { (frame, $0) }
            }
            .sorted { $0.0.minX < $1.0.minX }
        }
        return Page(picture: whole, top: top, bar: bar)
    }

    private static func searchField(in view: UIView) -> UITextField? {
        if let field = view as? UISearchTextField { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }

    private static func navigation(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        for child in controller.children {
            if let navigation = navigation(in: child) { return navigation }
        }
        return nil
    }

    /// The glass a title bar's buttons are on. Should the system come to call
    /// it something else, the bars simply cross.
    private static func glass(in view: UIView) -> [UIView] {
        if view is UISearchBar { return [] }
        if String(describing: type(of: view)).contains("GlassInteractionView") {
            return view.bounds.height >= 30 ? [view] : []
        }
        return view.subviews.filter { !$0.isHidden && $0.alpha > 0.1 }.flatMap { glass(in: $0) }
    }

    /// Signed out: nothing of the last account's is kept.
    static func forget() { kept = [:] }

    private static func pageArea(of tabs: UITabBarController) -> CGRect {
        let shelf = tabs.tabs.map { $0.viewController?.viewIfLoaded?.safeAreaInsets.bottom ?? 0 }.max() ?? 0
        return CGRect(x: 0, y: 0, width: tabs.view.bounds.width, height: tabs.view.bounds.height - max(shelf, 80))
    }

    private static func enter(at index: Int, of tabs: UITabBarController, from start: CGFloat) -> Bool {
        guard tabs.tabs.indices.contains(index), let page = tabs.tabs[index].viewController?.viewIfLoaded,
              page.window != nil else { return false }
        let pages = Int((abs(start) / max(page.bounds.width, 1)).rounded())
        page.layer.add(PageMotion.slide(from: start, to: 0, over: pages), forKey: "slide")
        return true
    }

    /// The picture of the tab arrived at, giving way to the tab.
    private static func reveal(over pages: Int) -> CAAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + PageMotion.length(pages) * 0.6
        fade.duration = PageMotion.length(pages) * 0.3
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        return fade
    }

    private static var tabs: UITabBarController? {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.windowLevel == .normal {
                if let root = window.rootViewController, let tabs = find(in: root) { return tabs }
            }
        }
        return nil
    }

    private static func find(in controller: UIViewController) -> UITabBarController? {
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children {
            if let tabs = find(in: child) { return tabs }
        }
        return nil
    }
}

private extension UIView {
    /// This picture of a title bar, its search field drawn again without the
    /// rows behind it: the half of one that's there would stay when the rest
    /// of it slides away.
    func covering(_ field: UITextField, at frame: CGRect, downTo bottom: CGFloat) -> UIView {
        let covered = UIView(frame: self.frame)
        covered.addSubview(self)
        let ground = UIView(frame: CGRect(x: 0, y: frame.minY - 4, width: bounds.width, height: bottom - frame.minY + 4))
        ground.backgroundColor = UIColor(Color.paper)
        covered.addSubview(ground)

        let capsule = UIView(frame: frame)
        capsule.backgroundColor = UIColor(white: 0.12, alpha: 1)
        capsule.layer.cornerRadius = frame.height / 2
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = UIColor(white: 1, alpha: 0.1).cgColor
        covered.addSubview(capsule)
        if let image = field.leftView as? UIImageView {
            let icon = UIImageView(image: image.image)
            icon.preferredSymbolConfiguration = image.preferredSymbolConfiguration
            icon.contentMode = image.contentMode
            icon.tintColor = image.tintColor
            icon.frame = image.convert(image.bounds, to: field)
            capsule.addSubview(icon)
        }
        let isEmpty = field.text?.isEmpty ?? true
        let words = UILabel(frame: field.editingRect(forBounds: field.bounds))
        words.font = field.font
        words.text = isEmpty ? field.placeholder : field.text
        words.textColor = isEmpty ? .secondaryLabel : .label
        capsule.addSubview(words)
        capsule.overrideUserInterfaceStyle = .dark
        return covered
    }
}
