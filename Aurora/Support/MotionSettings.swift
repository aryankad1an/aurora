import SwiftUI

/// How the app moves, as set in Settings → Animation and kept on this phone.
@Observable
final class MotionSettings {
    static let shared = MotionSettings()

    static let speeds: ClosedRange<Double> = 0.5...2
    static let standardSpeed = 1.0
    static let standardBlur = 0.5
    /// How much faster the app moves at 1 than its animations are written.
    private static let base = 1.4

    /// How fast everything moves: 2 is twice as fast.
    var speed: Double { didSet { store.set(speed, forKey: "motion.speed") } }
    /// What to play an animation at for that.
    var pace: Double { speed * Self.base }
    /// How much a page smears as it slides, from none to 1.
    var blur: Double { didSet { store.set(blur, forKey: "motion.blur") } }
    /// How a page gathers and loses speed.
    var curve: MotionCurve { didSet { store.set(curve.rawValue, forKey: "motion.curve") } }
    /// The curve drawn by hand.
    var custom: Bezier {
        didSet { store.set([custom.x1, custom.y1, custom.x2, custom.y2], forKey: "motion.custom") }
    }

    /// The curve pages slide on. Nil is a spring.
    var bezier: Bezier? { curve == .custom ? custom : curve.bezier }

    var isStandard: Bool { speed == Self.standardSpeed && blur == Self.standardBlur && curve == .spring }

    @ObservationIgnored private let store = UserDefaults.standard

    private init() {
        speed = (store.object(forKey: "motion.speed") as? Double)
            .map { min(max($0, Self.speeds.lowerBound), Self.speeds.upperBound) } ?? Self.standardSpeed
        blur = (store.object(forKey: "motion.blur") as? Double).map { min(max($0, 0), 1) } ?? Self.standardBlur
        curve = store.string(forKey: "motion.curve").flatMap(MotionCurve.init) ?? .spring
        let saved = store.array(forKey: "motion.custom") as? [Double] ?? []
        custom = saved.count == 4 ? Bezier(saved[0], saved[1], saved[2], saved[3]) : .easeInOut
    }

    func reset() {
        speed = Self.standardSpeed
        blur = Self.standardBlur
        curve = .spring
        custom = .easeInOut
    }
}

/// A cubic Bézier curve from (0, 0) to (1, 1), by its two handles.
struct Bezier: Equatable {
    var x1, y1, x2, y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        // Held inside the square: further, a page would slide past its place
        // and show the nothing beyond it.
        (self.x1, self.y1) = (min(max(x1, 0), 1), min(max(y1, 0), 1))
        (self.x2, self.y2) = (min(max(x2, 0), 1), min(max(y2, 0), 1))
    }

    static let easeInOut = Bezier(0.42, 0, 0.58, 1)

    var timing: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
    }

    var label: String {
        [x1, y1, x2, y2].map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: "  ")
    }
}

enum MotionCurve: String, CaseIterable, Identifiable {
    case spring, linear, ease, easeIn, easeOut, easeInOut, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spring: "Spring"
        case .linear: "Linear"
        case .ease: "Ease"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .easeInOut: "In & Out"
        case .custom: "Custom"
        }
    }

    /// Nil for a spring, which isn't one, and for the one drawn by hand.
    var bezier: Bezier? {
        switch self {
        case .spring, .custom: nil
        case .linear: Bezier(0, 0, 1, 1)
        case .ease: Bezier(0.25, 0.1, 0.25, 1)
        case .easeIn: Bezier(0.42, 0, 1, 1)
        case .easeOut: Bezier(0, 0, 0.58, 1)
        case .easeInOut: .easeInOut
        }
    }
}

extension Animation {
    /// At the speed set in Settings.
    var paced: Animation { speed(MotionSettings.shared.pace) }

    /// A page, or the pill of a switcher, sliding along: on the curve set in
    /// Settings, at its speed.
    static func page(duration: Double) -> Animation {
        guard let curve = MotionSettings.shared.bezier else { return smooth(duration: duration).paced }
        return timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration).paced
    }
}

/// Pages sliding sideways: the movement, and its smear.
enum PageMotion {
    /// How long it takes to pass `pages` pages. Further takes a little longer,
    /// not in proportion.
    static func length(_ pages: Int) -> TimeInterval {
        (0.4 + 0.12 * Double(max(pages, 1) - 1)) / MotionSettings.shared.pace
    }

    /// When it's as good as there: a spring takes a while over its last point.
    static func landing(_ pages: Int) -> TimeInterval {
        length(pages) * (MotionSettings.shared.bezier == nil ? 1.5 : 1)
    }

    static func slide(from start: CGFloat, to end: CGFloat, over pages: Int) -> CAAnimation {
        let slide: CABasicAnimation
        if let curve = MotionSettings.shared.bezier {
            slide = CABasicAnimation()
            slide.timingFunction = curve.timing
            slide.duration = length(pages)
        } else {
            let spring = CASpringAnimation(perceptualDuration: length(pages), bounce: 0)
            spring.duration = spring.settlingDuration
            slide = spring
        }
        slide.keyPath = "transform.translation.x"
        slide.fromValue = start
        slide.toValue = end
        slide.fillMode = .backwards
        return slide
    }
}

/// Draws what's in it several times over, each a moment behind the last: a
/// shutter held open, which smears what's moving and leaves what isn't.
final class ExposureView: UIView {
    override class var layerClass: AnyClass { CAReplicatorLayer.self }

    func expose() {
        guard let layer = layer as? CAReplicatorLayer else { return }
        let blur = MotionSettings.shared.blur
        // More of them for a longer smear, so it doesn't break up into copies.
        let count = blur > 0 ? 4 + Int((8 * blur).rounded()) : 1
        layer.instanceCount = count
        layer.instanceDelay = 0.012 * blur * blur / Double(count)
        layer.instanceAlphaOffset = count > 1 ? -1 / Float(count) : 0
    }
}
