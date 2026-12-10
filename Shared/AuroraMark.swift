import SwiftUI

/// Aurora's mark: the A of its name, as the launch screen sets it, with the
/// northern lights in its feet.
///
/// The app icon is drawn from the same view by
/// `scripts/app_icons/make_icons.swift`, and the widget extension uses it too.
struct AuroraMark: View {
    var ink: Color
    /// The colours at its foot, left to right. One is a plain tint.
    var lights: [Color]

    /// Green, violet and clay: the lights that cross the launch screen.
    static let aurora: [Color] = [
        Color(.sRGB, red: 0.30, green: 0.85, blue: 0.72),
        Color(.sRGB, red: 0.58, green: 0.50, blue: 0.95),
        Color(.sRGB, red: 0.95, green: 0.42, blue: 0.24),
    ]

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let letter = Text("A").font(.system(size: side * 1.16, weight: .bold, design: .serif))
            letter
                .foregroundStyle(LinearGradient(colors: lights, startPoint: .leading, endPoint: .trailing))
                .overlay {
                    letter
                        .foregroundStyle(ink)
                        .mask {
                            LinearGradient(stops: [.init(color: .black, location: 0.38),
                                                   .init(color: .clear, location: 0.8)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                }
                .fixedSize()
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
