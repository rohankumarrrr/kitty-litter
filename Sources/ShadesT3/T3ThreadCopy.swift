import Foundation

struct T3ThreadCopy {
    let threadID: String
    let connection: Int
    let readWholeAt: ContinuousClock.Instant
    private(set) var sequence: Int
    private(set) var bytes: Int
    private var thread: T3Wire.Projection.Thread
    private var runs: [T3Wire.Run]
    private var turnItems: [T3Wire.TurnItem]
    private var plans: [T3Wire.Plan]

    init?(of threadID: String, _ projection: T3Wire.Projection, sequence: Int, connection: Int, bytes: Int, at now: ContinuousClock.Instant = .now) {
        self.threadID = threadID
        self.connection = connection
        self.sequence = sequence
        self.bytes = bytes
        readWholeAt = now
        thread = projection.thread
        runs = projection.runs.compactMap(\.value)
        turnItems = projection.turnItems.compactMap(\.value)
        plans = projection.plans?.compactMap(\.value) ?? []
        guard Self.areInOrder(runs), Self.areInOrder(turnItems), Self.areInOrder(plans) else { return nil }
    }

    var projection: T3Wire.Projection {
        T3Wire.Projection(
            thread: thread,
            runs: runs.map { T3Wire.Lossy($0) },
            turnItems: turnItems.map { T3Wire.Lossy($0) },
            messages: nil,
            plans: plans.map { T3Wire.Lossy($0) }
        )
    }

    mutating func take(_ change: T3Wire.ThreadChange, sequence next: Int) -> Bool {
        guard change.threadID == threadID, next > sequence, put(change.what) else { return false }
        sequence = next
        return true
    }

    mutating func count(_ more: Int) {
        bytes += more
    }

    private mutating func put(_ what: T3Wire.ThreadChange.What) -> Bool {
        switch what {
        case .thread(let next):
            guard thread.latestRunId == nil || next.latestRunId != nil else { return false }
            thread = next
            return true
        case .run(let run):
            guard run.status != "rolled_back" else { return false }
            guard thread.latestRunId == nil || runs.contains(where: { $0.id == run.id }) else { return false }
            return Self.put(run, into: &runs)
        case .turnItem(let item):
            return Self.put(item, into: &turnItems)
        case .plan(let plan):
            return Self.put(plan, into: &plans)
        case .nothingRead:
            return true
        case .unknown:
            return false
        }
    }

    private static func put<Row: T3ThreadRow>(_ row: Row, into rows: inout [Row]) -> Bool {
        guard let place = row.place else { return false }
        if let known = rows.lastIndex(where: { $0.rowID == row.rowID }) {
            if rows[known].place == place {
                rows[known] = row
                return true
            }
            rows.remove(at: known)
        }
        let index = rows.lastIndex { $0.place.map { $0 < place } ?? false }.map { $0 + 1 } ?? 0
        guard index == rows.count || rows[index].place != place else { return false }
        rows.insert(row, at: index)
        return true
    }

    private static func areInOrder<Row: T3ThreadRow>(_ rows: [Row]) -> Bool {
        var last: T3RowPlace?
        for row in rows {
            guard let place = row.place else { return false }
            if let last, !(last < place) { return false }
            last = place
        }
        return true
    }
}

// Outside the repo: T3 0.1.13 lists a thread's items by ordinal and then ID, its runs by ordinal, and its plans by ID.
struct T3RowPlace: Comparable {
    let ordinal: Int
    var id = ""

    static func < (one: T3RowPlace, other: T3RowPlace) -> Bool {
        one.ordinal == other.ordinal ? one.id.utf8.lexicographicallyPrecedes(other.id.utf8) : one.ordinal < other.ordinal
    }
}

private protocol T3ThreadRow {
    var rowID: String? { get }
    var place: T3RowPlace? { get }
}

extension T3Wire.TurnItem: T3ThreadRow {
    fileprivate var rowID: String? { id }
    fileprivate var place: T3RowPlace? { ordinal?.value.map { T3RowPlace(ordinal: $0, id: id) } }
}

extension T3Wire.Run: T3ThreadRow {
    fileprivate var rowID: String? { id }
    fileprivate var place: T3RowPlace? { ordinal.map { T3RowPlace(ordinal: $0) } }
}

extension T3Wire.Plan: T3ThreadRow {
    fileprivate var rowID: String? { id?.value }
    fileprivate var place: T3RowPlace? { id?.value.map { T3RowPlace(ordinal: 0, id: $0) } }
}
