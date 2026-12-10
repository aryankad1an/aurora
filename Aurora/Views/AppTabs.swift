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
///
/// What moves is pictures, kept from the last time each tab was on screen:
/// only the tab arrived at is live, under its own picture until it has landed.
enum TabSlide {
    private static var pictures: [AppTab: UIView] = [:]
    private static weak var running: UIView?

    /// Call as the tab changes, before the change has been drawn.
    static func slide(from old: AppTab, to new: AppTab) {
        let interrupted = running != nil
        running?.removeFromSuperview()
        guard old != new, !UIAccessibility.isReduceMotionEnabled,
              let from = AppTab.allCases.firstIndex(of: old), let to = AppTab.allCases.firstIndex(of: new),
              let tabs, tabs.presentedViewController == nil, let window = tabs.view.window,
              let pages = tabs.view.subviews.first else { return }
        let area = pageArea(of: tabs)

        // The old tab is out of the app by now, though it's still what's on
        // screen. The picture stops short of the bar and the shelf, which
        // stay put.
        guard let leaving = window.resizableSnapshotView(from: area, afterScreenUpdates: false,
                                                         withCapInsets: .zero) else { return }
        leaving.frame = area
        let between = pictures
        // Caught half way through a slide, it's a picture of two tabs.
        if !interrupted { pictures[old] = leaving }

        let travel = CGFloat(to - from) * area.width
        let blur = ExposureView(frame: tabs.view.bounds)
        blur.isUserInteractionEnabled = false
        blur.expose()
        let strip = UIView(frame: blur.bounds)
        blur.addSubview(strip)
        for index in min(from, to)...max(from, to) {
            guard let picture = index == from ? leaving : between[AppTab.allCases[index]],
                  picture.bounds.width == area.width else { continue }
            picture.layer.removeAllAnimations()
            picture.frame.origin = CGPoint(x: CGFloat(index - from) * area.width, y: 0)
            strip.addSubview(picture)
            if index == to { picture.layer.add(reveal(over: abs(to - from)), forKey: "reveal") }
        }
        tabs.view.insertSubview(blur, aboveSubview: pages)
        running = blur

        strip.layer.transform = CATransform3DMakeTranslation(-travel, 0, 0)
        CATransaction.begin()
        CATransaction.setCompletionBlock { blur.removeFromSuperview() }
        strip.layer.add(PageMotion.slide(from: 0, to: -travel, over: abs(to - from)), forKey: "slide")
        CATransaction.commit()

        // A tap has the new tab in place already. Otherwise it comes in a
        // moment, behind the pictures.
        guard !enter(at: to, of: tabs, from: travel) else { return }
        DispatchQueue.main.async { _ = enter(at: to, of: tabs, from: travel) }
    }

    /// Draws the tabs not opened yet, out of sight, so there's a picture of
    /// each to run past (and the first visit to one doesn't wait on it).
    static func prepare() async {
        for (index, tab) in AppTab.allCases.enumerated() where pictures[tab] == nil {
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
            if pictures[tab] == nil, !Task.isCancelled {
                let area = pageArea(of: tabs)
                pictures[tab] = page.view.resizableSnapshotView(from: area, afterScreenUpdates: false,
                                                                withCapInsets: .zero)
                pictures[tab]?.frame = area
            }
            page.beginAppearanceTransition(false, animated: false)
            page.view.removeFromSuperview()
            page.endAppearanceTransition()
            if Task.isCancelled { return }
        }
    }

    /// Signed out: nothing of the last account's is kept.
    static func forget() { pictures = [:] }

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
