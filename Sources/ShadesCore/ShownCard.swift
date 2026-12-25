import Foundation

public struct ShownCard: Hashable, Sendable {
    public let id: String
    public let proof: String

    public init(id: String, proof: String) {
        self.id = id
        self.proof = proof
    }

    init(id: String, showing words: [String?]) {
        self.init(id: id, proof: AnswerID.hash(of: ([id] + words).map { $0.map { "+\($0)" } ?? "-" }))
    }
}

public extension InboxEntry {
    var shown: ShownCard {
        var words = [request]
        if let change {
            words += change.words + [change.before, change.problem, change.review, nil] + change.opensScreenBlock + [nil] + change.widens
        } else if let choice {
            words += choice.words + [choice.review]
        } else if let ask {
            words += ask.words + [ask.review, ask.readFromWords ? text : nil]
        } else {
            words += ["report", kind.rawValue, text, answer]
        }
        return ShownCard(id: id, showing: words)
    }
}

public extension IdeaEntry {
    var shown: ShownCard { ShownCard(id: id, showing: [request] + idea.words + [idea.review]) }
}

public extension ApprovalRequest {
    var shown: ShownCard { ShownCard(id: id, showing: ["approval", threadID, kind.rawValue, summary]) }
}

public extension AgentQuestion {
    var shown: ShownCard {
        let parts = (form?.parts ?? []).flatMap { part -> [String?] in
            [nil, part.key, part.text, String(part.takesOwnWords), String(part.picksSeveral)] + part.options + [nil] + part.values
        }
        return ShownCard(id: id, showing: ["question", threadID, text, String(moreCount)] + options + parts)
    }
}
