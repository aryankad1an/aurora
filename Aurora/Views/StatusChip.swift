import SwiftUI

/// The small status chip rows wear — "Edited", "To go",
/// "Invalid". One shape, one type size, one padding, so a row that shows
/// two of them side by side still reads as one row rather than two competing
/// badges.
struct StatusChip: View {
    let text: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.16), in: .capsule)
        // Intrinsic width so the chip can never be squeezed — the name beside it
        // truncates instead.
        .fixedSize(horizontal: true, vertical: false)
        // A chip is almost always *replacing* another one — Sent becoming
        // Replied, anything becoming Invalid. Springing in from the trailing edge
        // it shares with the chip it replaced makes that read as a swap rather
        // than as two unrelated fades.
        .transition(LiquidMaterialize(scale: 0.7, anchor: .trailing))
    }
}

/// The "ruled out" chip, on a hiring source. Orange rather than red: it's only
/// set aside, and can be put back.
struct InvalidPill: View {
    var body: some View {
        StatusChip(text: "Invalid", systemImage: "exclamationmark.triangle.fill",
                   color: .statusInvalid)
    }
}

/// A mail domain as a chip. `listed` domains are saved on the company and solid;
/// the others are only seen on its contacts' addresses, and dashed.
struct DomainChip: View {
    let domain: String
    var listed = true

    var body: some View {
        Text("@\(domain)")
            .font(.caption.weight(.semibold).monospaced())
            .foregroundStyle(listed ? Color.clay : Color.inkMuted)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background {
                if listed {
                    Capsule().fill(Color.clay.opacity(0.12))
                } else {
                    Capsule().strokeBorder(Color.inkFaint.opacity(0.6),
                                           style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
            .contentShape(.capsule)
            .accessibilityLabel(listed ? domain : "\(domain), from contacts")
    }
}
