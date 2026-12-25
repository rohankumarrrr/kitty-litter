@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ServerHealthTests: XCTestCase {
    final class FakeServer: ServerBackend, @unchecked Sendable {
        var answer: Result<Date?, Error> = .success(nil)
        var held: CheckedContinuation<Void, Never>?
        var holds = false
        var asked: [Bool] = []

        func signedInUntil(tryingAgain: Bool) async throws -> Date? {
            asked.append(tryingAgain)
            if holds { await withCheckedContinuation { held = $0 } }
            return try answer.get()
        }

        func projectID(forRepository repository: String) async throws -> String? { nil }
        func folder(forRepository repository: String) async throws -> String? { nil }
        func projectFolders() async -> [ProjectFolder] { [] }
        func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    }

    private var server: FakeServer!
    private var stage: FakeStage!
    private var reported: [[HealthFinding]] = []
    private let clock = Date(timeIntervalSince1970: 1_795_723_200)

    private func controller(server: ServerBackend?) -> AppController {
        let log = Log()
        stage = FakeStage(log: log)
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                server: server,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                routerFolder: { "/shades/router" },
                reportHealth: { [unowned self] findings, _ in self.reported.append(findings) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.threadListArrived = true
        return controller
    }

    override func setUp() async throws {
        server = FakeServer()
        reported = []
    }

    private func finding(in findings: [HealthFinding]?) -> HealthFinding? {
        findings?.first { $0.check == HealthCheck.server }
    }

    private func checked(_ controller: AppController) async throws -> HealthFinding {
        await controller.runHealthCheck()
        await controller.serverCheck?.value
        return try XCTUnwrap(finding(in: reported.last))
    }

    func testWithNoServerSetTheSelfCheckSaysNothingAboutOne() async {
        let findings = await controller(server: nil).runHealthCheck()
        XCTAssertNil(finding(in: findings))
        XCTAssertNil(finding(in: HealthCheck.findings(from: HealthFacts())))
    }

    func testItSaysTheServerAnswersAndWhenItsSignInEnds() async throws {
        let ends = clock.addingTimeInterval(30 * 24 * 60 * 60)
        server.answer = .success(ends)
        let found = try await checked(controller(server: server))
        XCTAssertTrue(found.ok)
        XCTAssertTrue(found.advice)
        XCTAssertEqual(found.note, "Your server answers, and I'm signed in to it. My sign-in there ends \(ends.formatted(date: .abbreviated, time: .shortened)), and I renew it a week before.")
        XCTAssertNil(found.problem)
    }

    func testItSaysSoWhileYourScreenGoesToTheServer() {
        let quiet = HealthCheck.findings(from: HealthFacts(server: .signedIn(until: nil, renews: true)))
        let sending = HealthCheck.findings(from: HealthFacts(server: .signedIn(until: nil, renews: true), serverGetsScreen: true))
        XCTAssertEqual(finding(in: quiet)?.note, "Your server answers, and I'm signed in to it.")
        XCTAssertEqual(finding(in: sending)?.note, "Your server answers, and I'm signed in to it. Your screen goes there with what you ask a kitten that runs there, and T3 Code keeps those pictures on it.")
    }

    func testAServerOutOfReachIsAdviceThatNeverMakesTheReportNotOk() async throws {
        server.answer = .failure(CocoaError(.fileNoSuchFile))
        let found = try await checked(controller(server: server))
        XCTAssertFalse(found.ok)
        XCTAssertTrue(found.advice)
        XCTAssertTrue(try XCTUnwrap(found.problem).hasPrefix("I can't use your server right now, so kittens set to run there run on this Mac. "))
        XCTAssertTrue(HealthCheck.report(try XCTUnwrap(reported.last), pid: 1, version: "v", at: clock).ok, "install.sh still sees this copy as up")
    }

    func testASignInItCouldntRenewSaysWhenItEnds() async throws {
        let ends = clock.addingTimeInterval(3 * 24 * 60 * 60)
        server.answer = .success(ends)
        let found = try await checked(controller(server: server))
        XCTAssertFalse(found.ok)
        XCTAssertTrue(found.advice)
        XCTAssertEqual(found.problem, "My sign-in to your server ends \(ends.formatted(date: .abbreviated, time: .shortened)), and I couldn't renew it. After that, kittens set to run there run on this Mac.")
    }

    func testTheSelfCheckNeverWaitsOnTheServerAndReportsAgainOnceItAnswers() async throws {
        server.holds = true
        let controller = controller(server: server)
        let first = await controller.runHealthCheck()
        XCTAssertNil(finding(in: first), "the report went out before the server answered")
        XCTAssertEqual(reported.count, 1)
        await until { self.server.held != nil }
        server.held?.resume()
        await controller.serverCheck?.value
        XCTAssertEqual(reported.count, 2)
        XCTAssertEqual(finding(in: reported.last)?.ok, true)
    }

    func testOnlyCheckMyselfTriesASignInThatJustFailedAgain() async {
        let controller = controller(server: server)
        await controller.runHealthCheck()
        await controller.serverCheck?.value
        controller.checkMyselfPressed()
        await controller.healthTask?.value
        await controller.serverCheck?.value
        XCTAssertEqual(server.asked, [false, true])
    }

    func testCheckMyselfSaysWhyTheServerIsOutOfReach() async {
        server.answer = .failure(CocoaError(.fileNoSuchFile))
        let controller = controller(server: server)
        controller.checkMyselfPressed()
        let said = await until {
            guard case .notice(CatWords.selfCheckCaption, let text, _, _)? = self.stage.bubble else { return false }
            return text.contains("I can't use your server right now")
        }
        XCTAssertTrue(said, "\(String(describing: stage.bubble))")
    }
}
