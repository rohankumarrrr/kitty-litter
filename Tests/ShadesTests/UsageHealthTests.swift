@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class UsageHealthTests: XCTestCase {
    private struct Refused: LocalizedError {
        var errorDescription: String? { "T3 said no." }
    }

    private var reported: [[HealthFinding]] = []

    private func controller(reads: (@Sendable (UsageQuery) async throws -> UsageSummary)?) -> AppController {
        let log = Log()
        var dependencies = AppDependencies(
            backend: FakeBackend(),
            context: FakeContext(log: log),
            voice: FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: Settings(),
            saveSettings: { _ in },
            routerFolder: { "/shades/router" },
            reportHealth: { [unowned self] findings, _ in self.reported.append(findings) }
        )
        dependencies.usageSummary = reads
        let controller = AppController(dependencies: dependencies, stage: FakeStage(log: log), now: { Date(timeIntervalSince1970: 1_795_723_200) })
        controller.threadListWait = 0
        controller.threadListArrived = true
        return controller
    }

    private func usage(_ findings: [HealthFinding]?) -> HealthFinding? {
        findings?.first { $0.check == HealthCheck.usage }
    }

    private var t3Finding: HealthFinding? {
        reported.last?.first { $0.check == "T3 Code" }
    }

    func testAUsageSummaryT3RefusesIsAdviceThatNeverMakesHealthNotOk() async throws {
        let controller = controller(reads: { _ in throw Refused() })
        await controller.runHealthCheck()
        await until { self.usage(self.reported.last) != nil }
        let findings = try XCTUnwrap(reported.last)
        let finding = try XCTUnwrap(usage(findings))
        XCTAssertFalse(finding.ok)
        XCTAssertTrue(finding.advice)
        XCTAssertTrue(finding.problem?.contains("T3 said no.") == true)
        let without = findings.filter { $0.check != HealthCheck.usage }
        XCTAssertEqual(HealthCheck.report(findings, pid: 1, version: "v", at: Date()).ok, HealthCheck.report(without, pid: 1, version: "v", at: Date()).ok)
    }

    func testASlowUsageSummaryNeverHoldsUpTheT3CheckOrMakesHealthNotOk() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let summary = UsageSummary(readAt: Date(), timeZone: "UTC", sinceDay: "2026-11-24", untilDay: "2026-11-24", buckets: [], pricing: .init(status: .fresh, source: "LiteLLM"))
        let controller = controller(reads: { _ in
            for await _ in gate { break }
            return summary
        })
        controller.t3Wait = 0.2
        let first = await controller.runHealthCheck()
        XCTAssertNil(usage(first), "nothing about usage until it answers")
        XCTAssertEqual(t3Finding?.ok, true, "T3 is reached whatever the usage summary is doing")
        XCTAssertTrue(HealthCheck.report(first, pid: 1, version: "v", at: Date()).ok)
        open.yield()
        await until { self.usage(self.reported.last) != nil }
        XCTAssertEqual(usage(reported.last)?.ok, true)
    }

    func testAReadableSummaryIsGoodAndTheCheckAsksForOnlyTodayFromTheLastScan() async throws {
        let summary = UsageSummary(readAt: Date(), timeZone: "UTC", sinceDay: "2026-11-24", untilDay: "2026-11-24", buckets: [], pricing: .init(status: .fresh, source: "LiteLLM"))
        let box = Asked()
        let controller = controller(reads: { query in
            await box.add(query)
            return summary
        })
        await controller.runHealthCheck()
        await until { self.usage(self.reported.last) != nil }
        XCTAssertEqual(usage(reported.last)?.ok, true)
        let queries = await box.queries
        XCTAssertEqual(queries.count, 1)
        XCTAssertEqual(queries.first?.sinceDay, queries.first?.untilDay)
        XCTAssertEqual(queries.first?.provisional, true)
    }

    func testWithoutAUsageReaderThereIsNoUsageFinding() async {
        let findings = await controller(reads: nil).runHealthCheck()
        XCTAssertNil(usage(findings))
    }
}

private actor Asked {
    var queries: [UsageQuery] = []
    func add(_ query: UsageQuery) { queries.append(query) }
}
