import Foundation

public struct RunWork: Sendable, Equatable, Identifiable {
    public static let quietAfter: TimeInterval = 3 * 60

    public enum Kind: String, Sendable, CaseIterable {
        case command, edit, search, read, subtask, tool
    }

    public struct Latest: Sendable, Equatable {
        public var kind: Kind
        public var inARow: Int
        public var since: Date
        public var isUnderWay: Bool

        public init(kind: Kind, inARow: Int = 1, since: Date, isUnderWay: Bool) {
            self.kind = kind
            self.inARow = inARow
            self.since = since
            self.isUnderWay = isUnderWay
        }
    }

    public struct ListedStep: Sendable, Equatable {
        public enum State: Sendable {
            case waiting, underWay, done
        }

        public static let longest = 80

        public let words: String
        public var state: State
        public var since: Date?

        public init(_ words: String, state: State, since: Date? = nil) {
            let plain = String(String.UnicodeScalarView(words.unicodeScalars.map { Self.isInvisible($0) ? " " : $0 }))
            let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            self.words = line.count > Self.longest ? String(line.prefix(Self.longest - 1)) + "…" : line
            self.state = state
            self.since = since
        }

        private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    public var id: String
    public var exchangeID: String?
    public var startedAt: Date
    public var endedAt: Date?
    public var movedAt: Date
    public var taken: [Kind: Int]
    public var latest: Latest?
    public var checklist: [ListedStep]

    public init(id: String, exchangeID: String? = nil, startedAt: Date, endedAt: Date? = nil, movedAt: Date, taken: [Kind: Int] = [:], latest: Latest? = nil, checklist: [ListedStep] = []) {
        self.id = id
        self.exchangeID = exchangeID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.movedAt = movedAt
        self.taken = taken
        self.latest = latest
        self.checklist = checklist
    }

    public func workingOn(at now: Date) -> WorkingOn {
        let listed = checklist.firstIndex { $0.state == .underWay } ?? checklist.firstIndex { $0.state == .waiting }
        let what = listed.map { WorkingOn.What.step($0 + 1, of: checklist.count, words: checklist[$0].words) } ?? latest.map { .kind($0.kind, isOne: $0.inARow == 1) }
        if latest?.isUnderWay != true, now.timeIntervalSince(movedAt) >= Self.quietAfter { return WorkingOn(what: what, time: .quiet(since: movedAt)) }
        return WorkingOn(what: what, time: .on(since: listed.map { checklist[$0].since } ?? latest?.since ?? startedAt))
    }
}

public struct WorkingOn: Sendable, Equatable {
    public enum What: Sendable, Equatable {
        case step(Int, of: Int, words: String)
        case kind(RunWork.Kind, isOne: Bool)
    }

    public enum Time: Sendable, Equatable {
        case on(since: Date?)
        case quiet(since: Date)
    }

    public var what: What?
    public var time: Time

    public init(what: What?, time: Time) {
        self.what = what
        self.time = time
    }
}

public struct ThreadTranscript: Sendable, Equatable {
    public var exchanges: [Exchange]
    public var runs: [RunWork]

    public init(exchanges: [Exchange], runs: [RunWork] = []) {
        self.exchanges = exchanges
        self.runs = runs
    }
}
