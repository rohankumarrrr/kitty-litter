import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class QuietControlsTests: XCTestCase {
    private final class Window: NSWindow {
        var key = false
        override var isKeyWindow: Bool { key }
    }

    private func window(with views: NSView...) -> Window {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var x: CGFloat = 10
        for view in views {
            view.frame.origin = NSPoint(x: x, y: 10)
            x = view.frame.maxX + 10
            window.contentView?.addSubview(view)
        }
        return window
    }

    private func key(_ characters: String, _ type: NSEvent.EventType = .keyDown) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: characters == " " ? 49 : 36)!
    }

    private var mouseDown: NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 1, y: 1), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private var mouseEntered: NSEvent {
        NSEvent.enterExitEvent(with: .mouseEntered, location: NSPoint(x: 1, y: 1), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }

    override func tearDown() async throws {
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    func testTabReachesAQuietControlOnlyWithFullKeyboardAccessInAWindowThatAlreadyHasTheKeyboard() {
        let button = QuietButton("Theme ▾")
        let checkbox = QuietCheckbox()
        checkbox.title = "Also send to Steve Pawsniak"
        checkbox.sizeToFit()
        let window = window(with: button, checkbox)

        QuietFocus.fullKeyboardAccess = { true }
        window.key = true
        XCTAssertTrue(button.canBecomeKeyView)
        XCTAssertTrue(button.acceptsFirstResponder)
        XCTAssertTrue(checkbox.canBecomeKeyView)
        XCTAssertTrue(checkbox.acceptsFirstResponder)

        button.isHidden = true
        XCTAssertFalse(button.canBecomeKeyView, "Tab skips one that isn't showing, such as one folded under a message's More")
        button.isHidden = false

        window.key = false
        XCTAssertFalse(button.canBecomeKeyView, "focus never comes to a panel that isn't already key")
        XCTAssertFalse(button.acceptsFirstResponder)
        XCTAssertFalse(checkbox.canBecomeKeyView)
        XCTAssertFalse(checkbox.acceptsFirstResponder)

        QuietFocus.fullKeyboardAccess = { false }
        window.key = true
        XCTAssertFalse(button.canBecomeKeyView, "with keyboard navigation off it's as quiet as it always was")
        XCTAssertFalse(button.acceptsFirstResponder)
        XCTAssertFalse(checkbox.canBecomeKeyView)
        XCTAssertFalse(checkbox.acceptsFirstResponder)
    }

    func testTabStepsFromOneQuietControlToTheNext() {
        let pair = QuietButton("Pair a phone…", style: .text)
        let done = QuietButton("Done", style: .filled)
        let window = window(with: pair, done)
        QuietFocus.fullKeyboardAccess = { true }
        window.key = true

        window.recalculateKeyViewLoop()
        window.makeFirstResponder(pair)
        window.selectNextKeyView(nil)
        XCTAssertTrue(window.firstResponder === done)
        window.selectPreviousKeyView(nil)
        XCTAssertTrue(window.firstResponder === pair)
    }

    func testTabLandingOnAButtonScrolledAwayBringsItIntoView() {
        QuietFocus.fullKeyboardAccess = { true }
        let window = window()
        window.key = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView = page
        let copy = QuietButton("Copy")
        copy.frame.origin = NSPoint(x: 10, y: 900)
        page.addSubview(copy)
        window.contentView?.addSubview(scroll)
        XCTAssertFalse(scroll.documentVisibleRect.intersects(copy.frame))

        XCTAssertTrue(window.makeFirstResponder(copy))
        XCTAssertTrue(scroll.documentVisibleRect.contains(copy.frame), "the ring is never on something you can't see")
    }

    func testAButtonUnderTheTitleBarIsPressedRatherThanDraggingTheWindow() {
        XCTAssertFalse(QuietButton("Notifications", style: .text).mouseDownCanMoveWindow)
    }

    func testSpacePressesAFocusedButtonOnceItsLetGo() {
        var presses = 0
        let button = QuietButton("Allow") { presses += 1 }
        let window = window(with: button)
        QuietFocus.fullKeyboardAccess = { true }
        window.key = true
        window.makeFirstResponder(button)

        button.keyDown(with: key(" "))
        XCTAssertEqual(presses, 0, "it shows pressed while Space is down")
        button.keyUp(with: key(" ", .keyUp))
        XCTAssertEqual(presses, 1)

        button.isArmed = false
        button.keyDown(with: key(" "))
        button.keyUp(with: key(" ", .keyUp))
        XCTAssertEqual(presses, 1, "a disarmed one ignores Space too")
    }

    func testSpaceTicksAFocusedCheckbox() {
        var ticks: [Bool] = []
        let checkbox = QuietCheckbox()
        checkbox.title = "Also send to Steve Pawsniak"
        checkbox.onChange = { ticks.append($0) }
        let window = window(with: checkbox)
        QuietFocus.fullKeyboardAccess = { true }
        window.key = true
        window.makeFirstResponder(checkbox)

        checkbox.keyDown(with: key(" "))
        XCTAssertTrue(checkbox.isOn)
        checkbox.keyDown(with: key(" "))
        XCTAssertEqual(ticks, [true, false])
    }

    func testAFocusedButtonDrawsARing() throws {
        let button = QuietButton("Theme ▾")
        let window = window(with: button)
        QuietFocus.fullKeyboardAccess = { true }
        window.key = true
        let plain = try XCTUnwrap(ChannelImages.png(of: button))

        window.makeFirstResponder(button)
        XCTAssertNotEqual(ChannelImages.png(of: button), plain)

        window.key = false
        XCTAssertEqual(ChannelImages.png(of: button), plain, "no ring once the window gives up the keyboard")
    }

    func testEveryControlsRingGoesWithTheKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let picture = NSImage(size: NSSize(width: 8, height: 8))
        let controls: [NSView & FocusUpdating] = [
            QuietButton("Theme"),
            QuietCheckbox(),
            QuietSwitch(),
            QuietSegments(["Small", "Large"], selected: 0),
            OpalSelect(["One", "Two"], selected: 0),
            OpalBadge("Shipped", onPress: {}),
            WorkFoldTrigger(frame: NSRect(x: 0, y: 0, width: 80, height: 24)),
            ScrollToBottomButton(frame: .zero),
            TranscriptRailMark(messageID: "m", previewText: "Hello"),
            ComposerMicButton(frame: NSRect(x: 0, y: 0, width: 32, height: 32)),
            ImageTileButton(picture: picture, name: "a.png", onPress: {}),
            AttachedFileTileButton(file: ChannelFile(name: "a.pdf"), isArmed: true, onPress: {}),
            QuestionChoiceRow(title: "Yes", keyNumber: 1, picksSeveral: false, isChosen: false),
            DecisionOptionRow(optionID: "0", title: "Yes", detail: nil, keyNumber: 1, picksSeveral: false, isPicked: false),
        ]
        func hasRing(_ view: NSView) -> Bool {
            (view.layer?.sublayers ?? []).contains { ($0 as? CAShapeLayer)?.lineWidth == Opal.focusBandWidth && $0.opacity > 0 }
        }
        for control in controls {
            let name = "\(type(of: control))"
            if control.frame.isEmpty { control.frame.size = NSSize(width: 80, height: 24) }
            let window = window(with: control)
            window.key = true
            XCTAssertFalse(hasRing(control), name)
            XCTAssertTrue(window.makeFirstResponder(control), name)
            XCTAssertTrue(hasRing(control), name)
            window.makeFirstResponder(nil)
            XCTAssertFalse(hasRing(control), name)
        }
    }

    func testARowsRingGoesWhenTheWindowGivesUpTheKeyboard() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let run = RunWork(id: "r", exchangeID: "e", startedAt: start, endedAt: start.addingTimeInterval(60), movedAt: start.addingTimeInterval(60), taken: [.read: 2])
        let steve = Kitten(name: "Steve", role: "Website", covers: "", folder: "/k/steve")
        let book = ChannelBook.build(kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let rows: [ChannelRowView] = [
            WorkStepRow(run: run, look: ChannelSpeakerLook(.kitten(steve.id), in: book), isGoing: false, now: start.addingTimeInterval(120)),
            StoppedNoticeRow(id: "s", text: "It stopped before it was done.", canTryAgain: true),
        ]
        for row in rows {
            let name = "\(type(of: row))"
            row.frame = NSRect(x: 0, y: 0, width: 720, height: row.fit(width: 720))
            let window = window(with: row)
            window.key = true
            row.layoutSubtreeIfNeeded()
            let plain = try XCTUnwrap(ChannelImages.png(of: row))
            row.isFocused = true
            XCTAssertNotEqual(ChannelImages.png(of: row), plain, name)
            window.key = false
            XCTAssertEqual(ChannelImages.png(of: row), plain, name)
        }
    }

    func testPressingAButtonGivesWithoutChangingColour() throws {
        let button = QuietButton("Theme", style: .plain)
        button.mouseEntered(with: mouseEntered)
        let hovering = try XCTUnwrap(ChannelImages.png(of: button))
        button.mouseDown(with: mouseDown)
        XCTAssertEqual(ChannelImages.png(of: button), hovering, "no colour changes while held")
        XCTAssertEqual(Double(button.layer?.transform.m11 ?? 0), 0.97, accuracy: 0.001)

        let opener = QuietButton("Theme ▾", style: .plain)
        opener.opensMenu = true
        opener.mouseDown(with: mouseDown)
        XCTAssertEqual(Double(opener.layer?.transform.m11 ?? 0), 1, accuracy: 0.001, "a button that opens a menu doesn't give")
    }

    func testCopyPressedTwiceQuicklyStillGoesBackToCopy() throws {
        let copy = QuietButton("Copy", style: .text)
        let untouched = try XCTUnwrap(ChannelImages.png(of: QuietButton("Copy", style: .text)))

        copy.flash("Copied")
        copy.flash("Copied")
        XCTAssertNotEqual(ChannelImages.png(of: copy), untouched)
        runMainLoop { ChannelImages.png(of: copy) == untouched }
        XCTAssertEqual(ChannelImages.png(of: copy), untouched)
    }

    func testEachAttachmentsRemoveButtonSaysWhichFileItTakesOff() {
        let tile = ComposerAttachmentTile(drop: .bytes(Data("hi".utf8), name: "notes.pdf"))
        let remove = tile.subviews.compactMap { $0 as? QuietButton }.first
        XCTAssertEqual(remove?.accessibilityLabel(), "Remove notes.pdf")
    }
}
