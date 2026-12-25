import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class RequestFilingTests: XCTestCase {
    private var backend: FakeBackend!
    private var controller: AppController!
    private var savedInbox: Inbox?
    private var health: [HealthFinding] = []
    private var kittens: [Kitten] = []
    private let clock = Date(timeIntervalSince1970: 1_795_000_000)
    private let quiet = Kitten(name: "Steve", role: "The website", covers: "", folder: "/k/steve")
    private let filing = Kitten(name: "Quinn", role: "Tidying", covers: "", folder: "/k/quinn", usesInbox: true)

    override func setUp() async throws {
        backend = FakeBackend()
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "NOTE: Noted.")] : nil }
        backend.origins["w"] = ThreadOrigin(title: "Steve: Work", projectPath: "/k/steve", startedBy: .thread("lead"))
        kittens = [quiet, filing]
        controller = makeController(inbox: Inbox(since: .distantPast))
    }

    private func makeController(inbox: Inbox, lastRan: Date = .distantPast) -> AppController {
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                reportHealth: { [unowned self] findings, _ in self.health = findings },
                inbox: inbox,
                lastRan: lastRan,
                saveInbox: { [unowned self] in self.savedInbox = $0 }
            ),
            stage: FakeStage(log: Log()),
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func thread(_ id: String = "w", of kitten: Kitten, run: Int, _ status: AgentStatus, launched: Bool = false) -> AgentThread {
        AgentThread(
            id: id, title: "\(kitten.name): Work", projectTitle: nil, status: status, model: "m", updatedAt: clock, projectPath: kitten.folder,
            lastRunID: "run-\(run)", lastRunEndedAt: status == .completed ? clock : nil, startedByAgent: launched,
            lastRunStartedAt: status == .starting ? nil : clock.addingTimeInterval(TimeInterval(run))
        )
    }

    private func ended(_ run: Int, _ report: String?) -> EndedRun {
        EndedRun(id: "run-\(run)", report: report, endedAt: clock.addingTimeInterval(TimeInterval(run)))
    }

    private func asking(_ asks: String...) -> String {
        "Ready.\n\n" + asks.map { "```shades-request\n{\"ask\": \"\($0)\"}\n```" }.joined(separator: "\n\n")
    }

    private func withdrawing(_ ask: String) -> String { "Never mind.\n\n```shades-request\n{\"withdraw\": \"\(ask)\"}\n```" }

    private var cards: [String] { controller.inbox.entries.compactMap(\.ask?.ask).sorted() }

    private func settle() async {
        for _ in 0..<5 {
            await until(seconds: 1) { self.controller.filing.isEmpty }
            await controller.reportTask?.value
            for task in controller.changeFiling.values { await task.value }
        }
    }

    func testThreeCardsAreFiledWhenTheNextRunIsOverBeforeTheyAreRead() async {
        for kitten in [quiet, filing] {
            controller = makeController(inbox: Inbox(since: .distantPast))
            controller.reportDelay = 0.05
            backend.runs["w"] = []
            controller.threadsChanged([thread(of: kitten, run: 20, .running, launched: true)])
            backend.runs["w"] = [ended(20, asking("Merge #1.", "Merge #2.", "Merge #3."))]
            controller.threadsChanged([thread(of: kitten, run: 20, .completed, launched: true)])
            controller.threadsChanged([thread(of: kitten, run: 21, .running, launched: true)])
            backend.runs["w"]?.append(ended(21, "Nothing new."))
            controller.threadsChanged([thread(of: kitten, run: 21, .completed, launched: true)])
            await until { self.cards.count == 3 }
            XCTAssertEqual(cards, ["Merge #1.", "Merge #2.", "Merge #3."], "a kitten \(kitten.usesInbox ? "with" : "without") an inbox")
        }
    }

    func testACardIsFiledWhileTheRunThatWasQueuedBehindItGoesOn() async {
        for kitten in [quiet, filing] {
            controller = makeController(inbox: Inbox(since: .distantPast))
            backend.runs["w"] = []
            controller.threadsChanged([thread(of: kitten, run: 1, .running)])
            controller.threadsChanged([thread(of: kitten, run: 2, .starting)])
            await settle()
            backend.runs["w"] = [ended(1, asking("Merge #1."))]
            controller.threadsChanged([thread(of: kitten, run: 2, .running)])
            await until { !self.cards.isEmpty }
            XCTAssertEqual(cards, ["Merge #1."], "T3 never lists a run as ended once another is queued behind it")
        }
    }

    func testACardIsFiledWhileSeveralMessagesAreStillQueued() async {
        backend.runs["w"] = []
        var busy = thread(of: quiet, run: 3, .starting)
        busy.activeRunID = "run-1"
        controller.threadsChanged([busy])
        await settle()
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        busy.activeRunID = "run-2"
        controller.threadsChanged([busy])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."], "T3 goes on naming the last of them, so only the active run says one ended")
    }

    func testARunsCardComesOnceEvenAfterYouAllowedIt() async throws {
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await until { !self.cards.isEmpty }
        controller.inboxAction(.allow(controller.card(try XCTUnwrap(controller.inbox.entries.first).id)))
        await controller.forwardTask?.value

        controller.threadsChanged([thread(of: quiet, run: 2, .running)])
        await settle()
        backend.runs["w"]?.append(ended(2, "Merged."))
        controller.threadsChanged([thread(of: quiet, run: 2, .completed)])
        await settle()
        XCTAssertEqual(cards, [])

        backend.runs["w"]?.append(ended(3, asking("Merge #1.")))
        controller.threadsChanged([thread(of: quiet, run: 3, .completed)])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."], "a later run asking again is a new card")
    }

    func testARunThatEndedWhileTheAppWasDownGetsItsCard() async throws {
        controller.threadsChanged([thread(of: quiet, run: 1, .running)])
        await settle()
        controller.keepInbox()
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        controller = makeController(inbox: try XCTUnwrap(savedInbox))
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."])

        controller = makeController(inbox: try XCTUnwrap(savedInbox))
        controller.inboxAction(.ignore(controller.card(try XCTUnwrap(controller.inbox.entries.first).id)))
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await settle()
        XCTAssertEqual(cards, [], "and a restart doesn't file it again")
    }

    func testAThreadThatCouldntBeReadIsReadAgainAndAKittenMissingForAMomentLosesNothing() async {
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        backend.readFails = true
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await settle()
        XCTAssertEqual(cards, [])
        backend.readFails = false
        kittens = []
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await settle()
        XCTAssertEqual(cards, [])
        kittens = [quiet]
        controller.notForInboxSince = .distantPast
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."])
    }

    func testACardItsNextRunTookBackBeforeItWasReadNeverShows() async {
        controller.reportDelay = 0.05
        backend.runs["w"] = [ended(1, asking("Merge #1.", "Merge #2.")), ended(2, withdrawing("Merge #1."))]
        controller.threadsChanged([thread(of: quiet, run: 2, .completed)])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #2."])
    }

    func testTheFirstLaunchWithThisBringsNoOldCardBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("inbox.json")
        try Data(#"{"entries":[],"handled":{},"since":0}"#.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: clock], ofItemAtPath: file.path)

        let inbox = Inbox.load(from: file, now: clock.addingTimeInterval(60))
        let before = EndedRun(id: "old", report: asking("Merge #1."), endedAt: clock.addingTimeInterval(-1))
        let during = EndedRun(id: "new", report: asking("Merge #2."), endedAt: clock.addingTimeInterval(1))
        XCTAssertEqual(inbox.missingRequests(in: [before, during], at: clock.addingTimeInterval(60)).map(\.id), ["new"], "one that ended while the app was being replaced still comes")

        try inbox.save(to: file)
        XCTAssertEqual(Inbox.load(from: file, now: clock.addingTimeInterval(9000)).missingRequests(in: [before, during], at: clock.addingTimeInterval(9000)).map(\.id), ["new"], "and it stays that way")
    }

    func testCheckMyselfNamesAThreadWhoseCardNeverCameAndGoesBackForIt() async throws {
        backend.runs["w"] = []
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await settle()
        backend.runs["w"] = [EndedRun(id: "run-1", report: asking("Merge #1."), endedAt: clock.addingTimeInterval(-3600))]
        XCTAssertEqual(cards, [], "nothing tells the app to look again")

        await controller.sweepForMissedAsks()
        let finding = try XCTUnwrap(health.first { $0.check == HealthCheck.asks })
        XCTAssertFalse(finding.ok)
        XCTAssertEqual(finding.problem, "“Steve: Work” asked you for something, and I never showed you.")
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."])

        await controller.sweepForMissedAsks()
        XCTAssertEqual(health.first { $0.check == HealthCheck.asks }?.ok, true, "once it has its card, the check is happy again")
    }

    func testACardStillBeingLookedIntoIsntCalledMissed() async {
        backend.runs["w"] = []
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await settle()
        backend.runs["w"] = [EndedRun(id: "run-1", report: asking("Merge #1."), endedAt: clock.addingTimeInterval(-60))]
        await controller.sweepForMissedAsks()
        XCTAssertEqual(controller.missedAsks, MissedAsks())
    }

    func testACardComesEvenIfT3NeverFindsTheFolderItsLookedIntoIn() async {
        controller.reviewTimeout = 0.05
        backend.neverAnswers = true
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        controller.threadsChanged([thread(of: quiet, run: 1, .completed)])
        await until { !self.cards.isEmpty }
        XCTAssertEqual(cards, ["Merge #1."])
    }

    func testACopyTryingAFlowOutLeavesRealKittensRequestsAlone() async {
        controller = makeController(inbox: Inbox(since: .distantFuture))
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        controller.threadsChanged([thread(of: quiet, run: 2, .running)])
        controller.threadsChanged([thread(of: quiet, run: 2, .completed)])
        await settle()
        XCTAssertEqual(cards, [])
        XCTAssertEqual(controller.looks.count, 0)
    }

    func testACardDoesntWaitBehindTheLookAtItsRunsStart() async {
        controller.reportDelay = 1
        backend.runs = ["w": [], "alone": [ended(1, asking("Merge #2."))]]
        controller.threadsChanged([thread(of: quiet, run: 1, .running)])
        backend.runs["w"] = [ended(1, asking("Merge #1."))]
        controller.threadsChanged([thread(of: quiet, run: 1, .completed), thread("alone", of: quiet, run: 1, .completed)])
        await until { self.cards.contains("Merge #2.") }
        let together = await until(seconds: 0.5) { self.cards.contains("Merge #1.") }
        XCTAssertTrue(together, "a thread looked at when its run started is as quick as one that wasn't")
    }

    func testALaunchOnlyReadsThreadsThatChangedSinceTheAppLastRan() async {
        controller = makeController(inbox: Inbox(since: .distantPast), lastRan: clock)
        var old = thread("old", of: quiet, run: 1, .completed)
        old.lastRunEndedAt = clock.addingTimeInterval(-7200)
        controller.threadsChanged([old, thread("new", of: quiet, run: 1, .completed), thread("busy", of: quiet, run: 1, .running)])
        XCTAssertEqual(Set(controller.looks.keys), ["new", "busy"])
    }
}
