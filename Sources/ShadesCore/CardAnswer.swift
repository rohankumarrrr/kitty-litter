import Foundation

public struct CardAnswer: Sendable, Equatable {
    public let request: String
    public let threadID: String
    public let text: String
    let words: [String?]?
    public var isCarriedOut: Bool { words == nil }

    public init?(_ text: String, pressed: ShownCard, on entry: InboxEntry) {
        guard entry.shown == pressed, let request = entry.request, let words = entry.choice?.words ?? entry.ask?.words else { return nil }
        self.init(request: request, threadID: entry.threadID, text: text, words: words)
    }

    public init?(_ text: String, pressed: ShownCard, on entry: IdeaEntry) {
        guard entry.shown == pressed else { return nil }
        self.init(request: entry.request, threadID: entry.threadID, text: text, words: entry.idea.words)
    }

    public init(carriedOut answer: UnsentAnswer) {
        self.init(request: answer.id, threadID: answer.threadID, text: answer.text, words: nil)
    }

    private init(request: String, threadID: String, text: String, words: [String?]?) {
        self.request = request
        self.threadID = threadID
        self.text = text
        self.words = words
    }
}

public struct HeldAnswer: Sendable, Equatable {
    public let id: String
    public let text: String?

    public init(id: String, text: String?) {
        self.id = id
        self.text = text
    }
}

public struct ThreadTurn: Sendable, Equatable {
    public let run: String?
    public let report: String?
    public let spoken: [String]
    public let isActive: Bool
    public let isCompleted: Bool
    public let answers: [HeldAnswer]

    public init(
        run: String?,
        report: String?,
        answers: [HeldAnswer],
        spoken: [String]? = nil,
        isActive: Bool = false,
        isCompleted: Bool = true
    ) {
        self.run = run
        self.report = report
        self.spoken = spoken ?? (report.map { [$0] } ?? [])
        self.isActive = isActive
        self.isCompleted = isCompleted
        self.answers = answers
    }
}

public struct ThreadRequests: Sendable {
    public enum Standing: Sendable, Equatable {
        case asks
        case answered(String?)
        case changed
        case cantTell
        case unknownLegacy
    }

    private let turns: [ThreadTurn]

    public init(_ turns: [ThreadTurn]) {
        self.turns = turns
    }

    public func standing(of answer: CardAnswer) -> Standing {
        let held = turns.enumerated().flatMap { turn, said in said.answers.map { (turn: turn, id: $0.id, text: $0.text) } }
        let exact = held.filter { $0.id == answer.request }
        if !exact.isEmpty { return .answered(exact.lazy.compactMap(\.text).first) }
        guard let asked = AnswerID.parts(of: answer.request) else { return .cantTell }
        let alike = held.filter { AnswerID.parts(of: $0.id)?.mark == asked.mark }
        let asking = turns.firstIndex { $0.run == asked.run }
        let isLegacyCard = asked.run.hasPrefix("card-")
        guard let turn = asking ?? (isLegacyCard ? turns.indices.last(where: { request(asked.mark, in: $0, of: answer.threadID) != nil }) : nil) else {
            if isLegacyCard {
                if alike.contains(where: { turns[$0.turn].run == nil }) { return .cantTell }
                return answer.words == nil && alike.isEmpty ? .asks : .unknownLegacy
            }
            return .cantTell
        }
        if let later = alike.first(where: { $0.turn > turn && turns[$0.turn].run != nil }) { return .answered(later.text) }
        if alike.contains(where: { turns[$0.turn].run == nil }) { return .cantTell }
        return answer.words.map { stillAsks($0, marked: asked.mark, in: turn, of: answer.threadID) } ?? true ? .asks : .changed
    }

    private func stillAsks(_ words: [String?], marked mark: String, in turn: Int, of thread: String) -> Bool {
        guard turns[turn].isCompleted else { return false }
        if turns.contains(where: \.isActive) { return false }
        let since = turns[(turn + 1)...]
        let kind = words.first.flatMap { $0 }
        if kind == "read" { return !turns[turn].spoken.isEmpty && since.allSatisfy { $0.spoken.isEmpty } }
        let named = words.count > 1 ? words[1] : nil
        let idea = kind == "idea" ? named : nil
        let asked = kind == "ask" || kind == "choose" ? named : nil
        return request(mark, in: turn, of: thread)?.words == words
            && !since.contains { speaks(of: mark, idea, asked, in: $0, of: thread) }
    }

    private func request(_ mark: String, in turn: Int, of thread: String) -> ChangeRequests.Request? {
        turns[turn].report.flatMap { report in
            ChangeRequests.all(in: report).compactMap { try? $0.get() }.last { $0.mark(in: thread) == mark }
        }
    }

    private func speaks(of mark: String, _ idea: String?, _ asked: String?, in turn: ThreadTurn, of thread: String) -> Bool {
        turn.spoken.contains { said in
            ChangeRequests.all(in: said).compactMap { try? $0.get() }.contains { request in
                if let idea, let named = request.idea?.idea ?? request.withdrawn {
                    return IdeaRequest.isSame(named, idea)
                }
                if let withdrawn = request.withdrawn {
                    return asked.map { AnswerID.sameText(withdrawn, $0) } == true
                }
                return request.mark(in: thread) == mark
            }
        }
    }
}
