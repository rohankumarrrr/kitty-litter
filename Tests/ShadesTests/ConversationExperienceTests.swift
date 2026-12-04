import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ConversationExperienceTests: XCTestCase {
    private let forced = Motion.forced
    private let seen = MotionLoop.isSeen
    private var windows: [NSWindow] = []
    private let steve = Kitten(name: "Steve", role: "Developer", covers: "", folder: "/k/steve")
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        Motion.forced = false
        MotionLoop.isSeen = { _ in true }
    }

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        Motion.forced = forced
        MotionLoop.isSeen = seen
    }

    private func host(_ view: NSView, width: CGFloat = 760, height: CGFloat = 460) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func makeBook(
        threadID: String = "t1",
        exchanges: [Exchange],
        isReading: Bool = false,
        sent: [SentMessage] = [],
        status: AgentStatus = .completed
    ) -> ChannelBook {
        let thread = AgentThread(
            id: threadID,
            title: "Work",
            projectTitle: "Steve",
            status: status,
            model: "m",
            updatedAt: base,
            projectPath: "/k/steve"
        )
        return ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: [threadID: exchanges],
            isReading: isReading,
            unreadable: 0,
            cantReachT3: false,
            sent: sent
        )
    }

    private func longExchanges(count: Int, prefix: String = "turn") -> [Exchange] {
        (0..<count).map { index in
            let at = base.addingTimeInterval(TimeInterval(index * 60))
            return Exchange(
                id: "\(prefix)-\(index)",
                asker: .you,
                askedAt: at,
                ask: "User turn \(index): explain the layout details for section \(index).",
                reply: "Assistant reply \(index): " + String(repeating: "Detailed explanation of the conversation layout and typography. ", count: 4),
                repliedAt: at.addingTimeInterval(10)
            )
        }
    }

    private func click(_ target: NSView, in root: NSView) throws {
        let mid = NSPoint(x: target.bounds.midX, y: target.bounds.midY)
        let point = target.convert(mid, to: root.superview)
        let hit = root.hitTest(point)
        XCTAssertTrue(hit === target || hit?.isDescendant(of: target) == true)
        let inWindow = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        let winNum = root.window?.windowNumber ?? 0
        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: inWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: winNum,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let up = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: inWindow,
            modifierFlags: [],
            timestamp: 0.01,
            windowNumber: winNum,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 0
        ))
        target.mouseDown(with: down)
        target.mouseUp(with: up)
    }

    func testInputDrivenFollowingPausesOnWheelDragKeysSelectionAndResumesViaScrollAndButton() throws {
        Motion.forced = true
        let pane = ChannelPane(role: .thread)
        _ = host(pane, width: 760, height: 420)
        let book = makeBook(exchanges: longExchanges(count: 10))
        pane.show(.thread("t1", in: .channel(.of(steve))), in: book, isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        XCTAssertTrue(pane.isFollowing)
        XCTAssertNil(pane.scrollBottomButton)
        XCTAssertNil(pane.bottomFade)
        XCTAssertGreaterThan(pane.document.frame.height, pane.visibleHeight)

        let upWheel = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: 24,
            wheel2: 0,
            wheel3: 0
        ).flatMap(NSEvent.init(cgEvent:)))
        pane.handleScrollWheel(upWheel)
        XCTAssertFalse(pane.isFollowing)

        pane.scrollOffset = max(pane.bottomOffset - 220, 0)
        pane.layoutSubtreeIfNeeded()
        XCTAssertFalse(pane.isFollowing)
        let button = try XCTUnwrap(pane.scrollBottomButton)
        let fade = try XCTUnwrap(pane.bottomFade)
        XCTAssertEqual(button.frame.width, 28, accuracy: 0.5)
        XCTAssertEqual(button.frame.height, 28, accuracy: 0.5)
        XCTAssertEqual(fade.frame.height, 96, accuracy: 0.5)
        XCTAssertNil(fade.hitTest(NSPoint(x: fade.frame.midX, y: fade.frame.midY)))

        try click(button, in: pane)
        XCTAssertTrue(pane.isFollowing)
        XCTAssertEqual(pane.scrollOffset, pane.bottomOffset, accuracy: 1)
        XCTAssertNil(pane.scrollBottomButton)
        XCTAssertNil(pane.bottomFade)

        pane.handleScrollerDrag()
        XCTAssertFalse(pane.isFollowing)
        pane.scrollOffset = max(pane.bottomOffset - 200, 0)
        let spaceButton = try XCTUnwrap(pane.scrollBottomButton)
        let space = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: pane.window?.windowNumber ?? 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
        spaceButton.keyDown(with: space)
        XCTAssertTrue(pane.isFollowing)
        XCTAssertEqual(pane.scrollOffset, pane.bottomOffset, accuracy: 1)

        pane.listFocused(true)
        pane.step(-1)
        XCTAssertFalse(pane.isFollowing)

        pane.scrollToBottom()
        XCTAssertTrue(pane.isFollowing)
        let textView = try XCTUnwrap(pane.shownMessageRows.last?.subviews.compactMap { $0 as? NSTextView }.first)
        pane.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: min(5, textView.string.count)))
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: textView)
        XCTAssertFalse(pane.isFollowing)
        pane.scrollOffset = max(pane.bottomOffset - 20, 0)
        pane.scrollOffset = pane.bottomOffset
        XCTAssertFalse(pane.isFollowing)
    }

    func testSendingGlidesSentMessageNearTopWithShrinkingTailRoomAndSkipsShortOrHistory() throws {
        Motion.forced = true
        let shortPane = ChannelPane(role: .thread)
        _ = host(shortPane, width: 760, height: 900)
        let first = Exchange(id: "s0", asker: .you, askedAt: base, ask: "Hi", reply: "Hello", repliedAt: base.addingTimeInterval(5))
        shortPane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: [first]), isNewSelection: true)
        shortPane.noteUserSend()
        let second = Exchange(id: "s1", asker: .you, askedAt: base.addingTimeInterval(10), ask: "Second short message", reply: nil, repliedAt: nil)
        shortPane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: [first, second]), isNewSelection: false)
        XCTAssertLessThanOrEqual(shortPane.rawContentHeight, shortPane.visibleHeight)
        XCTAssertEqual(shortPane.tailRoom, 0, accuracy: 0.5)
        XCTAssertNil(shortPane.sentAnchorMessageID)

        let pane = ChannelPane(role: .thread)
        _ = host(pane, width: 760, height: 520)
        var history = longExchanges(count: 8)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: history), isNewSelection: true)
        pane.layoutSubtreeIfNeeded()

        let lateHistory = Exchange(id: "late", asker: .you, askedAt: base.addingTimeInterval(1000), ask: "Late synced message", reply: nil, repliedAt: nil)
        history.append(lateHistory)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: history), isNewSelection: false)
        XCTAssertEqual(pane.tailRoom, 0, accuracy: 0.5)
        XCTAssertNil(pane.sentAnchorMessageID)

        pane.noteUserSend()
        let optimistic = ChannelMessage(
            exchangeID: "opt",
            kind: .ask,
            speaker: .you,
            text: "Fresh question from composer",
            at: base.addingTimeInterval(1100),
            threadID: "t1",
            threadTitle: "Work",
            isSending: true
        )
        let sentEntry = SentMessage(channel: .of(steve), message: optimistic, isReply: true)
        pane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: history, sent: [sentEntry]), isNewSelection: false)

        XCTAssertEqual(pane.sentAnchorMessageID, optimistic.id)
        XCTAssertGreaterThan(pane.tailRoom, 100)
        let initialTailRoom = pane.tailRoom
        let optimisticIndex = try XCTUnwrap(pane.views.firstIndex { ($0 as? MessageRowView)?.message.id == optimistic.id })
        let anchorMinY = pane.frames[optimisticIndex].minY
        XCTAssertEqual(anchorMinY - pane.scrollOffset, ChannelPane.peekAboveSend, accuracy: 1.5)

        let persisted = Exchange(
            id: "persisted",
            asker: .you,
            askedAt: base.addingTimeInterval(1100),
            ask: "Fresh question from composer",
            reply: "First short paragraph of reply.",
            repliedAt: base.addingTimeInterval(1105)
        )
        pane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: history + [persisted]), isNewSelection: false)
        XCTAssertNotNil(pane.sentAnchorMessageID)
        XCTAssertLessThan(pane.tailRoom, initialTailRoom)
        let persistedIndex = try XCTUnwrap(pane.views.firstIndex { ($0 as? MessageRowView)?.message.id == pane.sentAnchorMessageID })
        XCTAssertEqual(pane.frames[persistedIndex].minY - pane.scrollOffset, ChannelPane.peekAboveSend, accuracy: 1.5)

        let longReply = Exchange(
            id: "persisted",
            asker: .you,
            askedAt: base.addingTimeInterval(1100),
            ask: "Fresh question from composer",
            reply: String(repeating: "A very long streaming reply paragraph that fills the entire viewport below the sent prompt.\n\n", count: 14),
            repliedAt: base.addingTimeInterval(1120)
        )
        pane.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: history + [longReply]), isNewSelection: false)
        XCTAssertEqual(pane.tailRoom, 0, accuracy: 0.5)
        XCTAssertNil(pane.sentAnchorMessageID)
    }

    func testOpeningSkeletonStaggerAndTwentyConversationCache() throws {
        let pane = ChannelPane(role: .thread)
        _ = host(pane, width: 760, height: 500)
        let selection = ChannelSelection.thread("t-first", in: .channel(.of(steve)))

        pane.show(selection, in: makeBook(threadID: "t-first", exchanges: [], isReading: true), isNewSelection: true)
        let skeleton = try XCTUnwrap(pane.skeletonView)
        XCTAssertTrue(skeleton.isShimmerRunning)
        XCTAssertFalse(pane.isConversationCached(.thread("t-first")))

        Motion.forced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        XCTAssertTrue(runMainLoop { !skeleton.isShimmerRunning })
        Motion.forced = false

        pane.show(selection, in: makeBook(threadID: "t-first", exchanges: longExchanges(count: 6)), isNewSelection: false)
        XCTAssertNil(pane.skeletonView)
        XCTAssertTrue(pane.isConversationCached(.thread("t-first")))
        let animatedRows = pane.views.filter { !Motion.flight(of: $0).isEmpty }
        XCTAssertGreaterThan(animatedRows.count, 0)
        XCTAssertLessThanOrEqual(animatedRows.count, 8)

        let second = ChannelSelection.thread("t-second", in: .channel(.of(steve)))
        pane.show(second, in: makeBook(threadID: "t-second", exchanges: longExchanges(count: 2)), isNewSelection: true)
        pane.show(selection, in: makeBook(threadID: "t-first", exchanges: [], isReading: true), isNewSelection: true)
        XCTAssertNil(pane.skeletonView)

        pane.show(selection, in: makeBook(threadID: "t-first", exchanges: longExchanges(count: 6)), isNewSelection: false)
        XCTAssertTrue(pane.views.allSatisfy { Motion.flight(of: $0).isEmpty })

        for index in 0..<22 {
            let id = "cache-\(index)"
            let sel = ChannelSelection.thread(id, in: .channel(.of(steve)))
            let exchange = Exchange(id: "e-\(index)", asker: .you, askedAt: base, ask: "Hi \(index)", reply: "Ok", repliedAt: base.addingTimeInterval(2))
            pane.show(sel, in: makeBook(threadID: id, exchanges: [exchange]), isNewSelection: true)
        }
        XCTAssertEqual(pane.visitedConversations.count, ChannelPane.cachedConversationsLimit)
        XCTAssertFalse(pane.isConversationCached(.thread("cache-0")))
        XCTAssertFalse(pane.isConversationCached(.thread("cache-1")))
        XCTAssertTrue(pane.isConversationCached(.thread("cache-2")))
        XCTAssertTrue(pane.isConversationCached(.thread("cache-21")))
    }

    func testStreamingRevealPacesByWordClosesHalfWrittenMarkdownAndObeysHistoryAndReduceMotion() {
        let start = base
        let history = StreamingReveal(initialText: "Already written reply.", isHistory: true, now: start)
        XCTAssertTrue(history.isCaughtUp)
        XCTAssertEqual(history.shownText, "Already written reply.")

        Motion.forced = true
        let reduced = StreamingReveal(initialText: "Instant under Reduce Motion.", isHistory: false, now: start)
        XCTAssertTrue(reduced.isCaughtUp)
        XCTAssertEqual(reduced.shownText, "Instant under Reduce Motion.")
        Motion.forced = false

        let live = StreamingReveal(initialText: "Hello world partial", isHistory: false, now: start)
        XCTAssertEqual(live.shownCount, 0)
        XCTAssertTrue(live.tick(now: start.addingTimeInterval(0.05)))
        XCTAssertFalse(live.shownText.contains("partial"))
        XCTAssertTrue(live.shownText.hasSuffix(" "))

        XCTAssertTrue(live.tick(now: start.addingTimeInterval(0.30)))
        XCTAssertTrue(live.shownText.contains("partial"))

        let backlog = "Hello world partial " + String(repeating: "word ", count: 80)
        live.append(fullText: backlog, finished: false, now: start.addingTimeInterval(0.30))
        var clock = start.addingTimeInterval(0.30)
        let beforeBurst = live.shownCount
        for _ in 0..<15 {
            clock = clock.addingTimeInterval(0.03)
            live.tick(now: clock)
        }
        XCTAssertGreaterThan(live.shownCount - beforeBurst, 200)
        for _ in 0..<20 {
            clock = clock.addingTimeInterval(0.03)
            live.tick(now: clock)
        }
        XCTAssertTrue(live.isCaughtUp)

        let ending = backlog + "final sentence here."
        live.append(fullText: ending, finished: true, now: clock)
        for _ in 0..<12 {
            clock = clock.addingTimeInterval(0.03)
            live.tick(now: clock)
        }
        XCTAssertTrue(live.isCaughtUp)
        XCTAssertEqual(live.shownText, ending)

        XCTAssertEqual(StreamingReveal.closeMarkdown("Check **bold"), "Check **bold**")
        XCTAssertEqual(StreamingReveal.closeMarkdown("Run `swift test"), "Run `swift test`")
        XCTAssertEqual(StreamingReveal.closeMarkdown("```swift\nlet x = 1"), "```swift\nlet x = 1\n```")
        XCTAssertEqual(StreamingReveal.closeMarkdown("Already **closed** and `done`"), "Already **closed** and `done`")
    }

    func testTranscriptRailVisibilityActiveMarkPreviewAndInstantJump() throws {
        Motion.forced = true
        let narrow = ChannelPane(role: .thread)
        _ = host(narrow, width: 760, height: 420)
        narrow.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: longExchanges(count: 8)), isNewSelection: true)
        XCTAssertNil(narrow.transcriptRail)

        let oneTurn = ChannelPane(role: .thread)
        _ = host(oneTurn, width: 960, height: 420)
        oneTurn.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: longExchanges(count: 1)), isNewSelection: true)
        XCTAssertNil(oneTurn.transcriptRail)

        let shortWide = ChannelPane(role: .thread)
        _ = host(shortWide, width: 960, height: 900)
        let twoShort = [
            Exchange(id: "a", asker: .you, askedAt: base, ask: "One", reply: "Reply one", repliedAt: base.addingTimeInterval(2)),
            Exchange(id: "b", asker: .you, askedAt: base.addingTimeInterval(10), ask: "Two", reply: "Reply two", repliedAt: base.addingTimeInterval(12))
        ]
        shortWide.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: twoShort), isNewSelection: true)
        XCTAssertNil(shortWide.transcriptRail)

        let wide = ChannelPane(role: .thread)
        _ = host(wide, width: 980, height: 460)
        wide.show(.thread("t1", in: .channel(.of(steve))), in: makeBook(exchanges: longExchanges(count: 8)), isNewSelection: true)
        wide.layoutSubtreeIfNeeded()

        let rail = try XCTUnwrap(wide.transcriptRail)
        XCTAssertEqual(rail.marks.count, 8)
        XCTAssertEqual(rail.frame.minX, 8, accuracy: 0.5)
        XCTAssertLessThanOrEqual(rail.frame.height, min(wide.scroll.frame.height * 0.6, 512) + 0.5)
        let bottomActive = rail.activeID

        let firstMark = try XCTUnwrap(rail.marks.first)
        let dummy = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: wide.window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        ))
        firstMark.mouseEntered(with: dummy)
        let preview = try XCTUnwrap(wide.railPreview)
        XCTAssertEqual(preview.frame.width, 320, accuracy: 0.5)
        firstMark.mouseExited(with: dummy)
        XCTAssertNil(wide.railPreview)

        try click(firstMark, in: wide)
        XCTAssertFalse(wide.isFollowing)
        XCTAssertEqual(rail.activeID, firstMark.messageID)
        XCTAssertNotEqual(rail.activeID, bottomActive)
        let jumpedIndex = try XCTUnwrap(wide.items.firstIndex { $0.messageID == firstMark.messageID })
        let expectedY = max(wide.frames[jumpedIndex - wide.first].minY - Opal.Space.row, 0)
        XCTAssertEqual(wide.scrollOffset, expectedY, accuracy: 1.5)
    }
}
