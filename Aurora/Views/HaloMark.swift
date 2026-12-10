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

    private var shape: AnyShape {
        symbol == nil ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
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
        .background { shape.fill(accent).blur(radius: size * 0.29).opacity(isPicked ? 1 : 0.55) }
        .scaleEffect(isPicked ? 1.14 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.4).paced, value: isPicked)
        .accessibilityHidden(true)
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
