import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class StopAndCarryOnTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "The website", covers: "the site", folder: "/k/steve")
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "the system", folder: "/k/clawde")
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private func ago(_ seconds: TimeInterval) -> Date {
        now.addingTimeInterval(-seconds)
    }

    private func makeController(
        kittens: [Kitten]? = nil,
        notifications: @escaping (NeedsYouAlert) -> Void = { _ in }
    ) -> (AppController, FakeBackend, FakeStage) {
        let log = Log()
        let stage = FakeStage(log: log)
        let backend = FakeBackend()
        let kittens = kittens ?? [steve, clawde]
        var dependencies = AppDependencies(
            backend: backend,
            context: FakeContext(log: log),
            voice: FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: Settings(),
            saveSettings: { _ in },
            kittens: { kittens },
            routerFolder: { "/router" },
            inbox: Inbox(since: now.addingTimeInterval(-3600)),
            saveInbox: { _ in },
            notify: notifications
        )
        dependencies.hidesTestThreads = true
        let controller = AppController(dependencies: dependencies, stage: stage, now: { self.now })
        controller.reportDelay = 0
        return (controller, backend, stage)
    }

    private func makeThread(
        _ id: String,
        title: String = "Build feature",
        folder: String? = "/k/steve",
        status: AgentStatus = .running,
        activeRunID: String? = nil,
        lastRunID: String? = "r1",
        endedAgo: TimeInterval? = 60,
        startedByAgent: Bool = false,
        isDelegated: Bool = false,
        isSettled: Bool = false,
        provider: String? = "claudeAgent",
        model: String = "claude-opus-5-5",
        stoppedByUsageLimit: Bool = false,
        usageLimitResetAt: Date? = nil,
        machine: Machine = .mac
    ) -> AgentThread {
        var thread = AgentThread(
            id: id,
            title: title,
            projectTitle: "Steve",
            status: status,
            model: model,
            updatedAt: endedAgo.map { ago($0) } ?? now,
            runtimeMode: .auto,
            isSettled: isSettled,
            projectPath: folder,
            lastRunID: lastRunID,
            lastRunEndedAt: endedAgo.map { ago($0) },
            startedByAgent: startedByAgent,
            isDelegated: isDelegated,
            provider: provider,
            stoppedByUsageLimit: stoppedByUsageLimit,
            usageLimitResetAt: usageLimitResetAt,
            activeRunID: activeRunID ?? (status.isActive ? lastRunID : nil)
        )
        thread.machine = machine
        return thread
    }

    func testManualCarryOnPromptIsAppMarkedAndNeverReadsAsUsersOwnWords() {
        let onClaude = Prompts.manualCarryOn()
        XCTAssertTrue(onClaude.hasPrefix("---\nThe Kitty Litter wrote this, not the user"))
        XCTAssertNil(Prompts.ownWords(in: onClaude))
        XCTAssertEqual(Prompts.withoutScreenBlocks(onClaude), onClaude)

        let offClaude = Prompts.manualCarryOn(for: [steve.folder])
        XCTAssertNil(Prompts.ownWords(in: offClaude))
        XCTAssertTrue(offClaude.contains("\(steve.folder)/CLAUDE.md"))
        XCTAssertTrue(offClaude.contains("\(steve.folder)/.claude/settings.json"))
    }

    func testStopThreadInterruptsRunSuppressesFailureNotificationsAndReportsNoErrorToLauncher() async throws {
        var alerts: [NeedsYouAlert] = []
        let (controller, backend, stage) = makeController { alerts.append($0) }
        let working = makeThread("t1", status: .running, activeRunID: "run-1", lastRunID: "run-1", startedByAgent: true)
        backend.origins["t1"] = ThreadOrigin(title: "Build feature", projectPath: steve.folder, startedBy: .thread("launcher"))
        controller.threadsChanged([working])

        controller.messagesAction(.stopThread("t1"))
        await until { backend.stoppedRuns.count == 1 }
        XCTAssertEqual(backend.stoppedRuns, [.init(threadID: "t1", runID: "run-1")])
        XCTAssertEqual(controller.inbox.userStoppedRuns["t1"], "run-1")

        let stopped = makeThread("t1", status: .failed, activeRunID: nil, lastRunID: "run-1", startedByAgent: true)
        controller.threadsChanged([stopped])
        XCTAssertFalse(controller.inbox.owes(stopped))
        XCTAssertTrue(controller.inbox.wasStoppedByYou(stopped))
        XCTAssertTrue(alerts.isEmpty)
        XCTAssertTrue(controller.notices.isEmpty)
        XCTAssertFalse(stage.bubbles.compactMap { $0 }.contains { bubble in
            if case .notice(let caption, _, _, _) = bubble { return caption.contains("Hit a snag") }
            return false
        })
        XCTAssertTrue(backend.sent.isEmpty)

        let nextRun = makeThread("t1", status: .running, activeRunID: "run-2", lastRunID: "run-2", startedByAgent: true)
        controller.threadsChanged([nextRun])
        XCTAssertNil(controller.inbox.userStoppedRuns["t1"])
    }

    func testStopThreadRollsBackWhenBackendRefusesAndDetectsRunningChildren() async throws {
        let (controller, backend, _) = makeController()
        let parent = makeThread("parent", title: "Coordinate", status: .running, activeRunID: "rp", lastRunID: "rp")
        let child = makeThread("child", title: "Subtask A", status: .running, activeRunID: "rc", lastRunID: "rc", startedByAgent: true)
        backend.origins["child"] = ThreadOrigin(title: "Subtask A", projectPath: steve.folder, startedBy: .thread("parent"))
        controller.threadsChanged([parent, child])

        backend.refusesStops = true
        controller.messagesAction(.stopThread("parent"))
        await until { backend.stoppedRuns.count == 1 && !controller.stoppingThreads.contains("parent") }
        XCTAssertNil(controller.inbox.userStoppedRuns["parent"])

        backend.refusesStops = false
        controller.messagesAction(.stopThread("parent"))
        await until { controller.stoppedChildrenNotices["parent"] == ["child"] }

        controller.messagesAction(.stopThreads(["child"]))
        await until { backend.stoppedRuns.contains(.init(threadID: "child", runID: "rc")) }
        XCTAssertNil(controller.stoppedChildrenNotices["parent"])
    }

    func testTheHelpersStillGoingAreSaidThoughT3ListsTheStoppedRunAWhileLonger() async throws {
        let (controller, backend, _) = makeController()
        let parent = makeThread("parent", title: "Coordinate", status: .running, activeRunID: "rp", lastRunID: "rp")
        let child = makeThread("child", title: "Subtask A", status: .running, activeRunID: "rc", lastRunID: "rc", startedByAgent: true)
        backend.origins["child"] = ThreadOrigin(title: "Subtask A", projectPath: steve.folder, startedBy: .thread("parent"))
        controller.threadsChanged([parent, child])
        controller.messagesAction(.stopThread("parent"))
        await until { controller.stoppedChildrenNotices["parent"] == ["child"] }

        controller.threadsChanged([parent, child])
        XCTAssertEqual(controller.stoppedChildrenNotices["parent"], ["child"], "T3 hasn't said the run ended yet")
        let stopped = makeThread("parent", title: "Coordinate", status: .interrupted, activeRunID: nil, lastRunID: "rp")
        controller.threadsChanged([stopped, child])
        XCTAssertEqual(controller.stoppedChildrenNotices["parent"], ["child"])

        controller.threadsChanged([makeThread("parent", title: "Coordinate", status: .running, activeRunID: "rp2", lastRunID: "rp2"), child])
        XCTAssertNil(controller.stoppedChildrenNotices["parent"], "it's working again, so there's nothing left over to say")
    }

    func testCarryOnMakesOneExplicitTryPreservesModelAndModeAndIncludesOffClaudeReminder() async throws {
        let (controller, backend, _) = makeController()
        let claudeFailed = makeThread("t-claude", status: .failed, lastRunID: "rc1", provider: "claudeAgent", model: "claude-opus-5-5")
        let offClaudeFailed = makeThread("t-off", status: .failed, lastRunID: "ro1", provider: "antigravity", model: "gemini-4-neon")
        let serverOffClaude = makeThread("t-srv", status: .failed, lastRunID: "rs1", provider: "antigravity", model: "gemini-4-neon", machine: .server)
        controller.threadsChanged([claudeFailed, offClaudeFailed, serverOffClaude])

        controller.messagesAction(.carryOn("t-claude"))
        controller.messagesAction(.carryOn("t-off"))
        controller.messagesAction(.carryOn("t-srv"))
        await until { backend.continuedRuns.count == 3 }

        XCTAssertTrue(backend.switched.isEmpty)
        XCTAssertTrue(backend.modesSet.isEmpty)
        let first = try XCTUnwrap(backend.continuedRuns.first { $0.threadID == "t-claude" })
        XCTAssertEqual(first.after, "rc1")
        XCTAssertNil(Prompts.ownWords(in: first.text))
        XCTAssertFalse(first.text.contains("CLAUDE.md"))

        let second = try XCTUnwrap(backend.continuedRuns.first { $0.threadID == "t-off" })
        XCTAssertTrue(second.text.contains("\(steve.folder)/CLAUDE.md"))
        XCTAssertTrue(second.text.contains("\(steve.folder)/.claude/settings.json"))

        let third = try XCTUnwrap(backend.continuedRuns.first { $0.threadID == "t-srv" })
        XCTAssertFalse(third.text.contains(steve.folder))

        backend.refusesContinues = true
        let failedAgain = makeThread("t-fail", status: .failed, lastRunID: "rf1")
        controller.threadsChanged([failedAgain])
        controller.messagesAction(.carryOn("t-fail"))
        await until { backend.continuedRuns.contains { $0.threadID == "t-fail" } && !controller.continuingThreads.contains("t-fail") }
        XCTAssertEqual(backend.continuedRuns.filter { $0.threadID == "t-fail" }.count, 1)
    }

    func testCarryOnAllEligibilityRequiresTwoRecentNonUserStoppedNonSettledNonLimitedFailures() async throws {
        let recentA = makeThread("a", status: .failed, lastRunID: "ra", endedAgo: 600)
        let recentB = makeThread("b", status: .interrupted, lastRunID: "rb", endedAgo: 1200)
        let userStopped = makeThread("u", status: .interrupted, lastRunID: "ru", endedAgo: 300)
        let old = makeThread("old", status: .failed, lastRunID: "rold", endedAgo: 7 * 3600)
        let settled = makeThread("settled", status: .failed, lastRunID: "rs", endedAgo: 300, isSettled: true)
        let limited = makeThread("limited", status: .failed, lastRunID: "rl", endedAgo: 300, stoppedByUsageLimit: true, usageLimitResetAt: now.addingTimeInterval(3600))
        let delegated = makeThread("del", status: .failed, lastRunID: "rd", endedAgo: 300, isDelegated: true)
        let router = makeThread("router", folder: "/router", status: .failed, lastRunID: "rr", endedAgo: 300)

        let book = ChannelBook.build(
            kittens: [steve],
            threads: [recentA, recentB, userStopped, old, settled, limited, delegated, router],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            withShades: ["router"],
            userStoppedRuns: ["u": "ru"],
            now: now
        )
        let eligible = book.carryOnAllEligible(at: now)
        XCTAssertEqual(Set(eligible.map(\.id)), ["a", "b"])
        XCTAssertTrue(book.canCarryOn(userStopped, at: now))
        XCTAssertFalse(book.canCarryOn(limited, at: now))
        XCTAssertFalse(book.canCarryOn(settled, at: now))
        XCTAssertFalse(book.canCarryOn(delegated, at: now))
        XCTAssertFalse(book.canCarryOn(router, at: now))

        let (controller, backend, _) = makeController()
        controller.inbox.noteStopped("u", run: "ru")
        controller.threadsChanged([recentA, recentB, userStopped, old, settled, limited])
        controller.messagesAction(.carryOnAll(["a", "b", "u", "old", "settled", "limited"]))
        await until { backend.continuedRuns.count == 2 }
        XCTAssertEqual(Set(backend.continuedRuns.map(\.threadID)), ["a", "b"])
    }

    func testMacComposerAndHeaderStopToggleAndStoppedChildrenNoticeClick() throws {
        let working = makeThread("t1", status: .running, activeRunID: "r1", lastRunID: "r1")
        let exchange = Exchange(id: "e1", asker: .you, askedAt: ago(30), ask: "Run checks")
        let workingBook = ChannelBook.build(
            kittens: [steve],
            threads: [working],
            transcripts: ["t1": [exchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            now: now
        )
        let pane = ChannelPane(role: .thread)
        var actions: [MessagesAction] = []
        pane.onAction = { actions.append($0) }
        let frame = NSRect(x: 0, y: 0, width: 780, height: 640)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        pane.frame = frame
        window.contentView = pane
        pane.show(.thread("t1", in: .channel(.of(steve))), in: workingBook, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        XCTAssertEqual(pane.composer.actionButton.symbol, "stop.fill")
        XCTAssertEqual(pane.composer.actionButton.accessibilityLabel(), CatWords.stop)
        try Press.click(pane.composer.actionButton)
        XCTAssertEqual(actions, [.stopThread("t1")])

        let headerStop = try XCTUnwrap(pane.header.buttons.first { $0.accessibilityLabel() == CatWords.stop })
        try Press.click(headerStop)
        XCTAssertEqual(actions, [.stopThread("t1"), .stopThread("t1")])

        pane.composer.textView.string = "Also check tests"
        pane.composer.textDidChange(Notification(name: NSText.didChangeNotification, object: pane.composer.textView))
        XCTAssertEqual(pane.composer.actionButton.symbol, "arrow.up")
        XCTAssertNotEqual(pane.composer.actionButton.accessibilityLabel(), CatWords.stop)

        pane.composer.textView.string = ""
        pane.composer.textDidChange(Notification(name: NSText.didChangeNotification, object: pane.composer.textView))
        XCTAssertEqual(pane.composer.actionButton.symbol, "stop.fill")

        let stopped = makeThread("t1", status: .interrupted, activeRunID: nil, lastRunID: "r1")
        let child = makeThread("c1", title: "Run tests", status: .running, activeRunID: "rc1", lastRunID: "rc1", startedByAgent: true)
        let stoppedBook = ChannelBook.build(
            kittens: [steve],
            threads: [stopped, child],
            transcripts: ["t1": [exchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            userStoppedRuns: ["t1": "r1"],
            stoppedChildren: ["t1": ["c1"]],
            now: now
        )
        pane.show(.thread("t1", in: .channel(.of(steve))), in: stoppedBook, isNewSelection: false)
        pane.layoutSubtreeIfNeeded()

        XCTAssertNil(pane.header.buttons.first { $0.accessibilityLabel() == CatWords.stop })
        XCTAssertEqual(pane.composer.actionButton.symbol, "arrow.up")
        let quietStopped = try XCTUnwrap(pane.shownStoppedRows.first { $0.message == CatWords.stopped })
        XCTAssertEqual(quietStopped.tone, .quiet)
        let carryOnBtn = try XCTUnwrap(quietStopped.actionControl)
        try Press.click(carryOnBtn)
        XCTAssertEqual(actions.last, .carryOn("t1"))

        let childrenNotice = try XCTUnwrap(pane.shownStoppedRows.first { $0.message.contains("1 thread it started is still working.") })
        XCTAssertEqual(childrenNotice.tone, .quiet)
        let stopChildBtn = try XCTUnwrap(childrenNotice.actionControl)
        XCTAssertEqual(stopChildBtn.accessibilityLabel(), CatWords.stopChildren(1))
        try Press.click(stopChildBtn)
        XCTAssertEqual(actions.last, .stopThreads(["c1"]))
        withExtendedLifetime(window) {}
    }

    func testActivityPageWiresStopCarryOnMutedStoppedAndCarryOnAllWithClicks() throws {
        let working = makeThread("w", title: "Working task", status: .running, activeRunID: "rw", lastRunID: "rw")
        let failedA = makeThread("fa", title: "Failed A", status: .failed, lastRunID: "ra", endedAgo: 120)
        let failedB = makeThread("fb", title: "Failed B", status: .failed, lastRunID: "rb", endedAgo: 180)
        let userStopped = makeThread("us", title: "Paused task", status: .interrupted, lastRunID: "ru", endedAgo: 240)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [working, failedA, failedB, userStopped],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            userStoppedRuns: ["us": "ru"],
            now: now
        )

        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 1080, height: 820))
        view.activityPage.now = { self.now }
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        let window = KeyWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.select(.activity)
        view.show(book)
        view.layoutSubtreeIfNeeded()

        let headerAll = try XCTUnwrap(view.activityPage.inProgressHeaderButton)
        XCTAssertEqual(headerAll.accessibilityLabel(), CatWords.carryOnAll(2))
        try Press.click(headerAll)
        if case .carryOnAll(let ids)? = actions.last {
            XCTAssertEqual(Set(ids), ["fa", "fb"])
        } else {
            XCTFail("expected carryOnAll action")
        }

        let workingRow = try XCTUnwrap(view.activityPage.progressRows.first { $0.thread.id == "w" })
        let stopBtn = try XCTUnwrap(workingRow.actions.first { $0.accessibilityLabel() == CatWords.stop })
        try Press.click(stopBtn)
        XCTAssertEqual(actions.last, .stopThread("w"))

        let failedRow = try XCTUnwrap(view.activityPage.progressRows.first { $0.thread.id == "fa" })
        let carryOnBtn = try XCTUnwrap(failedRow.actions.first { $0.accessibilityLabel() == CatWords.carryOn })
        try Press.click(carryOnBtn)
        XCTAssertEqual(actions.last, .carryOn("fa"))

        let pausedRow = try XCTUnwrap(view.activityPage.progressRows.first { $0.thread.id == "us" })
        XCTAssertTrue(pausedRow.isUserStopped)
        XCTAssertTrue(pausedRow.accessibilityLabel()?.contains(CatWords.stopped) == true)
        XCTAssertFalse(pausedRow.accessibilityLabel()?.contains("Nothing will wake this") == true)
        withExtendedLifetime(window) {}
    }

    func testPhoneViewAndPhoneAskRespectStaysOnMacIsolationForStopAndCarryOn() {
        let steveWorking = makeThread("sw", title: "Site work", status: .running, activeRunID: "rsw", lastRunID: "rsw")
        let steveFail1 = makeThread("sf1", title: "Fail 1", status: .failed, lastRunID: "rsf1", endedAgo: 100)
        let steveFail2 = makeThread("sf2", title: "Fail 2", status: .failed, lastRunID: "rsf2", endedAgo: 200)
        let hiddenCatWorking = makeThread("cw", title: "Fix: private", folder: nil, status: .running, activeRunID: "rcw", lastRunID: "rcw")
        let hiddenCatFailed = makeThread("cf", title: "Fix: failed", folder: nil, status: .failed, lastRunID: "rcf", endedAgo: 150)

        let book = ChannelBook.build(
            kittens: [steve],
            threads: [steveWorking, steveFail1, steveFail2, hiddenCatWorking, hiddenCatFailed],
            transcripts: [
                "sw": [Exchange(id: "e1", asker: .you, askedAt: ago(20), ask: "Go")],
                "sf1": [Exchange(id: "e2", asker: .you, askedAt: ago(100), ask: "Fix")],
            ],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(shadesWork: [hiddenCatWorking, hiddenCatFailed]),
            catsWork: ["cw", "cf"],
            now: now
        )

        let activity = PhoneView(PhonePlace("activity", in: book), in: book, now: now)
        let section = activity.rows.first { $0.kind == "section" && $0.title == CatWords.inProgress }
        XCTAssertEqual(section?.carryOnAll, 2)
        let hiddenWorkingRow = activity.rows.first { $0.kind == "issue" && $0.title == CatWords.shades && $0.detail?.contains("Working") == true }
        XCTAssertNil(hiddenWorkingRow?.stop)
        let visibleWorkingRow = activity.rows.first { $0.kind == "issue" && $0.stop == "sw" }
        XCTAssertNotNil(visibleWorkingRow)

        let threadView = PhoneView(PhonePlace(PhonePlace.key(.thread("sw", in: .channel(.of(steve)))), in: book), in: book, now: now)
        XCTAssertEqual(threadView.box?.stoppable, true)
        XCTAssertEqual(threadView.box?.threadID, "sw")

        let hiddenStop = PhoneAsk(act: "stop", id: "cw").action(in: book, newTopic: { "t" }, now: { self.now })
        XCTAssertNil(hiddenStop)
        let hiddenCarry = PhoneAsk(act: "carryOn", id: "cf").action(in: book, newTopic: { "t" }, now: { self.now })
        XCTAssertNil(hiddenCarry)
        let visibleStop = PhoneAsk(act: "stop", id: "sw").action(in: book, newTopic: { "t" }, now: { self.now })
        XCTAssertEqual(visibleStop?.action, .stopThread("sw"))
        let visibleAll = PhoneAsk(act: "carryOnAll").action(in: book, newTopic: { "t" }, now: { self.now })
        if case .carryOnAll(let ids)? = visibleAll?.action {
            XCTAssertEqual(Set(ids), ["sf1", "sf2"])
        } else {
            XCTFail("expected phone carryOnAll for visible threads only")
        }
    }
}
