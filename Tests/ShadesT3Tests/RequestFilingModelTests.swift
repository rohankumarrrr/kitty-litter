import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class RequestFilingModelTests: XCTestCase {
    struct World: Hashable {
        var run = 0
        var running = false
        var messagesWaiting = 0
        var asked: Set<Int> = []
        var look: RunLook?
        var readsWaiting = 0
        var beingLookedInto: [String]?
        var restarts = 0
        var inbox: Data
        var cards: [String: Int] = [:]
    }

    static let runs = 3
    static let depth = 24
    static let now = T3Wire.parseDate("2026-11-05T06:00:00.000Z")!
    static let encoder = RunFilingModelTests.encoder

    func testEveryRunsRequestBecomesOneCardHoweverSoonTheNextRunStarts() throws {
        let start = World(inbox: try Self.encoder.encode(Inbox(since: .distantPast)))
        let result = try explore(from: start, steps: Self.steps, upTo: Self.depth, checking: Self.problem)
        XCTAssertNil(result.counterexample, "\n\(result.counterexample.map(String.init(describing:)) ?? "")")
        XCTAssertTrue(result.reachedEveryState, "every state the model can reach was checked, not just the first \(Self.depth) steps")
    }

    static let steps: [Step<World>] = [
        Step("T3 starts a run") { world in
            guard !world.running, world.run < runs else { return nil }
            var world = world
            world.running = true
            world.run += 1
            return world
        },
        Step("a message waits for the run to end") { world in
            guard world.running, world.run + world.messagesWaiting < runs else { return nil }
            var world = world
            world.messagesWaiting += 1
            return world
        },
        Step("the run ends asking you for something") { world in end(world, asking: true) },
        Step("the run ends asking for nothing") { world in end(world, asking: false) },
        Step("The Kitty Litter hears the thread list") { world in
            let thread = try listed(world)
            guard world.run > 0, world.look != RunLook(thread), try inbox(world).mayHoldMissingRequests(thread, at: now) else { return nil }
            var world = world
            world.look = RunLook(thread)
            world.readsWaiting += 1
            return world
        },
        Step("The Kitty Litter reads the thread") { world in
            guard world.readsWaiting > 0, world.beingLookedInto == nil else { return nil }
            var world = world
            world.readsWaiting -= 1
            let missing = try inbox(world).missingRequests(in: T3Wire.endedRuns(in: projection(world)), at: now)
            if !missing.isEmpty { world.beingLookedInto = missing.map(\.id) }
            return world
        },
        Step("Shades has looked into it, and the cards are filed") { world in
            guard let runs = world.beingLookedInto else { return nil }
            var world = world
            var inbox = try inbox(world)
            for run in runs {
                world.cards[run, default: 0] += 1
                inbox.filedRequests(of: EndedRun(id: run, report: nil, endedAt: nil), at: now)
            }
            world.beingLookedInto = nil
            world.inbox = try encoder.encode(inbox)
            return world
        },
        Step("The Kitty Litter restarts") { world in
            guard world.restarts == 0 else { return nil }
            var world = world
            world.restarts = 1
            world.look = nil
            world.readsWaiting = 0
            world.beingLookedInto = nil
            return world
        },
    ]

    static func end(_ world: World, asking: Bool) -> World? {
        guard world.running else { return nil }
        var world = world
        if asking { world.asked.insert(world.run) }
        world.running = world.messagesWaiting > 0
        if world.running {
            world.run += 1
            world.messagesWaiting -= 1
        }
        return world
    }

    static func problem(_ world: World) -> String? {
        if let twice = world.cards.first(where: { $0.value > 1 }) { return "\(twice.key)'s request became \(twice.value) cards" }
        guard world.readsWaiting == 0, world.beingLookedInto == nil, let thread = try? listed(world), world.look == RunLook(thread) else { return nil }
        return world.asked.sorted().first { world.cards["run-\($0)"] == nil }.map {
            "run \($0) asked you for something, and The Kitty Litter has nothing left to read, but no card came"
        }
    }

    static func inbox(_ world: World) throws -> Inbox {
        try JSONDecoder().decode(Inbox.self, from: world.inbox)
    }

    static func listed(_ world: World) throws -> AgentThread {
        let latest = world.run + world.messagesWaiting
        let status = world.messagesWaiting > 0 ? "queued" : world.running ? "running" : "completed"
        let shell = RunFilingModelTests.shell(id: "kitten-thread", status: status, run: latest)
            .replacingOccurrences(of: #""latestRunStartedAt":"2026-11-02T19:05:59.784Z""#, with: #""latestRunStartedAt":\#(world.messagesWaiting > 0 ? "null" : #""2026-11-05T04:0\#(latest):00.000Z""#)"#)
            .replacingOccurrences(of: #""activeRunId":null"#, with: #""activeRunId":\#(world.running ? #""run-\#(world.run)""# : "null")"#)
        var list = T3ThreadList()
        let snapshot = #"{"kind":"snapshot","snapshot":{"schemaVersion":2,"snapshotSequence":1,"threads":[\#(shell)],"archivedThreads":[],"projects":[]}}"#
        list.apply(try T3Wire.decoder().decode(T3Wire.ShellItem.self, from: Data(snapshot.utf8)))
        return try XCTUnwrap(list.agentThreads(summaries: [:]).first)
    }

    static func projection(_ world: World) throws -> T3Wire.Projection {
        let last = world.run + world.messagesWaiting
        let runs = (1...max(last, 1)).map { run in
            let status = run > world.run ? "queued" : run == world.run && world.running ? "running" : "completed"
            let ended = status == "completed" ? #""2026-11-05T05:0\#(run):00.000Z""# : "null"
            return #"{"id":"run-\#(run)","userMessageId":"m\#(run)","status":"\#(status)","ordinal":\#(run),"completedAt":\#(ended)}"#
        }
        let items = (1...max(world.run, 1)).map { run in
            let words = world.asked.contains(run) ? #"Ready.\n\n```shades-request\n{\"ask\": \"Merge #\#(run).\"}\n```"# : "Nothing new."
            return #"{"id":"a\#(run)","type":"assistant_message","status":"completed","runId":"run-\#(run)","text":"\#(words)","startedAt":"2026-11-05T05:0\#(run):00.000Z"}"#
        }
        let json = #"{"thread":{"title":"Kitten"},"runs":[\#(runs.joined(separator: ","))],"turnItems":[\#(items.joined(separator: ","))]}"#
        return try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(json.utf8))
    }
}
