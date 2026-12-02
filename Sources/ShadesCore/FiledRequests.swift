import Foundation

public struct RunLook: Hashable, Sendable {
    private let run: String?
    private let activeRun: String?
    private let startedAt: Date?
    private let isOver: Bool

    public init(_ thread: AgentThread) {
        run = thread.lastRunID
        activeRun = thread.activeRunID
        startedAt = thread.lastRunStartedAt
        isOver = thread.isOver
    }
}

struct FiledRequests: Codable, Equatable, Sendable {
    static let reach: TimeInterval = 14 * 24 * 3600

    private let since: Date
    private var filed: [String: Date] = [:]

    init(since: Date) {
        self.since = since
    }

    func start(at date: Date) -> Date {
        max(since, date.addingTimeInterval(-Self.reach))
    }

    func missing(from ended: [EndedRun], at date: Date) -> [EndedRun] {
        ended.filter { run in
            filed[run.id] == nil
                && (run.endedAt ?? .distantFuture) >= start(at: date)
                && run.report.map { !ChangeRequests.all(in: $0).isEmpty } == true
        }
    }

    mutating func file(_ run: EndedRun, at date: Date) {
        filed = filed.filter { $0.value >= date.addingTimeInterval(-2 * Self.reach) }
        filed[run.id] = date
    }
}
