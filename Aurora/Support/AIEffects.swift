import SwiftUI

// MARK: - Writing help's look
//
// Text the model is reading shimmers, and a ring of the northern lights turns
// around text it has just changed. Both hold still when Reduce Motion is on, and none of it blurs — a blur redrawn every frame
// is the cost the rest of the app's motion avoids (see LiquidMotion.swift).

enum AIStyle {
    /// The northern lights, as on the launch screen and the icon.
    static let colors = AuroraMark.aurora

    static func gradient(angle: Angle = .zero) -> AngularGradient {
        AngularGradient(colors: colors + [colors[0]], center: .center, angle: angle)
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

/// A band of light drifting across whatever it's applied to — "reading".
struct AIShimmer: ViewModifier {
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if !isActive || reduceMotion {
            content.opacity(isActive ? 0.6 : 1)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let seconds = context.date.timeIntervalSinceReferenceDate
                let phase = (seconds / 1.5).truncatingRemainder(dividingBy: 1)
                content
                    .opacity(0.35)
                    .overlay {
                        content
                            .mask {
                                GeometryReader { geometry in
                                    LinearGradient(colors: [.clear, .black, .clear],
                                                   startPoint: .leading, endPoint: .trailing)
                                        .frame(width: geometry.size.width * 0.55)
                                        .offset(x: (phase * 1.55 - 0.45) * geometry.size.width)
                                }
                            }
                    }
            }
        }
    }
}

extension View {
    func aiShimmer(_ isActive: Bool = true) -> some View { modifier(AIShimmer(isActive: isActive)) }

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

/// Chips that wrap onto as many lines as they need, becoming a stack of
/// full-width rows at the accessibility text sizes, where a chip's own label
/// is wider than the screen.
struct AdaptiveFlow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            WrappingHStack(spacing: spacing, lineSpacing: spacing) { content }
        }
    }
}
