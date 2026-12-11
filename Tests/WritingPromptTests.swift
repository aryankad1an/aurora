import Foundation

// The rules around writing help: what a reply is cleaned of, and when a rewrite
// is refused for having touched a {placeholder}. The call to the Aurora Writer
// shortcut itself isn't exercised here.
//
//   swiftc -parse-as-library Aurora/Models/WritingPrompt.swift Aurora/Models/WritingPlace.swift \
//     Aurora/Models/RecipientName.swift Aurora/Models/MailTemplate.swift Tests/WritingPromptTests.swift -o /tmp/wa && /tmp/wa

extension String {
    var sanitizedLineSeparators: String { self }
}

struct Contact {
    var id = ""
    var name = ""
    var email = ""
    var position = ""
    var replyFrom: String? = nil
    var greeting: String { RecipientName.greeting(name: name, email: email, replyFrom: replyFrom) }
}

struct Profile {
    var name = "Asha"
    var isStudying = true
    var college = "IIT Delhi"
    var isWorking = false
    var company = ""
    var position = ""
    var resumeLink = "r.pdf"
}

@main
struct WritingPromptTests {
    static var failures = 0

    static func expect<T: Equatable>(_ got: T, _ want: T, _ label: String, line: Int = #line) {
        if got == want { print("  ✓ \(label)") } else {
            failures += 1
            print("  ✗ \(label) (line \(line))\n      got:  \(got)\n      want: \(want)")
        }
    }

    static func main() {
        let original = "Hi {Receiver-Name}, I like {Receiver-Company}. {Company-Personalised}"
        expect(WritingPrompt.keepsPlaceholders(original: original,
                                               result: "Hello {Receiver-Name}! {Company-Personalised} I admire {Receiver-Company}."),
               true, "reordered placeholders are fine")
        expect(WritingPrompt.keepsPlaceholders(original: original,
                                               result: "Hi {Receiver-Name}, I like {Receiver-Company}."),
               false, "a dropped placeholder is refused")
        expect(WritingPrompt.keepsPlaceholders(original: original,
                                               result: "Hi {Receiver Name}, I like {Receiver-Company}. {Company-Personalised}"),
               false, "a renamed placeholder is refused")
        expect(WritingPrompt.keepsPlaceholders(original: "Plain text.", result: "Plain text {Sender-Name}."),
               false, "an invented placeholder is refused")
        expect(WritingPrompt.keepsPlaceholders(original: "Hi,", result: "Hi {Receiver-Name},", allowing: ["{Receiver-Name}"]),
               true, "adding a known placeholder is allowed when asked for")
        expect(WritingPrompt.keepsPlaceholders(original: "Hi,", result: "Hi {Reciever-Name},", allowing: ["{Receiver-Name}"]),
               false, "adding a misspelt one is not")
        expect(WritingPrompt.keepsPlaceholders(original: "{A} and {A}", result: "{A}", allowing: ["{A}"]),
               false, "dropping one of two copies is refused")
        expect(WritingPrompt.keepsPlaceholders(original: "No tokens.", result: "No tokens at all."),
               true, "text without placeholders passes")

        expect(WritingPrompt.cleaned("  Hello there.\n"), "Hello there.", "whitespace trimmed")
        expect(WritingPrompt.cleaned("\"Hello there.\""), "Hello there.", "wrapping quotes removed")
        expect(WritingPrompt.cleaned("“Hello there.”"), "Hello there.", "wrapping curly quotes removed")
        expect(WritingPrompt.cleaned("\"Hi,\" she said, \"bye.\""), "\"Hi,\" she said, \"bye.\"", "inner quotes kept")
        expect(WritingPrompt.cleaned("```\nHello there.\n```"), "Hello there.", "code fence removed")
        expect(WritingPrompt.cleaned("```text\nHello there.\n```"), "Hello there.", "labelled code fence removed")

        // The request
        func request(_ place: WritingPlace, _ text: String = "", _ detail: String = "", attempt: Int = 0) -> String {
            WritingPrompt.request(for: place, text: text, detail: detail, sender: "name: Asha", attempt: attempt)
        }
        func line(_ name: String, template: String? = nil, others: [String] = []) -> WritingPlace {
            .companyLine(.init(name: name, sector: "Payments", alsoKnownAs: ["Link"], domain: "stripe.com"),
                         template: template, others: others)
        }
        let stripe = request(line("Stripe"))
        for fact in ["Company: Stripe", "Sector: Payments", "Link", "stripe.com"] {
            expect(stripe.contains(fact), true, "a line's request says \(fact)")
        }
        expect(stripe.contains("Kind of company"), false, "what isn't known is left out")
        expect(stripe.contains("{"), false, "a line's request shows no braces to copy")
        expect(request(line("Stripe"), "", "I use Link").contains("asks for: I use Link"), true, "the detail is asked for")
        expect(request(line("Stripe", others: ["Once\nbitten."])).contains("- Once bitten."), true, "other companies' lines are shown")
        expect(request(line("Stripe", template: "Hi {Receiver-Name},\n\n{Company-Personalised}\n\nBye")).contains("[LINE]"), true, "where it goes is shown")
        let names = ["Stripe", "Razorpay", "Zomato", "Swiggy", "Zerodha", "Datadog", "Atlassian", "Infosys"]
        let picks = Set(names.map { "\(WritingPrompt.variation(for: $0, attempt: 0))" })
        expect(picks.count >= 5, true, "companies are sent after different things (\(picks.count) of \(names.count))")
        expect(WritingPrompt.variation(for: "Stripe", attempt: 0).angle != WritingPrompt.variation(for: "Stripe", attempt: 1).angle, true, "again tries another angle")
        expect(WritingPrompt.variation(for: "stripe", attempt: 0).angle, WritingPrompt.variation(for: "Stripe", attempt: 0).angle, "case doesn't matter")

        let template = WritingPlace.template(subject: "Hello")
        expect(request(template).hasPrefix("Write a short cold email"), true, "an empty template is written from nothing")
        expect(request(template, "Hi").hasPrefix("Improve"), true, "a written one is improved")
        expect(request(template, "Hi", "shorter").hasPrefix("Revise"), true, "or revised as asked")
        expect(request(template).contains("“My college” means {Sender-College}"), true, "a template is told its placeholders")
        let mail = request(.mail(subject: "", recipient: .init(name: "Priya", position: "Recruiter", company: "Stripe")), "Hi")
        expect(mail.contains("Priya, Recruiter at Stripe") && mail.contains("name: Asha"), true, "a mail says who it's to and from")
        expect(mail.contains("{"), false, "and is told no placeholders")
        expect(WritingPrompt.cleanedLine("Hi Priya,\nI love Stripe's work.\nBest regards,\nAryan"), "I love Stripe's work.", "a greeting and sign-off are stripped from a line")
        expect(WritingPrompt.cleanedLine("Thanks to its API, I built a payments demo."), "Thanks to its API, I built a payments demo.", "a sentence that starts with Thanks is kept")
        expect(WritingPrompt.cleanedLine("I follow {company-name} closely."), "", "a line with invented braces is refused")
        expect(WritingPrompt.cleaned("Reply: I love Stripe."), "I love Stripe.", "an echoed Reply: label is removed")
        expect(WritingPrompt.cleaned("Revised:\nHi Priya,"), "Hi Priya,", "an echoed Revised: label is removed")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
