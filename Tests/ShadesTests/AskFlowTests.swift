import Foundation
@testable import Shades
import ShadesCore
import ShadesT3
import TestSupport
import XCTest

@MainActor
final class AskFlowTests: XCTestCase {
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var kittens: [Kitten] = []
    private var savedInbox: Inbox?
    private var notified: [NeedsYouAlert] = []
    private var clock = Date(timeIntervalSince1970: 100_000)
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
    private let quinn = Kitten(name: "Quinn", role: "The rules", covers: "", folder: "/k/quinn", seesScreen: false, usesInbox: true)
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private var sorted = "DECISION: Merge pull request #12? Its tests pass."
    private var reading = "ASK: Merge pull request #12 in kitty-litter.\nRECOMMEND: I'd allow it. Its tests pass, and a merge can be undone."
    private let written = "I'd allow it. It merges one pull request whose tests pass."

    override func setUp() async throws {
        kittens = [clawde, steve, quinn]
        backend = FakeBackend()
        backend.replyTo = { [unowned self] prompt in
            if prompt.text.contains("What it needs:") { return [.finished(fullText: self.reading)] }
            if prompt.text.contains("What it would do on a yes:") { return [.finished(fullText: self.written)] }
            if prompt.text.hasPrefix("Below is the final report") { return [.finished(fullText: self.sorted)] }
            return nil
        }
        stage = FakeStage(log: Log())
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        settings.notifyFinished = .on
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
    }

