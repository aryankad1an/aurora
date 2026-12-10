import SwiftUI
import WidgetKit

// MARK: - Aurora (the pulse)

struct PulseView: View {
    let entry: AuroraEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } else {
            SignedOutView()
        }
    }

    @ViewBuilder
    private func content(_ s: WidgetSnapshot) -> some View {
        switch family {
        case .systemMedium: PulseMedium(s: s, date: entry.date)
        case .systemLarge: PulseLarge(s: s, date: entry.date)
        case .systemExtraLarge: PulseExtraLarge(s: s, date: entry.date)
        case .accessoryCircular: PulseCircular(s: s)
        case .accessoryRectangular: PulseRectangular(s: s, date: entry.date)
        case .accessoryInline: PulseInline(s: s, date: entry.date)
        default: PulseSmall(s: s)
        }
    }
}

private struct PulseSmall: View {
    let s: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReplyRate(s: s, size: 40)
            Spacer(minLength: 10)
            NorthernLights(days: s.recent(s.sent, days: 7))
                .frame(maxHeight: 52)
            Text("\(s.sentThisWeek) sent this week")
                .font(.caption)
                .foregroundStyle(.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PulseMedium: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 24) {
                ReplyRate(s: s, size: 44)
                NorthernLights(days: s.recent(s.sent, days: 7))
            }
            Footer(s: s, date: date)
        }
    }
}

/// The large widget's top half, shared with the extra large one: the lights
/// over two weeks, and the week's figures.
private struct PulseSummary: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NorthernLights(days: s.sent)
                .frame(minHeight: 56)
            HStack(alignment: .top) {
                Stat(value: percent(s.replyRate), label: "wrote back")
                Spacer(minLength: 6)
                Stat(value: "\(s.sentThisWeek)", label: "sent this week")
                Spacer(minLength: 6)
                Stat(value: "\(s.currentStreak(on: date))", label: "day streak")
            }
        }
    }
}

private struct PulseLarge: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PulseSummary(s: s, date: date)
            RepliesLink(s: s, date: date, limit: 2)
            Footer(s: s, date: date)
        }
    }
}

private struct PulseExtraLarge: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 16) {
                PulseSummary(s: s, date: date)
                Footer(s: s, date: date)
            }
            RepliesLink(s: s, date: date, limit: 5)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct PulseCircular: View {
    let s: WidgetSnapshot

    var body: some View {
        Gauge(value: s.replyRate) {
            Image(systemName: "arrowshape.turn.up.left.fill")
        } currentValueLabel: {
            Text(percent(s.replyRate))
                .fontDesign(.serif)
                .minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
        .accessibilityLabel("\(percent(s.replyRate)) of the people you mailed wrote back")
    }
}

private struct PulseRectangular: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(s.repliesThisWeek) \(s.repliesThisWeek == 1 ? "reply" : "replies")")
                    .font(.headline)
                    .fontDesign(.serif)
                    .widgetAccentable()
                Text("\(s.sentThisWeek) sent")
                Text(detail)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            NorthernLights(days: s.recent(s.sent, days: 7))
                .frame(width: 56)
        }
    }

    private var detail: String {
        if let next = s.next {
            switch next.state {
            case .sending: return "Sending · \(next.mails) left"
            case .paused: return "Paused · \(next.mails) waiting"
            case .scheduled:
                if let at = next.at, at > date { return "Sends \(sendTime(at, from: date))" }
                return "Due now · \(next.mails)"
            }
        }
        return "\(percent(s.replyRate)) wrote back"
    }
}

private struct PulseInline: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        if let next = s.next, next.state == .scheduled, let at = next.at, at > date {
            Label("Sends \(sendTime(at, from: date))", systemImage: "paperplane.fill")
        } else {
            Label("\(s.repliesThisWeek) replies · \(percent(s.replyRate))", systemImage: "arrowshape.turn.up.left.fill")
        }
    }
}

// MARK: - Replies

