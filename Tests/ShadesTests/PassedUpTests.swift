import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class PassedUpTests: XCTestCase {
    private var backend: FakeBackend!
    private var controller: AppController!
    private var savedInbox: Inbox?
    private var health: [HealthFinding] = []
    private var notified: [NeedsYouAlert] = []
    private var sorts: [String: String] = [:]
    private var verdict: String? = "LEFT"
    private var listed: [String: AgentThread] = [:]
    private var clock = Date(timeIntervalSince1970: 1_795_000_000)
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", seesScreen: false)
    private let question = "Two ways to lay out the book. Choose A or B?"
    private let asks = "DECISION: Lay out the book with A or B?"

    override func setUp() async throws {
        backend = FakeBackend()
        backend.replyTo = { [unowned self] prompt in
            if prompt.text.hasPrefix("An AI coding agent ended its turn with something that waits") { return [.finished(fullText: self.verdict ?? "")] }
            guard prompt.text.hasPrefix("Below is the final report") else { return nil }
            return [.finished(fullText: self.sorts.first { prompt.text.contains($0.key) }?.value ?? "NOTE: Nothing new.")]
        }
        sorts = [question: asks]
        backend.origins = [
            "worker": launched(by: "coordinator"), "coordinator": launched(by: "retired"), "retired": launched(by: "yours"),
            "yours": ThreadOrigin(title: "Look into a photo book", projectPath: nil, startedBy: .person),
        ]
        var inbox = Inbox(since: .distantPast)
        for id in ["yours", "retired", "coordinator", "worker"] {
            listed[id] = thread(id, run: 1)
            backend.runs[id] = [EndedRun(id: "\(id)-1", report: "Started.", endedAt: clock)]
            inbox.skip(thread(id, run: 1))
        }
        controller = makeController(inbox: inbox)
        show()
        await settle()
        backend.said["coordinator"] = [Exchange(id: "launch", asker: .agent(threadID: "retired"), askedAt: clock, ask: "Coordinate the book.", opensRun: "coordinator-1")]
        backend.said["retired"] = [Exchange(id: "launch", asker: .agent(threadID: "yours"), askedAt: clock, ask: "Plan the book.", opensRun: "retired-1")]
        backend.said["yours"] = [Exchange(id: "yours", asker: .you, askedAt: clock, ask: "Look into a photo book.", opensRun: "yours-1")]
        clock = clock.addingTimeInterval(3600)
    }

    private func launched(by id: String) -> ThreadOrigin {
        ThreadOrigin(title: "Clawde: Work", projectPath: "/k/clawde", startedBy: .thread(id))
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
                kittens: { [clawde] in [clawde] },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                reportHealth: { [unowned self] findings, _ in self.health = findings },
                inbox: inbox,
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) }
            ),
            stage: FakeStage(log: Log()),
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func thread(_ id: String, run: Int, _ status: AgentStatus = .completed) -> AgentThread {
        AgentThread(
            id: id, title: id == "yours" ? "Look into a photo book" : "Clawde: \(id)", projectTitle: nil, status: status, model: "m", updatedAt: clock,
            projectPath: id == "yours" ? nil : clawde.folder, lastRunID: "\(id)-\(run)", lastRunEndedAt: status == .completed ? clock : nil,
            startedByAgent: id != "yours", lastRunStartedAt: clock.addingTimeInterval(-10)
        )
    }

    private func show() { controller.threadsChanged(listed.values.sorted { $0.id < $1.id }) }

    private func settle() async {
        for _ in 0..<4 {
            await until(seconds: 2) { self.controller.readers.isEmpty && self.controller.judging.isEmpty }
            for task in controller.changeFiling.values { await task.value }
        }
    }

    private enum Opener { case you(String), agent(String), note(of: String) }

    private func turn(_ id: String, run: Int, openedBy opener: Opener, says report: String?) async {
        clock = clock.addingTimeInterval(60)
        let asked = clock.addingTimeInterval(-5)
        let exchange = switch opener {
        case .you(let words): Exchange(id: "\(id)-\(run)", asker: .you, askedAt: asked, ask: words, reply: report, opensRun: "\(id)-\(run)")
        case .agent(let from): Exchange(id: "\(id)-\(run)", asker: .agent(threadID: from), askedAt: asked, ask: "Done.", reply: report, opensRun: "\(id)-\(run)")
        case .note(let from): Exchange(id: "\(id)-\(run)", asker: .you, askedAt: asked, reply: report, passesOnReportOf: from, opensRun: "\(id)-\(run)")
        }
        listed[id] = thread(id, run: run, .running)
        show()
        backend.said[id, default: []].append(exchange)
        backend.runs[id, default: []].append(EndedRun(id: "\(id)-\(run)", report: report, startedAt: asked, endedAt: clock))
        listed[id] = thread(id, run: run)
        show()
        await settle()
    }

    private var waiting: [InboxEntry] { controller.inboxEntries.filter(\.needsYou) }
    private var told: [String?] { backend.sent.filter { $0.mode == .forward && $0.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this") }.map(\.threadID) }
    private var verdictsAsked: Int { backend.sent.filter { $0.prompt.text.hasPrefix("An AI coding agent ended") }.count }

    func testACoordinatorsQuestionReachesYouOnceWhenItsLauncherIsDoneWithIt() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        XCTAssertEqual(told, ["retired"], "its launcher hears first")
        XCTAssertEqual(waiting, [], "and gets its turn before you're asked")

        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted. That's the coordinator's now.")
        XCTAssertEqual(waiting.map(\.text), ["Lay out the book with A or B?"])
        XCTAssertEqual(waiting.map(\.threadID), ["coordinator"], "in the thread that needs the answer")

        await turn("yours", run: 2, openedBy: .note(of: "retired"), says: "Noted.")
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(notified.filter { $0.kind == .decision }.count, 1)

        let toldBefore = told
        sorts["A, B or C"] = "DECISION: Lay out the book with A, B or C?"
        await turn("coordinator", run: 3, openedBy: .agent("worker"), says: "A worker found C. Choose A, B or C?")
        XCTAssertEqual(waiting.map(\.text), ["Lay out the book with A, B or C?"], "its next turn updates the row")
        XCTAssertEqual(told, toldBefore, "and stops waking a launcher that's done with it")
        XCTAssertEqual(notified.filter { $0.kind == .decision }.count, 1)
    }

    func testALauncherThatDealsWithItKeepsItFromYou() async {
        verdict = "HANDLED"
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Went with A and told everyone.")
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(controller.inbox.passedUp["coordinator"], nil)
    }

    func testAReportThatNeedsNothingFromYouIsNeverPutToYouWhateverItsLauncherDoes() async {
        for (run, report) in ["Merge PR #3 yourself.", "Decide later whether to fix the two holes.", "Run git merge --ff-only in your checkout."].enumerated() {
            await turn("coordinator", run: run + 2, openedBy: .agent("worker"), says: report)
            await turn("retired", run: run + 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        }
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(verdictsAsked, 0, "only a question that's yours is worth asking about")
    }

    func testAQuestionItsLauncherAsksYouItselfComesOnceFromTheLauncher() async {
        backend.said["retired"]?.append(Exchange(id: "took over", asker: .you, askedAt: clock, ask: "Keep me posted.", opensRun: "retired-1b"))
        verdict = "PASSED"
        sorts["The coordinator asks"] = "DECISION: A or B for the book?"
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "The coordinator asks whether to use A or B. Which?")
        XCTAssertEqual(waiting.map(\.threadID), ["retired"])
    }

    func testAQuestionPutToTheNextLauncherUpWaitsForThatOne() async {
        verdict = "PASSED"
        sorts["The coordinator asks"] = "DECISION: A or B for the book?"
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "The coordinator asks whether to use A or B. Which?")
        XCTAssertEqual(waiting, [], "it's waiting on another thread, not on you")
        XCTAssertEqual(told, ["retired", "yours"])

        await turn("yours", run: 2, openedBy: .note(of: "retired"), says: "A or B? Over to you.")
        XCTAssertEqual(waiting.map(\.threadID), ["retired"], "a thread no kitten owns can't ask you here, so the last one that can does")
    }

    func testAnAnswerFromItsLauncherTakesTheRowAway() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        XCTAssertEqual(waiting.count, 1)
        await turn("coordinator", run: 3, openedBy: .agent("retired"), says: "A it is. Starting.")
        XCTAssertEqual(waiting, [], "someone else answered it, and it no longer asks")
        XCTAssertEqual(controller.inbox.record.visits.map(\.exit), [.reportDidntAsk])
    }

    func testARestartBeforeTheLaunchersTurnDoesntLoseTheQuestion() async throws {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        controller = makeController(inbox: try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(try XCTUnwrap(savedInbox))))
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        XCTAssertEqual(waiting.map(\.threadID), ["coordinator"])
    }

    func testALauncherThatNeverGetsItsTurnDoesntHoldTheQuestionForever() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        clock = clock.addingTimeInterval(AppController.lateAfter + 1)
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["coordinator"])
    }

    func testAnArchivedLauncherDoesntHoldTheQuestionForever() async {
        listed["retired"] = nil
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        XCTAssertEqual(waiting, [])
        clock = clock.addingTimeInterval(AppController.lateAfter + 1)
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["coordinator"])
    }

    func testAQuestionThatSettledBeforeItsLauncherWasDoneIsGone() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        clock = clock.addingTimeInterval(1)
        listed["coordinator"]?.settledAt = clock
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        XCTAssertEqual(waiting, [])
    }

    func testAQuestionItsNextTurnDoesntRepeatIsStillYours() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("coordinator", run: 3, openedBy: .agent("worker"), says: "Another worker is done.")
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        XCTAssertEqual(waiting.map(\.text), ["Lay out the book with A or B?"], "its launcher had taken up neither")
    }

    func testCheckMyselfNamesAThreadWhoseQuestionItCouldntSort() async throws {
        sorts[question] = "Sorry, I can't."
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        await turn("retired", run: 2, openedBy: .note(of: "coordinator"), says: "Noted.")
        XCTAssertEqual(waiting, [])
        clock = clock.addingTimeInterval(AppController.lateAfter + 1)
        sorts[question] = asks
        await controller.sweepForMissedAsks()
        XCTAssertTrue(try XCTUnwrap(health.first { $0.check == HealthCheck.asks }?.problem).contains("“Clawde: coordinator”"))
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["coordinator"], "and it tries again")
        await controller.sweepForMissedAsks()
        XCTAssertEqual(health.first { $0.check == HealthCheck.asks }?.ok, true)
    }

    func testAQuestionJustBeforeAQuickNextTurnIsReadWithIt() async {
        controller.reportDelay = 0.1
        backend.said["yours-too"] = [Exchange(id: "a", asker: .you, askedAt: clock, ask: "Make the book.", opensRun: "yours-too-1")]
        backend.origins["helper"] = launched(by: "yours-too")
        var mine = thread("yours-too", run: 1, .running)
        mine.startedByAgent = false
        listed["yours-too"] = mine
        show()
        backend.said["yours-too"]?.append(Exchange(id: "b", asker: .agent(threadID: "helper"), askedAt: clock, ask: "Done.", opensRun: "yours-too-2"))
        backend.runs["yours-too"] = [
            EndedRun(id: "yours-too-1", report: question, endedAt: clock),
            EndedRun(id: "yours-too-2", report: "Noted, the helper is done.", endedAt: clock),
        ]
        mine = thread("yours-too", run: 2)
        mine.startedByAgent = false
        listed["yours-too"] = mine
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["yours-too"])
    }

    func testEachTurnsReportGoesToWhoeverStartedIt() async {
        backend.origins["asking"] = ThreadOrigin(title: "Steve: Asking", projectPath: "/k/steve", startedBy: .person)
        backend.said["yours-too"] = [
            Exchange(id: "a", asker: .you, askedAt: clock, ask: "Make the book.", opensRun: "yours-too-1"),
            Exchange(id: "b", asker: .agent(threadID: "asking"), askedAt: clock.addingTimeInterval(1), ask: "Which branch?", opensRun: "yours-too-2"),
        ]
        backend.runs["yours-too"] = [
            EndedRun(id: "yours-too-1", report: question, startedAt: clock.addingTimeInterval(-30), endedAt: clock),
            EndedRun(id: "yours-too-2", report: "It's on main.", startedAt: clock, endedAt: clock),
        ]
        var mine = thread("yours-too", run: 2)
        mine.startedByAgent = false
        listed["yours-too"] = mine
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.text), ["Lay out the book with A or B?"])
        let note = backend.sent.last { $0.threadID == "asking" }?.prompt.text
        XCTAssertTrue(note?.contains("It's on main.") == true)
        XCTAssertFalse(note?.contains("Choose A or B") == true, "what it said to you isn't passed on")
    }

    func testAQuietKittensQuestionFromWhileTheAppWasDownReachesYou() async throws {
        controller.keepInbox()
        let before = try XCTUnwrap(savedInbox)
        clock = clock.addingTimeInterval(60)
        var mine = thread("yours-too", run: 1)
        mine.startedByAgent = false
        listed["yours-too"] = mine
        backend.runs["yours-too"] = [EndedRun(id: "yours-too-1", report: question, endedAt: clock)]
        controller = makeController(inbox: before)
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["yours-too"])
    }

    func testAQuestionTheSorterCouldntReadIsSortedAgainLater() async {
        sorts[question] = "Sorry, I can't."
        await turn("yours-too", run: 1, openedBy: .you("Make the book."), says: question)
        XCTAssertEqual(waiting, [])
        let tries = backend.sent.count
        show()
        await settle()
        XCTAssertEqual(backend.sent.count, tries, "not on every list")
        sorts[question] = asks
        clock = clock.addingTimeInterval(601)
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["yours-too"])
    }

    func testAQuietKittensReportThatCantBeReadIsPassedOnOnceItCan() async {
        backend.readFails = true
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: "Part one is done.")
        XCTAssertEqual(told, [], "it can't say there was no report")
        backend.readFails = false
        show()
        await settle()
        XCTAssertEqual(told, ["retired"])
    }

    func testABusyLauncherIsntCalledAMissedQuestion() async {
        await turn("coordinator", run: 2, openedBy: .agent("worker"), says: question)
        clock = clock.addingTimeInterval(AppController.lateAfter + 1)
        listed["retired"] = thread("retired", run: 2, .running)
        show()
        await settle()
        await controller.sweepForMissedAsks()
        XCTAssertEqual(controller.missedAsks, MissedAsks())
        XCTAssertEqual(waiting, [])
    }

    private enum Event: String, CaseIterable {
        case asks = "the coordinator asks"
        case reports = "the coordinator reports something else"
        case notes = "its launcher takes note"
        case deals = "its launcher deals with it"
        case answers = "its launcher writes back"
        case you = "you write to the coordinator"
        case restart = "the app restarts"
    }

    private struct Expected {
        var row = false
        var open = false
        var launcherToHear = false
        var yours = false

        mutating func after(_ event: Event) -> Bool {
            switch event {
            case .asks:
                if row || yours { row = true } else { (open, launcherToHear) = (true, true) }
            case .reports:
                if !row, !yours { launcherToHear = true }
            case .notes, .deals:
                guard launcherToHear else { return false }
                if open, event == .notes { row = true }
                (open, launcherToHear) = (false, false)
            case .answers:
                (row, open, launcherToHear) = (false, false, false)
            case .you:
                (row, open, launcherToHear, yours) = (false, false, false, true)
            case .restart:
                break
            }
            return true
        }
    }

    func testInEveryOrderAQuestionNobodyTookUpIsWaitingOnYouOnceAndNoOtherIs() async throws {
        var paths: [[Event]] = [[]]
        var checked = 0
        for _ in 0..<4 {
            paths = paths.flatMap { path in Event.allCases.map { path + [$0] } }.filter { path in
                var expected = Expected()
                return path.allSatisfy { expected.after($0) } && path.filter { $0 == .restart }.count < 2
            }
        }
        for path in paths where path.contains(.asks) {
            try await setUp()
            var expected = Expected()
            var runs = ["coordinator": 1, "retired": 1]
            func next(_ id: String) -> Int { runs[id]! += 1; return runs[id]! }
            for event in path {
                _ = expected.after(event)
                clock = clock.addingTimeInterval(60)
                switch event {
                case .asks: await turn("coordinator", run: next("coordinator"), openedBy: .agent("worker"), says: question)
                case .reports: await turn("coordinator", run: next("coordinator"), openedBy: .agent("worker"), says: "A worker is done.")
                case .notes, .deals:
                    verdict = event == .notes ? "LEFT" : "HANDLED"
                    await turn("retired", run: next("retired"), openedBy: .note(of: "coordinator"), says: "Read it.")
                case .answers: await turn("coordinator", run: next("coordinator"), openedBy: .agent("retired"), says: "Going with A.")
                case .you:
                    listed["coordinator"]?.lastWordsFromYouAt = clock
                    show()
                    await turn("coordinator", run: next("coordinator"), openedBy: .you("Use A."), says: "Going with A.")
                case .restart:
                    controller.keepInbox()
                    controller = makeController(inbox: try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(try XCTUnwrap(savedInbox))))
                    show()
                    await settle()
                }
                guard waiting.map(\.threadID) == (expected.row ? ["coordinator"] : []) else {
                    return XCTFail("\(path.map(\.rawValue).joined(separator: ", ")): after \(event.rawValue), \(waiting.count) rows wait on you and \(expected.row ? 1 : 0) should")
                }
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testWhenTheSummaryModelIsOutYourFrontDoorModelReadsTheReportInstead() async throws {
        let answers = try XCTUnwrap(backend.replyTo)
        backend.replyTo = { $0.model == Settings().summaryModel ? [.failed(message: "429 Too Many Requests")] : answers($0) }
        await turn("yours-too", run: 1, openedBy: .you("Make the book."), says: question)
        XCTAssertEqual(waiting.map(\.threadID), ["yours-too"])
        let read = try XCTUnwrap(backend.sent.last { $0.prompt.text.hasPrefix("Below is the final report") })
        XCTAssertEqual(read.prompt.model, Settings().summaryStandIn)
        XCTAssertEqual(read.prompt.projectID, "project-router", "where nothing but searching the web works")
    }

    func testARunThatEndsWhileTheOneBeforeCantBeReadIsReadWithNoNewListToSaySo() async {
        backend.readFails = true
        backend.whileReadingAReport = { [unowned self] in
            self.listed["coordinator"] = self.thread("coordinator", run: 3)
            self.show()
            self.backend.whileReadingAReport = { [unowned self] in self.backend.readFails = false }
        }
        backend.runs["coordinator"]?.append(EndedRun(id: "coordinator-2", report: "Part one is done.", endedAt: clock))
        backend.runs["coordinator"]?.append(EndedRun(id: "coordinator-3", report: "Part two is done.", endedAt: clock))
        listed["coordinator"] = thread("coordinator", run: 2)
        show()
        await until { !self.told.isEmpty }
        XCTAssertEqual(told, ["retired"])
        XCTAssertTrue(backend.sent.last { $0.threadID == "retired" }?.prompt.text.contains("Part one is done.\n\nPart two is done.") == true)
    }
}
