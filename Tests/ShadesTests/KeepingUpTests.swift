@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class KeepingUpTests: XCTestCase {
    private func finding(_ took: Duration?) -> HealthFinding? {
        HealthCheck.findings(from: HealthFacts(quickestUpdate: took)).first { $0.check == HealthCheck.keepingUp }
    }

    func testTheSelfCheckSaysWhenEveryUpdateFromT3HoldsTheAppUp() throws {
        let slow = try XCTUnwrap(finding(.milliseconds(1300)))
        XCTAssertFalse(slow.ok)
        XCTAssertTrue(slow.advice, "an install's live check still reads ok")
        XCTAssertEqual(slow.problem?.hasPrefix("Each update from T3 Code holds me up for at least 1 second"), true, slow.problem ?? "")
        XCTAssertNil(finding(.milliseconds(5)))
        XCTAssertNil(finding(nil), "it hasn't timed enough of them yet")
    }

    func testOneSlowUpdateOnABusyMacIsntTakenForTheAppBeingSlow() {
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in }
            ),
            stage: FakeStage(log: Log())
        )
        for _ in 0..<9 { controller.threadsChanged([]) }
        XCTAssertNil(controller.quickestUpdate)
        controller.updateTimes[0] = .seconds(60)
        controller.threadsChanged([])
        XCTAssertEqual(controller.quickestUpdate, controller.updateTimes.min())
        XCTAssertLessThan(controller.quickestUpdate ?? .seconds(60), .seconds(60))
        for _ in 0..<30 { controller.threadsChanged([]) }
        XCTAssertEqual(controller.updateTimes.count, 10, "only the latest count")
    }
}
