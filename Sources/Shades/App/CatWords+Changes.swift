import Foundation
import ShadesCore

extension CatWords {
    static let decisionIsOnMac = "Work I started for you needs a decision. Read it on your Mac."
    static let ignore = "Ignore"
    static let replyWithOwnWords = "Reply with my own words"
    static let ignoreLeavesItWaiting = "Ignore leaves it waiting in T3."
    static let notReviewed = "I couldn't look into this one, so all there is to go on is the change itself."

    static func changeTitle(_ change: ChangeRequest) -> String {
        guard !change.file.isEmpty else { return "Unreadable \(unreadable(change.unreadable))" }
        return "\(change.replace == nil ? "Create" : "Change") \(change.file)"
    }

    static func changeRow(_ change: ChangeRequest) -> String {
        guard !change.file.isEmpty else {
            let noun = unreadable(change.unreadable)
            return "Wrote \(noun.first.map { "aeiou".contains($0) } == true ? "an" : "a") \(noun) The Kitty Litter can't read. \(change.problem ?? "")"
        }
        var parts = ["Asks to \(change.replace == nil ? "make" : "change") \(change.file)."]
        if !change.opensScreenBlock.isEmpty {
            parts.insert("This loosens a screen block.", at: 0)
        } else if !change.widens.isEmpty {
            parts.insert("This widens what agents can do.", at: 0)
        }
        if let problem = change.problem { parts.append("It can't be done as asked. \(problem)") }
        if let why = change.why { parts.append("Its reason: \(why)") }
        return parts.joined(separator: " ")
    }

    static func changeCard(_ change: ChangeRequest, by kitten: String) -> String {
        var parts: [String] = []
        if !change.opensScreenBlock.isEmpty {
            let taken = change.opensScreenBlock.map(ChangeRequests.code).joined(separator: ", ")
            parts.append("**This loosens the screen block in that folder**, which keeps agents there off your screen. It takes away \(taken).")
        }
        if !change.widens.isEmpty {
            parts.append("**This widens what agents can do.**\n\n" + change.widens.map { "- \($0)" }.joined(separator: "\n"))
        }
        if let problem = change.problem, change.file.isEmpty {
            parts.append("**The Kitty Litter can't read this \(unreadable(change.unreadable)).** \(literal(problem)) Only \(literal(kitten)) can fix it, and Deny tells it why.")
        } else if let problem = change.problem {
            parts.append("**This can't be done as asked.** \(literal(problem))")
        } else if !change.isLoosening {
            parts.append("This doesn't widen what agents can do.")
        }
        if !change.file.isEmpty {
            parts.append("\(change.replace == nil ? "Makes" : "Changes") \(ChangeRequests.code(change.file)):\n\n\(diff(change))")
        }
        if let why = change.why { parts.append("\(literal(kitten))'s reason: \(literal(why))") }
        return parts.joined(separator: "\n\n")
    }

    private static func unreadable(_ kind: ChangeRequests.Kind?) -> String {
        switch kind ?? .unknown {
        case .file: "settings change"
        case .ask: "ask"
        case .choose: "choice"
        case .idea: "idea"
        case .withdraw: "take-back"
        case .needs: "move to your Mac"
        case .unknown: "request"
        }
    }

    static func changeReview(_ change: ChangeRequest) -> String? {
        guard change.problem == nil else { return nil }
        return change.review.map { "I looked into it. \(literal($0))" } ?? notReviewed
    }

    static func askRow(_ ask: AskRequest, decision: String? = nil, by kitten: String) -> String {
        let said = decision.map { "Its report said: “\($0)”" } ?? ask.why.map { "Its reason: “\($0)”" }
        return ["If you allow it, \(kitten) will:\n\(ask.ask)", said].compactMap { $0 }.joined(separator: "\n\n")
    }

    static func askCard(_ ask: AskRequest, decision: String?, by kitten: String) -> String {
        let will = "**If you allow it, \(literal(kitten)) will:** \(literal(ask.ask))"
        let said = decision.map { "Its report said: “\(literal($0))”" } ?? ask.why.map { "\(literal(kitten))'s reason: “\(literal($0))”" }
        return [will, said].compactMap { $0 }.joined(separator: "\n\n")
    }

    static func askReview(_ ask: AskRequest) -> String? {
        ask.review.map { "I looked into it. \(literal($0))" } ?? (ask.readFromWords ? nil : notReviewed)
    }

    static func choiceRow(_ choice: ChoiceRequest, by kitten: String) -> String {
        "\(kitten)'s reason: “\(choice.why)”"
    }

    static func choiceCard(_ choice: ChoiceRequest, by kitten: String) -> String {
        "\(literal(kitten))'s reason: “\(literal(choice.why))”"
    }

    static func choiceActivityDetail(_ choice: ChoiceRequest, by kitten: String) -> String {
        let options = choice.options.enumerated().map { index, option in
            "\(index + 1). **\(literal(option.label))** — \(literal(option.does))"
        }.joined(separator: "\n")
        return ["\(literal(kitten))'s reason: “\(literal(choice.why))”", options].joined(separator: "\n\n")
    }

    static func choiceReview(_ choice: ChoiceRequest) -> String? {
        choice.review.map { "I looked into it. \(literal($0))" } ?? notReviewed
    }

    static let ideasTitle = "Ideas"
    static let doIt = "Do it"
    static let later = "Later"
    static let no = "No"
    static let ideaNotReviewed = "I couldn't look into this one, so all there is to go on is the idea itself."

    static func showMoreIdeas(_ count: Int) -> String {
        "Show \(count) more"
    }

    static func ideaDetail(_ idea: IdeaRequest) -> String {
        literal(idea.why)
    }

    static func ideaReview(_ idea: IdeaRequest) -> String? {
        idea.review.map { "I looked into it. \(literal($0))" } ?? ideaNotReviewed
    }

    static func changeFailed(_ reason: String) -> String {
        "I couldn't make that change. \(reason)"
    }

    private static func diff(_ change: ChangeRequest) -> String {
        func lines(_ text: String) -> [String] {
            let lines = text.components(separatedBy: "\n")
            return lines.last == "" ? Array(lines.dropLast()) : lines
        }
        let old = change.replace.map(lines) ?? []
        let new = lines(change.with)
        let head = zip(old, new).prefix { $0 == $1 }.count
        let tail = zip(old.dropFirst(head).reversed(), new.dropFirst(head).reversed()).prefix { $0 == $1 }.count
        let lines = old.prefix(head).map { "  \($0)" }
            + old.dropFirst(head).dropLast(tail).map { "- \($0)" }
            + new.dropFirst(head).dropLast(tail).map { "+ \($0)" }
            + old.suffix(tail).map { "  \($0)" }
        return codeBlock(lines.joined(separator: "\n"))
    }

    static func codeBlock(_ text: String) -> String {
        let longest = text.split(omittingEmptySubsequences: true) { $0 != "`" }.map(\.count).max() ?? 0
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return "\(fence)\n\(text)\n\(fence)"
    }

    static func literal(_ text: String) -> String {
        String(text.flatMap { character -> [Character] in
            character.isASCII && (character.isPunctuation || character.isSymbol) ? ["\\", character] : [character]
        })
    }
}