struct RepliesView: View {
    let entry: AuroraEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot {
            Group {
                switch family {
                case .systemMedium: RepliesList(s: s, date: entry.date, limit: 3)
                case .systemLarge: RepliesList(s: s, date: entry.date, limit: WidgetSnapshot.replyLimit)
                case .accessoryRectangular: RepliesRectangular(s: s, date: entry.date)
                default: LatestReply(s: s, date: entry.date)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } else {
            SignedOutView()
        }
    }
}

/// The small Replies widget: the one who wrote back last, large.
private struct LatestReply: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reply = s.latestReplies.first {
                HStack(alignment: .top) {
                    Monogram(name: reply.name, size: 44)
                    Spacer(minLength: 4)
                    Text(when(reply.at, from: date))
                        .font(.caption)
                        .foregroundStyle(.olive)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(reply.name)
                    .font(.display(21))
                    .foregroundStyle(.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .privacySensitive()
                Text(reply.company.isEmpty ? "Replied" : reply.company)
                    .font(.footnote)
                    .foregroundStyle(.inkMuted)
                    .lineLimit(1)
                    .padding(.top, 2)
            } else {
                Spacer(minLength: 0)
                Text("No replies yet")
                    .font(.display(21))
                    .foregroundStyle(.ink)
                Text("\(s.peopleMailed) mailed")
                    .font(.footnote)
                    .foregroundStyle(.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct RepliesList: View {
    let s: WidgetSnapshot
    let date: Date
    let limit: Int

    private var isLarge: Bool { limit > 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: isLarge ? 14 : 8) {
            if isLarge {
                HStack(alignment: .firstTextBaseline) {
                    Text("Replies")
                        .font(.display(24))
                        .foregroundStyle(.ink)
                    Spacer(minLength: 4)
                    Text("\(percent(s.replyRate)) wrote back")
                        .font(.footnote)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(1)
                }
            }
            if isLarge {
                // Fewer at larger text, rather than one cut off.
                ViewThatFits(in: .vertical) {
                    ForEach(0..<3) { fewer in list(limit - fewer) }
                }
            } else {
                list(limit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLarge ? .topLeading : .leading)
    }

    private func list(_ count: Int) -> some View {
        ReplyList(replies: Array(s.latestReplies.prefix(count)), date: date, markSize: isLarge ? 34 : 30)
    }
}

private struct RepliesRectangular: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let reply = s.latestReplies.first {
                Text(reply.name)
                    .font(.headline)
                    .fontDesign(.serif)
                    .widgetAccentable()
                    .privacySensitive()
                Text(reply.company.isEmpty ? "Replied" : reply.company)
                    .font(.caption)
                Text("Replied \(when(reply.at, from: date))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No replies yet")
                    .font(.headline)
                    .fontDesign(.serif)
                    .widgetAccentable()
                Text("\(s.peopleMailed) mailed")
                    .font(.caption)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

/// The mail sent each day as the northern lights: a ray a day, taller the
/// busier it was, in the colours that cross the launch screen. A day with
/// nothing sent is an ember on the horizon.
struct NorthernLights: View {
    /// Mails sent each day, oldest first.
    let days: [Int]
    /// Room around the rays for their glow.
    private static let glow: CGFloat = 20

    var body: some View {
        Canvas { context, canvas in
            let count = days.count
            guard count > 0 else { return }
            context.translateBy(x: Self.glow, y: Self.glow)
            let size = CGSize(width: canvas.width - 2 * Self.glow, height: canvas.height - 2 * Self.glow)
            let slot = size.width / CGFloat(count)
            let width = min(slot * 0.56, 14)
            let peak = CGFloat(max(days.max() ?? 0, 1))
            let rays = days.enumerated().map { i, sent in
                // Square root, so one huge day doesn't flatten the rest.
                let height = sent == 0 ? 4 : max(width, size.height * (CGFloat(sent) / peak).squareRoot())
                let rect = CGRect(x: slot * (CGFloat(i) + 0.5) - width / 2, y: size.height - height,
                                  width: width, height: height)
                return (path: Path(roundedRect: rect, cornerRadius: min(width, height) / 2), rect: rect,
                        colour: Self.colour(at: count == 1 ? 0 : Double(i) / Double(count - 1)), isLit: sent > 0)
            }
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: width * 0.9))
                for ray in rays where ray.isLit { glow.fill(ray.path, with: .color(ray.colour.opacity(0.55))) }
            }
            for ray in rays {
                guard ray.isLit else {
                    context.fill(ray.path, with: .color(ray.colour.opacity(0.35)))
                    continue
                }
                context.fill(ray.path, with: .linearGradient(
                    Gradient(colors: [ray.colour, ray.colour.opacity(0.35)]),
                    startPoint: CGPoint(x: 0, y: ray.rect.minY), endPoint: CGPoint(x: 0, y: ray.rect.maxY)))
            }
        }
        .padding(-Self.glow)
        .widgetAccentable()
        .accessibilityElement()
        .accessibilityLabel("Mail sent over the last \(days.count) days: \(days.map(String.init).joined(separator: ", ")), today last")
    }

    /// Along the lights: green, through violet, to clay.
    private static func colour(at share: Double) -> Color {
        let lights = AuroraMark.aurora
        let place = share * Double(lights.count - 1)
        let i = min(Int(place), lights.count - 2)
        return lights[i].mix(with: lights[i + 1], by: place - Double(i))
    }
}

/// "17%" over "wrote back", in the app's large serif.
private struct ReplyRate: View {
    let s: WidgetSnapshot
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(percent(s.replyRate))
                .font(.display(size))
                .foregroundStyle(.ink)
            Text("wrote back")
                .font(.footnote)
                .foregroundStyle(.inkMuted)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// What the queue does next, and any bounces to see to.
private struct Footer: View {
    let s: WidgetSnapshot
    let date: Date

    var body: some View {
        HStack(spacing: 8) {
            NextSendLine(next: s.next, date: date)
            Spacer(minLength: 0)
            if s.bounced > 0 { BounceLine(count: s.bounced) }
        }
    }
}

private struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.display(26))
                .foregroundStyle(.ink)
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.inkMuted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

/// The latest replies, opening Activity's.
private struct RepliesLink: View {
    let s: WidgetSnapshot
    let date: Date
    let limit: Int

    var body: some View {
        Link(destination: URL(string: "aurora://activity/replied")!) {
            ReplyList(replies: Array(s.latestReplies.prefix(limit)), date: date, markSize: 34)
        }
    }
}

/// People who wrote back, a line each, as the app's lists set one.
private struct ReplyList: View {
    let replies: [WidgetSnapshot.Reply]
    let date: Date
    let markSize: CGFloat

    var body: some View {
        if replies.isEmpty {
            Text("No replies yet")
                .font(.display(18))
                .foregroundStyle(.inkMuted)
        }
        VStack(alignment: .leading, spacing: markSize * 0.4) {
            ForEach(replies) { reply in
                HStack(spacing: 12) {
                    Monogram(name: reply.name, size: markSize)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(reply.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.ink)
                            .privacySensitive()
                        if !reply.company.isEmpty {
                            Text(reply.company)
                                .font(.caption)
                                .foregroundStyle(.inkMuted)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(when(reply.at, from: date))
                        .font(.caption)
                        .foregroundStyle(.inkFaint)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A person, as the app marks people: their letter on a circle that glows
/// its colour onto the black.
private struct Monogram: View {
    let name: String
    let size: CGFloat

    var body: some View {
        HaloTile(tint: .monogram(for: name), size: size, isRound: true) {
            Text(String(name.first ?? "?").uppercased())
                .font(.display(size * 0.4))
                .foregroundStyle(.ink)
        }
        .privacySensitive()
        .accessibilityHidden(true)
    }
}

private struct NextSendLine: View {
    let next: WidgetSnapshot.NextSend?
    let date: Date

    var body: some View {
        Link(destination: URL(string: "aurora://activity")!) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(next == nil ? Color.inkFaint : Color.clay)
                    .widgetAccentable()
                Text(text)
                    .foregroundStyle(next == nil ? Color.inkMuted : Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.footnote)
        }
    }

    private var symbol: String {
        switch next?.state {
        case .sending: "paperplane.fill"
        case .paused: "pause.circle.fill"
        case .scheduled: "clock.fill"
        case nil: "checkmark.circle"
        }
    }

    private var text: String {
        guard let next else { return "Nothing waiting" }
        let mails = next.mails == 1 ? "1 mail" : "\(next.mails) mails"
        switch next.state {
        case .sending: return "Sending · \(next.mails) left"
        case .paused: return "Paused · \(mails) waiting"
        case .scheduled:
            if let at = next.at, at > date { return "Sends \(sendTime(at, from: date)) · \(mails)" }
            return "Due now · \(mails)"
        }
    }
}

private struct BounceLine: View {
    let count: Int
    var body: some View {
        Link(destination: URL(string: "aurora://activity/bounced")!) {
            Label("\(count) bounced", systemImage: "arrow.uturn.backward")
                .font(.footnote)
                .foregroundStyle(.kraft)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// Before the app has written anything: signed out, or never opened.
private struct SignedOutView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Open Aurora", systemImage: "paperplane.fill")
        case .accessoryCircular:
            Image(systemName: "paperplane.fill")
                .font(.title2)
                .widgetAccentable()
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Aurora", systemImage: "paperplane.fill")
                    .font(.headline)
                    .widgetAccentable()
                Text("Open Aurora to sign in")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 8) {
                AuroraMark(ink: .ink, lights: AuroraMark.aurora)
                    .frame(width: 44, height: 44)
                Spacer(minLength: 0)
                Text("Open Aurora")
                    .font(.display(20))
                    .foregroundStyle(.ink)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Formatting

/// "17%".
private func percent(_ share: Double) -> String {
    share.formatted(.percent.precision(.fractionLength(0)))
}

/// When something happened, to the day: a time today, then "Yesterday", a
/// weekday this week, and a date before that. Coarse on purpose — it's drawn
/// once per timeline entry, and a day stays true until midnight's entry.
private func when(_ moment: Date, from now: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDate(moment, inSameDayAs: now) { return moment.formatted(date: .omitted, time: .shortened) }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(moment, inSameDayAs: yesterday) {
        return "Yesterday"
    }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: moment), to: calendar.startOfDay(for: now)).day ?? 0
    return days < 7 ? moment.formatted(.dateTime.weekday(.abbreviated)) : moment.formatted(.dateTime.month(.abbreviated).day())
}

/// When a scheduled send goes: a time today, else the weekday and time.
private func sendTime(_ moment: Date, from now: Date) -> String {
    Calendar.current.isDate(moment, inSameDayAs: now)
        ? moment.formatted(date: .omitted, time: .shortened)
        : moment.formatted(.dateTime.weekday(.abbreviated).hour().minute())
}
