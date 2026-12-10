import Foundation

/// Reading a delivery-failure notice: whether a message is one, whether it's
/// final or only a delay, which addresses it's about, and why they failed.
///
/// Most notices carry a machine-readable report (RFC 3464) beside the prose: per
/// failed address, the address, what happened to it (`Action: failed` or
/// `delayed`), and a status code (`5.1.1`: no such mailbox). They also quote
/// the original mail's headers back, `Message-ID` included, which names the
/// exact send that bounced. `parseNotice` reads those; the phrase-matching
/// below is the fallback for servers that send prose alone.
///
/// Kept free of the rest of the app so it can be tested on its own:
///
///     swiftc Aurora/Models/BounceParsing.swift Tests/BounceParsingTests.swift -o /tmp/bt && /tmp/bt
nonisolated enum BounceParsing {

    /// Mail servers send failure notices as the mailer daemon or the postmaster.
    /// Exchange sends its own ("Undeliverable: …") from a fixed service account
    /// at the recipient's domain.
    static func isBounceSender(_ from: String?) -> Bool {
        let sender = (from ?? "").lowercased()
        return sender.contains("mailer-daemon") || sender.contains("postmaster")
            || sender.contains(exchangeSender)
    }

    static let exchangeSender = "microsoftexchange329e71ec88ae4615bbc36ab6ce41109e"

    /// The inbox search for notices: the usual senders, or the usual subjects
    /// from anyone — a subject alone isn't trusted, and `parseNotice` confirms
    /// each one is really a notice before it counts.
    static let noticeQuery = "{from:mailer-daemon from:postmaster from:\(exchangeSender) "
        + "subject:undeliverable subject:\"delivery status notification\" subject:\"returned mail\" "
        + "subject:\"delivery failure\" subject:\"undelivered mail\" subject:\"failure notice\" "
        + "subject:\"couldn't be delivered\" subject:\"could not be delivered\" subject:\"not delivered\" "
        + "subject:\"delivery failed\"} "
        + "-from:me newer_than:120d"

    /// A "still trying" notice rather than a failure. Gmail sends one when a
    /// server is slow to accept a mail, then keeps retrying for days, and most
    /// of those mails are delivered in the end. Treating a delay as a bounce
    /// would rule out live addresses.
    static func isDelay(subject: String?, snippet: String?) -> Bool {
        let subject = (subject ?? "").lowercased()
        if subject.contains("delay") { return true }
        let text = (snippet ?? "").lowercased()
        return text.contains("will retry") || text.contains("temporary problem")
            || text.contains("has been delayed") || text.contains("not yet been delivered")
            || text.contains("hasn't been delivered yet")
    }

    /// The version of what counts as a notice. Raised when notices that used
    /// to be passed over would now be read (`ReplySync.loadBounces` then reads
    /// them again).
    static let version = 2

    /// A notice from a mail filter or a company's own relay, not a mailer
    /// daemon: Mimecast's "[Postmaster] Email Delivery Failure", or an Exchange
    /// tenant's "Your message couldn't be delivered" from a no-reply address.
    /// They come with no report and no `X-Failed-Recipients`, from a sender
    /// that's nobody's daemon, so only the words say what they are — the
    /// subject and the text both, since either alone turns up in people's mail.
    static func isProseNotice(subject: String?, text: String?) -> Bool {
        func normalized(_ value: String?) -> String {
            (value ?? "").replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        }
        let subject = normalized(subject).trimmingCharacters(in: .whitespaces)
        // A person answering or passing one on is writing about it, not sending it.
        guard !subject.hasPrefix("re:"), !subject.hasPrefix("fw:"), !subject.hasPrefix("fwd:"),
              noticeSubjects.contains(where: subject.contains) else { return false }
        let body = String(normalized(text).prefix(1500))
        return noticePhrases.contains(where: body.contains)
    }

    private static let noticeSubjects = [
        "undeliverable", "delivery status notification", "delivery failure", "delivery failed",
        "delivery has failed", "returned mail", "undelivered", "failure notice", "couldn't be delivered",
        "could not be delivered", "not delivered"
    ]
    private static let noticePhrases = [
        "could not be delivered", "couldn't be delivered", "wasn't delivered", "was not delivered",
        "delivery has failed", "delivery failure notification", "delivery to the following recipient",
        "recipient address rejected", "address is possibly incorrect", "permanent error",
        "failed permanently", "undeliverable to"
    ]

    /// The addresses a notice says it couldn't deliver to, lowercased. Gmail
    /// names them in an `X-Failed-Recipients` header; notices without one name
    /// them in the text ("wasn't delivered to jane@acme.com because…").
    static func failedAddresses(header: String?, snippet: String?) -> [String] {
        if let header, !header.trimmingCharacters(in: .whitespaces).isEmpty {
            let listed = header.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "<>")).lowercased() }
                .filter { $0.contains("@") }
            if !listed.isEmpty { return listed }
        }
        guard let snippet else { return [] }
        var found: [String] = []
        for match in snippet.matches(of: #/[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/#) {
            let address = String(match.output).lowercased()
            guard !isBounceSender(address), !found.contains(address) else { continue }
            found.append(address)
        }
        return found
    }

    /// Why an address failed. The status code is the server's own answer and
    /// wins when it's specific; the text decides when it isn't, or is missing.
    static func reason(status: String?, text: String?) -> BounceReason {
        if let status {
            // x.1.1 and Exchange's 5.1.10: no such mailbox. 5.1.6: moved away.
            // 5.2.1: the mailbox is disabled.
            if status.hasPrefix("5.1.1") || status == "5.1.6" || status == "5.2.1" { return .addressNotFound }
            // Bad domain, or nowhere to route it; 5.4.310 is Exchange's "the
            // domain doesn't exist".
            if status == "5.1.2" || status == "5.4.4" || status.hasPrefix("5.4.31") { return .domainNotFound }
            if status.hasSuffix(".2.2") { return .mailboxFull }
            if status.hasPrefix("5.7.") { return .rejected }
        }
        return reason(in: text)
    }

    static func reason(in snippet: String?) -> BounceReason {
        let text = (snippet ?? "").lowercased()
        func has(_ phrases: String...) -> Bool { phrases.contains { text.contains($0) } }
        // Before "address not found": Gmail's notice for a dead domain is headed
        // "Address not found" too, and only its text says it's the domain.
        if has("the domain", "domain not found", "5.1.2", "dns") && has("couldn't be found", "not found", "5.1.2", "dns") {
            return .domainNotFound
        }
        if has("address not found", "couldn't be found", "does not exist", "doesn't exist", "user unknown",
               "no such user", "5.1.1", "unknown recipient", "invalid recipient", "mailbox unavailable",
               "recipient not found", "address rejected") {
            return .addressNotFound
        }
        // Their side saying the address is dead reads as that, whatever else
        // it mentions ("per company policy, this mailbox is no longer monitored").
        if isDeadAddressNotice(subject: nil, text: snippet) { return .noLongerThere }
        if has("mailbox full", "mailbox is full", "over quota", "quota exceeded", "5.2.2", "out of storage", "inbox is full") {
            return .mailboxFull
        }
        if has("blocked", "rejected", "policy", "spam", "5.7.", "not allowed", "denied") {
            return .rejected
        }
        return .other
    }

    // MARK: - "No longer in service"

    /// Phrases that on their own say the address is dead: the person has left,
    /// or the mailbox is no longer in service.
    private static let deadPhrases = [
        "no longer in service", "no longer in use", "no longer active", "no longer monitored",
        "no longer being monitored", "no longer checked", "no longer with ", "no longer works",
        "no longer working", "no longer employed", "no longer part of", "no longer associated",
        "no longer at ", "has left the", "have left the", "left the company", "left the organization",
        "left the organisation", "left the firm", "decommissioned", "deactivated"
    ]

    /// Phrases that say so too — unless the message is an out-of-office, where
    /// "my mail isn't monitored" means only "until I'm back".
    private static let inactivePhrases = [
        "not monitored", "not being monitored", "is inactive", "has been disabled", "is disabled",
        "has been closed", "is closed"
    ]

    /// Phrases that only say it when they're about the address, not anything
    /// else: "the role is no longer available" is news, not a dead mailbox.
    private static let addressPhrases = ["no longer valid", "no longer exists", "no longer available",
                                         "no longer accessible", "not in use"]
    private static let addressWords = ["address", "mailbox", "email", "e-mail", "inbox", "account"]

    /// An out-of-office: someone who's coming back.
    private static let awayPhrases = [
        "out of office", "out of the office", "on leave", "on vacation", "on holiday", "annual leave",
        "parental leave", "maternity leave", "paternity leave", "will return", "will be back",
        "i'll be back", "back on", "back in the office", "away until", "away from", "limited access",
        "returning on", "currently travelling", "currently traveling"
    ]

    /// Whether a message from the recipient's side — their own auto-responder,
    /// their company's, or a colleague — says the address is dead: no longer
    /// in service, no longer monitored, the person has left. These come from a
    /// person's address rather than the mailer daemon, often outside the
    /// mail's thread, and read like a reply; they're bounces all the same.
    ///
    /// An out-of-office is not one, nor is a reply that only mentions
    /// something being "no longer available".
    static func isDeadAddressNotice(subject: String?, text: String?) -> Bool {
        let body = [subject, text].compactMap { $0 }.joined(separator: " ")
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .lowercased()
        guard !body.isEmpty else { return false }
        func has(_ phrases: [String]) -> Bool { phrases.contains { body.contains($0) } }
        if has(deadPhrases) { return true }
        if has(awayPhrases) { return false }
        if has(inactivePhrases) { return true }
        return has(addressPhrases) && has(addressWords)
    }

    /// The search for those messages: anyone but you, the last 120 days.
    static let deadAddressQuery = "{\"no longer in service\" \"no longer in use\" \"no longer active\" "
        + "\"no longer monitored\" \"not monitored\" \"no longer with\" \"no longer works\" "
        + "\"no longer employed\" \"no longer at\" \"has left the\" \"left the company\" "
        + "\"no longer valid\" \"no longer exists\" deactivated decommissioned} -from:me newer_than:120d"

    /// The address in a `From` header: `Jane <jane@acme.com>` → `jane@acme.com`.
    static func senderAddress(_ from: String?) -> String? {
        guard let from else { return nil }
        if let open = from.lastIndex(of: "<"), let close = from.lastIndex(of: ">"), open < close {
            let inner = from[from.index(after: open)..<close].trimmingCharacters(in: .whitespaces).lowercased()
            return inner.contains("@") ? inner : nil
        }
        let bare = from.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return bare.contains("@") && !bare.contains(" ") ? bare : nil
    }

    /// One person mailed, as far as matching a "no longer in service" message
    /// needs to know.
    struct Mailed: Equatable {
        let contactID: String
        /// Lowercased.
        let address: String
        let sentAt: Date
        let threadID: String?
    }

    /// Who a "no longer in service" message is about, of the people mailed:
    ///
    /// 1. the mail's own thread;
    /// 2. the address it came from — a dead mailbox answering for itself;
    /// 3. an address it names — "jane@acme.com is no longer monitored";
    /// 4. failing those, the company's domain — but only when exactly one
    ///    person there was mailed in the three days before it arrived, since a
    ///    `noreply@` at a big company could be about anyone mailed there.
    ///
    /// Only someone mailed before it arrived (a few minutes' slack for clocks)
    /// counts. Nil when it can't be pinned on one person.
    static func matchDeadAddressNotice(sender: String?, text: String?, threadID: String?, at: Date,
                                       mailed: [Mailed]) -> String? {
        let before = mailed.filter { $0.sentAt <= at.addingTimeInterval(5 * 60) }
        if let threadID, let hit = before.first(where: { $0.threadID == threadID }) { return hit.contactID }
        let from = senderAddress(sender)
        if let from, let hit = before.last(where: { $0.address == from }) { return hit.contactID }
        // From someone mailed, but only after it came: it's about them, and
        // says nothing about this send — never a colleague's.
        if let from, mailed.contains(where: { $0.address == from }) { return nil }
        let named = Set(failedAddresses(header: nil, snippet: text))
        let namedHits = Set(before.filter { named.contains($0.address) }.map(\.contactID))
        if namedHits.count == 1 { return namedHits.first }
        guard let domain = from.flatMap({ $0.split(separator: "@").last.map(String.init) }) else { return nil }
        let recent = Set(before.filter {
            $0.address.hasSuffix("@" + domain) && $0.sentAt >= at.addingTimeInterval(-3 * 24 * 3600)
        }.map(\.contactID))
        return recent.count == 1 ? recent.first : nil
    }
}

