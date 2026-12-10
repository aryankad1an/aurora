import SwiftUI

/// The word "Aurora": the launch screen, which gives way to the first tab's
/// title.
///
/// Its letters come up out of the dark one after another, then a band of
/// aurora light drifts through them, glowing onto the black, for as long as
/// the app is loading. Revealing fades the light and shrinks the word to a
/// title's size, while `LaunchCover` moves it up to where the title will be.
///
/// Every copy runs off one clock, so the launch screen handing over to the
/// list, mid-animation, is the same frame.
struct LaunchTitle: View {
    /// True once it's on its way to the title's place.
    var isRevealed = false
    /// A tab's title face, so the word arrives the size of the one it meets.
    private static var font: Font { .display(34, weight: .bold) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set once the light has faded, so a title at rest draws nothing.
    @State private var isStill = false

    var body: some View {
        TimelineView(.animation(paused: isStill || reduceMotion)) { timeline in
            word(at: isStill || reduceMotion ? .infinity : LaunchClock.tick(timeline.date))
        }
        .scaleEffect(isRevealed ? 1 : 1.25)
        .accessibilityElement()
        .accessibilityLabel(isRevealed ? "Aurora" : "Aurora is loading")
        .task(id: isRevealed) {
            guard isRevealed else {
                isStill = false
                return
            }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isStill = true }
        }
    }

    private func word(at time: Double) -> some View {
        let arrival = LetterArrival(time: time)
        // The light waits for the letters, and leaves with the launch screen.
        let light = isRevealed || time.isInfinite ? 0 : LetterArrival.eased((time - 0.7) / 0.8)
        let lit = Text("Aurora").font(Self.font).foregroundStyle(Self.aurora(at: time))
        return Text("Aurora").font(Self.font).foregroundStyle(Color.ink)
            .textRenderer(arrival)
            .overlay { lit.textRenderer(arrival).opacity(light) }
            .background { lit.textRenderer(arrival).blur(radius: 16).opacity(light) }
            .fixedSize()
    }

    private static let lights = AuroraMark.aurora

    /// A band of the northern lights, wider than the word, crossing it from
    /// left to right every few seconds.
    static func aurora(at time: Double) -> LinearGradient {
        let period = 2.6
        let phase = time.isFinite ? (time / period).truncatingRemainder(dividingBy: 1) : 0
        let x = -1.3 + phase * 2.6
        return LinearGradient(stops: [
            .init(color: lights[0].opacity(0), location: 0),
            .init(color: lights[0], location: 0.3),
            .init(color: lights[1], location: 0.55),
            .init(color: lights[2], location: 0.75),
            .init(color: lights[2].opacity(0), location: 1)
        ], startPoint: UnitPoint(x: x, y: 0.35), endPoint: UnitPoint(x: x + 1.3, y: 0.65))
    }
}

/// How long the launch screen has been animating. It counts frames drawn
/// rather than time passed: a frame held up by the launch's own work pauses
/// the animation, where the wall clock would jump it ahead.
@MainActor
enum LaunchClock {
    private(set) static var time = 0.0
    private static var last: Date?

    static func tick(_ now: Date) -> Double {
        if let last { time += min(max(now.timeIntervalSince(last), 0), 1.0 / 30) }
        last = now
        return time
    }
}

/// Draws each letter where it is in its arrival: rising, sharpening and
/// fading in, a beat after the one before it.
private struct LetterArrival: TextRenderer {
    /// Seconds into the launch animation.
    let time: Double

    private static let stagger = 0.09
    private static let duration = 0.75

    /// Room for the blur, and for letters still below the line.
    var displayPadding: EdgeInsets { EdgeInsets(top: 24, leading: 24, bottom: 24, trailing: 24) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var index = 0
        for line in layout {
            for run in line {
                for letter in run {
                    let arrived = Self.eased((time - 0.1 - Double(index) * Self.stagger) / Self.duration)
                    var context = context
                    if arrived < 1 {
                        context.opacity = arrived
                        context.translateBy(x: 0, y: (1 - arrived) * 18)
                        context.addFilter(.blur(radius: (1 - arrived) * 9))
                    }
                    context.draw(letter)
                    index += 1
                }
            }
        }
    }

    /// 0…1, quick to start and slow to settle.
    static func eased(_ value: Double) -> Double {
        let left = 1 - min(max(value, 0), 1)
        return 1 - left * left * left
    }
}

/// The launch screen over the first tab, until its list is ready: the word in
/// the middle, then, revealed, up to exactly where the tab's title is. The
/// title comes in under it, and the word goes unnoticed: they're the same.
struct LaunchCover: View {
    let isRevealed: Bool

    /// How long it takes to reach the title's place, once revealed.
    static let exit: Duration = .milliseconds(620)
    /// How long it stays there, while the title arrives.
    static let overlap: Duration = .milliseconds(450)

    var body: some View {
        LaunchTitle(isRevealed: isRevealed)
            .padding(.horizontal, 16)
            // Where the first tab's title is: under its buttons.
            .padding(.top, isRevealed ? 57 : 10)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isRevealed ? .topLeading : .center)
            // The word is in the middle of the whole screen: the bars at its
            // top and bottom aren't the same height.
            .ignoresSafeArea(edges: isRevealed ? [] : .all)
            .allowsHitTesting(false)
    }
}

/// The launch screen: the word, centred, on black.
struct Wordmark: View {
    var body: some View {
        LaunchTitle()
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .background(Color.paper.ignoresSafeArea())
    }
}