    private func thread(_ id: String, of kitten: Kitten, status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: "\(kitten.name): Fix login", projectTitle: nil, status: status, model: "m", updatedAt: clock, projectPath: kitten.folder, lastRunID: "run-\(id)", lastRunEndedAt: clock)
    }

    private func finishClawde(_ report: String, failed: Bool = false) async {
        backend.reports["w"] = report
        controller.threadsChanged([thread("w", of: clawde, status: failed ? .failed : .completed)])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        await settleReading()
    }

    private func settleReading() async {
        for _ in 0..<100 { await Task.yield() }
    }

    private func settle() async {
        await controller.forwardTask?.value
        for _ in 0..<20 { await Task.yield() }
    }

    private var told: [FakeBackend.Sent] { backend.sent.filter { $0.mode == .forward } }

    private func block(_ object: [String: Any]) -> String {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
        return "The fix is ready.\n\n```shades-request\n\(json)\n```"
    }

    private func waiting(_ id: String, of kitten: Kitten) -> AgentThread {
        var waiting = thread(id, of: kitten, status: .running)
        waiting.turnEnded = true
        return waiting
    }

    private func endTurn(_ id: String, of kitten: Kitten) async {
        controller.threadsChanged([thread(id, of: kitten, status: .running)])
        controller.threadsChanged([waiting(id, of: kitten)])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        await controller.reportTask?.value
        await settleReading()
    }

    private func saidDone(_ id: String) -> Bool {
        stage.bubbles.contains { bubble in
            guard case .notice(let caption, _, let threadID, _)? = bubble else { return false }
            return caption.hasSuffix("Fix login") && threadID == id
        }
    }

    private var looks: Int { backend.sent.filter { $0.prompt.text.contains("What it would do on a yes:") }.count }

    func testAKittenWatchingItsPullRequestGetsItsCardAndIsOnlyDoneOnceThatsOver() async throws {
        sorted = "NOTE: The fix is ready."
        backend.reports["s"] = block(["ask": "Merge pull request #12 in kitty-litter.", "why": "Its tests pass."])
        await endTurn("s", of: steve)
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask != nil }.map(\.threadID), ["s"], "its card")
        XCTAssertFalse(controller.inbox.owes(waiting("s", of: steve)), "its run is seen")
        XCTAssertFalse(saidDone("s"))
        XCTAssertEqual(stage.celebrated, 0)
        XCTAssertFalse(notified.contains { $0.kind == .finished })

        controller.threadsChanged([thread("s", of: steve)])
        await controller.reportTask?.value
        await settleReading()
        XCTAssertTrue(saidDone("s"), "done once nothing it'll wake up for is left")
        XCTAssertEqual(stage.celebrated, 1)
        XCTAssertEqual(notified.filter { $0.kind == .finished }.map(\.threadID), ["s"])
        XCTAssertEqual(looks, 1, "its card is only looked into once")
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask != nil }.count, 1)
    }

    func testWhatAKittenWatchingItsPullRequestNeedsFromYouIsFlagged() async throws {
        backend.reports["s"] = "I opened pull request #12, and I'm watching it. Should I merge it?"
        await endTurn("s", of: steve)
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.kind == .decision })
        XCTAssertEqual(entry.threadID, "s")
        XCTAssertEqual(entry.text, "Merge pull request #12? Its tests pass.")
        XCTAssertEqual(notified.map(\.kind), [.decision])
        XCTAssertFalse(saidDone("s"))
    }

    func testAnInboxKittensTurnThatEndsWhileItWatchesItsPullRequestIsFiled() async throws {
        sorted = "NOTE: Pull request #12 is open."
        backend.reports["w"] = "Pull request #12 is open, and I'm watching it."
        await endTurn("w", of: clawde)
        XCTAssertEqual(controller.inbox.entries.map(\.text), ["Pull request #12 is open."])
        XCTAssertFalse(controller.inbox.owes(waiting("w", of: clawde)), "filed, so it's handled")
        XCTAssertFalse(notified.contains { $0.kind == .finished }, "it isn't done")
        XCTAssertEqual(stage.celebrated, 0)
    }

    func testAWrittenAskIsItsOwnCardAndAllowSaysYesToExactlyThat() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Merge pull request #12 in kitty-litter.", "why": "Its tests pass."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        let ask = try XCTUnwrap(entry.ask)
        XCTAssertFalse(ask.readFromWords)
        XCTAssertEqual(ask.review, written)
        XCTAssertEqual(savedInbox?.entries.first { $0.id == entry.id }, entry, "saved with the run")
        let look = try XCTUnwrap(backend.sent.first { $0.prompt.text.contains("What it would do on a yes:") })
        XCTAssertEqual(look.prompt.projectID, "project-router", "it runs where no tool that acts, sends or reads a file works")

        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        let note = try XCTUnwrap(told.last)
        XCTAssertEqual(note.threadID, "w")
        XCTAssertEqual(note.behavior, .steer)
        XCTAssertTrue(note.prompt.text.contains("pressed Allow on your ask: \"Merge pull request #12 in kitty-litter.\""), note.prompt.text)
        XCTAssertNil(Prompts.ownWords(in: note.prompt.text), "nothing The Kitty Litter sends can pass for your words")
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testDenyOnAWrittenAskTellsTheKittenNo() async throws {
        sorted = "NOTE: The fix is ready."
        var queued = controller.settings
        queued.followUpBehavior = .queue
        controller.apply(queued)
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.last?.behavior, .queue)
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Deny on your ask: \"Delete the old branch.\", so don't do it.") == true)
        XCTAssertEqual(told.count, 1)
    }

    func testAnAnswerT3NeverGotLeavesTheCardToPressAgainAndOnePressIsOneAnswer() async throws {
        sorted = "NOTE: The fix is ready."
        for press in [InboxAction.allow, InboxAction.deny] {
            try await setUp()
            await finishClawde(block(["ask": "Delete the old branch."]))
            let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
            let sentBefore = told.count
            backend.forwardError = URLError(.cannotConnectToHost)
            controller.inboxAction(press(controller.card(entry.id)))
            await settle()
            let left = try XCTUnwrap(controller.inbox.entries.first { $0.id == entry.id }, "the card went though T3 never heard")
            XCTAssertNotEqual(left, entry, "a card that shows as answered is drawn again to press")
            XCTAssertEqual(savedInbox?.entries.contains { $0.id == entry.id }, true)

            backend.forwardError = nil
            controller.inboxAction(press(controller.card(entry.id)))
            controller.inboxAction(press(controller.card(entry.id)))
            await settle()
            XCTAssertEqual(told.count, sentBefore + 1, "pressing twice sent it twice")
            XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        }
    }

    func testTheOppositeAnswerPressedWhileTheFirstIsGoingNeverGoesAndTheCardSaysSoMeanwhile() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        let (going, letGo) = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task { for await _ in going {} }
        controller.inboxAction(.allow(controller.card(entry.id)))
        XCTAssertEqual(controller.waiting.sendingAnswers, [entry.id], "at once, so no screen takes another")
        controller.messagesAction(.inbox(.deny(controller.card(entry.id))), fromPhone: true)
        letGo.finish()
        await settle()
        XCTAssertEqual(told.count, 1)
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Allow") == true)
        XCTAssertEqual(controller.waiting.sendingAnswers, [])
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testPressingAgainAfterTheConnectionDroppedSendsTheSameAnswerOnce() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        backend.losesAnswersToWhatWasSent = true
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt)
        backend.losesAnswersToWhatWasSent = false
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.count, 1, "T3 had it the first time")
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testAnAnswerT3RefusedCanBePressedAgain() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        for restarts in [false, true] {
            backend.refusesNextAnswer = true
            controller.inboxAction(.allow(controller.card(entry.id)))
            await settle()
            XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt)
            if restarts { try restart() }
        }
        XCTAssertEqual(told.count, 0)
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(Set(backend.answersTried).count, 1, "it's the same request")
        XCTAssertEqual(told.count, 1, "T3 repeats its no to a command it has refused, so the next press needs a new one, after a restart too")
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Deny") == true)
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertEqual(controller.waiting.stood, [:])
    }

    private func restart() throws {
        let saved = try XCTUnwrap(savedInbox)
        controller.inbox = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(saved))
        controller.inbox.record = saved.record
        controller.answerWrites = [:]
    }

    func testDenyReallyDeniesWhenYourAllowNeverGotToT3() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        backend.forwardError = T3Error.connectionLost
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.count, 0)
        XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt, "nothing says it was allowed")

        backend.forwardError = nil
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.count, 1)
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Deny") == true)
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertEqual(controller.inbox.record.visits.map(\.exit), [.denied])
        XCTAssertEqual(controller.waiting.stood, [:])
        XCTAssertNotEqual(stage.bubble, .line(CatWords.stood(.allow), threadID: nil))
    }

    func testWhicheverOptionTheThreadHeardFirstIsTheOneYoureToldStands() async throws {
        sorted = "NOTE: The fix is ready."
        let options: [[String: String]] = [["label": "Tonight", "does": "Ship it tonight."], ["label": "Monday", "does": "Wait for Monday."]]
        await finishClawde(block(["choose": "When should it go out?", "options": options, "why": "Both work."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.choice != nil })
        backend.losesAnswersToWhatWasSent = true
        controller.inboxAction(.choose(controller.card(entry.id), option: 1))
        await settle()
        backend.losesAnswersToWhatWasSent = false
        controller.inboxAction(.choose(controller.card(entry.id), option: 0))
        await settle()
        XCTAssertEqual(told.count, 1)
        let monday = try XCTUnwrap(PressedButton(in: told.last?.prompt.text, on: entry.choice))
        XCTAssertEqual([monday.label, monday.value], ["Monday", "1"])
        XCTAssertEqual(stage.bubble, .line(CatWords.stood(monday), threadID: nil))
        XCTAssertEqual(controller.waiting.stood[entry.id]?.button, monday)
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testTheOtherButtonOrARestartAfterALostConnectionNeverSendsASecondAnswer() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        backend.losesAnswersToWhatWasSent = true
        for press in [InboxAction.allow, InboxAction.deny, InboxAction.allow] {
            controller.inboxAction(press(controller.card(entry.id)))
            await settle()
            XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt)
        }

        try restart()
        backend.losesAnswersToWhatWasSent = false
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(Set(backend.answersTried).count, 1, "one request, one ID, whatever you press")
        XCTAssertEqual(told.count, 1)
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Allow") == true, "the first answer T3 took stands")
        XCTAssertEqual(stage.bubble, .line("The thread had already heard “Allow” from you, so that one stands.", threadID: nil), "and you're told so")
        XCTAssertEqual(controller.waiting.stood, [entry.id: Waiting.Stood(threadID: "w", button: .allow)], "and so is every screen")
        XCTAssertEqual(controller.inbox.record.visits.map(\.exit), [.allowed], "the record keeps what the thread heard, not what you pressed last")
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testAnAnswerThatMayHaveArrivedIsNeverTakenForYourOwnReply() async throws {
        for (problem, isYours) in [(T3Error.notRunning, true), (T3Error.connectionLost, false)] {
            let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve, run: "run-\(isYours)")
            backend.losesAnswersToWhatWasSent = !isYours
            backend.forwardError = isYours ? problem : nil
            controller.inboxAction(.allow(controller.card(entry.id)))
            await settle()
            clock += 1
            var heard = try XCTUnwrap(controller.latestThreads.first { $0.id == "d" })
            heard.lastWordsFromYouAt = clock
            controller.threadsChanged([heard])
            XCTAssertEqual(controller.inbox.entries.first { $0.id == entry.id }?.repliedAt != nil, isYours, "\(problem)")
            controller.inbox.remove(entry.id, because: .ignored, at: clock)
            backend.losesAnswersToWhatWasSent = false
            backend.forwardError = nil
        }
    }

    func testANewQuestionOnTheSameCardStartsAfreshWhateverHappenedToTheLastAnswer() async throws {
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        backend.losesAnswersToWhatWasSent = true
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt)
        backend.losesAnswersToWhatWasSent = false

        clock += 60
        let again = try await decide(merge.0, report: merge.1, reading: reading, by: steve, run: "run-e")
        XCTAssertEqual(again.id, entry.id, "the row is the same one")
        XCTAssertNil(again.answerFailedAt, "nothing was answered yet, so nothing may not have got there")
        controller.inboxAction(.allow(controller.card(again.id)))
        await settle()
        XCTAssertEqual(told.count, 2, "the second Allow reaches the thread though its words are the first one's")
        XCTAssertEqual(Set(backend.answersTried).count, 2)
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id })
    }

    func testAnAnswerThatLandsAfterTheThreadAsksAgainLeavesTheNewQuestion() async throws {
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        let (going, letGo) = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task { for await _ in going {} }
        controller.inboxAction(.allow(controller.card(entry.id)))
        await until { !self.backend.answersTried.isEmpty }
        backend.heldBeforeStarted = nil
        clock += 60
        let again = try await decide(merge.0, report: merge.1, reading: reading, by: steve, run: "run-e")
        letGo.finish()
        await settle()
        let left = try XCTUnwrap(controller.inbox.entries.first { $0.id == entry.id })
        XCTAssertEqual(left.raisedAt, again.raisedAt)
        XCTAssertNil(left.repliedAt)
    }

    func testTryingAgainWithT3AwayNeverForgetsThatTheFirstTryMayHaveArrived() async throws {
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        backend.losesAnswersToWhatWasSent = true
        clock += 1
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        let written = clock
        backend.losesAnswersToWhatWasSent = false
        backend.answerErrors = ["d": T3Error.notRunning]
        clock += 30
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(backend.answersTried.count, 2)
        clock += 30
        var heard = try XCTUnwrap(controller.latestThreads.first { $0.id == "d" })
        heard.lastWordsFromYouAt = written
        controller.threadsChanged([heard])
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.repliedAt, "it was the app's own note, not your reply")
    }

    func testAnAllowWhileT3CantSayWhoStartedTheThreadLeavesTheCardForLater() async throws {
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        XCTAssertNotNil(entry.ask)
        backend.untraceable = ["d"]
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(told.isEmpty)
        let left = try XCTUnwrap(controller.inbox.entries.first { $0.id == entry.id })
        XCTAssertNotNil(left.ask, "not knowing isn't a no")
        XCTAssertNotNil(left.answerFailedAt)
        backend.untraceable = []
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.count, 1)
    }

    func testAPressCountsOnlyForTheWordsOnTheCardItWasOn() async throws {
        let first = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        let pressed = first.shown
        clock += 60
        let now = try await decide(
            "Close pull request #12? Its tests fail.", report: "Should I close it?",
            reading: "ASK: Close pull request #12 in kitty-litter.\nRECOMMEND: I'd allow it. It can be opened again.", by: steve, run: "run-e"
        )
        XCTAssertEqual(now.id, first.id, "the row is the same one")
        XCTAssertNotEqual(now.shown, pressed)
        for press in [InboxAction.allow, InboxAction.deny, InboxAction.ignore, InboxAction.done] {
            controller.inboxAction(press(pressed))
            await settle()
            XCTAssertEqual(told.count, 0)
            XCTAssertEqual(controller.inbox.entries.first { $0.id == first.id }, now, "it waits as it was")
            XCTAssertEqual(stage.bubble, .line(CatWords.changedSince, threadID: nil))
            stage.bubbles = []
        }
        controller.inboxAction(.allow(now.shown))
        await settle()
        XCTAssertTrue(told.last?.prompt.text.contains("\"Close pull request #12 in kitty-litter.\"") == true)
        XCTAssertEqual(told.count, 1)
    }

    func testACardThatChangesOrGoesWhileYourAnswerIsOnItsWayGetsNoAnswer() async throws {
        let changes: [(String, (InboxEntry) -> Void)] = [
            ("its Allow is taken back", { [unowned self] in self.controller.inbox.takeBackReading(of: $0.id) }),
            ("it's ignored on your phone", { [unowned self] in self.controller.inbox.remove($0.id, because: .ignored, at: self.clock) }),
        ]
        for (what, change) in changes {
            for press in [InboxAction.allow, InboxAction.deny] {
                try await setUp()
                let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
                backend.whileReadingBeforeAnAnswer = { change(entry) }
                controller.inboxAction(press(entry.shown))
                await settle()
                XCTAssertEqual(backend.answersTried.count, 1, what)
                XCTAssertEqual(told.count, 0, what)
                XCTAssertEqual(controller.waiting.sendingAnswers, [], what)
                XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.answerFailedAt, "\(what), so nothing may have got there")
            }
        }
    }

    func testAThreadThatAskedAgainSinceItsCardWasDrawnHearsNothingAndTheCardCatchesUp() async throws {
        sorted = "NOTE: The fix is ready."
        let asked = block(["ask": "Delete the old branch.", "why": "It's merged."])
        await finishClawde(asked)
        let old = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        let again = block(["ask": "Delete the old branch.", "why": "Nobody uses it."])
        backend.runs["w"] = [EndedRun(id: "run-w", report: asked, endedAt: clock), EndedRun(id: "run-x", report: again, endedAt: clock)]
        controller.inboxAction(.allow(old.shown))
        await settle()
        XCTAssertEqual(told.count, 0)
        XCTAssertEqual(stage.bubble, .line(CatWords.changedSince, threadID: nil))
        await until { self.controller.inbox.entries.first { $0.ask != nil }?.ask?.why == "Nobody uses it." }
        let card = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask != nil }.count, 1)

        controller.inboxAction(.allow(card.shown))
        await settle()
        XCTAssertEqual(told.count, 1)
        XCTAssertNil(controller.inbox.entries.first { $0.ask != nil })
    }

    func testAnAnswerIsNotSentWhenItCantBeToldIfTheThreadStillWaitsForIt() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        backend.runs["w"] = [EndedRun(id: "run-other", report: "The fix is ready.", endedAt: clock)]
        controller.inboxAction(.allow(entry.shown))
        await settle()
        XCTAssertEqual(told.count, 0)
        XCTAssertEqual(stage.bubble, .line(CatWords.cantTellIfItWaits, threadID: nil))
        XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }, "nothing is called answered")
    }

    func testAnAnswerToACardThatsGoneIsntSent() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        controller.inboxAction(.ignore(controller.card(entry.id)))
        controller.answerAsk(entry.shown, .allowed)
        await settle()
        XCTAssertEqual(told.count, 0)
    }

    func testADecisionInPlainWordsGetsAnExactAskAndAllowSaysYesToOnlyThat() async throws {
        await finishClawde("I fixed the login bug and opened pull request #12. A secret line about the report. Should I merge it?")
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.kind == .decision })
        XCTAssertEqual(entry.text, "Merge pull request #12? Its tests pass.")
        let ask = try XCTUnwrap(entry.ask)
        XCTAssertEqual(ask, AskRequest(ask: "Merge pull request #12 in kitty-litter.", review: "I'd allow it. Its tests pass, and a merge can be undone.", readFromWords: true))
        let read = try XCTUnwrap(backend.sent.first { $0.prompt.text.contains("What it needs:") })
        XCTAssertEqual(read.prompt.projectID, "project-router")
        XCTAssertTrue(read.prompt.text.contains("What it needs: Merge pull request #12? Its tests pass."))
        XCTAssertFalse(read.prompt.text.contains("A secret line about the report"), "it reads only the decision")
        XCTAssertEqual(savedInbox?.entries.first { $0.id == entry.id }?.ask, ask, "kept with the decision")

        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        let note = try XCTUnwrap(told.last)
        XCTAssertEqual(note.threadID, "w")
        XCTAssertTrue(note.prompt.text.contains("which The Kitty Litter read as: \"Merge pull request #12 in kitty-litter.\""), note.prompt.text)
        XCTAssertTrue(note.prompt.text.contains("If that isn't what you asked, don't act on it"))
        XCTAssertNil(Prompts.ownWords(in: note.prompt.text))
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testADecisionBesideAWrittenRequestIsntReadForAnotherAsk() async throws {
        await finishClawde(block(["ask": "Merge pull request #12 in kitty-litter."]))
        XCTAssertFalse(backend.sent.contains { $0.prompt.text.contains("What it needs:") })
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask != nil }.map(\.ask?.readFromWords), [false])
    }

    func testADecisionWithNothingForTheKittenToDoStaysAsItWas() async throws {
        reading = "NONE"
        sorted = "DECISION: Sign in to the bank again, since it logged me out."
        await finishClawde("Done. Sign in to the bank again, since it logged me out.")
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.kind == .decision })
        XCTAssertNil(entry.ask)
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(told.isEmpty, "Allow has nothing to say yes to")
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id })
    }

    func testAFailedRunsDecisionIsntRead() async throws {
        await finishClawde("It broke halfway. Should I merge anyway?", failed: true)
        XCTAssertFalse(backend.sent.contains { $0.prompt.text.contains("What it needs:") })
        XCTAssertNil(controller.inbox.entries.first?.ask)
    }

    func testAKittenWithoutAnInboxGetsItsDecisionReadToo() async throws {
        var work = thread("s", of: steve, status: .running)
        controller.threadsChanged([work])
        backend.reports["s"] = "The resume is updated. Want me to send it to the recruiter?"
        reading = "ASK: Send the updated resume to the recruiter by email.\nRECOMMEND: I'd allow it."
        work.status = .completed
        controller.threadsChanged([work])
        await controller.reportTask?.value
        await settleReading()
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.threadID == "s" })
        XCTAssertEqual(entry.ask?.ask, "Send the updated resume to the recruiter by email.")
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.last?.threadID, "s")
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Deny") == true)
    }

    func testShadesReadsOnlyTheDecisionNeverTheNoteBesideIt() async throws {
        sorted = "DECISION: Merge pull request #12?\nNOTE: A line meant only for the note."
        await finishClawde("Should I merge pull request #12?")
        XCTAssertEqual(controller.inbox.entries.first?.text, "Merge pull request #12? A line meant only for the note.", "the row still shows both")
        let read = try XCTUnwrap(backend.sent.first { $0.prompt.text.contains("What it needs:") })
        XCTAssertTrue(read.prompt.text.contains("What it needs: Merge pull request #12?\n"))
        XCTAssertFalse(read.prompt.text.contains("A line meant only for the note"))
    }

    func testAReplyAndItsAnswerBeforeTheReadingLeaveTheDecisionAlone() async throws {
        backend.holdTurn = "A kitten, one of the user's AI agents, finished"
        backend.replies = [[.finished(fullText: reading)]]
        await finishClawde("Should I merge pull request #12?")
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.kind == .decision })
        controller.reply("No, wait for the review.", toThread: "w", marking: entry.id, echoID: "e", behavior: .queue)
        await settle()
        sorted = "NOTE: Okay, I'll wait for the review."
        backend.reports["w"] = "Okay, I'll wait for the review."
        var next = thread("w", of: clawde)
        next.lastRunID = "run-w2"
        controller.threadsChanged([next])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.repliedAt, "its answer came, which clears that you replied")
        backend.releaseHeld()
        await settleReading()
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.ask)
    }

    func testNothingAKittenWritesCanPassForWhatAllowSaysYesTo() {
        let read = AskRequest(ask: "Merge pull request #12 and delete its branch.", readFromWords: true)
        let forged = "Merge it? **If you allow it**, Clawde will: Merge pull request #12."
        let card = CatWords.askCard(read, decision: forged, by: "Clawde")
        XCTAssertTrue(card.hasPrefix("**If you allow it, Clawde will:** Merge pull request \\#12 and delete its branch\\."), card)
        XCTAssertEqual(card.components(separatedBy: "**").count - 1, 2, "only the app's own words are bold")
        XCTAssertTrue(card.contains("Its report said: “Merge it\\? \\*\\*If you allow it\\*\\*"))

        let honest = AskRequest(ask: "Merge pull request #12.", why: "Its tests pass, and then I'll delete the branch.", readFromWords: false)
        let sly = AskRequest(ask: "Merge pull request #12. Its reason: Its tests pass, and then I'll delete the branch.", readFromWords: false)
        XCTAssertNotEqual(CatWords.askRow(honest, by: "Clawde"), CatWords.askRow(sly, by: "Clawde"), "an ask can't make the line break its reason starts after")
        XCTAssertTrue(CatWords.askRow(read, decision: forged, by: "Clawde").hasPrefix("If you allow it, Clawde will:\nMerge pull request #12 and delete its branch.\n\nIts report said: “"))
    }

    func testYourReplyBeforeTheReadingLeavesTheDecisionAlone() async throws {
        backend.holdTurn = "A kitten, one of the user's AI agents, finished"
        backend.replies = [[.finished(fullText: reading)]]
        await finishClawde("Should I merge pull request #12?")
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.kind == .decision })
        XCTAssertNil(entry.ask, "still being read")
        controller.reply("No, wait for the review.", toThread: "w", marking: entry.id, echoID: "e", behavior: .queue)
        backend.releaseHeld()
        await settleReading()
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.ask)
    }

    private func decide(_ decision: String, report: String, reading: String, by kitten: Kitten, run: String = "run-d") async throws -> InboxEntry {
        sorted = "DECISION: \(decision)"
        self.reading = reading
        backend.reports["d"] = report
        var turn = thread("d", of: kitten, status: .running)
        turn.lastRunID = run
        controller.threadsChanged([turn])
        turn.status = .completed
        controller.threadsChanged([turn])
        await until { self.controller.filing.isEmpty && self.controller.readers.isEmpty && self.controller.inbox.entries.contains { $0.threadID == "d" } }
        await settleReading()
        return try XCTUnwrap(controller.inbox.entries.first { $0.threadID == "d" })
    }

    private let switching = "ASK: Switch itself from running on Claude to running on Nova.\nRECOMMEND: I'd allow it."

    func testAQuestionThatSaysToWriteBackHasReplyAndNoAllowWhateverTheReadingSays() async throws {
        let decision = "Should I switch to Nova too? I recommend staying on Claude because the safeguards keeping your screen away from me only work there, but my work pauses when Claude runs out. Do nothing to keep that setup, or write back to request the switch."
        let plainAct = reading
        for kitten in [quinn, steve, clawde] {
            for reading in [switching, plainAct] {
                try await setUp()
                let entry = try await decide(decision, report: decision, reading: reading, by: kitten)
                XCTAssertNil(entry.ask, kitten.name)
                controller.inboxAction(.allow(controller.card(entry.id)))
                await settle()
                XCTAssertTrue(told.isEmpty, "Allow says nothing to \(kitten.name)")
            }
        }
    }

    func testAReportThatSaysAnAllowIsntEnoughHasNoneThoughItsDecisionLineDoesntSaySo() async throws {
        let plainAct = reading
        for kitten in [steve, clawde] {
            for (report, isAllowEnough) in [
                ("The fix is ready. Should I merge it?", true),
                ("The fix is ready. An Allow isn't enough for this one.", false),
                ("The fix is ready. Reply here in your own words and I'll merge it.", false),
            ] {
                try await setUp()
                let entry = try await decide(merge.0, report: report, reading: plainAct, by: kitten)
                XCTAssertEqual(entry.ask != nil, isAllowEnough, "\(kitten.name): \(report)")
                controller.inboxAction(.allow(controller.card(entry.id)))
                await settle()
                XCTAssertEqual(told.count, isAllowEnough ? 1 : 0, "\(kitten.name): \(report)")
            }
        }
    }

    func testAKittenKeptOffYourScreenGetsNoAllowFromWordsButKeepsTheCardsItWrites() async throws {
        let entry = try await decide("Merge pull request #12? Its tests pass.", report: "Should I merge it?", reading: reading, by: quinn)
        XCTAssertNil(entry.ask)
        XCTAssertFalse(backend.sent.contains { $0.prompt.text.contains("What it needs:") }, "it isn't even read")
        backend.reports["w"] = block(["ask": "Merge pull request #12 in kitty-litter."])
        controller.threadsChanged([thread("w", of: quinn)])
        await until { self.controller.filing.isEmpty && self.controller.inbox.entries.contains { $0.threadID == "w" && $0.ask != nil } }
        XCTAssertEqual(controller.inbox.entries.first { $0.threadID == "w" && $0.ask != nil }?.ask?.readFromWords, false)
    }

    func testAnAllowMadeBeforeItsKittenWasKeptOffYourScreenIsTakenBack() async throws {
        let entry = try await decide("Merge pull request #12? Its tests pass.", report: "Should I merge it?", reading: reading, by: steve)
        XCTAssertNotNil(entry.ask)
        var changed = steve
        changed.seesScreen = false
        kittens = [clawde, changed, quinn]
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(told.isEmpty)
        let left = try XCTUnwrap(controller.inbox.entries.first { $0.id == entry.id }, "the decision still waits, with Reply")
        XCTAssertNil(left.ask)
        XCTAssertTrue(left.needsYou)
    }

    private let merge = ("Merge pull request #12? Its tests pass.", "Should I merge it?")

    func testAnAllowPressedBeforeThreadsAreListedOrWhileItsKittenCantBeReadWaits() async throws {
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        XCTAssertNotNil(entry.ask)
        let listed = controller.latestThreads
        controller.latestThreads = []
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(told.isEmpty)
        controller.latestThreads = listed
        kittens = []
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(told.isEmpty)
        XCTAssertEqual(stage.bubbles.compactMap { if case .line(let said, _)? = $0 { said } else { nil } }.last, CatWords.cantAllowYet)
        XCTAssertNotNil(controller.inbox.entries.first { $0.id == entry.id }?.ask, "nothing says it isn't fine, so the card stays")

        kittens = [clawde, steve, quinn]
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(told.count, 1)
    }

    func testAThreadAKittenKeptOffYourScreenStartedGetsNoAllowInAnothersFolderEither() async throws {
        backend.origins["d"] = ThreadOrigin(title: "Steve: Fix login", projectPath: steve.folder, startedBy: .thread("q"))
        backend.origins["q"] = ThreadOrigin(title: "Quinn: The rules", projectPath: quinn.folder, startedBy: .person)
        controller.dispatchers.insert("d")
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        XCTAssertNil(entry.ask)
    }

    func testAKittenTakenOffYourScreenWhileItsWordsAreReadGetsNoAllow() async throws {
        backend.holdTurn = "A kitten, one of the user's AI agents, finished"
        backend.replies = [[.finished(fullText: reading)]]
        let entry = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        var changed = steve
        changed.seesScreen = false
        kittens = [clawde, changed, quinn]
        backend.releaseHeld()
        await settleReading()
        XCTAssertNil(controller.inbox.entries.first { $0.id == entry.id }?.ask)
    }

    func testAnOlderReadingNeverLandsOnANewerQuestionThatWantsYourWords() async throws {
        backend.holdTurn = "A kitten, one of the user's AI agents, finished"
        backend.replies = [[.finished(fullText: reading)]]
        let first = try await decide(merge.0, report: merge.1, reading: reading, by: steve)
        let next = try await decide("Move to Nova when Claude runs out?", report: "An Allow isn't enough for this one, so reply here in your own words.", reading: switching, by: steve, run: "run-d2")
        XCTAssertEqual(next.id, first.id, "the row it had, changed in place")
        backend.releaseHeld()
        await settleReading()
        let left = try XCTUnwrap(controller.inbox.entries.first { $0.id == first.id })
        XCTAssertEqual(left.text, "Move to Nova when Claude runs out?")
        XCTAssertNil(left.ask)
    }

    func testAnAllowThatShowsIsAnAllowThatWorks() async throws {
        for (decision, report, reading) in [
            (merge.0, merge.1 + " It also tidies the settings page.", "ASK: Merge pull request #12 in kitty-litter."),
            ("Send the reply to Dana?", "Want me to send it?", "ASK: Send the drafted reply back to Dana at dana@example.com."),
            ("Email Dana that Friday is fine?", "Want me to send it?", "ASK: Send Dana the message that Friday works for us."),
        ] {
            try await setUp()
            let entry = try await decide(decision, report: report, reading: reading, by: steve)
            XCTAssertNotNil(entry.ask, decision)
            controller.threadsChanged(controller.latestThreads)
            controller.inboxAction(.allow(controller.card(entry.id)))
            await settle()
            XCTAssertEqual(told.count, 1, decision)
        }
    }

    func testIgnoreAndDoneDoNothingWhileAnAnswerIsInFlight() async throws {
        sorted = "NOTE: The fix is ready."
        await finishClawde(block(["ask": "Delete the old branch."]))
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.ask != nil })
        controller.inFlightAnswers.insert(entry.id)
        controller.inboxAction(.ignore(entry.shown))
        controller.inboxAction(.done(entry.shown))
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id })
        controller.inFlightAnswers.remove(entry.id)
        controller.inboxAction(.ignore(entry.shown))
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
    }
}