// MARK: - Which mail a notice is about

/// Matches a failure notice to the mail it's about, of every mail sent.
///
/// From surest to least: the mail whose `Message-ID` it quotes, the mail whose
/// thread it's in, then the failed address — and that only for someone mailed
/// before it came, since an address that bounced for another mail, months
/// ago, says nothing about this one.
nonisolated struct BounceMatcher {
    struct Sent {
        let contactID: String
        /// Where the contact is mailed. Any case.
        let address: String
        let sentAt: Date?
        let messageID: String?
        let threadID: String?
    }

    struct Match: Equatable {
        let contactID: String
        /// The address the bounce is kept under.
        let address: String
        let failure: BounceFailure
    }

    private var byMessage: [String: Sent] = [:]
    private var byThread: [String: Sent] = [:]
    private var byAddress: [String: [Sent]] = [:]
    /// Slack for the phone's clock and Gmail's differing.
    private static let slack: TimeInterval = 5 * 60

    init(_ mails: [Sent]) {
        for mail in mails {
            if let id = mail.messageID { byMessage[id] = mail }
            if let id = mail.threadID { byThread[id] = mail }
            byAddress[mail.address.lowercased(), default: []].append(mail)
        }
    }

    /// Whether the thread alone names the mail, so its original needn't be
    /// looked up.
    func knowsThread(_ threadID: String?) -> Bool {
        threadID.flatMap { byThread[$0] } != nil
    }

    /// The people a notice's `failures` are about. Empty when it matches no
    /// mail sent.
    func matches(_ failures: [BounceFailure], originalMessage: String?, threadID: String?, at: Date) -> [Match] {
        guard let first = failures.first else { return [] }
        // One mail goes to one person, so any failure in its notice is theirs.
        if let mail = originalMessage.flatMap({ byMessage[$0] }) ?? threadID.flatMap({ byThread[$0] }) {
            let address = mail.address.lowercased()
            return [Match(contactID: mail.contactID, address: address,
                          failure: failures.first { $0.address == address } ?? first)]
        }
        var found: [Match] = []
        for failure in failures {
            for mail in byAddress[failure.address] ?? [] {
                guard let sentAt = mail.sentAt, sentAt <= at.addingTimeInterval(Self.slack),
                      !found.contains(where: { $0.contactID == mail.contactID }) else { continue }
                found.append(Match(contactID: mail.contactID, address: failure.address, failure: failure))
            }
        }
        return found
    }
}

