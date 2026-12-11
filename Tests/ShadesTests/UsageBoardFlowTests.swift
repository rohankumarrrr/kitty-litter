@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class UsageBoardFlowTests: XCTestCase {
    private struct Refused: LocalizedError {
        var errorDescription: String? { "T3 said no." }
    }

    private let clock = Date(timeIntervalSince1970: 1_765_332_000)
    private var stage: FakeStage!

    private func controller(reads: @escaping @Sendable (UsageQuery) async throws -> UsageSummary) -> AppController {
        let log = Log()
        stage = FakeStage(log: log)
        var dependencies = AppDependencies(
            backend: FakeBackend(),
            context: FakeContext(log: log),
            voice: FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: Settings(),
            saveSettings: { _ in }
        )
        let now = clock
        dependencies.usageLimits = { DemoUsage.read(now: now) }
        dependencies.usageSummary = reads
        return AppController(dependencies: dependencies, stage: stage, now: { now })
    }

    func testOpeningThePageAsksForTheLastScanFirstThenAFreshOneForBothRanges() async throws {
        let asked = Asked()
        let controller = controller(reads: { query in
            await asked.add(query)
            return DemoUsage.summary(query, home: "/home/someone")
        })
        controller.usagePageOpened()
        await until { controller.usageBoardTask == nil && self.stage.usageBoards.last?.isLoading == false }

        let queries = await asked.queries
        XCTAssertEqual(queries.map(\.provisional), [true, true, false, false])
        let weeks = UsageReport.weeks(for: controller.claudeUsage, now: clock, local: .current)
        XCTAssertTrue(weeks.followsClaude)
        XCTAssertEqual(queries[0].timeZone, weeks.zone.identifier, "weeks are asked in the zone where Claude's reset is midnight")
        XCTAssertEqual(queries[1].timeZone, TimeZone.current.identifier, "days and months are asked here")
        let board = try XCTUnwrap(stage.usageBoards.last)
        XCTAssertNotNil(board.weekly)
        XCTAssertNotNil(board.daily)
        XCTAssertEqual(board.limits.map(\.id), ["claudeAgent", "antigravity", "codex"])
        XCTAssertNil(board.problem)
        XCTAssertTrue(stage.usageBoards.first?.isLoading == true, "it says it's adding up before the numbers come")
    }

    func testWhatT3RefusesIsSaidOnThePageAndNothingIsAskedOnceItsClosed() async throws {
        let asked = Asked()
        let controller = controller(reads: { query in
            await asked.add(query)
            throw Refused()
        })
        controller.usagePageOpened()
        await until { controller.usageBoardTask == nil }
        XCTAssertEqual(stage.usageBoards.last?.problem, "T3 said no.")
        let tries = await asked.queries.count
        XCTAssertEqual(tries, 1, "one refusal is enough")

        controller.usagePageClosed()
        let shown = stage.usageBoards.count
        controller.applyUsageLimits(DemoUsage.read(now: clock))
        XCTAssertEqual(stage.usageBoards.count, shown, "a closed page isn't sent new numbers")
    }
}

private actor Asked {
    var queries: [UsageQuery] = []
    func add(_ query: UsageQuery) { queries.append(query) }
}
