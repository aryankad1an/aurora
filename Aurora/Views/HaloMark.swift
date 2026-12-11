import SwiftUI

/// The app's one mark: a symbol or a letter on glass that glows its colour
/// onto the black.
///
/// The shape follows the subject. A company, or a state such as a batch in
/// the queue, is a symbol on a rounded square; a person is the first letter of
/// their name on a circle. Two silhouettes mean a mixed list can be sorted at
/// a glance before any of it is read.
struct HaloMark: View {
    let text: String
    var symbol: String?
    var size: CGFloat = Theme.Avatar.large
    /// Nil takes the colour that belongs to `text`.
    var tint: Color?
    /// Brighter and larger, while the A–Z slider is on it.
    var isPicked = false

    private var shape: AnyShape { Self.shape(size: size, isRound: symbol == nil) }

    fileprivate static func shape(size: CGFloat, isRound: Bool) -> AnyShape {
        isRound ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
    }

    var body: some View {
        let accent = tint ?? .monogram(for: text)
        Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.375, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Text(String(text.first ?? "?").uppercased()).font(.display(size * 0.4, weight: .semibold))
            }
        }
        .foregroundStyle(.ink)
        .frame(width: size, height: size)
        .glassEffect(.regular.tint(accent.opacity(isPicked ? 0.8 : 0.35)).interactive(), in: shape)
        .background { HaloGlow.image(size: size, isRound: symbol == nil).foregroundStyle(accent).opacity(isPicked ? 1 : 0.55) }
        .scaleEffect(isPicked ? 1.14 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.4).paced, value: isPicked)
        .accessibilityHidden(true)
    }
}

/// The glow behind a mark, drawn once for each shape and size and tinted
/// after. Blurred afresh for every row, it was work on every frame of a scroll.
private enum HaloGlow {
    private struct Key: Hashable {
        let size: CGFloat
        let isRound: Bool
    }

    private static var drawn: [Key: Image] = [:]

    static func image(size: CGFloat, isRound: Bool) -> Image {
        let key = Key(size: size, isRound: isRound)
        if let image = drawn[key] { return image }
        let blur = size * 0.29
        let renderer = ImageRenderer(content: HaloMark.shape(size: size, isRound: isRound)
            .fill(.white)
            .frame(width: size, height: size)
            .blur(radius: blur)
            .padding(blur * 3))
        renderer.scale = 2
        guard let glow = renderer.uiImage else { return Image(uiImage: UIImage()) }
        let image = Image(uiImage: glow).renderingMode(.template)
        drawn[key] = image
        return image
    }
}

extension HaloMark {
    /// A company's mark: the symbol for what it does.
    init(company name: String, sector: String? = nil, size: CGFloat = Theme.Avatar.medium) {
        self.init(text: name, symbol: CompanySymbol.name(sector: sector, company: name), size: size)
    }

    /// A state's mark, in the colour that means it: a paused batch, a bounce.
    init(symbol: String, tint: Color = .clay, size: CGFloat = Theme.Avatar.medium) {
        self.init(text: "", symbol: symbol, size: size, tint: tint)
    }
}
