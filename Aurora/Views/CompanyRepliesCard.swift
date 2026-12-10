import SwiftUI

/// A company's replies, newest first: who wrote back, when, and what they said.
/// Folded to one line on the company's page, until it's tapped.
struct CompanyRepliesCard: View {
    /// The company's contacts who replied, in any order.
    let replied: [Contact]
    let onOpen: (Contact) -> Void

    @State private var isExpanded = false

    private var sorted: [Contact] {
        replied.sorted { ($0.repliedAt ?? .distantPast) > ($1.repliedAt ?? .distantPast) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                withAnimation(.spring(duration: 0.4, bounce: 0.12).paced) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Replies")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.inkMuted)
                    Text("\(replied.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.statusDone)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.inkMuted)
                        .rotationEffect(.degrees(isExpanded ? -180 : 0))
                }
                .padding(16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(sorted) { contact in
                        Divider().overlay(Color.hairline)
                        row(contact)
                    }
                }
                .transition(.opacity)
            }
        }
        .panel()
    }

    private func row(_ contact: Contact) -> some View {
        Button {
            Haptics.tap()
            onOpen(contact)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                // Name and date share a line until the text is too big for it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name(contact)
                        Spacer(minLength: 0)
                        date(contact).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name(contact)
                        date(contact)
                    }
                }
                if let snippet = contact.replyPreview {
                    Text(snippet)
                        .font(.footnote)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(CardPress())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this person")
    }

    private func name(_ contact: Contact) -> some View {
        Text(contact.displayName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.ink)
            .lineLimit(2)
    }

    private func date(_ contact: Contact) -> some View {
        Text(contact.repliedAt?.activityLabel ?? "Replied")
            .font(.caption)
            .foregroundStyle(Color.statusDone)
    }
}
