import SwiftUI

// The pieces every screen draws a bounce with — Activity's Bounced lane, the
// company page, and the contact sheet — so a bounce reads the same wherever
// it's met.

extension BounceReason {
    /// What the reason means, in a sentence.
    var explanation: String {
        switch self {
        case .addressNotFound:
            "The mail server says this address doesn't exist. It may be a typo, or the person may have left."
        case .domainNotFound:
            "The part after the @ isn't a working mail domain. That's almost always a typo."
        case .mailboxFull:
            "The mailbox exists but is full. It may start accepting mail again, so this one is worth a second try later."
        case .rejected:
            "Their server refused the mail — often a spam filter or a company policy rather than a dead address."
        case .noLongerThere:
            "Their side answered that this address is no longer in service — the person has likely left. Find their new address, or mark this one invalid."
        case .other:
            "The mail couldn't be delivered. The server's own message is below."
        }
    }

    /// Whether giving up on the address is the likely answer. For a full
    /// mailbox or a refusal it often isn't, and the screen says so.
    var suggestsInvalid: Bool {
        switch self {
        case .addressNotFound, .domainNotFound, .noLongerThere, .other: true
        case .mailboxFull, .rejected: false
        }
    }
}

/// The check for bounces: the button that starts one and when it last ran, or
/// how far the one running has got.
struct BounceCheckBar: View {
    let sync: ReplySync
    let onCheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sync.isCheckingBounces ? sync.progress.label : "Check for bounces")
                        .displayFont(17)
                        .foregroundStyle(.ink)
                        .contentTransition(.opacity)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(detail(now: context.date))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(hasIssue ? .statusInvalid : .inkMuted)
                            .contentTransition(.numericText())
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(sync.isCheckingBounces ? "Stop" : "Check") {
                    Haptics.press()
                    if sync.isCheckingBounces { sync.stop("Stopped.") } else { onCheck() }
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .secondaryButton()
                .disabled(sync.isSyncing && !sync.isCheckingBounces)
            }
            if sync.isCheckingBounces {
                // Never quite empty: from the tap, it's under way.
                ProgressView(value: max(0.02, sync.progress.overall))
                    .tint(.clay)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.snappy, value: sync.isCheckingBounces)
        .animation(Theme.Motion.snappy, value: sync.progress.overall)
        .accessibilityElement(children: .contain)
    }

    private var hasIssue: Bool { !sync.isCheckingBounces && sync.lastBounceCheck?.issue != nil }

    private func detail(now: Date) -> String {
        if sync.isCheckingBounces {
            let progress = sync.progress
            let percent = "\(Int((progress.overall * 100).rounded()))%"
            guard progress.total > 0 else { return percent }
            return "\(percent) · \(min(progress.done, progress.total)) of \(progress.total) \(progress.unit)"
        }
        guard let last = sync.lastBounceCheck else { return "Not checked yet" }
        if let issue = last.issue { return issue }
        let when = now.timeIntervalSince(last.at) < 60
            ? "just now" : last.at.formatted(.relative(presentation: .named))
        let mails = "\(last.mails) \(last.mails == 1 ? "mail" : "mails") checked \(when)"
        return last.found > 0 ? "\(last.found) new · \(mails)" : mails
    }
}

/// A company's bounces: how many, and the one action that deals with all of
/// them. A tap opens it onto the addresses, each with why it came back.
struct BounceSummaryCard: View {
    let items: [BouncedContact]
    let onOpen: (Contact) -> Void
    let onMarkAll: () -> Void

    @State private var isExpanded = false

    private var count: Int { items.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        Divider().overlay(Color.hairline)
                        row(item)
                    }
                }
                .transition(.opacity)
            }
        }
        .panel(accent: .statusInvalid)
        .accessibilityElement(children: .contain)
    }

    private var summary: some View {
        // The button drops under the words where they'd squeeze each other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                mark
                words
                Spacer(minLength: 0)
                button
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    mark
                    words
                }
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .contentShape(.rect)
        .onTapGesture(perform: toggle)
    }

    private func toggle() {
        Haptics.tap()
        withAnimation(.spring(duration: 0.4, bounce: 0.12).paced) { isExpanded.toggle() }
    }

    private func row(_ item: BouncedContact) -> some View {
        Button {
            Haptics.tap()
            onOpen(item.contact)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.contact.email)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                    .lineLimit(2)
                Text("\(item.contact.displayName) · \(item.bounce.reason.label)")
                    .font(.footnote)
                    .foregroundStyle(.inkMuted)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(CardPress())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this person")
    }

    private var mark: some View {
        HaloMark(symbol: "arrow.uturn.backward", tint: .statusInvalid, size: Theme.Avatar.small)
    }

    private var words: some View {
        HStack(spacing: 8) {
            Text("\(count) bounced")
                .font(.headline)
                .foregroundStyle(.ink)
            Image(systemName: "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.inkMuted)
                .rotationEffect(.degrees(isExpanded ? -180 : 0))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) bounced")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }

    private var button: some View {
        Button(count == 1 ? "Mark Invalid" : "Mark All Invalid") {
            Haptics.press()
            onMarkAll()
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize()
        .secondaryButton()
    }
}

/// One bounced address in a list: who, the address, and why it came back, with
/// Mark Invalid where a company's row has its star. Tap the row to deal with
/// it in full.
///
/// VoiceOver reads it as one sentence and offers Mark Invalid and Not a Bounce
/// as actions on it, so neither needs finding by touch.
struct BounceListRow: View {
    let item: BouncedContact
    let onOpen: () -> Void
    let onOpenCompany: () -> Void
    let onMark: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let reason = item.bounce.reason
        HStack(spacing: 12) {
            PlainLine(title: item.contact.displayName, detail: item.contact.email,
                      note: "\(reason.label) · \(item.bounce.at.activityLabel)") {
                HaloMark(text: item.contact.displayName)
            } trailing: {}
            .contentShape(.rect)
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(item.contact.displayName), \(item.contact.email)"
                                + (item.company.isEmpty ? "" : ", \(item.company)")
                                + ". Bounced \(item.bounce.at.activityPhrase): \(reason.label).")
            .accessibilityHint("Opens the contact, to see why, fix the address, or mark it invalid.")
            .accessibilityAction(named: "Mark as Invalid", onMark)
            .accessibilityAction(named: "Not a Bounce", onDismiss)

            Button {
                Haptics.press()
                onMark()
            } label: {
                Image(systemName: "nosign")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.statusInvalid)
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Its action is already on the row for VoiceOver.
            .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14, style: .continuous))
        .scrollsInAndOut()
        .contextMenu {
            Button(action: onOpen) { Label("Open Contact", systemImage: "person.text.rectangle") }
            Button(action: onOpenCompany) { Label("Open Company", systemImage: "building.2") }
            Button(action: onMark) { Label("Mark as Invalid", systemImage: "person.crop.circle.badge.xmark") }
            Button(action: onDismiss) { Label("Not a Bounce", systemImage: "arrow.uturn.backward") }
        }
    }
}
