import Foundation
import Observation

/// Writing help for one editor: what the user typed to make it specific, the
/// request while it's out with their Aurora Writer shortcut (see
/// `ShortcutsWriter`, the app's only source of written text), and the text from
/// before, for Undo. The editor holds it, as a sheet's own state doesn't
/// survive the trip to Shortcuts.
@MainActor
@Observable
final class WritingHelp {
    /// What the user wants it to say or change; empty to leave it to the model.
    var detail = ""
    /// Why the last request didn't go through.
    var failure: String?
    var showingSetup = false
    let setupTest = ShortcutTest()

    private(set) var isWorking = false
    /// The last answer, numbered so the same words twice still count as two.
    private(set) var answer: Answer?
    /// The text before the last answer, while Undo is on offer.
    private(set) var previous: String?

    struct Answer: Equatable {
        let id: Int
        let text: String
    }

    private var job: Task<Void, Never>?
    private var attempts = 0

    /// Write `text` for `place`, leaving the result in `answer`.
    func generate(_ text: String, for place: WritingPlace, profile: Profile) {
        job?.cancel()
        failure = nil
        isWorking = true
        let prompt = WritingPrompt.request(for: place, text: text, detail: detail,
                                           sender: Self.facts(profile), attempt: attempts)
        job = Task {
            let outcome = await Self.ask(prompt, for: place, original: text)
            guard !Task.isCancelled else { return }
            isWorking = false
            switch outcome {
            case .success(let result):
                previous = text
                detail = ""
                attempts += 1
                answer = Answer(id: attempts, text: result)
                Haptics.arrival()
            case .failure(let problem):
                failure = problem.message
                if failure != nil { Haptics.warning() }
            }
        }
    }

    func stop() {
        job?.cancel()
        isWorking = false
    }

    /// The text as it was, once.
    func undo() -> String? {
        defer { previous = nil }
        return previous
    }

    /// The text was edited since, so Undo would throw those edits away.
    func edited(_ text: String) {
        if text != answer?.text { previous = nil }
    }

    private struct Problem: Error {
        /// Nil when it was the user who stopped it.
        let message: String?
    }

    private static func ask(_ prompt: String, for place: WritingPlace, original: String) async -> Result<String, Problem> {
        do {
            let reply = WritingPrompt.cleaned(try await ShortcutsWriter.shared.ask(prompt, title: place.title))
            if case .companyLine = place {
                let line = WritingPrompt.cleanedLine(reply)
                return line.isEmpty ? .failure(Problem(message: "It wrote nothing usable. Try again.")) : .success(line)
            }
            guard !reply.isEmpty else { return .failure(Problem(message: "It wrote nothing. Try again.")) }
            guard WritingPrompt.keepsPlaceholders(original: original, result: reply, allowing: place.placeholders) else {
                return .failure(Problem(message: "The answer would have changed a placeholder, so it wasn't used. Try again."))
            }
            return .success(reply)
        } catch ShortcutsWriter.Failure.cancelled {
            return .failure(Problem(message: nil))
        } catch let error as ShortcutsWriter.Failure {
            return .failure(Problem(message: error.message))
        } catch {
            return .failure(Problem(message: nil))
        }
    }

    /// The user's own details, in words.
    private static func facts(_ profile: Profile) -> String {
        var facts: [String] = []
        if !profile.name.isEmpty { facts.append("name: \(profile.name)") }
        if profile.isStudying, !profile.college.isEmpty { facts.append("studies at \(profile.college)") }
        if profile.isWorking, !profile.company.isEmpty {
            facts.append("works at \(profile.company)" + (profile.position.isEmpty ? "" : " as \(profile.position)"))
        }
        if !profile.resumeLink.isEmpty { facts.append("resume link: \(profile.resumeLink)") }
        return facts.joined(separator: "; ")
    }
}
