import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class WorkStepAndStoppedTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "The website", covers: "the site", folder: "/k/steve")
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    override func tearDown() async throws {
        Motion.forced = nil
    }

    private func ago(_ seconds: TimeInterval) -> Date {
        now.addingTimeInterval(-seconds)
    }

    private func host(_ pane: ChannelPane, width: CGFloat = 760, height: CGFloat = 600) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        pane.frame = frame
        window.contentView = pane
        pane.layoutSubtreeIfNeeded()
        return window
    }

    @discardableResult
    private func click(at point: NSPoint, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
        let window = try XCTUnwrap(view.window, file: file, line: line)
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview ?? window.contentView, file: file, line: line)
        let spot = view.convert(point, to: nil)
        let target = try XCTUnwrap(root.hitTest(root.convert(spot, from: nil)), file: file, line: line)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
            type == .leftMouseDown ? target.mouseDown(with: event) : target.mouseUp(with: event)
        }
        return target
    }

    func testThinkingShowsShimmerAndRunningCatWithoutTypingDotsOrFold() throws {
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .running, model: "m", updatedAt: now, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: ago(20), ask: "Tidy it.", reply: nil, repliedAt: nil)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        let pane = ChannelPane(role: .thread)
        let window = host(pane)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let workRow = try XCTUnwrap(pane.views.compactMap { $0 as? WorkStepRow }.first)
        XCTAssertEqual(workRow.summary, CatWords.thinking)
        XCTAssertTrue(workRow.isSummaryShimmering)
        XCTAssertTrue(workRow.isCatPresent)
        XCTAssertNil(workRow.foldTrigger)
        XCTAssertFalse(pane.shownMessageRows.contains { $0.message.isStillGoing && $0.message.text == nil })
        withExtendedLifetime(window) {}
    }

    func testEveryRunOfAnAnswerSitsAtItRatherThanUnderWhatWasSaidLater() throws {
        let first = RunWork(id: "r1", exchangeID: "e1", startedAt: ago(300), endedAt: ago(280), movedAt: ago(280), taken: [.read: 4])
        let second = RunWork(id: "r2", exchangeID: "e1", startedAt: ago(270), endedAt: ago(250), movedAt: ago(250), taken: [.edit: 2])
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let said = [
            Exchange(id: "e1", asker: .you, askedAt: ago(310), ask: "Tidy it.", reply: "Tidied.", repliedAt: ago(240)),
            Exchange(id: "e2", asker: .you, askedAt: ago(100), ask: "Thanks.", reply: "Any time.", repliedAt: ago(90)),
        ]
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": said], runs: ["t1": [first, second]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        let pane = ChannelPane(role: .thread)
        let window = host(pane)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let work = pane.views.compactMap { $0 as? WorkStepRow }.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(work.map(\.summary), ["Worked through 4 steps", "Worked through 2 steps"])
        let reply = try XCTUnwrap(pane.shownMessageRows.first { $0.message.id == "e1:reply" })
        for row in work { XCTAssertLessThan(row.frame.minY, reply.frame.minY, "\(row.summary) is over the answer it led to") }
        withExtendedLifetime(window) {}
    }

    func testASecondRunUnderWayIsShownInsteadOfThinking() {
        let first = RunWork(id: "r1", exchangeID: "e1", startedAt: ago(300), endedAt: ago(280), movedAt: ago(280), taken: [.read: 4])
        let second = RunWork(id: "r2", exchangeID: "e1", startedAt: ago(30), movedAt: ago(5), taken: [.command: 1], latest: RunWork.Latest(kind: .command, since: ago(10)))
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .running, model: "m", updatedAt: now, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: ago(310), ask: "Tidy it.", reply: nil, repliedAt: nil)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], runs: ["t1": [first, second]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        let pane = ChannelPane(role: .thread)
        let window = host(pane)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let work = pane.views.compactMap { $0 as? WorkStepRow }
        XCTAssertEqual(work.count, 2, "the finished run and the one under way")
        XCTAssertFalse(work.contains { $0.summary == CatWords.thinking }, "what it's doing says it's working")
        XCTAssertEqual(work.last?.isCatPresent, true)
        withExtendedLifetime(window) {}
    }

    func testActiveRunShowsShimmerLiveSublinesAndStopsUnderReduceMotion() throws {
        Motion.forced = false
        let run = RunWork(
            id: "r1",
            exchangeID: "e1",
            startedAt: ago(130),
            movedAt: ago(5),
            taken: [.read: 2, .command: 1],
            latest: RunWork.Latest(kind: .command, inARow: 2, since: ago(10), endedAt: nil),
            subtasks: RunWork.Latest(kind: .subtask, inARow: 1, since: ago(20), endedAt: nil),
            checklist: [
                RunWork.ListedStep("Inspect layout", state: .done),
                RunWork.ListedStep("Run swift test", state: .underWay, since: ago(10)),
                RunWork.ListedStep("Open pull request", state: .waiting),
            ]
        )
        let look = ChannelSpeakerLook(.kitten(steve.id), in: ChannelBook.build(kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, now: now))
        let row = WorkStepRow(run: run, look: look, isGoing: true, now: now)
        let frame = NSRect(x: 0, y: 0, width: 720, height: row.fit(width: 720))
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        row.frame = frame
        window.contentView = row
        row.layoutSubtreeIfNeeded()

        XCTAssertEqual(row.summary, "Running commands…")
        XCTAssertTrue(row.isSummaryShimmering)
        XCTAssertTrue(row.isCatPresent)
        XCTAssertEqual(row.liveLineCount, 2)
        XCTAssertFalse(row.isDetailsBuilt)
        XCTAssertTrue(row.hasPlanCard)
        XCTAssertFalse(row.planCardFrame.isEmpty)
        XCTAssertTrue(row.accessibilityLabel()?.contains("To-dos, 1 of 3") == true)

        Motion.forced = true
        let calm = WorkStepRow(run: run, look: look, isGoing: true, now: now)
        let calmHeight = calm.fit(width: 720)
        calm.frame = NSRect(x: 0, y: 0, width: 720, height: calmHeight)
        window.contentView = calm
        calm.layoutSubtreeIfNeeded()
        XCTAssertFalse(calm.isSummaryShimmerRunning)
        let cat = try XCTUnwrap(calm.subviews.compactMap { $0 as? RunningCatView }.first)
        XCTAssertFalse(cat.isAnimating)
    }

    func testFinishedWorkFoldBuildsDetailsLazilyTogglesByClickAndSpaceAndPersistsAcrossRedraw() throws {
        let run = RunWork(
            id: "r1",
            exchangeID: "e1",
            startedAt: ago(150),
            endedAt: ago(30),
            movedAt: ago(30),
            taken: [.read: 2, .edit: 1, .command: 1]
        )
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: ago(160), ask: "Tidy it.", reply: "Done.", repliedAt: ago(25))
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], runs: ["t1": [run]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        let pane = ChannelPane(role: .thread)
        let window = host(pane)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let workRow = try XCTUnwrap(pane.views.compactMap { $0 as? WorkStepRow }.first)
        XCTAssertEqual(workRow.summary, "Worked through 4 steps")
        XCTAssertFalse(workRow.isSummaryShimmering)
        XCTAssertFalse(workRow.isCatPresent)
        XCTAssertFalse(workRow.isExpanded)
        XCTAssertFalse(workRow.isDetailsBuilt)
        let collapsedHeight = workRow.frame.height
        let trigger = try XCTUnwrap(workRow.foldTrigger)

        let hit = try click(at: NSPoint(x: trigger.bounds.midX, y: trigger.bounds.midY), in: trigger)
        XCTAssertTrue(hit === trigger)
        XCTAssertTrue(workRow.isExpanded)
        XCTAssertTrue(workRow.isDetailsBuilt)
        XCTAssertGreaterThan(workRow.frame.height, collapsedHeight)

        let updatedExchange = Exchange(id: "e1", asker: .you, askedAt: ago(160), ask: "Tidy it.", reply: "Done and verified.", repliedAt: ago(20))
        let nextBook = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [updatedExchange]], runs: ["t1": [run]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: nextBook, isNewSelection: false)
        pane.layoutSubtreeIfNeeded()
        let redrawn = try XCTUnwrap(pane.views.compactMap { $0 as? WorkStepRow }.first)
        XCTAssertTrue(redrawn.isExpanded)

        let redrawnTrigger = try XCTUnwrap(redrawn.foldTrigger)
        let space = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        redrawnTrigger.keyDown(with: space)
        XCTAssertFalse(redrawn.isExpanded)
        withExtendedLifetime(window) {}
    }

    func testStoppedNoticeHasNonRedBodyTriesAgainWhenAllowedAndDismissesByClickAndEscape() throws {
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .failed, model: "m", updatedAt: now, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: ago(60), ask: "Tidy it.", reply: nil, repliedAt: ago(50), failure: "Ran out of time.")
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], isReading: false, unreadable: 0, cantReachT3: false, now: now)
        let pane = ChannelPane(role: .thread)
        var paneActions: [MessagesAction] = []
        pane.onAction = { paneActions.append($0) }
        let window = host(pane)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let stopped = try XCTUnwrap(pane.views.compactMap { $0 as? StoppedNoticeRow }.first)
        XCTAssertEqual(stopped.message, "Ran out of time.")
        let threadCarryOn = try XCTUnwrap(stopped.actionControl)
        XCTAssertEqual(threadCarryOn.accessibilityLabel(), CatWords.carryOn)
        try click(at: NSPoint(x: threadCarryOn.bounds.midX, y: threadCarryOn.bounds.midY), in: threadCarryOn)
        XCTAssertEqual(paneActions, [.carryOn("t1")])
        let color = stopped.textBlocks.first?.view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, MessagesInk.text)

        let dismiss = stopped.dismissControl
        try click(at: NSPoint(x: dismiss.bounds.midX, y: dismiss.bounds.midY), in: dismiss)
        XCTAssertTrue(pane.views.compactMap { $0 as? StoppedNoticeRow }.isEmpty)

        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: false)
        XCTAssertTrue(pane.views.compactMap { $0 as? StoppedNoticeRow }.isEmpty)

        let secondPane = ChannelPane(role: .thread)
        let secondWindow = host(secondPane)
        secondPane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        secondPane.layoutSubtreeIfNeeded()
        XCTAssertEqual(secondPane.views.compactMap { $0 as? StoppedNoticeRow }.count, 1)

        XCTAssertTrue(secondWindow.makeFirstResponder(secondPane.composer.textView))
        secondPane.cancelOperation(nil)
        XCTAssertEqual(secondPane.views.compactMap { $0 as? StoppedNoticeRow }.count, 1)

        XCTAssertTrue(secondWindow.makeFirstResponder(secondPane.list))
        secondPane.cancelOperation(nil)
        XCTAssertTrue(secondPane.views.compactMap { $0 as? StoppedNoticeRow }.isEmpty)

        let retryable = SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "s1", kind: .ask, speaker: .you, text: nil, at: ago(10), threadID: "t1", threadTitle: "Tidy", failure: "Couldn't send it."))
        let retryBook = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], isReading: false, unreadable: 0, cantReachT3: false, sent: [retryable], now: now)
        let thirdPane = ChannelPane(role: .thread)
        var actions: [String] = []
        thirdPane.onAction = { actions.append(String(describing: $0)) }
        let thirdWindow = host(thirdPane)
        thirdPane.show(.thread("t1", in: .channel(.of(steve))), in: retryBook, isNewSelection: true)
        thirdPane.layoutSubtreeIfNeeded()

        let retryNotice = try XCTUnwrap(thirdPane.views.compactMap { $0 as? StoppedNoticeRow }.first { $0.noticeID == "s1:ask" })
        let carryOn = try XCTUnwrap(retryNotice.actionControl)
        XCTAssertEqual(carryOn.accessibilityLabel(), "Carry on")
        try click(at: NSPoint(x: carryOn.bounds.midX, y: carryOn.bounds.midY), in: carryOn)
        XCTAssertEqual(actions, [String(describing: MessagesAction.tryAgain("s1"))])
        withExtendedLifetime((window, secondWindow, thirdWindow)) {}
    }

    func testEmbeddedFailureCardInMessageRowUsesBodyTextColorAndDismissesCleanly() throws {
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let failed = SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "s2", kind: .ask, speaker: .you, text: "Ship it today?", at: ago(10), threadID: "", threadTitle: "", failure: "Couldn't send it."))
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, sent: [failed], now: now)
        let pane = ChannelPane(role: .place)
        var actions: [String] = []
        pane.onAction = { actions.append(String(describing: $0)) }
        let window = host(pane)
        pane.show(.channel(.of(steve)), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let row = try XCTUnwrap(pane.shownMessageRows.first { $0.message.id == "s2:ask" })
        XCTAssertTrue(row.hasVisibleFailure)
        let failureBlock = try XCTUnwrap(row.textBlocks.last)
        XCTAssertEqual(failureBlock.view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, MessagesInk.text)

        let buttons = row.subviews.compactMap { $0 as? QuietButton }
        let tryButton = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == "Try again" })
        try click(at: NSPoint(x: tryButton.bounds.midX, y: tryButton.bounds.midY), in: tryButton)
        XCTAssertEqual(actions, [String(describing: MessagesAction.tryAgain("s2"))])

        let dismiss = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == "Dismiss" })
        let fullHeight = row.frame.height
        try click(at: NSPoint(x: dismiss.bounds.midX, y: dismiss.bounds.midY), in: dismiss)
        XCTAssertFalse(row.hasVisibleFailure)
        XCTAssertLessThan(row.frame.height, fullHeight)
        XCTAssertFalse(row.accessibilityLabel()?.contains("Couldn't send it.") == true)
        withExtendedLifetime(window) {}
    }
}
