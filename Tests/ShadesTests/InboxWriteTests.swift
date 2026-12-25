@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class InboxWriteTests: XCTestCase {
    private let clock = Date(timeIntervalSince1970: 1_795_723_200)
    private let builder = Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder")
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var saves: [Inbox] = []

    override func setUp() async throws {
        backend = FakeBackend()
        stage = FakeStage(log: Log())
        saves = []
    }

    private func makeController(inbox: Inbox) -> AppController {
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [builder] in [builder] },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                inbox: inbox,
                saveInbox: { [unowned self] in self.saves.append($0) }
            ),
            stage: stage,
            now: { [clock] in clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func thread(_ id: String, run: String = "run-1", status: AgentStatus = .completed, folder: String = "/code/site") -> AgentThread {
        AgentThread(
            id: id,
            title: "Work \(id)",
            projectTitle: nil,
            status: status,
            model: "m",
            updatedAt: clock.addingTimeInterval(-7200),
            projectPath: folder,
            lastRunID: run,
            lastRunEndedAt: status.isActive ? nil : clock.addingTimeInterval(-7200),
            lastRunStartedAt: clock.addingTimeInterval(-7500)
        )
    }

    private func finishedWork(rows: Int) -> (inbox: Inbox, threads: [AgentThread]) {
        var inbox = Inbox(since: clock.addingTimeInterval(-3600))
        var threads: [AgentThread] = [thread("running", status: .running)]
        for index in 0..<rows {
            var filed = thread("t\(index)")
            filed.pullRequest = ThreadPullRequest(number: index + 1, state: "open")
            let report = index % 200 == 4 ? SortedReport(decision: "Merge number \(index)?") : SortedReport(shipped: "Number \(index) is live.")
            inbox.file(report, from: filed, startedBy: .you, at: clock.addingTimeInterval(-7000), id: { "row-\(index)" })
            switch index % 5 {
            case 0: filed.id = "another-\(index)"
            case 1: filed.settledAt = clock.addingTimeInterval(-3600)
            case 2: filed.pullRequest?.state = "merged"
            case 3: filed.pullRequest?.state = "closed"
            default: break
            }
            threads.append(filed)
        }
        return (inbox, threads)
    }

    func testUpdatesThatChangeNothingSaveAndDrawNothingHoweverManyRowsHaveEnded() {
        let (inbox, listed) = finishedWork(rows: 1_000)
        var threads = listed
        let controller = makeController(inbox: inbox)
        controller.threadsChanged(threads)
        XCTAssertEqual(controller.inbox.entries.count, 1_000)
        saves = []
        let drawn = stage.bubbles.count
        for update in 1...20 {
            threads[0].updatedAt = clock.addingTimeInterval(Double(update))
            controller.threadsChanged(threads)
        }
        XCTAssertEqual(saves.count, 0, "T3 sends several updates a second while agents work, and each save writes the whole inbox and its record")
        XCTAssertEqual(stage.bubbles.count, drawn, "and nothing's drawn again")
    }

    func testARowThatLeavesIsSavedOnce() throws {
        let (inbox, listed) = finishedWork(rows: 50)
        var threads = listed
        let controller = makeController(inbox: inbox)
        controller.threadsChanged(threads)
        saves = []
        let asking = try XCTUnwrap(threads.firstIndex { $0.id == "t4" })
        XCTAssertTrue(controller.inbox.needsYou("t4"))
        threads[asking].settledAt = clock
        for _ in 0..<10 { controller.threadsChanged(threads) }
        XCTAssertEqual(saves.count, 1)
        XCTAssertEqual(saves.last?.needsYou("t4"), false)
        XCTAssertEqual(saves.last?.record.visits.first { $0.threadID == "t4" }?.exit, .settled)
    }

    func testAThreadStartedForYouIsSavedAsItStarts() async {
        let controller = makeController(inbox: Inbox(since: .distantPast))
        controller.startFrontier(title: "Fix the login", text: "Fix the login", snapshot: nil, projectID: "project-builder", kitten: builder, youPicked: true)
        await controller.frontierTask?.value
        XCTAssertTrue(controller.inbox.wasStartedForYou("thread-1"))
        XCTAssertEqual(saves.last?.wasStartedForYou("thread-1"), true, "or a restart while it works forgets its report is yours")
    }

    func testARunItsLauncherHeardIsSavedAsReadThoughTheNextCouldntBeSorted() async {
        var working = thread("w", run: "run-2", folder: builder.folder)
        working.startedByAgent = true
        backend.origins["w"] = ThreadOrigin(title: "Work w", projectPath: builder.folder, startedBy: .thread("lead"))
        backend.said["w"] = [
            Exchange(id: "1", asker: .agent(threadID: "lead"), askedAt: clock.addingTimeInterval(-9000), ask: "Lay out the page.", opensRun: "run-1"),
            Exchange(id: "2", asker: .you, askedAt: clock.addingTimeInterval(-7500), ask: "Make it wider.", opensRun: "run-2"),
        ]
        backend.said["lead"] = [Exchange(id: "3", asker: .you, askedAt: clock.addingTimeInterval(-9900), ask: "Start the page.", opensRun: "lead-1")]
        let runs = [
            EndedRun(id: "run-1", report: "The page is laid out.", startedAt: clock.addingTimeInterval(-9000), endedAt: clock.addingTimeInterval(-7800)),
            EndedRun(id: "run-2", report: "It's wider now.", startedAt: clock.addingTimeInterval(-7500), endedAt: clock.addingTimeInterval(-7200)),
        ]
        backend.runs["w"] = runs
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "Not sorted.")] : nil }
        let controller = makeController(inbox: Inbox(since: .distantPast))
        controller.threadsChanged([working])
        let read = await until { controller.readers.isEmpty && self.backend.sent.contains { $0.prompt.text.hasPrefix("Below is the final report") } }
        XCTAssertTrue(read)
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.map(\.threadID), ["lead"], "its launcher heard the first run")
        XCTAssertTrue(controller.inbox.owes(working), "and the second is still to be sorted")
        XCTAssertEqual(saves.last?.unreadRuns(in: runs, before: working, at: clock), [], "or a restart tells its launcher again")
        XCTAssertEqual(saves.last?.passedUp, [:], "and what it passed up is over once you wrote to it")
    }

    func testTheCatStopsAskingForYouOnceAQuestionYouPutAwayIsAnsweredInT3() {
        var asking = thread("w", status: .waitingForAnswer)
        asking.pendingQuestion = AgentQuestion(id: "q", threadID: "w", threadTitle: "Work", text: "Which month?", askedAt: clock)
        let controller = makeController(inbox: Inbox(since: .distantPast))
        controller.threadsChanged([asking])
        controller.bubbleDismissed(byClick: false)
        XCTAssertNil(stage.bubble)
        XCTAssertEqual(stage.status, .attention)
        asking.pendingQuestion = nil
        asking.status = .running
        controller.threadsChanged([asking])
        XCTAssertEqual(stage.status, .none)
    }
}
