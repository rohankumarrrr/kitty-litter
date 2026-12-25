import ShadesCore
@testable import ShadesT3
import XCTest

final class RereadCostTests: XCTestCase {
    private static let passes = 20

    private func start(rows: Int) async throws -> (T3Backend, MadeUpT3) {
        let t3 = try await MadeUpT3(MadeUpThread(rows: rows))
        let backend = t3.backend()
        addTeardownBlock {
            await backend.disconnect()
            t3.local.stop()
        }
        return (backend, t3)
    }

    private func assertAWorkingThreadIsReadWholeOnce(rows: Int) async throws {
        let (backend, t3) = try await start(rows: rows)
        _ = await backend.transcript(threadID: "made-up")
        let whole = try XCTUnwrap(t3.reads.first).bytes
        var last: ThreadTranscript?
        for _ in 0..<Self.passes {
            t3.thread.aFewSecondsOfWork()
            last = await backend.transcript(threadID: "made-up")
        }
        let passes = t3.reads.dropFirst()
        let bytes = passes.reduce(0) { $0 + $1.bytes }
        let wholeReads = passes.filter { $0.after == nil }.count
        print("\(rows) rows, \(Self.passes) passes: \(passes.count) reads, \(wholeReads) whole, \(bytes) bytes, where one whole read is \(whole)")
        XCTAssertEqual(wholeReads, 0, "a working thread that's open was read whole again on every pass, \(bytes) bytes for \(Self.passes) passes")
        XCTAssertLessThan(bytes, 200_000, "a pass costs what's new, however long the thread is")

        let fresh = t3.backend()
        let asked = await fresh.transcript(threadID: "made-up")
        await fresh.disconnect()
        XCTAssertNotNil(last)
        XCTAssertTrue(last == asked, "and says just what reading it whole does")
    }

    func testAWorkingThreadOf75RowsIsReadWholeOnce() async throws { try await assertAWorkingThreadIsReadWholeOnce(rows: 75) }
    func testAWorkingThreadOf500RowsIsReadWholeOnce() async throws { try await assertAWorkingThreadIsReadWholeOnce(rows: 500) }
    func testAWorkingThreadOf2000RowsIsReadWholeOnce() async throws { try await assertAWorkingThreadIsReadWholeOnce(rows: 2_000) }
    func testAWorkingThreadOf5000RowsIsReadWholeOnce() async throws { try await assertAWorkingThreadIsReadWholeOnce(rows: 5_000) }

    func testAFinishedRunIsReadWholeOnceForEveryoneWhoReadsIt() async throws {
        let (backend, t3) = try await start(rows: 500)
        t3.thread.say("Merged it.")
        t3.thread.endRun("completed")
        let thread = AgentThread(id: "made-up", title: "Shades test: made up", projectTitle: nil, status: .completed, model: "m", updatedAt: Date())
        async let cards = backend.endedRuns(of: thread)
        async let inbox = backend.endedRuns(of: thread)
        let ended = try await [cards, inbox]
        for runs in ended { XCTAssertEqual(runs.last?.report, "Merged it.") }
        for _ in 0..<3 {
            let said = await backend.exchanges(threadID: "made-up")
            XCTAssertEqual(said?.last?.reply, "Merged it.")
        }
        let bytes = t3.reads.reduce(0) { $0 + $1.bytes }
        print("a finished run of 500 rows: \(t3.reads.count) reads, \(t3.reads.filter { $0.after == nil }.count) whole, \(bytes) bytes")
        XCTAssertEqual(t3.reads.count, 5)
        XCTAssertEqual(t3.reads.filter { $0.after == nil }.count, 1, "each of the five read the whole thread for itself, \(bytes) bytes in all")
    }
}
