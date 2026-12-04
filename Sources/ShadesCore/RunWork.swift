import Foundation

public struct RunWork: Sendable, Equatable, Identifiable {
    public static let quietAfter: TimeInterval = 3 * 60
    public static let thinkingAfter: TimeInterval = 60

    public enum Kind: String, Sendable, CaseIterable {
        case command, edit, search, read, subtask, tool
    }

    public struct Latest: Sendable, Equatable {
        public var kind: Kind
        public var inARow: Int
        public var since: Date
        public var endedAt: Date?

        public var isUnderWay: Bool { endedAt == nil }

        public init(kind: Kind, inARow: Int = 1, since: Date, endedAt: Date? = nil) {
            self.kind = kind
            self.inARow = inARow
            self.since = since
            self.endedAt = endedAt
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
    public var subtasks: Latest?
    public var checklist: [ListedStep]

    public init(id: String, exchangeID: String? = nil, startedAt: Date, endedAt: Date? = nil, movedAt: Date, taken: [Kind: Int] = [:], latest: Latest? = nil, subtasks: Latest? = nil, checklist: [ListedStep] = []) {
        self.id = id
        self.exchangeID = exchangeID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.movedAt = movedAt
        self.taken = taken
        self.latest = latest
        self.subtasks = subtasks
        self.checklist = checklist
    }

    public func workingOn(at now: Date) -> WorkingOn {
        let idle = now.timeIntervalSince(movedAt)
        let isQuiet = idle >= Self.quietAfter && latest?.isUnderWay != true && subtasks == nil
        let (what, since) = whatItsOn(at: now, idle: idle)
        return WorkingOn(run: id, what: what, time: isQuiet ? .quiet(since: movedAt) : .on(since: since))
    }

    private func whatItsOn(at now: Date, idle: TimeInterval) -> (WorkingOn.What?, since: Date?) {
        if let listed = checklist.firstIndex(where: { $0.state == .underWay }) ?? checklist.firstIndex(where: { $0.state == .waiting }) {
            return (.step(listed + 1, of: checklist.count, words: checklist[listed].words), checklist[listed].since)
        }
        guard let latest else { return (nil, startedAt) }
        guard let endedAt = latest.endedAt, now.timeIntervalSince(endedAt) >= Self.thinkingAfter else { return (latest.what, latest.since) }
        if let subtasks, idle >= Self.thinkingAfter { return (subtasks.what, subtasks.since) }
        return (.thinking, endedAt)
    }
}

private extension RunWork.Latest {
    var what: WorkingOn.What { .kind(kind, isOne: inARow == 1) }
}

public struct WorkingOn: Sendable, Equatable {
    public enum What: Sendable, Equatable {
        case step(Int, of: Int, words: String)
        case kind(RunWork.Kind, isOne: Bool)
        case thinking
    }

    public enum Time: Sendable, Equatable {
        case on(since: Date?)
        case quiet(since: Date)
    }

    public var run: String
    public var what: What?
    public var time: Time

    public init(run: String, what: What?, time: Time) {
        self.run = run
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
