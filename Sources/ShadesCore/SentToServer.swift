import Foundation

public struct SentToServer: Codable, Equatable, Sendable {
    static let kept: TimeInterval = 24 * 3600
    private static let movesKept: TimeInterval = 28 * 24 * 3600
    private static let compared = 4_000

    struct Message: Codable, Equatable, Sendable {
        var thread: String
        var words: String
        var withScreen: Bool
        var at: Date
    }

    public struct Move: Equatable, Sendable {
        public let thread: String
        public let run: String
        public let words: String
        public let withScreen: Bool
        fileprivate let messages: [Message]
    }

    private struct Moved: Codable, Equatable, Sendable {
        var thread: String
        var at: Date
    }

    private var messages: [Message] = []
    private var moved: [String: Moved] = [:]

    mutating func sent(_ words: String, in thread: String, withScreen: Bool, at date: Date) {
        messages.append(Message(thread: thread, words: words, withScreen: withScreen, at: date))
    }

    public func holdsWords(sentIn thread: String) -> Bool {
        messages.contains { $0.thread == thread }
    }

    public func move(of run: String, in thread: String, said: [Exchange], at date: Date) -> Move? {
        let yours = said.filter { $0.asker == .you && !$0.isTheKittyLittersOwnNote }
        let asked = yours.filter { $0.opensRun == run || $0.steersRun == run }
        guard asked.contains(where: { $0.opensRun == run }), asked.last?.id == yours.last?.id else { return nil }
        var left = messages.filter { $0.thread == thread && Self.isFresh($0, at: date) }
        var found: [Message] = []
        for exchange in asked {
            guard let index = left.lastIndex(where: { Self.isSame($0.words, as: exchange.ask) }) else { return nil }
            found.append(left.remove(at: index))
        }
        return Move(thread: thread, run: run, words: found.map(\.words).joined(separator: "\n\n"), withScreen: found.contains(where: \.withScreen), messages: found)
    }

    mutating func take(_ move: Move, at date: Date) {
        for message in move.messages {
            if let index = messages.firstIndex(of: message) { messages.remove(at: index) }
        }
        moved = moved.filter { $0.value.at >= date.addingTimeInterval(-Self.movesKept) }
        moved[move.run] = Moved(thread: move.thread, at: date)
    }

    public func cameHere(run: String) -> Bool { moved[run] != nil }

    public func cameHere(from thread: String) -> Bool { moved.values.contains { $0.thread == thread } }

    mutating func forgetOld(at date: Date) -> Bool {
        let before = messages.count
        messages = messages.filter { Self.isFresh($0, at: date) }
        return messages.count != before
    }

    private static func isFresh(_ message: Message, at date: Date) -> Bool {
        date.timeIntervalSince(message.at) < kept
    }

    private static func isSame(_ words: String, as ask: String?) -> Bool {
        guard let ask, let words = Prompts.ownWords(in: words) else { return false }
        return words.prefix(compared) == ask.prefix(compared)
    }
}