nonisolated extension BounceParsing {
    /// How many addresses one search names.
    static let addressesPerSearch = 15

    /// Searches for failure notices that name any of `addresses`, whoever
    /// sent them: a server with a sender and subject of its own is missed by
    /// `noticeQuery`, but still says which address failed.
    static func addressQueries(_ addresses: [String]) -> [String] {
        stride(from: 0, to: addresses.count, by: addressesPerSearch).map { start in
            let group = addresses[start..<min(start + addressesPerSearch, addresses.count)]
            return "{" + group.map { "\"\($0)\"" }.joined(separator: " ") + "} " + failureWords
        }
    }

    private static let failureWords = "{undeliverable undelivered \"delivery failed\" \"delivery failure\" "
        + "\"delivery has failed\" \"not delivered\" \"wasn't delivered\" \"could not be delivered\" "
        + "\"couldn't be delivered\" \"failed permanently\" \"permanent error\" \"user unknown\" "
        + "\"no such user\" \"address rejected\" \"mailbox unavailable\" \"mailbox full\"} "
        + "-from:me newer_than:120d"
}

// MARK: - Reading a whole notice

/// One address a notice says wasn't delivered.
nonisolated struct BounceFailure: Equatable {
    /// Lowercased. The address the mail was sent to, where the report gives it
    /// (`Original-Recipient`), since a forwarded address fails under another name.
    let address: String
    /// The enhanced status code, `5.1.1` and the like.
    let status: String?
    /// The receiving server's own words, cleaned of SMTP codes.
    let diagnostic: String?
}

