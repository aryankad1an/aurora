import ActivityKit
import SwiftUI
import WidgetKit

/// What one of Aurora's Live Activities says: its mark, a serif title over a
/// quieter line, and how far along it is. The same on the Lock Screen and in
/// the Dynamic Island, so the three activities read as one app's.
struct LiveFace {
    enum Glyph {
        /// Aurora's own mark.
        case mark
        case symbol(String)
    }

    var glyph: Glyph
    var tint: Color = .clay
    var title: Text
    var line: Text?
    var lineTint: Color = .inkMuted
    /// The bar's parts, as shares of its length. Empty for no bar.
    var meter: [Part] = []

    struct Part {
        let share: Double
        let tint: Color
    }

    var progress: Double { meter.reduce(0) { $0 + $1.share } }
}

/// The Lock Screen's card.
///
/// iOS gives one about 160 points of height and clips anything taller, so its
/// text stops growing at extra large.
struct LiveCard<Trailing: View>: View {
    let face: LiveFace
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                Halo(face: face, size: 44)
                LiveTitle(face: face)
                trailing
            }
            if !face.meter.isEmpty { LiveMeter(parts: face.meter) }
        }
        .padding(20)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .activityBackgroundTint(.black)
        .activitySystemActionForegroundColor(.ink)
    }
}

/// The Dynamic Island, for a face.
@MainActor
func liveIsland(_ face: LiveFace, url: URL?, @ViewBuilder trailing: @escaping () -> some View,
                @ViewBuilder compact: @escaping () -> some View) -> DynamicIsland {
    DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            // Down from the island's rounded corner, level with the title,
            // which sits below the camera.
            Halo(face: face, size: 40)
                .padding(.leading, 8)
                .padding(.top, 18)
        }
        DynamicIslandExpandedRegion(.trailing) {
            trailing()
                .padding(.trailing, 8)
                .frame(height: 40)
                .padding(.top, 18)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
        DynamicIslandExpandedRegion(.center) {
            LiveTitle(face: face)
                .padding(.horizontal, 4)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
        DynamicIslandExpandedRegion(.bottom) {
            if !face.meter.isEmpty {
                LiveMeter(parts: face.meter)
                    .padding(.horizontal, 10)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
            }
        }
    } compactLeading: {
        LiveGlyph(face: face, size: 22)
            .padding(.leading, 2)
    } compactTrailing: {
        compact()
            .font(.display(14))
            .monospacedDigit()
            .foregroundStyle(.ink)
            .lineLimit(1)
            .padding(.trailing, 4)
            .dynamicTypeSize(...DynamicTypeSize.large)
    } minimal: {
        ZStack {
            if !face.meter.isEmpty {
                Circle().stroke(Color.hairline, lineWidth: 2.5)
                Circle().trim(from: 0, to: face.progress)
                    .stroke(face.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            LiveGlyph(face: face, size: face.meter.isEmpty ? 22 : 16)
        }
        .padding(1)
    }
    .widgetURL(url)
    .keylineTint(face.tint)
}

/// A figure at a card's trailing edge, in the app's serif: "4" of "/11".
struct LiveFigure: View {
    let value: String
    var of: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(value)
                .font(.display(26))
                .foregroundStyle(.ink)
                .contentTransition(.numericText())
            if let of {
                Text("/\(of)")
                    .font(.display(15, weight: .medium))
                    .foregroundStyle(.inkFaint)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

private struct LiveTitle: View {
    let face: LiveFace

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            face.title
                .font(.display(18))
                .foregroundStyle(.ink)
            if let line = face.line {
                line
                    .font(.footnote)
                    .foregroundStyle(face.lineTint)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The mark on a tile that glows its colour onto the black, as the app's do.
private struct Halo: View {
    let face: LiveFace
    let size: CGFloat

    /// The mark keeps its own lights, violet at their middle.
    private var tint: Color {
        if case .mark = face.glyph { AuroraMark.aurora[1] } else { face.tint }
    }

    var body: some View {
        HaloTile(tint: tint, size: size) { LiveGlyph(face: face, size: size * 0.6) }
    }
}

private struct LiveGlyph: View {
    let face: LiveFace
    let size: CGFloat

    var body: some View {
        Group {
            switch face.glyph {
            case .mark:
                AuroraMark(ink: .ink, lights: AuroraMark.aurora)
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: size * 0.66, weight: .semibold))
                    .foregroundStyle(face.tint)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct LiveMeter: View {
    let parts: [LiveFace.Part]

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { i in
                    Rectangle().fill(parts[i].tint).frame(width: proxy.size.width * parts[i].share)
                }
                Spacer(minLength: 0)
            }
            .background(Color.hairline)
            .clipShape(.capsule)
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The app's halo, for where its glass can't be drawn: a dark tile in its
/// colour, lit along the rim and glowing around it.
struct HaloTile<Content: View>: View {
    let tint: Color
    let size: CGFloat
    /// People are round, things are squared.
    var isRound = false
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isRound ? size / 2 : size * 0.29, style: .continuous)
        content
            .frame(width: size, height: size)
            .background(tint.opacity(0.4), in: shape)
            .background(.black, in: shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.04)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
            .background { shape.fill(tint).blur(radius: size * 0.26).opacity(0.5) }
    }
}
