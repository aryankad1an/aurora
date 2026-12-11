import SwiftUI

// MARK: - Writing help's look
//
// The northern lights drift slowly behind the Generate button, and a ring of them
// turns around text the model has just changed. Both hold still when Reduce Motion is on, and none of it blurs — a blur redrawn every frame
// is the cost the rest of the app's motion avoids (see LiquidMotion.swift).

enum AIStyle {
    /// The northern lights, as on the launch screen and the icon.
    static let colors = AuroraMark.aurora

    static func gradient(angle: Angle = .zero) -> AngularGradient {
        AngularGradient(colors: colors + [colors[0]], center: .center, angle: angle)
    }
}

/// The northern lights seen through a dark sky, drifting slowly: the Generate
/// button's fill. Dim enough for white words to read on every part of it.
struct AuroraFill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let colors: [Color] = {
        let sky = Color(white: 0.09)
        let l = AIStyle.colors
        func dim(_ color: Color, _ amount: Double) -> Color { sky.mix(with: color, by: amount) }
        return [dim(l[0], 0.22), dim(l[1], 0.12), dim(l[2], 0.28),
                dim(l[0], 0.42), dim(l[1], 0.48), dim(l[2], 0.46),
                dim(l[1], 0.16), dim(l[2], 0.22), dim(l[0], 0.14)]
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            MeshGradient(width: 3, height: 3, points: Self.points(at: t), colors: Self.colors)
        }
        .accessibilityHidden(true)
    }

    /// Waves of different lengths, so the drift never visibly repeats.
    private static func points(at t: Double) -> [SIMD2<Float>] {
        func wave(_ period: Double, _ size: Double) -> Float { Float(sin(t / period * 2 * .pi) * size) }
        return [
            [0, 0], [0.5 + wave(7, 0.22), 0], [1, 0],
            [0, 0.5 + wave(6, 0.25)], [0.5 + wave(8.5, 0.28), 0.5 + wave(5.5, 0.2)], [1, 0.5 + wave(7.5, 0.25)],
            [0, 1], [0.5 + wave(9, -0.22), 1], [1, 1],
        ]
    }
}

/// A ring of turning colour around a rounded rectangle.
struct AIGlowBorder: View {
    var cornerRadius: CGFloat = Theme.Radius.card
    var lineWidth: CGFloat = 2
    /// Turning (true) or holding still (false).
    var isTurning = true
    /// Strength of the soft halo drawn inside the ring.
    var halo: Double = 0.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Thirty frames a second: the ring turns slowly, and every frame redraws a
        // gradient stroke over whatever it surrounds.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !isTurning)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let angle = reduceMotion ? Angle.zero : .degrees((seconds * 70).truncatingRemainder(dividingBy: 360))
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape
                .strokeBorder(AIStyle.gradient(angle: angle), lineWidth: lineWidth)
                .background {
                    shape.strokeBorder(AIStyle.gradient(angle: angle), lineWidth: lineWidth * 5)
                        .opacity(halo)
                        .clipShape(shape)
                }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// A glow that rings this view for a moment each time `trigger` changes —
    /// the host's acknowledgement that a change from the AI just landed in it.
    func aiAppliedFlash(trigger: Int, cornerRadius: CGFloat = Theme.Radius.card,
                        inset: EdgeInsets = EdgeInsets()) -> some View {
        modifier(AIAppliedFlash(trigger: trigger, cornerRadius: cornerRadius, inset: inset))
    }
}

private struct AIAppliedFlash: ViewModifier {
    let trigger: Int
    let cornerRadius: CGFloat
    let inset: EdgeInsets
    @State private var visible = false
    @State private var generation = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if visible {
                    AIGlowBorder(cornerRadius: cornerRadius, lineWidth: 2.5, halo: 0.25)
                        .padding(inset)
                        .transition(.opacity)
                }
            }
            .onChange(of: trigger) {
                generation += 1
                let mine = generation
                withAnimation(.easeOut(duration: 0.25)) { visible = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    guard mine == generation else { return }
                    withAnimation(.easeIn(duration: 0.7)) { visible = false }
                }
            }
    }
}