/// A message read as a possible failure notice.
nonisolated struct ParsedNotice {
    /// One recipient's entry in a machine-readable report.
    struct Recipient: Equatable {
        let address: String
        /// `failed`, `delayed`, `delivered`, `relayed` or `expanded`.
        let action: String
        let status: String?
        let diagnostic: String?
    }

    var from: String?
    var subject: String?
    var failedRecipientsHeader: String?
    /// The report's recipients; nil when the notice has no report at all.
    var report: [Recipient]?
    /// The original mail's `Message-ID`, without angle brackets.
    var originalMessageID: String?
    /// The notice's first plain-text part: the prose a person would read. A
    /// notice sent as HTML alone has its first HTML part here, tags removed.
    var text: String?
    /// The first HTML part, until it's known whether there's plain text.
    fileprivate var html: String?

    /// Whether this is a delivery notice at all, rather than a person's mail
    /// that happens to say "undeliverable" in the subject.
    var isNotice: Bool {
        report != nil || failedRecipientsHeader != nil || BounceParsing.isBounceSender(from)
            || BounceParsing.isProseNotice(subject: subject, text: text)
    }

    /// The addresses this notice says failed for good. Empty for a delay, a
    /// success report, or anything that isn't a notice.
    ///
    /// - Parameter snippet: Gmail's preview of the message, used with the text
    ///   when there's no report to go on.
    func failures(snippet: String?) -> [BounceFailure] {
        guard isNotice else { return [] }
        if let report, !report.isEmpty {
            return report.filter { $0.action == "failed" }.map {
                BounceFailure(address: $0.address, status: $0.status, diagnostic: $0.diagnostic)
            }
        }
        let prose = [snippet, text.map { String($0.prefix(1500)) }].compactMap { $0 }.joined(separator: " ")
        let opening = String(prose.prefix(600))
        guard !BounceParsing.isDelay(subject: subject, snippet: opening) else { return [] }
        let status = BounceParsing.statusCode(in: prose)
        return BounceParsing.failedAddresses(header: failedRecipientsHeader, snippet: prose).map {
            BounceFailure(address: $0, status: status, diagnostic: nil)
        }
    }
}

