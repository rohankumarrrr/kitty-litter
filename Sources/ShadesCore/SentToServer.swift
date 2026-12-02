import Foundation

public struct SentToServer: Codable, Equatable, Sendable {
    static let kept: TimeInterval = 24 * 3600
    private static let threadsKept: TimeInterval = 28 * 24 * 3600
    private static let compared = 4_000

    public struct Message: Codable, Equatable, Sendable {
        public private(set) var id = UUID().uuidString
        var thread: String
        var kitten: String
        var words: String
        var withScreen: Bool
        var correction: Bool
        var at: Date

        public init(_ words: String, in thread: String, for kitten: String, withScreen: Bool, correction: Bool, at date: Date) {
            self.thread = thread
            self.kitten = kitten
            self.words = words
            self.withScreen = withScreen
            self.correction = correction
            at = date
        }
    }

    public struct Move: Equatable, Sendable {
        public let thread: String
        public let run: String
        public let kitten: String
        public let words: String
        public let withScreen: Bool
        public let correction: Bool
        fileprivate let messages: Set<String>
    }

    private struct Launch: Codable, Equatable, Sendable {
        var kitten: String
        var at: Date
    }

    private struct Moved: Codable, Equatable, Sendable {
        var from: String
        var to: String
        var at: Date
    }

    private var messages: [Message] = []
    private var launches: [String: Launch] = [:]
    private var moved: [String: Moved] = [:]

    public mutating func launched(_ thread: String, for kitten: String, at date: Date) {
        launches[thread] = Launch(kitten: kitten, at: date)
    }

    public func kittenLaunched(in thread: String) -> String? { launches[thread]?.kitten }

    public mutating func sent(_ message: Message) {
        messages.append(message)
    }

    public mutating func didntSend(_ id: String) {
        messages.removeAll { $0.id == id }
    }

    public func move(of run: String, in thread: String, said: [Exchange], at date: Date) -> Move? {
        let yours = said.filter { $0.asker == .you && !$0.isTheKittyLittersOwnNote }
        let asked = yours.filter { $0.opensRun == run || $0.steersRun == run }
        guard asked.contains(where: { $0.opensRun == run }), asked.last?.id == yours.last?.id else { return nil }
        let here = messages.filter { $0.thread == thread && Self.isFresh($0, at: date) }
        var left = here
        var found: [Message] = []
        for exchange in asked {
            guard let index = left.lastIndex(where: { Self.isSame($0.words, as: exchange.ask) }) else { return nil }
            found.append(left.remove(at: index))
        }
        guard let first = found.first, found.allSatisfy({ $0.kitten == first.kitten }), let newest = here.last, found.contains(newest) else { return nil }
        return Move(
            thread: thread,
            run: run,
            kitten: first.kitten,
            words: found.map(\.words).joined(separator: "\n\n"),
            withScreen: found.contains(where: \.withScreen),
            correction: found.contains(where: \.correction),
            messages: Set(found.map(\.id))
        )
    }

    public mutating func take(_ move: Move) {
        messages.removeAll { move.messages.contains($0.id) }
    }

    public mutating func started(_ move: Move, as thread: String, at date: Date) {
        moved[move.run] = Moved(from: move.thread, to: thread, at: date)
    }

    public func cameHere(run: String) -> Bool { moved[run] != nil }

    public func cameHere(_ thread: String, from first: String) -> Bool {
        moved.values.contains { $0.to == thread && $0.from == first }
    }

    mutating func forgetOld(at date: Date) -> Bool {
        let before = self
        let oldest = date.addingTimeInterval(-Self.threadsKept)
        messages = messages.filter { Self.isFresh($0, at: date) }
        launches = launches.filter { $0.value.at >= oldest }
        moved = moved.filter { $0.value.at >= oldest }
        return self != before
    }

    private static func isFresh(_ message: Message, at date: Date) -> Bool {
        date.timeIntervalSince(message.at) < kept
    }

    private static func isSame(_ words: String, as ask: String?) -> Bool {
        guard let ask, let words = Prompts.ownWords(in: words) else { return false }
        return words.prefix(compared) == ask.prefix(compared)
    }
}
