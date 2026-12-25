import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class OpalControlsTests: XCTestCase {
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private func host(width: CGFloat = 640, height: CGFloat = 480) -> (KeyWindow, QuietView) {
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let root = QuietView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        window.contentView = root
        return (window, root)
    }

    private func sendKey(_ characters: String, keyCode: UInt16, to window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
            if type == .keyDown {
                window.firstResponder?.keyDown(with: event)
            } else {
                window.firstResponder?.keyUp(with: event)
            }
        }
    }

    private func click(at point: NSPoint, in view: NSView) throws {
        let window = try XCTUnwrap(view.window)
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview)
        let location = view.convert(point, to: nil)
        let target = try XCTUnwrap(root.hitTest(root.convert(location, from: nil)))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? target.mouseDown(with: event) : target.mouseUp(with: event)
        }
    }

    override func setUp() async throws {
        QuietFocus.fullKeyboardAccess = { true }
    }

    override func tearDown() async throws {
        OpalTooltip.shared.hide()
        OpalTooltip.shared.now = Date.init
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    func testButtonsCoverEveryStyleSizeHitTestAndDisarmedState() throws {
        let (window, root) = host()
        let sizes: [(QuietButton.Size, CGFloat, Bool)] = [
            (.tiny, 24, false),
            (.small, 28, false),
            (.standard, 36, false),
            (.large, 40, false),
            (.iconTiny, 24, true),
            (.iconSmall, 28, true),
            (.icon, 32, true),
            (.iconLarge, 36, true),
        ]
        for (size, height, square) in sizes {
            let button = QuietButton("Action", style: .filled, size: size)
            XCTAssertEqual(button.frame.height, height)
            if square { XCTAssertEqual(button.frame.width, height) }
        }

        let styles: [QuietButton.Style] = [.filled, .outlined, .quiet, .text, .danger]
        var pressed: [QuietButton.Style] = []
        var x: CGFloat = 16
        for style in styles {
            let button = QuietButton("Run", style: style, leadingSymbol: "sparkles") { pressed.append(style) }
            button.frame.origin = NSPoint(x: x, y: 16)
            x = button.frame.maxX + 8
            root.addSubview(button)
            XCTAssertTrue(try Press.hit(button) === button)
            try Press.click(button)
        }
        XCTAssertEqual(pressed, styles)

        var disarmedClicks = 0
        let disarmed = QuietButton("Locked", style: .outlined) { disarmedClicks += 1 }
        disarmed.frame.origin = NSPoint(x: 16, y: 72)
        disarmed.isArmed = false
        root.addSubview(disarmed)
        XCTAssertEqual(disarmed.alphaValue, 0.5, accuracy: 0.001)
        XCTAssertTrue(try Press.hit(disarmed) === disarmed)
        try Press.click(disarmed)
        window.makeFirstResponder(disarmed)
        try sendKey(" ", keyCode: 49, to: window)
        XCTAssertEqual(disarmedClicks, 0)
    }

    func testSwitchCheckboxAndSegmentsWorkByPointerAndKeyboard() throws {
        let (window, root) = host()

        var switches: [Bool] = []
        let toggle = QuietSwitch()
        toggle.title = "Listen"
        toggle.frame.origin = NSPoint(x: 16, y: 16)
        toggle.onChange = { switches.append($0) }
        root.addSubview(toggle)
        XCTAssertEqual(toggle.frame.size, NSSize(width: 32, height: 18))
        XCTAssertEqual(QuietSwitch(size: .small).frame.size, NSSize(width: 24, height: 14))
        XCTAssertTrue(try Press.hit(toggle) === toggle)
        try Press.click(toggle)
        window.makeFirstResponder(toggle)
        try sendKey(" ", keyCode: 49, to: window)
        XCTAssertEqual(switches, [true, false])
        toggle.isArmed = false
        try Press.click(toggle)
        XCTAssertEqual(switches, [true, false])

        var ticks: [Bool] = []
        let box = QuietCheckbox()
        box.title = "Send too"
        box.sizeToFit()
        box.frame.origin = NSPoint(x: 16, y: 56)
        box.onChange = { ticks.append($0) }
        root.addSubview(box)
        XCTAssertTrue(try Press.hit(box) === box)
        try Press.click(box)
        window.makeFirstResponder(box)
        try sendKey(" ", keyCode: 49, to: window)
        XCTAssertEqual(ticks, [true, false])

        var picks: [Int] = []
        let segments = QuietSegments(["One", "Two", "Three"], selected: 0)
        segments.frame.origin = NSPoint(x: 16, y: 96)
        segments.onPick = { picks.append($0) }
        root.addSubview(segments)
        XCTAssertEqual(segments.frame.height, 32)
        try click(at: NSPoint(x: segments.bounds.width * 0.5, y: segments.bounds.midY), in: segments)
        XCTAssertEqual(segments.selected, 1)
        window.makeFirstResponder(segments)
        try sendKey("", keyCode: 124, to: window)
        XCTAssertEqual(segments.selected, 2)
        try sendKey("", keyCode: 123, to: window)
        XCTAssertEqual(segments.selected, 1)
        XCTAssertEqual(picks, [1, 2, 1])
    }

    func testFieldsFieldGroupAndSearchFieldHoldTheirGeometryAndStates() throws {
        let (_, root) = host()
        let field = OpalField("", placeholder: "Name")
        XCTAssertEqual(field.frame.height, 36)
        field.isArmed = false
        XCTAssertEqual(field.alphaValue, 0.5, accuracy: 0.001)
        XCTAssertFalse(field.isEnabled)
        field.isArmed = true
        XCTAssertTrue(field.isEnabled)

        let group = OpalFieldGroup(label: "Name", placeholder: "Steve")
        group.error = "Pick a name"
        XCTAssertTrue(group.field.isInvalid)
        group.frame = NSRect(x: 16, y: 16, width: 240, height: group.naturalHeight)
        root.addSubview(group)
        XCTAssertNotNil(ChannelImages.png(of: group))

        let search = OpalSearchField(placeholder: "Search…", shortcut: "⌘K")
        XCTAssertEqual(search.frame.height, 36)
        search.frame = NSRect(x: 16, y: 120, width: 240, height: OpalSearchField.height)
        root.addSubview(search)
        XCTAssertNotNil(ChannelImages.png(of: search))
    }

    func testBadgesCountsDotsAndTooltipWarmWindowWork() throws {
        let (window, root) = host()
        var taps = 0
        let staticBadge = OpalBadge("Neutral", style: .neutral)
        let actionBadge = OpalBadge("PR 205", style: .outlined, symbol: "arrow.triangle.pull") { taps += 1 }
        actionBadge.frame.origin = NSPoint(x: 16, y: 16)
        root.addSubview(staticBadge)
        root.addSubview(actionBadge)
        XCTAssertEqual(staticBadge.frame.height, 20)
        XCTAssertFalse(staticBadge.canBecomeKeyView)
        XCTAssertTrue(actionBadge.canBecomeKeyView)
        XCTAssertTrue(try Press.hit(actionBadge) === actionBadge)
        try Press.click(actionBadge)
        window.makeFirstResponder(actionBadge)
        try sendKey(" ", keyCode: 49, to: window)
        XCTAssertEqual(taps, 2)

        XCTAssertEqual(OpalCount(3, size: .list).frame.height, 20)
        XCTAssertEqual(OpalCount(3, size: .tile).frame.height, 16)
        XCTAssertEqual(OpalDot(.unread).frame.size, NSSize(width: 8, height: 8))

        var clock = Date(timeIntervalSince1970: 1000)
        OpalTooltip.shared.now = { clock }
        let first = QuietButton("First", style: .quiet, size: .icon)
        first.frame.origin = NSPoint(x: 100, y: 120)
        let second = QuietButton("Second", style: .quiet, size: .icon)
        second.frame.origin = NSPoint(x: 148, y: 120)
        root.addSubview(first)
        root.addSubview(second)

        OpalTooltip.shared.hover(first, text: "First tip")
        XCTAssertNil(OpalTooltip.shared.shown, "first hover waits half a second")
        OpalTooltip.shared.present("First tip", for: first)
        let shown = try XCTUnwrap(OpalTooltip.shared.shown)
        XCTAssertEqual(shown.frame.height, 28)
        XCTAssertNil(shown.hitTest(NSPoint(x: 4, y: 4)))

        OpalTooltip.shared.leave(first)
        XCTAssertNil(OpalTooltip.shared.shown)
        clock = clock.addingTimeInterval(0.2)
        OpalTooltip.shared.hover(second, text: "Second tip")
        XCTAssertEqual(OpalTooltip.shared.shown?.text, "Second tip", "neighbour inside warm window opens at once")

        OpalTooltip.shared.leave(second)
        clock = clock.addingTimeInterval(0.5)
        OpalTooltip.shared.hover(first, text: "First tip")
        XCTAssertNil(OpalTooltip.shared.shown, "past warm window waits again")
    }

    func testMenusSubmenusSelectAndPopoverWorkByPointerAndKeyboard() throws {
        let (window, root) = host()
        let anchor = QuietButton("Open", style: .outlined)
        anchor.frame.origin = NSPoint(x: 32, y: 32)
        root.addSubview(anchor)

        var chosen: [String] = []
        let dropdown = OpalMenuView([
            .label("Actions"),
            .action(.init(title: "Alpha", symbol: "sparkles", run: { chosen.append("Alpha") })),
            .action(.init(title: "Disabled", isArmed: false, run: { chosen.append("Disabled") })),
            .separator,
            .action(.init(title: "More", submenu: [
                .action(.init(title: "Nested", run: { chosen.append("Nested") })),
            ])),
            .action(.init(title: "Beta", isDestructive: true, run: { chosen.append("Beta") })),
        ], density: .dropdown)
        let context = OpalMenuView([.action(.init(title: "Copy"))], density: .context)
        XCTAssertEqual(dropdown.rowRect(at: 1)?.height, 32)
        XCTAssertEqual(context.rowRect(at: 0)?.height, 28)

        dropdown.present(from: anchor, in: root)
        XCTAssertTrue(window.firstResponder === dropdown)
        try sendKey("", keyCode: 125, to: window)
        XCTAssertEqual(dropdown.highlighted, 1)
        try sendKey("", keyCode: 125, to: window)
        XCTAssertEqual(dropdown.highlighted, 4, "skips disarmed and separator")
        try sendKey("", keyCode: 124, to: window)
        let submenu = try XCTUnwrap(dropdown.openSubmenu)
        XCTAssertTrue(window.firstResponder === submenu)
        try sendKey("\r", keyCode: 36, to: window)
        XCTAssertEqual(chosen, ["Nested"])
        XCTAssertNil(dropdown.superview)

        let second = OpalMenuView([
            .action(.init(title: "First", run: { chosen.append("First") })),
            .action(.init(title: "Zebra", run: { chosen.append("Zebra") })),
        ])
        second.present(from: anchor, in: root)
        try sendKey("z", keyCode: 6, to: window)
        XCTAssertEqual(second.highlighted, 1)
        try sendKey(" ", keyCode: 49, to: window)
        XCTAssertEqual(chosen, ["Nested", "Zebra"])

        var picked: [Int] = []
        let select = OpalSelect(["One", "Two", "Three"], selected: 0)
        select.frame.origin = NSPoint(x: 32, y: 120)
        select.onPick = { picked.append($0) }
        root.addSubview(select)
        XCTAssertTrue(try Press.hit(select) === select)
        try Press.click(select)
        let selectMenu = try XCTUnwrap(root.subviews.compactMap { $0 as? OpalOverlayScrim }.last?.subviews.compactMap { $0 as? OpalMenuView }.first)
        let row = try XCTUnwrap(selectMenu.rowRect(at: 2))
        try click(at: NSPoint(x: row.midX, y: row.midY), in: selectMenu)
        XCTAssertEqual(select.selected, 2)
        XCTAssertEqual(picked, [2])

        var closedPopover = 0
        let content = QuietView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        let popover = OpalPopover(body: content)
        popover.onDismiss = { closedPopover += 1 }
        XCTAssertEqual(popover.frame.width, 288)
        popover.present(from: anchor, in: root)
        try sendKey("\u{1b}", keyCode: 53, to: window)
        XCTAssertEqual(closedPopover, 1)
    }

    func testAMenuGivesTheKeyboardBackHoweverItCloses() throws {
        let (window, root) = host()
        let words = NSTextView(frame: NSRect(x: 320, y: 32, width: 200, height: 40))
        root.addSubview(words)
        let search = OpalSearchField(placeholder: "Search")
        search.frame.origin = NSPoint(x: 320, y: 120)
        root.addSubview(search)
        let anchor = QuietButton("Open", style: .outlined)
        anchor.frame.origin = NSPoint(x: 32, y: 32)
        root.addSubview(anchor)
        var chosen: [String] = []
        func openMenu() -> OpalMenuView {
            let menu = OpalMenuView([
                .action(.init(title: "More", submenu: [
                    .action(.init(title: "Nested", run: { chosen.append("Nested") })),
                ])),
                .action(.init(title: "Copy", run: { chosen.append("Copy") })),
            ])
            menu.present(from: anchor, in: root)
            return menu
        }
        func move(_ menu: OpalMenuView, to index: Int) throws {
            let row = try XCTUnwrap(menu.rowRect(at: index))
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: menu.convert(NSPoint(x: row.midX, y: row.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            menu.mouseMoved(with: event)
        }

        window.makeFirstResponder(words)
        _ = openMenu()
        try sendKey("\u{1b}", keyCode: 53, to: window)
        XCTAssertTrue(window.firstResponder === words, "Esc")

        var menu = openMenu()
        let copy = try XCTUnwrap(menu.rowRect(at: 1))
        try click(at: NSPoint(x: copy.midX, y: copy.midY), in: menu)
        XCTAssertEqual(chosen, ["Copy"])
        XCTAssertTrue(window.firstResponder === words, "picking something")

        menu = openMenu()
        try move(menu, to: 0)
        XCTAssertTrue(window.firstResponder === menu.openSubmenu)
        try move(menu, to: 1)
        XCTAssertNil(menu.openSubmenu)
        XCTAssertTrue(window.firstResponder === menu, "moving off the row that opened a submenu leaves the keys with the menu")
        try sendKey("\r", keyCode: 36, to: window)
        XCTAssertEqual(chosen, ["Copy", "Copy"])

        menu = openMenu()
        try move(menu, to: 0)
        try sendKey("", keyCode: 123, to: window)
        XCTAssertTrue(window.firstResponder === menu, "left goes back to the menu")
        try move(menu, to: 0)
        try sendKey("\r", keyCode: 36, to: window)
        XCTAssertEqual(chosen, ["Copy", "Copy", "Nested"])
        XCTAssertNil(menu.superview)
        XCTAssertTrue(window.firstResponder === words, "picking something in a submenu")

        menu = openMenu()
        try move(menu, to: 0)
        menu.dismiss()
        XCTAssertTrue(window.firstResponder === words, "closing it with a submenu open")

        search.text = "resume"
        search.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        _ = openMenu()
        try sendKey("\u{1b}", keyCode: 53, to: window)
        let after = try XCTUnwrap(window.firstResponder as? NSTextView, "a search box, which types through the window's own text view")
        XCTAssertTrue(after.isDescendant(of: search))
        XCTAssertEqual(after.selectedRange(), NSRange(location: 3, length: 0), "with the caret where it was")

        let popover = OpalPopover(body: QuietView(frame: NSRect(x: 0, y: 0, width: 100, height: 60)))
        window.makeFirstResponder(words)
        popover.present(from: anchor, in: root)
        try sendKey("\u{1b}", keyCode: 53, to: window)
        XCTAssertTrue(window.firstResponder === words, "and so does a popover")
    }

    func testDialogCancelConfirmEscapeAndNeverReturn() throws {
        let (window, root) = host()
        var confirmed = 0
        var cancelled = 0
        let dialog = OpalDialog(
            title: "Delete this thread?",
            message: "Its messages go, and the branch stays.",
            confirmTitle: "Delete",
            isDestructive: true,
            onConfirm: { confirmed += 1 },
            onCancel: { cancelled += 1 }
        )
        XCTAssertEqual(dialog.card.confirmButton.style, .danger)
        XCTAssertEqual(dialog.card.cancelButton.style, .outlined)
        dialog.present(in: root)
        XCTAssertLessThanOrEqual(dialog.card.frame.width, 512)
        XCTAssertLessThan(dialog.card.cancelButton.frame.maxX, dialog.card.confirmButton.frame.minX)

        try sendKey("\r", keyCode: 36, to: window)
        XCTAssertEqual(confirmed, 0, "Return never triggers the dialog's act")
        XCTAssertNotNil(dialog.superview)

        try sendKey("\u{1b}", keyCode: 53, to: window)
        XCTAssertNil(dialog.superview)

        let second = OpalDialog(
            title: "Rename",
            message: "Give this thread a new name.",
            confirmTitle: "Rename",
            onConfirm: { confirmed += 1 },
            onCancel: { cancelled += 1 }
        )
        second.present(in: root)
        XCTAssertEqual(second.card.confirmButton.style, .filled)
        XCTAssertTrue(try Press.hit(second.card.confirmButton) === second.card.confirmButton)
        try Press.click(second.card.confirmButton)
        XCTAssertEqual(confirmed, 1)
        XCTAssertEqual(cancelled, 0)
    }

    func testBannerEmptyStateRowsBoardAndCardWork() throws {
        let (window, root) = host(width: 720, height: 600)
        var actions: [String] = []

        let banner = OpalBanner("T3 Code isn't answering.", tone: .warning, action: ("Retry", { actions.append("retry") }))
        banner.frame = NSRect(x: 0, y: 0, width: 640, height: OpalBanner.height)
        root.addSubview(banner)
        XCTAssertEqual(banner.frame.height, 40)
        let retry = try XCTUnwrap(banner.actionButton)
        XCTAssertTrue(try Press.hit(retry) === retry)
        try Press.click(retry)

        let empty = OpalEmptyState(symbol: "tray", title: "Nothing waiting", message: "When a kitten stops for you, it lands here.", action: ("New thread", { actions.append("empty") }))
        empty.frame = NSRect(x: 0, y: 50, width: 480, height: empty.naturalHeight(width: 480))
        root.addSubview(empty)
        let emptyButton = try XCTUnwrap(empty.actionButton)
        XCTAssertTrue(try Press.hit(emptyButton) === emptyButton)
        try Press.click(emptyButton)

        let section = OpalSectionLabel("Needs you", count: 2, action: ("Clear", { actions.append("clear") }))
        section.frame = NSRect(x: 0, y: 260, width: 480, height: OpalSectionLabel.height)
        root.addSubview(section)
        let clear = try XCTUnwrap(section.actionButton)
        XCTAssertTrue(try Press.hit(clear) === clear)
        try Press.click(clear)

        let flat = OpalFlatRow(symbol: "sparkles", title: "Build controls", detail: "Checks out each state", time: "2m", dot: .unread) { actions.append("flat") }
        flat.frame = NSRect(x: 0, y: 300, width: 480, height: flat.naturalHeight(width: 480))
        root.addSubview(flat)
        XCTAssertGreaterThanOrEqual(flat.frame.height, 48)
        XCTAssertTrue(try Press.hit(flat) === flat)
        try Press.click(flat)
        window.makeFirstResponder(flat)
        try sendKey("\r", keyCode: 36, to: window)

        let boardRow = OpalBoardRow(symbol: "hand.raised", title: "Run tests?", detail: "swift test", isStopped: true, actions: [
            .init(title: "Deny", style: .outlined, run: { actions.append("deny") }),
            .init(title: "Allow", style: .filled, run: { actions.append("allow") }),
        ])
        let wideHeight = boardRow.naturalHeight(width: 680)
        let narrowHeight = boardRow.naturalHeight(width: 360)
        XCTAssertGreaterThan(narrowHeight, wideHeight, "narrow board rows wrap buttons under the words")

        let board = OpalBoard(name: "Steve", jacket: Opal.kittens[0], age: "5m", rows: [boardRow])
        board.frame = NSRect(x: 0, y: 380, width: 680, height: board.naturalHeight(width: 680))
        root.addSubview(board)
        let allow = try XCTUnwrap(boardRow.buttons.last)
        XCTAssertTrue(try Press.hit(allow) === allow)
        try Press.click(allow)

        let card = OpalCard(parts: [
            QuietButton("One", style: .outlined, size: .small),
            QuietButton("Two", style: .outlined, size: .small),
        ])
        card.frame = NSRect(x: 0, y: 500, width: 320, height: card.naturalHeight(width: 320))
        root.addSubview(card)
        XCTAssertNotNil(ChannelImages.png(of: card))

        XCTAssertEqual(actions, ["retry", "empty", "clear", "flat", "flat", "allow"])
    }

    func testOpalSheetDrawsEveryControlSection() throws {
        let sheet = OpalSheet(jackets: [])
        sheet.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(sheet.frame.height, 1400)
        for section in sheet.subviews {
            for child in section.subviews {
                let bleed = child is OpalFlatRow ? OpalFlatRow.horizontalBleed : 0
                XCTAssertGreaterThanOrEqual(child.frame.minX, -bleed, "\(type(of: child)) overflows left")
                XCTAssertLessThanOrEqual(child.frame.maxX, section.bounds.width + bleed, "\(type(of: child)) overflows right (\(child.frame.maxX) > \(section.bounds.width))")
                XCTAssertLessThanOrEqual(child.frame.maxY, section.bounds.height + 1, "\(type(of: child)) overflows bottom")
            }
        }
        let png = try XCTUnwrap(ChannelImages.png(of: sheet))
        XCTAssertGreaterThan(png.count, 50_000)
    }
}
