import Foundation

/// Where the text that writing help works on ends up: a template going to many
/// recruiters, one mail about to be sent, or the company line that drops into
/// the middle of one. `WritingPrompt` writes the request for each.
enum WritingPlace: Equatable {
    /// The message of a template, filled in for each recipient when it's sent.
    case template(subject: String)
    /// The message of one mail, already filled in, to one person.
    case mail(subject: String, recipient: Recipient)
    /// The personalised line for a company: what `{Company-Personalised}`
    /// becomes in mails to people there. `template` is the text of a template
    /// it sits in, so the line can be written to fit there, and `others` are
    /// lines already written for other companies, for it not to repeat.
    case companyLine(Company, template: String?, others: [String])

    struct Recipient: Equatable {
        var name: String
        var position: String
        var company: String
    }

    /// What Aurora knows about a company that could make its line its own.
    struct Company: Equatable {
        var name: String
        var sector: String?
        /// Its brands and other names.
        var alsoKnownAs: [String] = []
        var kind: String?
        var roles: [String] = []
        /// Tells apart companies that share a name.
        var domain: String?
    }

    /// The placeholders the text may use: a template's, and none elsewhere.
    var placeholders: [String] {
        if case .template = self { return MailPlaceholder.allCases.map(\.token) }
        return []
    }

    /// What's being written, for the Dynamic Island.
    var title: String {
        switch self {
        case .template: "Writing your template"
        case .mail(_, let recipient): recipient.name.isEmpty ? "Writing your mail" : "Writing to \(recipient.name)"
        case .companyLine(let company, _, _): "Writing a line for \(company.name)"
        }
    }

    /// The paragraph of `template` that holds the company line, with the line
    /// marked [LINE] and every other placeholder read out in words: shown
    /// braces, the model writes its own. With the line alone in its paragraph,
    /// the paragraphs either side come too. Nil when the template has no line.
    static func spot(in template: String, company: String) -> String? {
        let token = MailPlaceholder.companyPersonalised.token
        let paragraphs = template
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let index = paragraphs.firstIndex(where: { $0.contains(token) }) else { return nil }
        var range = index...index
        if paragraphs[index] == token {
            range = max(index - 1, 0)...min(index + 1, paragraphs.count - 1)
        }
        let words: [MailPlaceholder: String] = [
            .receiverName: "(their first name)",
            .receiverPosition: "(their job title)",
            .receiverCompany: company,
            .senderName: "(my name)",
            .senderCollege: "(my college)",
            .senderCompany: "(my employer)",
            .senderPosition: "(my job title)",
            .senderResume: "(my resume link)",
        ]
        var text = paragraphs[range].joined(separator: "\n\n").replacingOccurrences(of: token, with: "[LINE]")
        for placeholder in MailPlaceholder.allCases where placeholder != .companyPersonalised {
            text = text.replacingOccurrences(of: placeholder.token, with: words[placeholder] ?? "")
        }
        // Anything left in braces is a placeholder the app doesn't know.
        text = text.replacingOccurrences(of: "\\{[^{}]*\\}", with: "", options: .regularExpression)
        return text
    }
}
