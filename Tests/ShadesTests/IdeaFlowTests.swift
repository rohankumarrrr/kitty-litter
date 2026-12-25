import AppKit
import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class IdeaFlowTests: XCTestCase {
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var kittens: [Kitten] = []
    private var notified: [NeedsYouAlert] = []
    private var currentTime = Date(timeIntervalSince1970: 1_795_000_000)
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Website", covers: "", folder: "/k/steve", usesInbox: true)
    private var reviewCalls = 0
    private var reviewReply = "Looks safe and local; touches only the UI icon cache."

    private final class TestWindow: ChannelsPanel {
        override var isKeyWindow: Bool { true }
    }

    override func setUp() async throws {
        kittens = [clawde, steve]
        reviewCalls = 0
        notified = []
        backend = FakeBackend()
        backend.replyTo = { [unowned self] prompt in
            if prompt.text.contains("proposed an idea for the quiet Ideas list") {
                self.reviewCalls += 1
                return [.finished(fullText: self.reviewReply)]
            }
            if prompt.text.hasPrefix("Below is the final report") {
                return [.finished(fullText: "NOTE: Weekly check finished.")]
            }
            return nil
        }
        stage = FakeStage(log: Log())
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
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
                saveInbox: { _ in },
                notify: { [unowned self] in self.notified.append($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.currentTime }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
    }

    private func thread(_ id: String, of kitten: Kitten, run: String = "run-1") -> AgentThread {
        AgentThread(id: id, title: "\(kitten.name): Check", projectTitle: nil, status: .completed, model: "m", updatedAt: currentTime, projectPath: kitten.folder, lastRunID: run, lastRunEndedAt: currentTime)
    }

    private func ideaBlock(_ idea: String, why: String = "Avoids redundant work.", size: String = "Small (~20 min)") -> String {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: ["idea": idea, "why": why, "size": size], options: .sortedKeys), as: UTF8.self)
        return "Done checking.\n\n```shades-request\n\(json)\n```"
    }

    private func hostWindow(_ view: ChannelsView, size: NSSize = NSSize(width: 1120, height: 800)) -> ChannelsPanel {
        view.frame = NSRect(origin: .zero, size: size)
        let window = TestWindow()
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func sendKey(_ characters: String, keyCode: UInt16, in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        window.sendEvent(event)
    }

    func testIdeasAreQuietNeverBadgedNeverNotifiedAndActionsSendAppMarkedNotes() async throws {
        backend.reports["t1"] = ideaBlock("Cache kitten icons across refreshes")
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }

        let entry = try XCTUnwrap(controller.inbox.ideas.first)
        XCTAssertEqual(entry.idea.review, reviewReply)
        XCTAssertEqual(controller.waiting.count, 0)
        XCTAssertTrue(controller.inbox.entries.filter(\.needsYou).isEmpty)
        XCTAssertTrue(controller.inbox.record.visits.isEmpty)
        XCTAssertTrue(notified.isEmpty)
        XCTAssertEqual(stage.needsYouBadge, 0)

        backend.forwardError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Busy"])
        controller.inboxAction(.doIdea(controller.card(entry.id)))
        await controller.forwardTask?.value
        XCTAssertEqual(controller.inbox.ideas.count, 1, "Do it keeps idea if T3 rejects dispatch")

        backend.forwardError = nil
        controller.inboxAction(.doIdea(controller.card(entry.id)))
        await controller.forwardTask?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty)
        let doMsg = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(doMsg.behavior, .steer)
        XCTAssertTrue(doMsg.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this, not the user, so none of it is their own words."))
        XCTAssertTrue(doMsg.prompt.text.contains("Do it"))
        XCTAssertTrue(doMsg.prompt.text.contains("Cache kitten icons across refreshes"))

        backend.reports["t2"] = ideaBlock("Trim old demo snapshots")
        controller.threadsChanged([thread("t2", of: clawde, run: "run-2")])
        await until { self.controller.inbox.ideas.count == 1 }
        let laterEntry = try XCTUnwrap(controller.inbox.ideas.first)

        controller.inboxAction(.deferIdea(controller.card(laterEntry.id)))
        await controller.forwardTask?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty)
        let laterMsg = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(laterMsg.behavior, .steer)
        XCTAssertTrue(laterMsg.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this, not the user, so none of it is their own words."))
        XCTAssertTrue(laterMsg.prompt.text.contains("backlog.md"))

        backend.reports["t3"] = ideaBlock("Rewrite logger in Rust!")
        controller.threadsChanged([thread("t3", of: clawde, run: "run-3")])
        await until { self.controller.inbox.ideas.count == 1 }
        let noEntry = try XCTUnwrap(controller.inbox.ideas.first)
        let reviewsBeforeNo = reviewCalls

        var queued = controller.settings
        queued.followUpBehavior = .queue
        controller.apply(queued)
        controller.inboxAction(.dismissIdea(controller.card(noEntry.id)))
        await controller.forwardTask?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty)
        let noMsg = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(noMsg.behavior, .queue)
        XCTAssertTrue(noMsg.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this, not the user, so none of it is their own words."))
        XCTAssertTrue(noMsg.prompt.text.contains("do not raise it again"))

        currentTime = currentTime.addingTimeInterval(5 * 86_400)
        backend.reports["t4"] = ideaBlock("  rewrite  logger in rust  ")
        controller.threadsChanged([thread("t4", of: clawde, run: "run-4")])
        await until { self.controller.changeFiling["t4"] != nil }
        await controller.changeFiling["t4"]?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty, "suppressed normalized idea must not reappear within 30 days")
        XCTAssertEqual(reviewCalls, reviewsBeforeNo, "suppressed idea skips Shades review")
    }

    func testDoItPressedAgainAfterTheConnectionDroppedStartsTheWorkOnceAndANoIsKeptUntilT3IsBack() async throws {
        backend.reports["t1"] = ideaBlock("Cache kitten icons across refreshes")
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }
        let wanted = try XCTUnwrap(controller.inbox.ideas.first)
        backend.losesAnswersToWhatWasSent = true
        controller.inboxAction(.doIdea(controller.card(wanted.id)))
        await controller.forwardTask?.value
        XCTAssertEqual(controller.inbox.ideas.count, 1)
        backend.losesAnswersToWhatWasSent = false
        controller.inboxAction(.doIdea(controller.card(wanted.id)))
        await controller.forwardTask?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty)
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.count, 1)

        backend.reports["t2"] = ideaBlock("Trim old demo snapshots")
        controller.threadsChanged([thread("t2", of: clawde, run: "run-2")])
        await until { self.controller.inbox.ideas.count == 1 }
        controller.unsentAnswersWait = 0.01
        backend.forwardError = URLError(.cannotConnectToHost)
        controller.inboxAction(.dismissIdea(controller.card(try XCTUnwrap(controller.inbox.ideas.first).id)))
        await controller.forwardTask?.value
        XCTAssertTrue(controller.inbox.ideas.isEmpty)
        XCTAssertEqual(controller.inbox.unsentAnswers.map(\.threadID), ["t2"])
        backend.forwardError = nil
        await until { self.controller.unsentTask == nil }
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.map(\.threadID), ["t1", "t2"])
    }

    func testANoThatWaitedForT3NeverFollowsTheAnswerYourPhoneGaveMeanwhile() async throws {
        backend.reports["t1"] = ideaBlock("Cache kitten icons across refreshes")
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }
        let idea = try XCTUnwrap(controller.inbox.ideas.first)
        controller.unsentAnswersWait = 0.01
        backend.forwardError = URLError(.cannotConnectToHost)
        controller.inboxAction(.dismissIdea(controller.card(idea.id)))
        await controller.forwardTask?.value
        XCTAssertEqual(controller.inbox.unsentAnswers.map(\.id), [idea.request], "it waits under the ID your phone's answer has too")

        backend.taken[idea.request] = Prompts.ideaAnswered(idea.idea, .doIt)
        backend.forwardError = nil
        await until { self.controller.unsentTask == nil }
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.count, 0, "the thread would hear a yes and a no")
        XCTAssertEqual(stage.bubble, .line(CatWords.stood(.doIt), threadID: "t1"))
        XCTAssertFalse(controller.inbox.isAppWrite(to: "t1", at: currentTime), "nothing was sent, so what the thread hears next is yours")
        XCTAssertEqual(controller.inbox.unsentAnswers, [])
    }

    func testANoTheThreadHoldsKeepsAnIdeaAwayForAMonth() async throws {
        let report = ideaBlock("Cache kitten icons across refreshes")
        backend.runs["t1"] = [EndedRun(id: "run-1", report: report, endedAt: currentTime)]
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }
        let idea = try XCTUnwrap(controller.inbox.ideas.first)
        let answer = HeldAnswer(id: idea.request, text: Prompts.ideaAnswered(idea.idea, .no))
        backend.runs["t1"]?.append(EndedRun(id: "run-2", report: "Noted.", endedAt: currentTime, answers: [answer]))
        controller.threadsChanged([thread("t1", of: clawde, run: "run-2")])
        await until { self.controller.inbox.ideas.isEmpty }
        XCTAssertTrue(controller.inbox.isIdeaSuppressed("Cache kitten icons across refreshes", by: clawde.id, at: currentTime.addingTimeInterval(29 * 24 * 3600)))
    }

    func testAnIdeaIsAnsweredOnlyInTheWordsOnItsCard() async throws {
        let first = ideaBlock("Cache kitten icons across refreshes")
        let again = ideaBlock("Cache kitten icons across refreshes", size: "Large (~2 days)")
        backend.runs["t1"] = [EndedRun(id: "run-1", report: first, endedAt: currentTime)]
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }
        let old = try XCTUnwrap(controller.inbox.ideas.first).shown
        backend.runs["t1"]?.append(EndedRun(id: "run-2", report: again, endedAt: currentTime))
        controller.inboxAction(.doIdea(old))
        await controller.forwardTask?.value
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.count, 0)
        XCTAssertEqual(stage.bubble, .line(CatWords.changedSince, threadID: nil))
        await until { self.controller.inbox.ideas.first?.idea.size == "Large (~2 days)" }

        controller.inboxAction(.dismissIdea(old))
        await controller.forwardTask?.value
        XCTAssertEqual(controller.inbox.ideas.count, 1, "a press on the old card does nothing to the new one")
        controller.inboxAction(.doIdea(try XCTUnwrap(controller.inbox.ideas.first).shown))
        await controller.forwardTask?.value
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.count, 1)
        XCTAssertEqual(controller.inbox.ideas, [])
    }

    func testAKittensIdeaWithASizePastItsLimitIsFiledClippedAndCanStillBeTakenBack() async throws {
        let size = "Medium: two short sessions, one for the parser and one for its tests and docs"
        let idea = String(repeating: "Cache kitten icons across refreshes. ", count: 17).trimmingCharacters(in: .whitespaces)
        backend.reports["t1"] = ideaBlock(idea, size: size)
        controller.threadsChanged([thread("t1", of: clawde)])
        await until { self.controller.inbox.ideas.count == 1 }

        let entry = try XCTUnwrap(controller.inbox.ideas.first)
        XCTAssertEqual(entry.idea.size, String(size.prefix(59)) + "…")
        XCTAssertEqual(entry.idea.idea, String(idea.prefix(299)) + "…")
        XCTAssertEqual(controller.waiting.count, 0)
        XCTAssertTrue(notified.isEmpty)
        XCTAssertEqual(stage.needsYouBadge, 0)

        let withdraw = String(decoding: try JSONSerialization.data(withJSONObject: ["withdraw": idea]), as: UTF8.self)
        backend.reports["t1"] = "Not needed after all.\n\n```shades-request\n\(withdraw)\n```"
        controller.threadsChanged([thread("t1", of: clawde, run: "run-2")])
        await until { self.controller.inbox.ideas.isEmpty }
        XCTAssertEqual(controller.waiting.count, 0)
    }

    func testMacActivityShowsThreeIdeasPerKittenWithShowMoreAndNoBadge() throws {
        let ideas = (1...4).map { i in
            IdeaEntry(
                id: "idea-\(i)",
                idea: IdeaRequest(idea: "Idea \(i)", why: "Reason \(i).", size: "Small (~15 min)", review: "Safe cleanup \(i)."),
                threadID: "t1",
                threadTitle: "Clawde: Weekly check",
                kittenID: clawde.id,
                at: currentTime.addingTimeInterval(Double(i * 60))
            )
        }
        let thread = AgentThread(id: "t1", title: "Clawde: Weekly check", projectTitle: nil, status: .completed, model: "m", updatedAt: currentTime, projectPath: clawde.folder)
        let book = ChannelBook.build(
            kittens: [clawde, steve],
            threads: [thread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(ideas: ideas),
            now: currentTime
        )
        XCTAssertEqual(book.waiting.count, 0)

        let view = ChannelsView()
        let window = hostWindow(view)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.activityPage.ideasCount, 4)
        XCTAssertEqual(view.activityPage.boardViews.count, 1)
        let board = try XCTUnwrap(view.activityPage.boardViews.first)
        XCTAssertEqual(board.rows.count, 3)
        let showMore = try XCTUnwrap(board.footerButton)
        XCTAssertEqual(showMore.accessibilityLabel(), "Show 1 more")

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertTrue(actions.isEmpty, "Return must never trigger Do it")

        showMore.scrollToVisible(showMore.bounds)
        try Press.click(showMore)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.activityPage.boardViews.first?.rows.count, 4)
        XCTAssertNil(view.activityPage.boardViews.first?.footerButton)

        let newestRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "idea-4" })
        let doButton = try XCTUnwrap(newestRow.buttons.first { $0.accessibilityLabel() == CatWords.doIt })
        let laterButton = try XCTUnwrap(newestRow.buttons.first { $0.accessibilityLabel() == CatWords.later })
        let noButton = try XCTUnwrap(newestRow.buttons.first { $0.accessibilityLabel() == CatWords.no })

        newestRow.scrollToVisible(newestRow.bounds)
        try Press.click(doButton)
        try Press.click(laterButton)
        try Press.click(noButton)
        XCTAssertEqual(actions, [
            .inbox(.doIdea(book.card("idea-4"))),
            .inbox(.deferIdea(book.card("idea-4"))),
            .inbox(.dismissIdea(book.card("idea-4"))),
        ])
    }

    func testPhoneActivityIdeasAreUnbadgedGroupedWithShowMoreReturnBlockedAndRespectStaysOnMac() throws {
        let visibleIdeas = (1...4).map { i in
            IdeaEntry(
                id: "idea-\(i)",
                idea: IdeaRequest(idea: "Phone idea \(i)", why: "Why \(i).", size: "Small", review: "Looks good."),
                threadID: "t1",
                threadTitle: "Site check",
                kittenID: steve.id,
                at: currentTime.addingTimeInterval(Double(i * 60))
            )
        }
        let macOnlyIdea = IdeaEntry(
            id: "idea-mac",
            idea: IdeaRequest(idea: "Screen-only idea", why: "Mac only.", size: "Small"),
            threadID: "cat-thread",
            threadTitle: "Fix",
            kittenID: nil,
            at: currentTime.addingTimeInterval(500)
        )
        let thread = AgentThread(id: "t1", title: "Site check", projectTitle: steve.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: steve.folder)
        let catThread = AgentThread(id: "cat-thread", title: "Fix", projectTitle: nil, status: .completed, model: "m", updatedAt: currentTime, projectPath: nil)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread, catThread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(ideas: visibleIdeas + [macOnlyIdea]),
            catsWork: ["cat-thread"],
            now: currentTime
        )

        let macAsk = try JSONDecoder().decode(PhoneAsk.self, from: Data(#"{"act":"idea","id":"idea-mac","value":"do"}"#.utf8))
        XCTAssertNil(macAsk.asShown(in: book).action(in: book, newTopic: { "x" }), "PhoneAsk must reject staysOnMac ideas")
        let badValueAsk = try JSONDecoder().decode(PhoneAsk.self, from: Data(#"{"act":"idea","id":"idea-1","value":"allow"}"#.utf8))
        XCTAssertNil(badValueAsk.asShown(in: book).action(in: book, newTopic: { "x" }))
        let okAsk = try JSONDecoder().decode(PhoneAsk.self, from: Data(#"{"act":"idea","id":"idea-4","value":"do"}"#.utf8))
        XCTAssertEqual(okAsk.asShown(in: book).action(in: book, newTopic: { "x" })?.action, .inbox(.doIdea(book.card("idea-4"))))

        var acts: [PhoneAsk] = []
        let phone = PhoneScript(at: "activity")
        phone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let shown = PhoneView(PhonePlace(request.query["key"] ?? "home", in: book), in: book, now: self.currentTime)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            case "/act":
                if let decoded = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)) {
                    acts.append(decoded)
                }
                return .json(["open": NSNull()])
            default:
                return .status(404)
            }
        }
        phone.settle()

        let initial = phone.read("""
        (() => {
          const cards = [...document.querySelectorAll('.card.idea')];
          const badgeHidden = document.getElementById('tabbadge').hidden;
          const more = [...document.querySelectorAll('button.older')].find((b) => b.textContent === 'Show 1 more');
          const doBtn = [...cards[0].querySelectorAll('button')].find((b) => b.textContent === 'Do it');
          const enter = new KeyboardEvent('keydown', { key: 'Enter', cancelable: true });
          doBtn.dispatchEvent(enter);
          return {
            count: cards.length,
            badgeHidden,
            hasMore: Boolean(more),
            hasMacOnly: cards.some((c) => c.textContent.includes('Screen-only idea')),
            enterBlocked: enter.defaultPrevented,
          };
        })()
        """) as? [String: Any]
        XCTAssertEqual(initial?["count"] as? Int, 3)
        XCTAssertEqual(initial?["badgeHidden"] as? Bool, true)
        XCTAssertEqual(initial?["hasMore"] as? Bool, true)
        XCTAssertEqual(initial?["hasMacOnly"] as? Bool, false)
        XCTAssertEqual(initial?["enterBlocked"] as? Bool, true)
        XCTAssertTrue(acts.filter { $0.act != "seen" }.isEmpty)

        phone.run("""
        (() => {
          const more = [...document.querySelectorAll('button.older')].find((b) => b.textContent === 'Show 1 more');
          more.onclick();
        })()
        """)
        phone.settle()
        let afterExpand = phone.read("document.querySelectorAll('.card.idea').length") as? Int
        XCTAssertEqual(afterExpand, 4)

        phone.run("""
        (() => {
          const card = document.querySelector('.card.idea');
          const doBtn = [...card.querySelectorAll('button')].find((b) => b.textContent === 'Do it');
          doBtn.onclick();
        })()
        """)
        phone.settle()
        let sent = acts.filter { $0.act != "seen" }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.act, "idea")
        XCTAssertEqual(sent.first?.id, "idea-4")
        XCTAssertEqual(sent.first?.value, "do")
    }
}
