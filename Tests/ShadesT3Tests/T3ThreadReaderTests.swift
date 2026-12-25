import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class T3ThreadReaderTests: XCTestCase {
    private let id = "made-up"

    private func start(_ thread: MadeUpThread = MadeUpThread(rows: 30), limits: T3ThreadReader.Limits = .init()) async throws -> (T3ThreadReader, MadeUpT3, T3Socket) {
        let t3 = try await MadeUpT3(thread)
        let socket = t3.socket()
        try await socket.connect(isSomeoneWaiting: true)
        addTeardownBlock {
            await socket.shutdown()
            t3.local.stop()
        }
        return (T3ThreadReader(socket: socket, limits: limits), t3, socket)
    }

    private func whole(_ thread: MadeUpThread) throws -> T3Wire.Projection {
        let data = try JSONSerialization.data(withJSONObject: thread.whole())
        let projection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: data)
        return try XCTUnwrap(T3ThreadCopy(of: thread.id, projection, sequence: 0, connection: 0, bytes: 0)).projection
    }

    private func assertReadsWhatT3Has(_ reader: T3ThreadReader, _ t3: MadeUpT3, _ message: String, line: UInt = #line) async throws {
        let read = await reader.read(id)
        let same = try plain(read) == whole(t3.thread)
        XCTAssertTrue(same, message, line: line)
    }

    private func plain(_ projection: T3Wire.Projection?) throws -> T3Wire.Projection {
        let projection = try XCTUnwrap(projection)
        return try XCTUnwrap(T3ThreadCopy(of: id, projection, sequence: 0, connection: 0, bytes: 0)).projection
    }

    func testASecondReadAsksOnlyForWhatCameAfterTheFirst() async throws {
        let (reader, t3, _) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        let first = t3.thread.sequence
        try await assertReadsWhatT3Has(reader, t3, "with nothing new")
        t3.thread.aFewSecondsOfWork()
        try await assertReadsWhatT3Has(reader, t3, "with something new")
        XCTAssertEqual(t3.reads.map(\.after), [nil, first, first])
        XCTAssertLessThan(t3.reads[1].bytes, 200)
    }

    func testAnythingWrongWithWhatT3SendsReadsTheWholeThreadInstead() async throws {
        let (reader, t3, _) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        let wrong: [(String, ([[String: Any]]) -> [[String: Any]])] = [
            ("the same event twice", { [$0[0]] + $0 }),
            ("events out of order", { $0.reversed() }),
            ("an event it doesn't know", { events in
                var event = events[0]
                event["event"] = (event["event"] as? [String: Any])?.merging(["type": "turn-item.removed"]) { $1 }
                return [event]
            }),
            ("an event it can't read", { events in
                var event = events[0]
                event["event"] = ["type": "turn-item.updated"]
                return [event]
            }),
            ("something that isn't an event", { [["kind": "something-new"]] + $0 }),
        ]
        for (what, change) in wrong {
            t3.thread.aFewSecondsOfWork()
            t3.forgetReads()
            t3.insteadOfEvents = change
            try await assertReadsWhatT3Has(reader, t3, what)
            XCTAssertEqual(t3.reads.map { $0.after == nil }, [false, true], what)
            t3.insteadOfEvents = nil
            t3.thread.aFewSecondsOfWork()
            try await assertReadsWhatT3Has(reader, t3, "after \(what)")
            XCTAssertEqual(t3.reads.map { $0.after == nil }, [false, true, false], "and goes back to asking for the rest after \(what)")
        }
    }

    func testPastT3sLimitItAnswersWithTheWholeThreadInOneGo() async throws {
        let (reader, t3, _) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        for _ in 0..<20 { t3.thread.aFewSecondsOfWork() }
        t3.forgetReads()
        try await assertReadsWhatT3Has(reader, t3, "160 events later")
        XCTAssertEqual(t3.reads.count, 1)
        t3.thread.aFewSecondsOfWork()
        try await assertReadsWhatT3Has(reader, t3, "from there")
        XCTAssertLessThan(t3.reads[1].bytes, t3.reads[0].bytes / 2)
    }

    func testAThreadThatWentBackwardsIsReadWhole() async throws {
        let (reader, t3, _) = try await start(MadeUpThread(rows: 60))
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        t3.thread = MadeUpThread(rows: 10, seed: 3)
        try await assertReadsWhatT3Has(reader, t3, "once T3 has less of it")
        t3.forgetReads()
        t3.thread.aFewSecondsOfWork()
        try await assertReadsWhatT3Has(reader, t3, "and carries on from there")
        XCTAssertNotNil(t3.reads.first?.after)
    }

    func testAfterADropItReadsTheWholeThreadAgain() async throws {
        let (reader, t3, socket) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        let before = await socket.connection
        t3.local.drop()
        let isBack = await until { await socket.connection > before }
        XCTAssertTrue(isBack)
        t3.forgetReads()
        t3.thread.aFewSecondsOfWork()
        try await assertReadsWhatT3Has(reader, t3, "after the drop")
        XCTAssertEqual(t3.reads.map(\.after), [nil])
    }

    func testADropInTheMiddleOfAReadGivesNothingRatherThanWhatItHad() async throws {
        let (reader, t3, socket) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        t3.thread.aFewSecondsOfWork()
        t3.answersThreads = false
        t3.forgetReads()
        let id = id
        let reading = Task { await reader.read(id) }
        let hasAsked = await until { t3.reads.count == 1 }
        XCTAssertTrue(hasAsked)
        let before = await socket.connection
        t3.local.drop()
        let read = await reading.value
        XCTAssertNil(read)
        t3.answersThreads = true
        let isBack = await until { await socket.connection > before }
        XCTAssertTrue(isBack)
        t3.forgetReads()
        try await assertReadsWhatT3Has(reader, t3, "once it's back")
        XCTAssertEqual(t3.reads.map(\.after), [nil])
    }

    func testAnotherT3WithAThreadOfTheSameNameIsNeverMixedIn() async throws {
        final class Where: @unchecked Sendable {
            private let lock = NSLock()
            private var port: UInt16
            init(_ port: UInt16) { self.port = port }
            var url: URL { lock.withLock { URL(string: "ws://127.0.0.1:\(port)/ws")! } }
            func move(to next: UInt16) { lock.withLock { port = next } }
        }
        let one = try await MadeUpT3(MadeUpThread(rows: 10))
        var longer = MadeUpThread(rows: 40, seed: 5)
        longer.aFewSecondsOfWork()
        let other = try await MadeUpT3(longer)
        let place = Where(one.local.port)
        let socket = T3Socket(quickestRetry: 0.01, slowestRetry: 0.05) { _ in URLRequest(url: place.url) }
        addTeardownBlock {
            await socket.shutdown()
            one.local.stop()
            other.local.stop()
        }
        let reader = T3ThreadReader(socket: socket)
        try await assertReadsWhatT3Has(reader, one, "the first T3")
        place.move(to: other.local.port)
        one.local.stop()
        let hasMoved = await until { await socket.connection == 2 }
        XCTAssertTrue(hasMoved)
        try await assertReadsWhatT3Has(reader, other, "the other T3")
        XCTAssertEqual(other.reads.map(\.after), [nil])
    }

    func testAT3ThatNeverSaysItsDoneIsReadWholeAndNotAskedAgain() async throws {
        var limits = T3ThreadReader.Limits()
        limits.endsWithin = .milliseconds(50)
        let (reader, t3, _) = try await start(limits: limits)
        t3.marksTheEnd = false
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        t3.thread.aFewSecondsOfWork()
        for _ in 0..<3 { try await assertReadsWhatT3Has(reader, t3, "without the end") }
        XCTAssertEqual(t3.reads.map { $0.after == nil }, [true, false, true, true, true])
    }

    func testAT3ThatWasOnlySlowOnceIsAskedForWhatsNewAgain() async throws {
        var limits = T3ThreadReader.Limits()
        limits.endsWithin = .milliseconds(50)
        limits.triesAgainAfter = .milliseconds(100)
        let (reader, t3, _) = try await start(limits: limits)
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        t3.marksTheEnd = false
        t3.thread.aFewSecondsOfWork()
        try await assertReadsWhatT3Has(reader, t3, "without the end")
        t3.marksTheEnd = true
        t3.forgetReads()
        let id = id
        let isBack = await until {
            _ = await reader.read(id)
            return t3.reads.last?.after != nil
        }
        XCTAssertTrue(isBack, "one slow answer mustn't leave it reading whole for as long as the connection lasts")
        try await assertReadsWhatT3Has(reader, t3, "once it's quick again")
    }

    func testAT3ThatStopsAnsweringGivesNothingRatherThanWhatItHad() async throws {
        var limits = T3ThreadReader.Limits()
        limits.endsWithin = .milliseconds(50)
        limits.givesUpAfter = .milliseconds(200)
        let (reader, t3, _) = try await start(limits: limits)
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        t3.answersThreads = false
        let read = await reader.read(id)
        XCTAssertNil(read)
    }

    func testReadersOfTheSameThreadShareOneWholeRead() async throws {
        let (reader, t3, _) = try await start(MadeUpThread(rows: 400))
        let id = id
        let reads = await withTaskGroup(of: T3Wire.Projection?.self) { group in
            for _ in 0..<5 { group.addTask { await reader.read(id) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let expected = try whole(t3.thread)
        for read in reads { XCTAssertTrue(try plain(read) == expected) }
        XCTAssertEqual(t3.reads.count, 5)
        XCTAssertEqual(t3.reads.filter { $0.after == nil }.count, 1)
    }

    func testReadersThatArriveAsItConnectsShareOneWholeReadToo() async throws {
        for _ in 0..<20 {
            let t3 = try await MadeUpT3(MadeUpThread(rows: 20))
            let socket = t3.socket()
            let reader = T3ThreadReader(socket: socket)
            let id = id
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<4 { group.addTask { _ = await reader.read(id) } }
            }
            XCTAssertEqual(t3.reads.filter { $0.after == nil }.count, 1)
            await socket.shutdown()
            t3.local.stop()
        }
    }

    func testAWholeReadIsWholeWhateverItHolds() async throws {
        let (reader, t3, _) = try await start()
        try await assertReadsWhatT3Has(reader, t3, "the first read")
        let read = await reader.readWhole(id)
        XCTAssertNotNil(read)
        XCTAssertEqual(t3.reads.map(\.after), [nil, nil])
    }

    func testItReadsTheWholeThreadAgainEveryFewMinutes() async throws {
        var limits = T3ThreadReader.Limits()
        limits.readsWholeAgainAfter = .zero
        let (reader, t3, _) = try await start(limits: limits)
        for _ in 0..<3 { try await assertReadsWhatT3Has(reader, t3, "every time") }
        XCTAssertEqual(t3.reads.map(\.after), [nil, nil, nil])
    }

    func testItKeepsAFewThreadsAndLetsGoOfTheOneLookedAtLongestAgo() async throws {
        let (reader, _, _) = try await start()
        for name in ["a", "b", "c", "d", "a", "e"] { _ = await reader.read(name) }
        let held = await reader.threadsHeld
        XCTAssertEqual(held, ["a", "c", "d", "e"])
    }

    func testAThreadPastTheLimitOnBytesIsReadWholeAndNeverKept() async throws {
        var limits = T3ThreadReader.Limits()
        limits.bytes = 10_000
        let (reader, t3, _) = try await start(limits: limits)
        for _ in 0..<2 { try await assertReadsWhatT3Has(reader, t3, "a huge thread") }
        XCTAssertEqual(t3.reads.map(\.after), [nil, nil])
        let bytes = await reader.bytesHeld
        XCTAssertEqual(bytes, 0)
    }

    func testItLetsGoOnceNobodyLooks() async throws {
        var limits = T3ThreadReader.Limits()
        limits.letsGoAfter = .milliseconds(20)
        let (reader, _, _) = try await start(limits: limits)
        _ = await reader.read(id)
        let hasLetGo = await until { await reader.threadsHeld.isEmpty }
        XCTAssertTrue(hasLetGo)
    }

    func testWhateverHappensBetweenReadsAReadIsWhatT3HasOrNothing() async throws {
        let (reader, t3, socket) = try await start(MadeUpThread(rows: 12, rowsPerRun: 5))
        var dice = MadeUpThread.Dice(state: 11)
        var given = 0
        for step in 0..<120 {
            switch Int.random(in: 0..<12, using: &dice) {
            case 0:
                let before = await socket.connection
                t3.local.drop()
                let isBack = await until { await socket.connection > before }
                XCTAssertTrue(isBack)
            case 1: t3.insteadOfEvents = { $0.reversed() }
            case 2: t3.insteadOfEvents = { $0 + $0 }
            default:
                t3.insteadOfEvents = nil
                for _ in 0..<Int.random(in: 0...6, using: &dice) { t3.thread.somethingHappens() }
            }
            guard let read = await reader.read(id) else { continue }
            given += 1
            guard try plain(read) == whole(t3.thread) else { return XCTFail("step \(step) read something T3 doesn't have") }
        }
        XCTAssertGreaterThan(given, 100)
        XCTAssertGreaterThan(t3.reads.filter { $0.after != nil }.count, 60)
    }
}
