@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class CarryOnTests: XCTestCase {
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var clock = Date(timeIntervalSince1970: 1_795_723_200)
    private var savedLimit = ClaudeUsageLimit()
    private var savedInbox = Inbox(since: .distantPast)
    private let builder = Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder", usesInbox: true)
    private let own = ModelChoice(provider: "claudeAgent", model: "claude-sonnet-5-5", effort: "max")
    private var resetAt: Date { Date(timeIntervalSince1970: 1_795_723_200 + 3600) }

    override func setUp() async throws {
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder"]
        stage = FakeStage(log: Log())
        controller = launch()
    }

    private func launch() -> AppController {
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [unowned self] in [self.builder] },
                routerFolder: { "/shades/router" },
                inbox: savedInbox,
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                claudeLimit: savedLimit,
                saveClaudeLimit: { [unowned self] in self.savedLimit = $0 }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func thread(_ id: String = "w", run: Int, _ status: AgentStatus, on model: ModelChoice? = nil, stopped: Bool = false, in folder: String? = "/k/builder") -> AgentThread {
        let model = model ?? own
        if backend.origins[id] == nil { backend.origins[id] = ThreadOrigin(title: "Work", projectPath: folder, startedBy: .person) }
        return AgentThread(
            id: id,
            title: "Work",
            projectTitle: nil,
            status: status,
            model: model.model,
            updatedAt: clock,
            projectPath: folder,
            lastRunID: id == "w" ? "run-\(run)" : "\(id)-run-\(run)",
            lastRunEndedAt: status.isActive ? nil : clock,
            lastRunStartedAt: clock.addingTimeInterval(-30),
            provider: model.provider,
            effort: model.effort,
            stoppedByUsageLimit: stopped,
            usageLimitResetAt: stopped ? resetAt : nil
        )
    }

    private func stop(_ id: String = "w", run: Int = 1, in folder: String? = "/k/builder") async -> Bool {
        controller.threadsChanged([thread(id, run: run, .running, in: folder)])
        let stopped = thread(id, run: run, .failed, stopped: true, in: folder)
        controller.threadsChanged([stopped])
        return await controller.carriesOn(after: stopped)
    }

    private var started: [AgentPrompt] { backend.sent.filter { $0.mode == .start }.map(\.prompt) }

    func testAKittensTurnStoppedPartwayIsCarriedOnAtOnceInItsOwnThreadAndOnlyOnce() async {
        let carriedOn = await stop()
        XCTAssertTrue(carriedOn)
        for _ in 0..<3 { controller.threadsChanged([thread(run: 1, .failed, stopped: true)]) }
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])

        XCTAssertEqual(backend.carriedOn, [.init(threadID: "w", run: "run-1", model: .fallback)])
        XCTAssertTrue(started.isEmpty)
    }

    func testAHandOffStoppedPartwayKeepsItsThreadAndEverythingDoneInIt() async {
        controller.threadsChanged([])
        backend.replies = [[.text(delta: "I've opened the pull request."), .usageLimited(message: "Claude usage limit reached.", resetAt: resetAt)]]
        controller.startFrontier(title: "Ship it", text: "Ship it", snapshot: nil)
        await until { self.controller.claudeLimit.resetAt != nil }
        let carriedOn = await stop("thread-1", in: nil)

        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["thread-1"])
        XCTAssertEqual(started.count, 1, "the work was started over, which opens the pull request twice")
        XCTAssertEqual(backend.archived, [], "its thread holds what it already did")
    }

    func testAThreadYouReplyToAndOneAScheduleWakesWithClaudeOutAreCarriedOnToo() async {
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback), thread("idle", run: 5, .completed)])
        controller.messagesAction(.send("And the tests?", to: .thread(id: "idle", title: "Work"), shownIn: .of(builder)))
        await until { self.backend.sent.contains { $0.mode == .forward && $0.threadID == "idle" } }
        let carriedOn = await stop("idle", run: 6)

        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.run), ["run-1", "idle-run-6"])
    }

    func testItsNextTurnAfterTheResetIsOnTheModelItHad() async {
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        XCTAssertEqual(backend.switched, [:], "T3 ends a turn that's going when its thread changes model")

        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": own])
        controller.threadsChanged([thread(run: 2, .completed)])
        XCTAssertEqual(savedLimit.moves, [:])
    }

    func testAThreadWaitingOnItsPullRequestIsBackBeforeThatWakesIt() async {
        _ = await stop()
        clock = resetAt.addingTimeInterval(1)
        var waiting = thread(run: 2, .running, on: .fallback)
        waiting.turnEnded = true
        controller.threadsChanged([waiting])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": own])
    }

    func testAThreadMovedBeforeARestartIsBackAfterTheResetAndSoIsOneT3NoLongerLists() async {
        _ = await stop()
        controller = launch()
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": own])

        clock = resetAt.addingTimeInterval(-60)
        controller = launch()
        _ = await stop("settled")
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([])
        await until { self.backend.switched["settled"] != nil && self.savedLimit.moves["settled"] == nil }
        XCTAssertEqual(backend.switched["settled"], own)
    }

    func testAModelYouPickYourselfWhileClaudesOutStays() async {
        _ = await stop()
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .completed, on: ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "low"))])
        XCTAssertEqual(savedLimit.moves, [:])
        XCTAssertEqual(backend.switched, [:])
    }

    func testOnlyAKittensWorkAndWhatYouHandedTheCatMoves() async {
        let yours = await stop("yours", in: "/code/mine")
        XCTAssertFalse(yours, "a thread you started in T3, in a project of your own, is on the model you picked")

        backend.origins["launched"] = ThreadOrigin(title: "Work", projectPath: "/code/mine", startedBy: .thread("w"))
        backend.origins["w"] = ThreadOrigin(title: "Work", projectPath: "/k/builder", startedBy: .person)
        let launched = await stop("launched", in: "/code/mine")
        XCTAssertTrue(launched, "a kitten started it")
    }

    func testASettledThreadAndOneWhoseLimitIsOverStayPut() async {
        var settled = thread("settled", run: 1, .failed, stopped: true)
        settled.settledAt = clock
        controller.threadsChanged([settled])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread("late", run: 1, .failed, stopped: true)])
        XCTAssertTrue(controller.carryOns.isEmpty)
    }

    func testCarriedOnWorkReachesTheInboxOnceWhenItsDoneAndNeverAsAFailure() async {
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "SHIPPED: The build works.")] : nil }
        backend.runReports = ["run-1": "Error: Claude usage limit reached.", "run-2": "The build works."]
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        let last = thread(run: 2, .completed, on: .fallback)
        controller.threadsChanged([last])
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty }

        XCTAssertEqual(controller.inbox.entries.map(\.text), ["The build works."])
    }

    func testWhatCarriedOnWorkAsksYouForBecomesOneCardAndOneReportHoweverOftenTheListIsRead() async {
        let asks = "Ready.\n\n```shades-request\n{\"ask\": \"Merge #1.\"}\n```"
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "NOTE: Ready.")] : nil }
        backend.runReports = ["run-1": "Error: Claude usage limit reached.\n\n\(asks)", "run-2": asks]
        backend.runs["w"] = []
        _ = await stop()
        for _ in 0..<2 { controller.threadsChanged([thread(run: 1, .failed, stopped: true)]) }
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        backend.runs["w"] = [EndedRun(id: "run-2", report: asks, endedAt: clock)]
        let last = thread(run: 2, .completed, on: .fallback)
        for _ in 0..<2 { controller.threadsChanged([last]) }
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty && self.controller.inbox.entries.contains { $0.ask != nil } }
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([last])
        controller.threadsChanged([thread(run: 2, .completed)])
        for task in controller.changeFiling.values { await task.value }

        XCTAssertEqual(controller.inbox.entries.compactMap(\.ask?.ask), ["Merge #1."])
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask == nil }.map(\.text), ["Ready."])
    }

    func testWorkT3WontCarryOnIsReportedAsStoppedAndNotAskedForAgain() async {
        backend.refusesCarryOns = true
        backend.runReports = ["run-1": "Error: Claude usage limit reached."]
        let carriedOn = await stop()
        XCTAssertFalse(carriedOn)
        await until { !self.controller.inbox.entries.isEmpty }
        controller.threadsChanged([thread(run: 1, .failed, stopped: true)])

        XCTAssertEqual(controller.inbox.entries.count, 1)
        XCTAssertEqual(backend.carriedOn.count, 1)
        XCTAssertEqual(savedLimit.moves, [:])
    }

    func testLosingT3PartwayAsksAgainAndForgetsNothing() async {
        backend.carryOnError = URLError(.networkConnectionLost)
        _ = await stop()
        XCTAssertNotNil(savedLimit.moves["w"], "T3 may have taken it before the connection went, and then it still has to come back")
        backend.carryOnError = nil
        let stopped = thread(run: 1, .failed, stopped: true)
        controller.threadsChanged([stopped])
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.run), ["run-1", "run-1"])
    }

    func testCarryingItOnNeverAnswersWhatItAskedYouEvenWhenT3sAnswerIsLost() async {
        backend.carryOnError = URLError(.networkConnectionLost)
        let asked = thread(run: 1, .completed)
        controller.threadsChanged([asked])
        controller.inbox.flag("Which colour?", from: asked, startedBy: .you, at: clock, id: "row")
        clock = clock.addingTimeInterval(60)
        _ = await stop(run: 2)
        clock = clock.addingTimeInterval(1)
        var carried = thread(run: 3, .running, on: .fallback)
        carried.lastWordsFromYouAt = clock
        carried.lastMessageAt = clock
        carried.lastRunStartedAt = clock
        controller.threadsChanged([carried])
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == "row" && $0.needsYou }, "The Kitty Litter's own note counted as your answer")
    }
}