nonisolated extension BounceParsing {

    /// Read a message fetched with Gmail's `format=raw`: base64url of the whole
    /// RFC 822 text.
    static func parseNotice(base64URL raw: String) -> ParsedNotice? {
        var base64 = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return nil }
        return parseNotice(raw: text(of: data))
    }

    /// Read a message's full RFC 822 text.
    static func parseNotice(raw: String) -> ParsedNotice {
        let message = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let (headers, _) = splitEntity(message)
        var notice = ParsedNotice(from: headers["from"], subject: headers["subject"],
                                  failedRecipientsHeader: headers["x-failed-recipients"])
        walk(message, depth: 0, into: &notice)
        if notice.text == nil, let html = notice.html { notice.text = plainText(fromHTML: html) }
        notice.html = nil
        return notice
    }

    /// The first enhanced status code in some text: `5.1.1` in "550 5.1.1 User unknown".
    static func statusCode(in text: String?) -> String? {
        guard let text, let match = text.firstMatch(of: #/\b([245])\.(\d{1,3})\.(\d{1,3})\b/#) else { return nil }
        return "\(match.output.1).\(match.output.2).\(match.output.3)"
    }

    // MARK: MIME

    private static func walk(_ entity: String, depth: Int, into notice: inout ParsedNotice) {
        guard depth < 8 else { return }
        let (headers, body) = splitEntity(entity)
        let (type, parameters) = contentType(headers["content-type"])
        let encoding = headers["content-transfer-encoding"]

        switch type {
        case _ where type.hasPrefix("multipart/"):
            guard let boundary = parameters["boundary"], !boundary.isEmpty else { return }
            for part in parts(of: body, boundary: boundary) {
                walk(part, depth: depth + 1, into: &notice)
            }
        case "message/delivery-status", "message/global-delivery-status":
            let recipients = deliveryStatus(decode(body, encoding: encoding))
            notice.report = (notice.report ?? []) + recipients
        case "text/rfc822-headers", "message/rfc822-headers", "message/rfc822", "message/global":
            // Only the quoted mail's headers matter; its body is ours.
            guard notice.originalMessageID == nil else { return }
            let quoted = decode(body, encoding: encoding).replacingOccurrences(of: "\r\n", with: "\n")
            notice.originalMessageID = messageID(splitEntity(quoted).headers["message-id"])
        case "text/plain", "":
            guard notice.text == nil else { return }
            notice.text = decode(body, encoding: encoding, charset: parameters["charset"])
        case "text/html":
            guard notice.html == nil else { return }
            notice.html = decode(body, encoding: encoding, charset: parameters["charset"])
        default:
            break
        }
    }

    /// The words of an HTML part: no styles, scripts or tags, the common
    /// entities decoded, whitespace collapsed.
    static func plainText(fromHTML html: String) -> String {
        var text = html.replacing(#/(?is)<(style|script|head)\b.*?</\1\s*>/#, with: " ")
        text = text.replacing(#/(?s)<[^>]*>/#, with: " ")
        for (entity, character) in [("&nbsp;", " "), ("&#160;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                    ("&#39;", "'"), ("&#x27;", "'"), ("&rsquo;", "\u{2019}"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Headers (names lowercased, folded lines joined, first occurrence kept)
    /// and the body after the blank line.
    private static func splitEntity(_ entity: String) -> (headers: [String: String], body: String) {
        let head: Substring
        let body: String
        if entity.hasPrefix("\n") {
            head = ""
            body = String(entity.dropFirst())
        } else if let blank = entity.range(of: "\n\n") {
            head = entity[..<blank.lowerBound]
            body = String(entity[blank.upperBound...])
        } else {
            head = entity[...]
            body = ""
        }
        var headers: [String: String] = [:]
        var name: String?
        var value = ""
        func flush() {
            if let name, headers[name] == nil { headers[name] = value.trimmingCharacters(in: .whitespaces) }
        }
        for line in head.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t" {
                value += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                flush()
                name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                value = String(line[line.index(after: colon)...])
            }
        }
        flush()
        return (headers, body)
    }

    /// `text/plain; charset="utf-8"` → ("text/plain", ["charset": "utf-8"]).
    private static func contentType(_ header: String?) -> (String, [String: String]) {
        guard let header else { return ("", [:]) }
        let pieces = header.split(separator: ";")
        let type = pieces.first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        var parameters: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let equals = piece.firstIndex(of: "=") else { continue }
            let key = piece[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = piece[piece.index(after: equals)...]
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            parameters[key] = value
        }
        return (type, parameters)
    }

    /// The parts of a multipart body, between its boundary lines.
    private static func parts(of body: String, boundary: String) -> [String] {
        let open = "--" + boundary
        let close = open + "--"
        var parts: [String] = []
        var current: [Substring]?
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == close {
                if let current { parts.append(current.joined(separator: "\n")) }
                return parts
            }
            if trimmed == open {
                if let current { parts.append(current.joined(separator: "\n")) }
                current = []
            } else {
                current?.append(line)
            }
        }
        if let current { parts.append(current.joined(separator: "\n")) }
        return parts
    }

    private static func decode(_ body: String, encoding: String?, charset: String? = nil) -> String {
        switch encoding?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "base64":
            guard let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return body }
            return text(of: data, charset: charset)
        case "quoted-printable":
            return text(of: quotedPrintable(body), charset: charset)
        default:
            return body
        }
    }

    private static func quotedPrintable(_ body: String) -> Data {
        var bytes: [UInt8] = []
        let source = Array(body.replacingOccurrences(of: "=\n", with: "").utf8)
        var index = 0
        while index < source.count {
            if source[index] == UInt8(ascii: "="), index + 2 < source.count,
               let byte = UInt8(String(decoding: source[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                bytes.append(byte)
                index += 3
            } else {
                bytes.append(source[index])
                index += 1
            }
        }
        return Data(bytes)
    }

    private static func text(of data: Data, charset: String? = nil) -> String {
        if let charset, charset.lowercased().contains("8859") || charset.lowercased().contains("1252"),
           let latin = String(data: data, encoding: .isoLatin1) {
            return latin
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: Reports

    /// The per-recipient entries of a `message/delivery-status` body: groups of
    /// fields separated by blank lines, the first of which is about the message
    /// as a whole and has no `Final-Recipient`.
    private static func deliveryStatus(_ body: String) -> [ParsedNotice.Recipient] {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        var recipients: [ParsedNotice.Recipient] = []
        for group in normalized.components(separatedBy: "\n\n") {
            let fields = splitEntity(group + "\n\n").headers
            guard let final = fields["final-recipient"] else { continue }
            let address = recipientAddress(fields["original-recipient"]) ?? recipientAddress(final)
            guard let address else { continue }
            let action = (fields["action"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            recipients.append(ParsedNotice.Recipient(
                address: address,
                action: action,
                status: statusCode(in: fields["status"]),
                diagnostic: cleanDiagnostic(fields["diagnostic-code"])
            ))
        }
        return recipients
    }

    /// `rfc822; Jane@Acme.com` → `jane@acme.com`.
    private static func recipientAddress(_ field: String?) -> String? {
        guard let field else { return nil }
        let value = field.split(separator: ";", maxSplits: 1).last.map(String.init) ?? field
        let address = value.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            .lowercased()
        return address.contains("@") ? address : nil
    }

    /// `smtp; 550-5.1.1 The email account … 550-5.1.1 double-checking …` →
    /// "The email account … double-checking …".
    private static func cleanDiagnostic(_ field: String?) -> String? {
        guard let field else { return nil }
        var text = field
        if let semicolon = text.firstIndex(of: ";"),
           text[..<semicolon].allSatisfy({ $0.isLetter || $0 == "-" }) {
            text = String(text[text.index(after: semicolon)...])
        }
        // The reply code, alone at the start or with a status code after it on
        // each continuation line. A bare number mid-sentence is left alone.
        text = text.replacing(#/\b[245]\d\d[ -][245]\.\d{1,3}\.\d{1,3}\b\s*/#, with: "")
        text = text.replacing(#/^\s*[245]\d\d[ -]/#, with: "")
        text = text.replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// A `Message-ID` header's id, without brackets, if it's safe to search for.
    private static func messageID(_ header: String?) -> String? {
        guard let header else { return nil }
        let id = header.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".@+=-_$%#!&*/?^~|"))
        guard !id.isEmpty, id.count <= 250, id.contains("@"),
              id.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return id
    }
}

/// Why a mail came back, as the notice put it.
nonisolated enum BounceReason: Equatable {
    case addressNotFound, domainNotFound, mailboxFull, rejected
    /// Their side answered that the address is no longer in service, or the
    /// person has left.
    case noLongerThere
    case other

    var label: String {
        switch self {
        case .addressNotFound: "Address not found"
        case .domainNotFound: "Domain doesn't exist"
        case .mailboxFull: "Mailbox full"
        case .rejected: "Rejected by their server"
        case .noLongerThere: "No longer in service"
        case .other: "Couldn't be delivered"
        }
    }

    var systemImage: String {
        switch self {
        case .addressNotFound: "person.crop.circle.badge.xmark"
        case .domainNotFound: "globe.badge.chevron.backward"
        case .mailboxFull: "tray.full"
        case .rejected: "hand.raised"
        case .noLongerThere: "person.crop.circle.badge.minus"
        case .other: "exclamationmark.triangle"
        }
    }
}
