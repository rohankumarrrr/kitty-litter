import AppKit
import Carbon.HIToolbox
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class EscapeDismissalTests: XCTestCase {
    private final class HiddenPanel: QuietPanel {
        var key = false {
            didSet { Press.keyWindow = key ? self : nil }
        }
        private var shown = false
        override var isVisible: Bool { shown }
        override var isKeyWindow: Bool { key }
        override func orderFrontRegardless() { shown = true }
        override func orderFront(_ sender: Any?) { shown = true }
        override func makeKeyAndOrderFront(_ sender: Any?) { shown = true }
        override func makeKey() {}
        override func orderOut(_ sender: Any?) { shown = false }
    }

    private let screen = NSRect(x: 0, y: 0, width: 1200, height: 800)
    private let motion = Motion.forced
    private let claimsKeys = Hotkeys.shared.claimsKeys
    private let offstage = Offstage.isOn

    override func setUp() {
        Motion.forced = true
        Hotkeys.shared.claimsKeys = false
        Offstage.isOn = true
    }

    override func tearDown() {
        Motion.forced = motion
        Hotkeys.shared.claimsKeys = claimsKeys
        Offstage.isOn = offstage
        Press.keyWindow = nil
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    private func makeController(stage: AppStage) -> AppController {
        let log = Log()
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                routerFolder: { "/shades/router" }
            ),
            stage: stage
        )
        stage.controller = controller
        return controller
    }

    func testEscWhileBubbleTextViewHasFocusDismissesTheBubble() throws {
        let panel = HiddenPanel(allowsKey: true)
        let bubble = BubbleController(panel: panel)
        bubble.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
        var dismissed: [Bool] = []
        bubble.onDismiss = { dismissed.append($0) }
        defer { bubble.hide() }

        bubble.show(.reply(text: "Recent chat reply.", done: true, threadID: "t1", note: nil))
        panel.key = true
        XCTAssertTrue(panel.makeFirstResponder(bubble.view.textView))
        try Press.key("\u{1b}", keyCode: 53, on: bubble.view.textView)

        XCTAssertEqual(dismissed, [false])
    }

    func testEscWhileBubbleButtonHasFocusDismissesTheBubble() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let panel = HiddenPanel(allowsKey: true)
        let bubble = BubbleController(panel: panel)
        bubble.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
        var dismissed: [Bool] = []
        bubble.onDismiss = { dismissed.append($0) }
        defer { bubble.hide() }

        bubble.show(.notice(caption: "Steve finished", text: "Recent chat summary.", threadID: "t1"))
        let open = try XCTUnwrap(bubble.view.subviews.compactMap { $0 as? QuietButton }.first)
        panel.key = true
        XCTAssertTrue(panel.makeFirstResponder(open))
        try Press.key("\u{1b}", keyCode: 53, on: open)

        XCTAssertEqual(dismissed, [false])
    }

    func testEscWhileAskBoxMicHasFocusCancelsTheAskBox() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let panel = HiddenPanel(allowsKey: true)
        let input = InputPanel(panel: panel)
        input.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
        var cancelled = 0
        panel.key = true
        input.show(InputRequest(placeholder: "Ask", allowsEmpty: false, onSubmit: { _ in }, onCancel: { cancelled += 1 }))
        XCTAssertTrue(panel.makeFirstResponder(input.mic))
        try Press.key("\u{1b}", keyCode: 53, on: input.mic)

        XCTAssertFalse(input.isVisible)
        XCTAssertEqual(cancelled, 1)
    }

    func testFadingOutInputPanelDoesNotSwallowEscMeantForTheBubble() {
        Motion.forced = false
        let stage = AppStage(cat: CatController())
        let controller = makeController(stage: stage)
        defer {
            stage.bubble.hide()
            stage.input.hide()
        }

        controller.post(caption: "Steve finished", text: "Recent chat reply.", threadID: "t1")
        XCTAssertTrue(stage.bubble.isVisible)

        stage.input.panel.fadeIn()
        stage.input.panel.fadeOut()
        XCTAssertTrue(stage.input.panel.isVisible)

        stage.handleEscape(from: .hotkey)
        XCTAssertFalse(stage.bubble.isVisible)
        XCTAssertFalse(stage.bubble.panel.isVisible)
        XCTAssertNil(controller.currentBubble)
        stage.input.panel.orderOut(nil)
    }

    func testEscInChannelsWindowWithNothingToCloseDismissesVisibleBubble() {
        let stage = AppStage(cat: CatController())
        let controller = makeController(stage: stage)
        defer { stage.bubble.hide() }

        stage.channels.view.show(ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting()))
        controller.post(caption: "Steve finished", text: "Recent chat reply.", threadID: "t1")
        XCTAssertTrue(stage.bubble.isVisible)

        XCTAssertTrue(stage.channels.view.perform(.escape))
        XCTAssertFalse(stage.bubble.isVisible)
        XCTAssertNil(controller.currentBubble)
    }

    func testEscapeHotkeyRegistersNonExclusivelyAndRetriesOnSubsequentBubbleUpdates() throws {
        let hotkeys = Hotkeys()
        hotkeys.claimsKeys = false
        var calls: [(keyCode: Int, modifiers: Int, exclusive: Bool)] = []
        var allow = false
        hotkeys.allowUnclaimedRegistration = { keyCode, modifiers, exclusive in
            calls.append((keyCode, modifiers, exclusive))
            return allow
        }
        let stage = AppStage(cat: CatController(), hotkeys: hotkeys)
        let controller = makeController(stage: stage)
        defer { stage.bubble.hide() }

        controller.reply = AppController.Reply(text: "Half", done: false)
        controller.renderBubble()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].keyCode, kVK_Escape)
        XCTAssertEqual(calls[0].modifiers, 0)
        XCTAssertFalse(calls[0].exclusive)
        XCTAssertTrue(hotkeys.registeredIDs.isEmpty)

        allow = true
        controller.reply = AppController.Reply(text: "Half way there.", done: true)
        controller.renderBubble()
        let id = try XCTUnwrap(hotkeys.registeredIDs.first)
        hotkeys.trigger(id)

        XCTAssertFalse(stage.bubble.isVisible)
        XCTAssertNil(controller.currentBubble)
        XCTAssertTrue(hotkeys.registeredIDs.isEmpty)
    }

    func testEventTapEscapeDismissesWhenHotkeyMissesAndDeduplicatesAcrossSources() throws {
        let hotkeys = Hotkeys()
        hotkeys.claimsKeys = false
        var now: TimeInterval = 10
        let stage = AppStage(cat: CatController(), hotkeys: hotkeys)
        stage.escapeClock = { now }
        let controller = makeController(stage: stage)
        defer { stage.bubble.hide() }

        controller.post(caption: "First", text: "Message one.", threadID: "t1")
        controller.post(caption: "Second", text: "Message two.", threadID: "t2")
        let id = try XCTUnwrap(hotkeys.registeredIDs.first)

        hotkeys.trigger(id)
        now += 0.005
        stage.escapeFromEventTap()
        XCTAssertEqual(controller.notices.map(\.caption), ["Second"])
        XCTAssertTrue(stage.bubble.isVisible)

        now += 0.2
        stage.escapeFromEventTap()
        XCTAssertTrue(controller.notices.isEmpty)
        XCTAssertFalse(stage.bubble.isVisible)
    }

    func testEventTapBeforeHotkeyDeduplicatesAndLeavesSecondBubbleUp() throws {
        let hotkeys = Hotkeys()
        hotkeys.claimsKeys = false
        var now: TimeInterval = 20
        let stage = AppStage(cat: CatController(), hotkeys: hotkeys)
        stage.escapeClock = { now }
        let controller = makeController(stage: stage)
        defer { stage.bubble.hide() }

        controller.post(caption: "First", text: "Message one.", threadID: "t1")
        controller.post(caption: "Second", text: "Message two.", threadID: "t2")
        let id = try XCTUnwrap(hotkeys.registeredIDs.first)

        stage.escapeFromEventTap()
        now += 0.005
        hotkeys.trigger(id)
        XCTAssertEqual(controller.notices.map(\.caption), ["Second"])
        XCTAssertTrue(stage.bubble.isVisible)
    }

    func testEventTapDoesNotAlsoDismissBubbleBehindAskBox() {
        var now: TimeInterval = 30
        let stage = AppStage(cat: CatController())
        stage.escapeClock = { now }
        let controller = makeController(stage: stage)
        defer {
            stage.bubble.hide()
            stage.input.hide()
        }

        controller.post(caption: "Recent", text: "Chat reply.", threadID: "t1")
        stage.showInput(InputRequest(placeholder: "Ask", allowsEmpty: false, onSubmit: { _ in }, onCancel: {}))
        XCTAssertTrue(stage.input.isVisible)
        XCTAssertTrue(stage.bubble.isVisible)

        stage.handleEscape(from: .local)
        now += 0.005
        stage.escapeFromEventTap()

        XCTAssertFalse(stage.input.isVisible)
        XCTAssertTrue(stage.bubble.isVisible)
    }

    func testEscDismissesStreamingChatReplyAndInFlightUpdatesNeverReshowIt() async throws {
        let hotkeys = Hotkeys()
        hotkeys.claimsKeys = false
        let stage = AppStage(cat: CatController(), hotkeys: hotkeys)
        let backend = FakeBackend()
        let log = Log()
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                routerFolder: { "/shades/router" }
            ),
            stage: stage
        )
        controller.threadListWait = 0
        stage.controller = controller
        defer { stage.bubble.hide() }

        let release = AsyncStream.makeStream(of: Void.self)
        backend.replies = [[.text(delta: "Here is ")]]
        backend.held = Task {
            for await _ in release.stream { break }
        }
        backend.afterHeld = [.text(delta: "the rest of the reply."), .finished(fullText: "Here is the rest of the reply.")]

        controller.ask("What happened?", snapshot: nil)
        await until {
            if case .reply(let text, false, _, _, _)? = controller.currentBubble { return text == "Here is " }
            return false
        }

        let id = try XCTUnwrap(hotkeys.registeredIDs.first)
        hotkeys.trigger(id)
        XCTAssertFalse(stage.bubble.isVisible)
        XCTAssertNil(controller.currentBubble)

        release.continuation.yield(())
        release.continuation.finish()
        await controller.replyTask?.value

        XCTAssertFalse(stage.bubble.isVisible)
        XCTAssertNil(controller.currentBubble)
    }

    func testEscClearsOrphanedBubbleWhenControllerHasNoCurrentBubble() {
        let stage = AppStage(cat: CatController())
        let controller = makeController(stage: stage)
        defer { stage.bubble.hide() }

        stage.showBubble(.line("Stale line", threadID: nil))
        XCTAssertTrue(stage.bubble.isVisible)
        XCTAssertNil(controller.currentBubble)

        stage.escapePressed()
        XCTAssertFalse(stage.bubble.isVisible)
    }
}
