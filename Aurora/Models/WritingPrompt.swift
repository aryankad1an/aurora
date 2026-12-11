import Foundation

/// The request writing help sends, and the checks on what comes back. Kept
/// apart from the call to the Aurora Writer shortcut (`WritingHelp`) so both can
/// be tested without it.
enum WritingPrompt {
    /// The whole request, in one text: the shortcut's Use Model takes no more.
    ///
    /// - Parameters:
    ///   - text: what's written so far; may be empty.
    ///   - detail: what the user typed to make it specific; may be empty.
    ///   - sender: the user's own details, for a mail with no placeholders to
    ///     stand for them.
    ///   - attempt: how many times it's been asked already, so that Generate
    ///     again gives something else.
    static func request(for place: WritingPlace, text: String, detail: String, sender: String, attempt: Int = 0) -> String {
        let text = trimmed(text), detail = trimmed(detail)
        switch place {
        case .companyLine(let company, let template, let others):
            return line(for: company, template: template, others: others, text: text, detail: detail, attempt: attempt)
        case .template(let subject):
            return mail(templateRules, subject: subject, text: text, detail: detail, attempt: attempt)
        case .mail(let subject, let recipient):
            var to = recipient.name.isEmpty ? "a recruiter" : recipient.name
            if !recipient.position.isEmpty { to += ", \(recipient.position)" }
            if !recipient.company.isEmpty { to += " at \(recipient.company)" }
            var rules = "It goes to \(to), exactly as you write it, so leave no blanks to fill in."
            if !sender.isEmpty { rules += "\nAbout the sender: \(sender)." }
            return mail(rules, subject: subject, text: text, detail: detail, attempt: attempt)
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - Company line

    /// What a line can be about. Asked only for a line about a company, the
    /// model says "I'm excited by the work X is doing in Y" for every X, so
    /// each company is sent after something different.
    static let angles = [
        "one of its products and the problem behind it",
        "the people who use it and what they need from it",
        "something hard that it makes look simple",
        "a choice it made that others in its field didn't",
        "the kind of work its teams must do every day",
        "how it changed the way something is done",
    ]

    static let openings = [
        "Start with that thing, not with “I”.",
        "Start with “I”.",
        "Start with a short sentence of under ten words.",
        "Make it one sentence.",
    ]

    /// The angle and opening for a company: its own, the same every time (Swift's
    /// own hashes change with each launch), and the next ones on each attempt.
    static func variation(for company: String, attempt: Int) -> (angle: String, opening: String) {
        let hash = company.lowercased().utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let angle = hash % UInt64(angles.count) + UInt64(attempt)
        let opening = hash / UInt64(angles.count) % UInt64(openings.count) + UInt64(attempt)
        return (angles[Int(angle % UInt64(angles.count))], openings[Int(opening % UInt64(openings.count))])
    }

    /// No worked examples: the model copies them, name swapped. And no braces,
    /// which it copies too.
    private static func line(for company: WritingPlace.Company, template: String?, others: [String],
                             text: String, detail: String, attempt: Int) -> String {
        let pick = variation(for: company.name, attempt: attempt)
        var facts = ["Company: \(company.name)"]
        func add(_ label: String, _ value: String?) {
            let value = trimmed(value ?? "")
            if !value.isEmpty { facts.append("\(label): \(value)") }
        }
        add("Sector", company.sector)
        add("Also known as, or its brands", company.alsoKnownAs.joined(separator: ", "))
        add("Kind of company", company.kind)
        add("Hires for", company.roles.prefix(4).joined(separator: ", "))
        add("Web domain, only to tell which company this is", company.domain)

        var parts = ["""
            You write the one or two sentences in a job seeker's cold email that say why they want to work at this \
            company in particular. The rest of the email covers who they are and what they're asking for.
            """, facts.joined(separator: "\n")]

        if detail.isEmpty {
            parts.append("""
                First recall, without writing it down, what you know for certain about the company: what it makes, who \
                uses it, how it differs from its competitors. Pick one well-known, concrete thing. If you don't recognise \
                the company, write instead about the kind of problem companies in its sector work on, and never say what \
                this company makes, chose or focuses on.

                This time, if you know the company, pick \(pick.angle). \(pick.opening)
                """)
        } else {
            parts.append("""
                What the job seeker asks for: \(detail)
                This matters most. Build the sentences on it, take what it says about the job seeker as true, and add \
                nothing else about them. Where it leaves room, tie it to one concrete thing you know for certain about \
                the company.
                """)
        }

        if !text.isEmpty {
            parts.append("The current version:\n\(text)\n" + (detail.isEmpty
                ? "Write a new one that makes a different point."
                : "If what they ask for is a change to the current version, make that change. Otherwise write a new one."))
        }
        if let template, let spot = WritingPlace.spot(in: template, company: company.name) {
            parts.append("Where it goes, marked [LINE]. Read naturally there, and repeat nothing around it:\n\(spot)")
        }
        if !others.isEmpty {
            parts.append("Already written for other companies. Don't reuse their openings, shape or phrases:\n"
                + others.map { "- " + $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n"))
        }
        parts.append("""
            Rules:
            - 20 to 40 words in all, unless asked otherwise. First person.
            - If another company's name would fit just as well, it's too general: be more specific.
            - The recruiter knows their own company, so don't explain it to them. Mention the thing, and say plainly why \
            it's interesting to work on.
            - Everyday words and short clauses, like a message to someone you respect. No drama, no slogans, no flattery, \
            nothing negative.
            - Don't say or guess what job they do, or what they've done, used or studied\(detail.isEmpty ? "" : ", beyond what they told you").
            - No numbers, dates, news or recent launches\(detail.isEmpty ? "" : " of your own").
            - None of these, or anything like them: excited, thrilled, passionate, impressed, inspired, admire, \
            fascinated, innovative, mission, “stands out”, “resonates”, “I'd love to learn more”.
            - Reply with the sentences only: no greeting, sign-off, quotation marks or curly braces.
            """)
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Mail and template

    private static let templateRules = """
        It is a template, sent to many recruiters at different companies, so keep it right for all of them. These \
        placeholders are filled in for each one: the recipient's first name {Receiver-Name}, job title \
        {Receiver-Position} and company {Receiver-Company}; the sender's name {Sender-Name}, college {Sender-College}, \
        employer {Sender-Company}, job title {Sender-Position} and resume link {Resume-Link}; and \
        {Company-Personalised}, a whole sentence about the company, which stands on its own.
        Use no other placeholders, and keep every one already there exactly as it is.
        The request may name them as the app does: \
        \(MailPlaceholder.allCases.map { "“\($0.shortLabel)” means \($0.token)" }.joined(separator: ", ")).
        """

    private static func mail(_ about: String, subject: String, text: String, detail: String, attempt: Int) -> String {
        var parts: [String] = []
        if text.isEmpty {
            parts.append("Write a short cold email from a job seeker to a recruiter: a greeting, who they are, why they're writing, one clear request, and a sign-off.")
        } else if detail.isEmpty {
            parts.append("""
                Improve this job seeker's cold email to a recruiter. Fix mistakes, cut what a busy recruiter would skip, \
                and make it clear and natural, with one plain request. Keep the sender's meaning, facts, greeting and sign-off.
                """)
        } else {
            parts.append("Revise this job seeker's cold email to a recruiter. Do everything the request asks, and leave the rest as it is.")
        }
        if !detail.isEmpty { parts.append("The request: \(detail)") }
        parts.append(about)
        if !trimmed(subject).isEmpty { parts.append("Its subject line, which is separate: \(trimmed(subject))") }
        parts.append("""
            Rules:
            - Plain, direct and polite. No flattery, no buzzwords, nothing that reads as mass mail.
            - Never invent facts, names, numbers or links.
            - Short paragraphs with a blank line between them.
            - Reply with the email's message only: no subject line, explanation, quotation marks or code fences.
            """)
        if attempt > 0 { parts.append("This has been asked before: write it noticeably differently this time.") }
        if !text.isEmpty { parts.append("The email:\n\(text)") }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Checks

    private static let placeholder = try! NSRegularExpression(pattern: "\\{[^{}]*\\}")

    /// The `{…}` runs in `text`, sorted, for comparing before and after.
    static func placeholders(in text: String) -> [String] {
        let ns = text as NSString
        return placeholder.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
            .sorted()
    }

    /// Whether `result` still carries every placeholder `original` did, and
    /// adds none the app doesn't know. A rewrite that drops, renames or invents
    /// one would send a mail with a blank where a name goes, or a token
    /// printed as text.
    static func keepsPlaceholders(original: String, result: String, allowing known: [String] = []) -> Bool {
        var remaining = placeholders(in: result)
        for token in placeholders(in: original) {
            guard let index = remaining.firstIndex(of: token) else { return false }
            remaining.remove(at: index)
        }
        return remaining.allSatisfy(known.contains)
    }

    /// A drafted company line without anything that would not read as one in the
    /// middle of a mail: a stray greeting or sign-off line from the email-shaped
    /// answers the model leans towards, and braces of its own invention.
    static func cleanedLine(_ text: String) -> String {
        var kept: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let lower = line.lowercased().trimmingCharacters(in: .whitespaces)
            // Everything from a sign-off on is the signature, name included.
            // Short only: "Thanks to its API, I built…" is a sentence, not a sign-off.
            let isShort = lower.split(separator: " ").count <= 3
            if isShort, ["best regards", "regards", "thanks", "thank you", "sincerely", "best,"].contains(where: lower.hasPrefix) { break }
            if lower.hasPrefix("hi ") || lower.hasPrefix("hello") || lower.hasPrefix("dear ") { continue }
            kept.append(line)
        }
        let joined = kept.joined(separator: " ")
        // A line holding braces is the model improvising placeholders; nothing is
        // better than a mail that prints "{company-name}".
        return joined.contains("{") || joined.contains("}") ? "" : joined
    }

    /// The model's reply without the wrapping it sometimes adds: surrounding
    /// whitespace, a code fence, or quotes around the whole text.
    static func cleaned(_ reply: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        // The worked examples in the rules end in "Revised:" and "Reply:", which
        // the model sometimes echoes before its answer.
        for label in ["Revised:", "Reply:"] where text.hasPrefix(label) {
            text = String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("```"), text.hasSuffix("```"), text.count > 6 {
            text = String(text.dropFirst(3).dropLast(3))
            if let newline = text.firstIndex(of: "\n"), !text[..<newline].contains(" ") {
                text = String(text[text.index(after: newline)...])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\"", "\""), ("“", "”")]
        where text.hasPrefix(open) && text.hasSuffix(close) && text.count > 2
            && !text.dropFirst().dropLast().contains(open) {
            text = String(text.dropFirst().dropLast())
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
