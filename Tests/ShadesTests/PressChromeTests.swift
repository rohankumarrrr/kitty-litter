import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import XCTest

@MainActor
final class PressChromeTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    private final class KeyWindow: ChannelsMainWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class Calls {
        var actions: [MessagesAction] = []
        var openedInT3: [String] = []
        var phone: [String] = []
        var attach = 0
        var mic = 0
        var settings = 0
        var closedWindow = 0
    }

    override func setUp() async throws {
        QuietFocus.fullKeyboardAccess = { false }
    }

    override func tearDown() async throws {
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    private func thread(_ id: String, of kitten: Kitten, title: String, status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: kitten.name, status: status, model: "m", updatedAt: at, projectPath: kitten.folder)
    }

    private func said(_ id: String, _ ask: String, at offset: TimeInterval, count: Int = 1) -> [Exchange] {
        (0..<count).map { index in
            let when = at.addingTimeInterval(offset + TimeInterval(index * 2))
            return Exchange(id: "\(id)-\(index)", asker: .you, askedAt: when, ask: "\(ask) \(index)", reply: "Done \(index).", repliedAt: when.addingTimeInterval(1))
        }
    }

    private func book(waiting: Waiting = Waiting(), exchanges: Int = 1, hasPhone: Bool = false, olderPages: [ChannelID: Int] = [:]) -> ChannelBook {
        let fix = AgentThread(id: "fix", title: "Fix: the dock", projectTitle: nil, status: .completed, model: "m", updatedAt: at)
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("s1", of: steve, title: "Resume"), thread("s2", of: steve, title: "Cover letter", status: .running), thread("p1", of: pepper, title: "Budget"), fix],
            transcripts: ["s1": said("s1", "Tidy my resume", at: 0, count: exchanges), "s2": said("s2", "Write a cover letter", at: 1000), "p1": said("p1", "Check my budget", at: 500), "fix": said("fix", "Fix it", at: 200)],
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting,
            catsWork: ["fix"],
            hasPhone: hasPhone,
            olderPages: olderPages
        )
    }

    private func messages(_ book: ChannelBook) -> (KeyWindow, ChannelsView, Calls) {
        let panel = KeyWindow()
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
        panel.contentView = view
        panel.setContentSize(ChannelsWindow.size)
        let calls = Calls()
        view.onAction = { calls.actions.append($0) }
        view.onOpenThread = { calls.openedInT3.append($0) }
        view.onShowOnPhone = { calls.phone.append($0) }
        view.onAttach = { _, _ in calls.attach += 1 }
        view.onMic = { calls.mic += 1 }
        view.onSettings = { calls.settings += 1 }
        view.onCloseWindow = { calls.closedWindow += 1 }
        view.show(book)
        view.layoutSubtreeIfNeeded()
        return (panel, view, calls)
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews)
    }

    private func button(_ title: String, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws -> QuietButton {
        view.window?.contentView?.layoutSubtreeIfNeeded()
        let buttons = subviews(of: view).compactMap { $0 as? QuietButton }.filter { !$0.isHiddenOrHasHiddenAncestor }
        return try XCTUnwrap(buttons.first { $0.accessibilityLabel() == title }, "no \(title) in \(buttons.compactMap { $0.accessibilityLabel() })", file: file, line: line)
    }

    private func click(_ control: NSView, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let hit = try Press.hit(control, file: file, line: line)
        XCTAssertTrue(hit === control, "a click on \(name) lands on it, not on \(type(of: hit))", file: file, line: line)
        try Press.click(control, file: file, line: line)
    }

    @discardableResult
    private func click(at point: NSPoint, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
        let window = try XCTUnwrap(view.window, file: file, line: line)
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview, file: file, line: line)
        let location = view.convert(point, to: nil)
        let target = try XCTUnwrap(root.hitTest(root.convert(location, from: nil)), file: file, line: line)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
            type == .leftMouseDown ? target.mouseDown(with: event) : target.mouseUp(with: event)
        }
        return target
    }

    private func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode), file: file, line: line)
            if type == .keyUp || !panel.performKeyEquivalent(with: event) { panel.sendEvent(event) }
        }
    }

    private func space(in panel: NSWindow) throws { try key(" ", keyCode: 49, in: panel) }
    private func escape(in panel: NSWindow) throws { try key("\u{1b}", keyCode: 53, in: panel) }
    private func returnKey(in panel: NSWindow) throws { try key("\r", keyCode: 36, in: panel) }
    private func arrow(_ up: Bool, modifiers: NSEvent.ModifierFlags = [], in panel: NSWindow) throws {
        let characters = String(Character(UnicodeScalar(up ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!))
        try key(characters, keyCode: up ? 126 : 125, modifiers: modifiers.union([.numericPad, .function]), in: panel)
    }

    private func tab(to control: NSView, in panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) {
        panel.recalculateKeyViewLoop()
        panel.makeFirstResponder(panel.contentView?.nextValidKeyView)
        var stops: [String] = []
        for _ in 0..<80 {
            if panel.firstResponder === control { return }
            stops.append((panel.firstResponder as? NSView)?.accessibilityLabel() ?? "\(type(of: panel.firstResponder!))")
            panel.selectNextKeyView(nil)
        }
        XCTFail("Tab never reaches \(control.accessibilityLabel() ?? "\(type(of: control))"), only \(stops)", file: file, line: line)
    }

    private func tabAndSpace(_ control: NSView, in panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) throws {
        tab(to: control, in: panel, file: file, line: line)
        try space(in: panel)
    }

    func testAThreadsHeaderShowsOnPhoneOpensInT3AndClosesByMouse() throws {
        let (_, view, calls) = messages(book(hasPhone: true))
        view.select(.thread("fix", in: .channel(.shades)))
        try click(try button(CatWords.showOnPhone, in: view.threadPane), "Show on phone")
        XCTAssertEqual(calls.phone, ["fix"])
        try click(try button(CatWords.openInT3, in: view.threadPane), "Open in T3")
        XCTAssertEqual(calls.openedInT3, ["fix"])
        try click(try button(CatWords.closeThread, in: view.threadPane), "✕")
        XCTAssertEqual(view.selection, .channel(.shades))
        XCTAssertTrue(view.threadPane.isHidden)
    }

    func testAThreadsHeaderShowsOnPhoneOpensInT3AndClosesByKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, calls) = messages(book(hasPhone: true))
        view.select(.thread("fix", in: .channel(.shades)))
        try tabAndSpace(try button(CatWords.showOnPhone, in: view.threadPane), in: panel)
        XCTAssertEqual(calls.phone, ["fix"])
        try tabAndSpace(try button(CatWords.openInT3, in: view.threadPane), in: panel)
        XCTAssertEqual(calls.openedInT3, ["fix"])
        try tabAndSpace(try button(CatWords.closeThread, in: view.threadPane), in: panel)
        XCTAssertEqual(view.selection, .channel(.shades))
    }

    func testAChannelsInProgressGoesToActivityByMouseAndKeyboard() throws {
        let (panel, view, _) = messages(book())
        view.select(.channel(.of(steve)))
        try click(try button(CatWords.issues(1), in: view.kittenPage), "1 in progress")
        XCTAssertEqual(view.selection, .activity)

        QuietFocus.fullKeyboardAccess = { true }
        view.select(.channel(.of(steve)))
        try tabAndSpace(try button(CatWords.issues(1), in: view.kittenPage), in: panel)
        XCTAssertEqual(view.selection, .activity)
    }

    private func clickMenuItem(_ title: String, in menu: OpalMenuView, file: StaticString = #filePath, line: UInt = #line) throws {
        let index = try XCTUnwrap(menu.entries.firstIndex {
            if case .action(let action) = $0 { return action.title == title }
            return false
        }, "menu has \(title)", file: file, line: line)
        let rect = menu.rowFrames[index]
        let point = NSPoint(x: rect.midX, y: rect.midY)
        let hit = try Press.hit(menu, at: point, file: file, line: line)
        XCTAssertTrue(hit === menu, "click on \(title) hits menu", file: file, line: line)
        try Press.click(menu, at: point, file: file, line: line)
    }

    func testEverySidebarRowShowsItsPlaceWhenClicked() throws {
        let (_, view, _) = messages(book())
        try click(try XCTUnwrap(view.strip.button(for: .kittens)), "Kittens section")
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.activeSection, .kittens)
        XCTAssertTrue(view.isPanelShown)
        XCTAssertEqual(view.selection, .activity, "opening Kittens panel leaves the page alone")

        for id in [ChannelID.shades, .of(steve), .of(pepper)] {
            let row = try XCTUnwrap(view.kittensPanel.kittenButton(for: id))
            try click(row, row.title)
            XCTAssertEqual(view.selection, ChannelSelection(.channel(id)), row.title)
            XCTAssertTrue(row.isSelected)
        }

        try click(try XCTUnwrap(view.strip.button(for: .activity)), "Activity section")
        XCTAssertEqual(view.selection, .activity)
        XCTAssertFalse(view.isPanelShown, "clicking Activity folds the panel away")
    }

    func testTheSidebarsPlacesAreReachedByTheirKeys() throws {
        let (panel, view, _) = messages(book())
        let places = ChannelSidebarItem.places(in: book())
        for (index, place) in places.enumerated() {
            let digit = ["1", "2", "3", "4", "5", "6"][index]
            let code: UInt16 = [18, 19, 20, 21, 23, 22][index]
            try key(digit, keyCode: code, modifiers: .command, in: panel)
            XCTAssertEqual(view.selection, ChannelSelection(place), "⌘\(digit)")
        }
        try key("1", keyCode: 18, modifiers: .command, in: panel)
        try arrow(false, modifiers: .option, in: panel)
        XCTAssertEqual(view.selection, ChannelSelection(places[1]), "⌥↓")
        try arrow(true, modifiers: .option, in: panel)
        XCTAssertEqual(view.selection, ChannelSelection(places[0]), "⌥↑")
    }

    func testDoNotDisturbShortcutsAndSettingsWorkByMouse() throws {
        let (_, view, calls) = messages(book())
        try click(view.strip.accountButton, "Account")
        try clickMenuItem(CatWords.doNotDisturb, in: try XCTUnwrap(view.strip.openAccountMenu))
        XCTAssertEqual(calls.actions, [.doNotDisturb])

        var quiet = book()
        quiet.waiting.doNotDisturb = true
        view.show(quiet)
        view.layoutSubtreeIfNeeded()
        let turnOff = try XCTUnwrap(view.banners.banners.first?.actionButton)
        try click(turnOff, "Turn off DND banner")
        XCTAssertEqual(calls.actions, [.doNotDisturb, .doNotDisturb], "banner turns it off")

        try click(view.strip.accountButton, "Account")
        try clickMenuItem("Shortcuts", in: try XCTUnwrap(view.strip.openAccountMenu))
        XCTAssertFalse(view.cheatsheet.isHidden)
        view.cheatsheet.isHidden = true

        try click(view.strip.accountButton, "Account")
        try clickMenuItem(CatWords.settingsButton, in: try XCTUnwrap(view.strip.openAccountMenu))
        XCTAssertEqual(calls.settings, 1)
    }

    func testDoNotDisturbShortcutsAndSettingsWorkByKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, calls) = messages(book())
        try tabAndSpace(view.strip.accountButton, in: panel)
        XCTAssertNotNil(view.strip.openAccountMenu, "Space on Account opens the account menu")
        try key("\u{1b}", keyCode: 53, modifiers: [], in: panel)
        XCTAssertNil(view.strip.openAccountMenu, "Escape closes the account menu")
        try key("/", keyCode: 44, modifiers: .command, in: panel)
        XCTAssertFalse(view.cheatsheet.isHidden, "⌘/")
        view.cheatsheet.isHidden = true
        try key(",", keyCode: 43, modifiers: .command, in: panel)
        XCTAssertEqual(calls.settings, 1, "⌘,")
    }

    private func drag(_ edge: NSView, by dx: CGFloat, grabbing grab: CGFloat? = nil, in panel: NSWindow) throws {
        let start = edge.convert(NSPoint(x: grab ?? edge.bounds.midX, y: edge.bounds.midY), to: nil)
        let target = try Press.hit(edge)
        for (type, x) in [(NSEvent.EventType.leftMouseDown, start.x), (.leftMouseDragged, start.x + dx / 2), (.leftMouseDragged, start.x + dx), (.leftMouseUp, start.x + dx)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: start.y), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: target.mouseDown(with: event)
            case .leftMouseDragged: target.mouseDragged(with: event)
            default: target.mouseUp(with: event)
            }
        }
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func testDraggingTheSidebarsEdgeChangesItsWidthHidesItAndCommandBBringsItBack() throws {
        let (panel, view, _) = messages(book())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let edge = view.sidebarEdge
        XCTAssertTrue(try Press.hit(edge) === edge, "a press on the line beside the sidebar lands on its edge")
        let before = view.sidebarHost.frame.width
        try click(edge, "click edge to hide")
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isSidebarHidden, "clicking the edge hides the panel")
        try click(edge, "click collapsed edge to show")
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isSidebarHidden, "clicking the collapsed edge brings it back")
        XCTAssertEqual(view.sidebarHost.frame.width, before, accuracy: 0.01)

        try drag(edge, by: 40, grabbing: 0.5, in: panel)
        XCTAssertEqual(view.sidebarHost.frame.width, before + 40, accuracy: 0.01, "dragged right, the sidebar widens as far as the pointer went without jumping")
        XCTAssertEqual(view.kittenPage.frame.minX, view.sidebarHost.frame.maxX)
        try drag(edge, by: -2000, in: panel)
        XCTAssertTrue(view.isSidebarHidden, "dragged most of the way shut, it hides")

        try key("b", keyCode: 11, modifiers: .command, in: panel)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isSidebarHidden, "⌘B brings it back")
        try key("b", keyCode: 11, modifiers: .command, in: panel)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isSidebarHidden, "and hides it again")
    }

    func testDraggingTheThreadPanesEdgeChangesItsWidthWithinItsLimits() throws {
        let (panel, view, _) = messages(book())
        view.select(.thread("s1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.threadEdge.isHidden, "threads fill the inset page with no split divider")
        XCTAssertTrue(view.kittenPage.isHidden)
        XCTAssertTrue(view.pane.isHidden)
        XCTAssertFalse(view.threadPane.isHidden)
        XCTAssertEqual(view.threadPane.frame.minX, view.sidebarHost.frame.maxX)

        let before = view.threadPane.frame.width
        try drag(view.sidebarEdge, by: 40, grabbing: 0.5, in: panel)
        XCTAssertEqual(view.threadPane.frame.width, before - 40, accuracy: 0.01, "widening the sidebar narrows the full-page thread")
        XCTAssertEqual(view.threadPane.frame.minX, view.sidebarHost.frame.maxX)
    }
}

extension PressChromeTests {
    private var approval: ApprovalRequest {
        ApprovalRequest(id: "ap", threadID: "s1", threadTitle: "Resume", kind: .command, summary: "Run: ls", createdAt: at)
    }

    private var question: AgentQuestion {
        AgentQuestion(id: "q", threadID: "s1", threadTitle: "Resume", text: "Which font?", form: AnswerForm(parts: [AnswerForm.Part(key: "f", text: "Which font?", options: ["Serif", "Sans"], values: ["serif", "sans"], takesOwnWords: false)]))
    }

    private var months: AgentQuestion {
        AgentQuestion(id: "q2", threadID: "p1", threadTitle: "Budget", text: "Which months?", form: AnswerForm(parts: [AnswerForm.Part(key: "m", text: "Which months?", options: ["Dec", "Jan"], values: ["dec", "jan"], takesOwnWords: false, picksSeveral: true)]))
    }

    private var decision: InboxEntry {
        InboxEntry(id: "d", kind: .decision, text: "Merged. Say ship it.", threadID: "s1", threadTitle: "Resume", at: at)
    }

    private var shipped: InboxEntry {
        InboxEntry(id: "sh", kind: .shipped, text: "Shipped the old work.", threadID: "gone", threadTitle: "Old work", at: at)
    }

    private var change: InboxEntry {
        var change = ChangeRequest(file: "/k/steve/.claude/settings.json", replace: "\"a\",", with: "\"a\"", why: "Stray comma.")
        change.review = "Only a comma."
        return InboxEntry(id: "c", kind: .decision, text: "Asks to change it.", threadID: "s1", threadTitle: "Resume", at: at, change: change)
    }

    private var unusableChange: InboxEntry {
        var change = ChangeRequest(file: "~/.claude/settings.json", replace: nil, with: "{}", why: "Mine too.")
        change.problem = "It isn't one of the settings files."
        return InboxEntry(id: "u", kind: .decision, text: "Can't.", threadID: "s1", threadTitle: "Resume", at: at, change: change)
    }

    private var writtenAsk: InboxEntry {
        InboxEntry(id: "a1", kind: .decision, text: "Asks.", threadID: "s1", threadTitle: "Resume", at: at, ask: AskRequest(ask: "Send the resume to the recruiter.", why: "It's ready.", review: "Fine to send.", readFromWords: false))
    }

    private var readAsk: InboxEntry {
        InboxEntry(id: "a2", kind: .decision, text: "Merge pull request 12?", threadID: "s1", threadTitle: "Resume", at: at, ask: AskRequest(ask: "Merge pull request 12.", review: "Safe to merge.", readFromWords: true))
    }

    private func activityBook() -> ChannelBook {
        book(waiting: Waiting(approvals: [approval], questions: [question, months], owners: ["ap": steve.id, "q": steve.id, "q2": pepper.id], reports: [decision, shipped, change, unusableChange, writtenAsk, readAsk]))
    }

    private func rows(in pane: ChannelPane) -> [ChannelRowView] {
        subviews(of: pane.list).compactMap { $0 as? ChannelRowView }
    }

    func testWhatAThreadSaidBeforeItsNewestReportReadsAsEarlierOnTheMacAndThePhone() throws {
        var answered = InboxEntry(id: "old", kind: .shipped, text: "The photos won't restart.", threadID: "s1", threadTitle: "Photos", at: at)
        answered.answer = "The photos restart on Monday."
        answered.earlierAnswers = ["The photos might restart."]
        var passedBy = InboxEntry(id: "older", kind: .shipped, text: "The shelf is down.", threadID: "s1", threadTitle: "Shelf", at: at, answer: "The shelf stays down.")
        passedBy.isEarlier = true
        let asked = InboxEntry(id: "asked", kind: .decision, text: "Pick a shelf?", threadID: "s1", threadTitle: "Shelf", at: at, answer: "The left one is free.")
        let built = book(waiting: Waiting(reports: [answered, passedBy, asked]))
        let expected = [
            "old": ("Earlier: The photos won't restart.", "The photos restart on Monday.\n\nEarlier: The photos might restart."),
            "older": ("Earlier: The shelf is down.", "Earlier: The shelf stays down."),
            "asked": ("Pick a shelf?", "The left one is free."),
        ]

        let activity = ActivityPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 900))
        activity.show(built)
        activity.layoutSubtreeIfNeeded()
        let phone = PhoneView(PhonePlace("activity", in: built), in: built, now: at).rows
        for (id, words) in expected {
            let row = try XCTUnwrap(activity.allBoardRows.first { $0.detail == words.0 }, "Activity, \(id)")
            XCTAssertEqual(row.review, words.1, "Activity, \(id)")
            let card = try XCTUnwrap(phone.first { $0.id == id })
            XCTAssertEqual([card.text, card.answer], [words.0, words.1], "the phone, \(id)")
        }
    }

    private func boardRow(_ text: String, in view: ChannelsView, file: StaticString = #filePath, line: UInt = #line) throws -> ActivityBoardRow {
        let row = try XCTUnwrap(
            view.activityPage.allBoardRows.first { $0.accessibilityLabel()?.contains(text) == true },
            "an Activity row saying \(text)",
            file: file,
            line: line
        )
        row.scrollToVisible(row.bounds)
        view.layoutSubtreeIfNeeded()
        return row
    }

    private func pressBoardAction(_ title: String, on text: String, in view: ChannelsView, panel: KeyWindow, byKeyboard: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let row = try boardRow(text, in: view, file: file, line: line)
        if let button = row.buttons.first(where: { $0.accessibilityLabel() == title }) {
            if byKeyboard {
                try tabAndSpace(button, in: panel, file: file, line: line)
            } else {
                try click(button, title, file: file, line: line)
            }
            return
        }
        let overflow = try XCTUnwrap(row.overflowButton, "overflow menu for \(title) on \(text)", file: file, line: line)
        if byKeyboard {
            try tabAndSpace(overflow, in: panel, file: file, line: line)
        } else {
            try click(overflow, "More actions", file: file, line: line)
        }
        let menu = try XCTUnwrap(row.openMenu, "open overflow menu for \(title)", file: file, line: line)
        let actionIndex = try XCTUnwrap(
            menu.entries.firstIndex {
                if case .action(let action) = $0 { return action.title == title }
                return false
            },
            "\(title) in overflow menu on \(text)",
            file: file,
            line: line
        )
        if case .action(let action) = menu.entries[actionIndex] {
            menu.dismiss()
            action.run?()
        }
    }

    private func arrow(to row: () throws -> ChannelRowView, in pane: ChannelPane, panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) throws {
        tab(to: pane.list, in: panel, file: file, line: line)
        let target = try row()
        for _ in 0..<40 where pane.currentRow !== target { try arrow(false, in: panel) }
        XCTAssertTrue(pane.currentRow === target, "the arrow keys reach it", file: file, line: line)
    }

    private func pressEveryWay(_ title: String, on text: String, file: StaticString = #filePath, line: UInt = #line, check: (ChannelsView, Calls, String) throws -> Void) throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, calls) = messages(activityBook())
            try pressBoardAction(title, on: text, in: view, panel: panel, byKeyboard: byKeyboard, file: file, line: line)
            try check(view, calls, "\(title) on \(text) \(byKeyboard ? "by keyboard" : "by mouse")")
        }
    }

    func testWhatAnApprovalWouldRunIsDrawnExactlyAsItIs() throws {
        for summary in [
            "Run: echo `date` **now** [here](https://example.com)",
            "Run: echo 'one\n# two\n- three' > notes.txt",
            "Run: echo \"```\" && echo ````done````",
        ] {
            var asked = approval
            asked.summary = summary
            let (_, view, _) = messages(ChannelBook.build(
                kittens: [steve],
                threads: [thread("s1", of: steve, title: "Resume")],
                transcripts: [:],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(approvals: [asked])
            ))
            XCTAssertNoThrow(try boardRow(summary, in: view), summary)
        }
    }

    func testAnApprovalsButtonsAnswerItOrOpenItsThread() throws {
        for (title, decision) in [("Deny", ApprovalDecision.decline), ("Allow", .accept), ("Allow for this session", .acceptForSession)] {
            try pressEveryWay(title, on: "Run: ls") { _, calls, name in
                XCTAssertEqual(calls.actions, [.approval(approval, decision)], name)
            }
        }
        try pressEveryWay(CatWords.ignore, on: "Run: ls") { _, calls, name in
            XCTAssertEqual(calls.actions, [.ignore(approval)], name)
        }
        let (_, view, _) = messages(activityBook())
        let row = try boardRow("Run: ls", in: view)
        XCTAssertEqual(row.buttons.map { $0.accessibilityLabel() ?? "" }, ["Deny", "Allow"])
        XCTAssertTrue(row.accessibilityLabel()?.contains(CatWords.ignoreLeavesItWaiting) == true, "it says Ignore leaves the agent waiting")
        try pressEveryWay(CatWords.viewThread, on: "Run: ls") { view, calls, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
            XCTAssertEqual(calls.actions, [], name)
        }
    }

    func testAQuestionsOptionsAnswerIt() throws {
        for (option, value) in [("Serif", "serif"), ("Sans", "sans")] {
            for byKeyboard in [false, true] {
                QuietFocus.fullKeyboardAccess = { byKeyboard }
                let (panel, view, calls) = messages(activityBook())
                try pressBoardAction("Answer", on: "Which font?", in: view, panel: panel, byKeyboard: byKeyboard)
                let dialog = try XCTUnwrap(view.answerDialog)
                XCTAssertFalse(dialog.sendButton.isArmed, "no choice pre-selected")
                let choice = try XCTUnwrap(dialog.choiceRows.first { $0.title == option })
                if byKeyboard {
                    try tabAndSpace(choice, in: panel)
                    try tabAndSpace(dialog.sendButton, in: panel)
                } else {
                    try click(choice, option)
                    try click(dialog.sendButton, "Send answer")
                }
                XCTAssertEqual(calls.actions, [.answer(question, [[value]])], "\(option) \(byKeyboard ? "by keyboard" : "by mouse")")
            }
        }
        try pressEveryWay(CatWords.viewThread, on: "Which font?") { view, _, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
        }
    }

    func testPickingSeveralOptionsSendsThemOnlyOnceSubmitIsPressed() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, calls) = messages(activityBook())
            try pressBoardAction("Answer", on: "Which months?", in: view, panel: panel, byKeyboard: byKeyboard)
            let dialog = try XCTUnwrap(view.answerDialog)
            let name = byKeyboard ? "by keyboard" : "by mouse"
            XCTAssertFalse(dialog.sendButton.isArmed, "\(name): nothing's picked, so Send is disabled")
            let dec = try XCTUnwrap(dialog.choiceRows.first { $0.title == "Dec" })
            let jan = try XCTUnwrap(dialog.choiceRows.first { $0.title == "Jan" })
            if byKeyboard {
                try tabAndSpace(dec, in: panel)
            } else {
                try click(dec, "Dec")
            }
            XCTAssertEqual(dec.accessibilityValue() as? Int, 1, "\(name): picked")
            XCTAssertEqual(calls.actions, [], "\(name): picking only marks it")
            if byKeyboard {
                try tabAndSpace(jan, in: panel)
                try tabAndSpace(jan, in: panel)
                try tabAndSpace(dialog.sendButton, in: panel)
            } else {
                try click(jan, "Jan")
                try click(jan, "Jan")
                try click(dialog.sendButton, "Send answer")
            }
            XCTAssertEqual(calls.actions, [.answer(months, [["dec"]])], name)
        }
    }

    func testAReportsReplyDoneAndWayToItsThreadWork() throws {
        try pressEveryWay("Reply", on: "Merged. Say ship it.") { view, _, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
            XCTAssertTrue(view.window?.firstResponder === view.threadPane.composer.textView, "\(name): ready to type")
        }
        try pressEveryWay("Done", on: "Merged. Say ship it.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.done(activityBook().card("d")))], name)
        }
        try pressEveryWay(CatWords.viewThread, on: "Merged. Say ship it.") { view, _, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
        }
        try pressEveryWay("Ask", on: "Shipped the old work.") { view, _, name in
            XCTAssertEqual(view.selection.thread, "gone", name)
            XCTAssertTrue(view.window?.firstResponder === view.threadPane.composer.textView, "\(name): ready to type")
        }
        try pressEveryWay(CatWords.openInT3, on: "Shipped the old work.") { _, calls, name in
            XCTAssertEqual(calls.openedInT3, ["gone"], name)
        }
    }

    func testAChangesAllowDenyAndWayToItsThreadWork() throws {
        try pressEveryWay("Allow", on: "Only a comma.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.allow(activityBook().card("c")))], name)
        }
        try pressEveryWay("Deny", on: "Only a comma.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.deny(activityBook().card("c")))], name)
        }
        try pressEveryWay(CatWords.viewThread, on: "Only a comma.") { view, calls, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
            XCTAssertEqual(calls.actions, [], name)
        }
        try pressEveryWay(CatWords.ignore, on: "Only a comma.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.ignore(activityBook().card("c")))], name)
        }
        let (_, view, _) = messages(activityBook())
        XCTAssertEqual(try boardRow("Only a comma.", in: view).buttons.map { $0.accessibilityLabel() ?? "" }, ["Deny", "Allow"], "Deny comes first, and there's no Reply or Done")
        XCTAssertEqual(try boardRow("Mine too.", in: view).buttons.map { $0.accessibilityLabel() ?? "" }, ["Deny"], "one that can't be made takes no Allow")
        try pressEveryWay("Deny", on: "Mine too.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.deny(activityBook().card("u")))], name)
        }
        try pressEveryWay(CatWords.ignore, on: "Mine too.") { _, calls, name in
            XCTAssertEqual(calls.actions, [.inbox(.ignore(activityBook().card("u")))], name)
        }
    }

    func testAnAsksAllowDenyReplyAndWayToItsThreadWork() throws {
        for (text, id) in [("Fine to send", "a1"), ("Safe to merge", "a2")] {
            try pressEveryWay("Allow", on: text) { _, calls, name in
                XCTAssertEqual(calls.actions, [.inbox(.allow(activityBook().card(id)))], name)
            }
            try pressEveryWay("Deny", on: text) { _, calls, name in
                XCTAssertEqual(calls.actions, [.inbox(.deny(activityBook().card(id)))], name)
            }
            try pressEveryWay(CatWords.viewThread, on: text) { view, calls, name in
                XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
                XCTAssertEqual(calls.actions, [], name)
            }
        }
        try pressEveryWay("Reply", on: "Safe to merge") { view, calls, name in
            XCTAssertEqual(view.selection, .thread("s1", in: .channel(.of(steve))), name)
            XCTAssertTrue(view.window?.firstResponder === view.threadPane.composer.textView, "\(name): ready to type")
            XCTAssertEqual(calls.actions, [], name)
        }
        for (text, id) in [("Fine to send", "a1"), ("Safe to merge", "a2")] {
            try pressEveryWay(CatWords.ignore, on: text) { _, calls, name in
                XCTAssertEqual(calls.actions, [.inbox(.ignore(activityBook().card(id)))], name)
            }
        }
        let (_, view, _) = messages(activityBook())
        XCTAssertEqual(try boardRow("Fine to send", in: view).buttons.map { $0.accessibilityLabel() ?? "" }, ["Deny", "Allow"])
        XCTAssertEqual(try boardRow("Safe to merge", in: view).buttons.map { $0.accessibilityLabel() ?? "" }, ["Deny", "Allow"])
        XCTAssertTrue(try boardRow("Safe to merge", in: view).accessibilityLabel()?.contains("If you allow it, Steve Pawsniak will: Merge pull request 12.") == true)
    }

    func testClearingASectionOfActivityByMouseAndKeyboard() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, calls) = messages(activityBook())
            let clear = try XCTUnwrap(view.activityPage.clearButtons[.shipped])
            clear.scrollToVisible(clear.bounds)
            view.layoutSubtreeIfNeeded()
            if byKeyboard {
                try tabAndSpace(clear, in: panel)
            } else {
                try click(clear, "Clear")
            }
            XCTAssertEqual(calls.actions, [.inbox(.clear(.shipped))], byKeyboard ? "by keyboard" : "by mouse")
        }
    }

    func testWhatsInProgressInActivityOpensBesideItsChannel() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, _) = messages(book())
            let row = try XCTUnwrap(view.activityPage.progressRows.first)
            row.scrollToVisible(row.bounds)
            view.layoutSubtreeIfNeeded()
            if byKeyboard {
                try tabAndSpace(row, in: panel)
            } else {
                try click(row, "Cover letter, in progress")
            }
            XCTAssertEqual(view.selection, .thread("s2", in: .channel(.of(steve))), byKeyboard ? "by keyboard" : "by mouse")
        }
    }

    func testClickingOrPressingSpaceOnAWorkerIssueAndNonChannelCardInActivityOpensInTheKittyLitter() throws {
        var worker = AgentThread(id: "worker", title: "Fix nav", projectTitle: "shades", status: .running, model: "m", updatedAt: at, projectPath: "/code/shades")
        worker.updatedAt = at.addingTimeInterval(20)
        let other = AgentThread(id: "other", title: "Deploy billing", projectTitle: "billing", status: .waitingForApproval, model: "m", updatedAt: at, projectPath: "/elsewhere/billing")
        let approval = ApprovalRequest(id: "ap", threadID: "other", threadTitle: "Deploy billing", kind: .command, summary: "Run: deploy", createdAt: at)
        let unlistedApproval = ApprovalRequest(id: "ap-gone", threadID: "gone", threadTitle: "Archived work", kind: .command, summary: "Run: old", createdAt: at)
        let loadingBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("s1", of: steve, title: "Resume"), worker, other],
            transcripts: ["s1": said("s1", "Tidy my resume", at: 0)],
            isReading: false,
            readingThreads: ["worker"],
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [approval, unlistedApproval]),
            record: WorkRecord(doing: ["worker": steve.id])
        )
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, calls) = messages(loadingBook)
            func workerIssue() throws -> ActivityProgressRow {
                let row = try XCTUnwrap(view.activityPage.progressRows.first { $0.accessibilityLabel()?.contains("Fix nav") == true })
                row.scrollToVisible(row.bounds)
                view.layoutSubtreeIfNeeded()
                return row
            }
            if byKeyboard {
                try tabAndSpace(try workerIssue(), in: panel)
            } else {
                try click(try workerIssue(), "Fix nav worker issue")
            }
            let mode = byKeyboard ? "by keyboard" : "by mouse"
            XCTAssertEqual(view.selection, .thread("worker", in: .activity), mode)
            XCTAssertEqual(calls.openedInT3, [], "\(mode): clicking a worker in Activity never opens T3")
            XCTAssertEqual(view.threadPane.shown, [.note(CatWords.readingMessages)], "\(mode): shows reading placeholder while loading")

            try click(try button(CatWords.openInT3, in: view.threadPane.header), "thread header Open in T3")
            XCTAssertEqual(calls.openedInT3, ["worker"], "\(mode): Open in T3 in the thread header still opens T3")

            view.select(.activity)
            calls.openedInT3 = []
            try pressBoardAction(CatWords.viewThread, on: "Run: deploy", in: view, panel: panel, byKeyboard: byKeyboard)
            XCTAssertEqual(view.selection, .thread("other", in: .activity), mode)
            XCTAssertEqual(calls.openedInT3, [], mode)

            view.select(.activity)
            try pressBoardAction(CatWords.openInT3, on: "Run: old", in: view, panel: panel, byKeyboard: byKeyboard)
            XCTAssertEqual(calls.openedInT3, ["gone"], mode)
        }
    }

    func testThreadsRowsOpenEachThreadBesideTheList() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, _) = messages(book())
            view.select(.threads)
            let ids = book().yours.map(\.id)
            XCTAssertGreaterThan(ids.count, 1)
            for (index, id) in ids.enumerated() {
                view.select(.threads)
                func row() throws -> ThreadDigestRowView {
                    let rows = rows(in: view.pane).compactMap { $0 as? ThreadDigestRowView }
                    XCTAssertEqual(rows.count, ids.count)
                    let row = rows[index]
                    row.scrollToVisible(row.bounds)
                    return row
                }
                if byKeyboard {
                    try arrow(to: row, in: view.pane, panel: panel)
                    try space(in: panel)
                } else {
                    try click(try row(), "a thread in Threads")
                }
                XCTAssertEqual(view.selection, .thread(id, in: .threads), "\(id) \(byKeyboard ? "by keyboard" : "by mouse")")
            }
        }
    }
}

extension PressChromeTests {
    private func threadBox() -> (KeyWindow, ChannelsView, Calls, ChannelComposer) {
        let (panel, view, calls) = messages(book())
        view.select(.thread("s1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        return (panel, view, calls, view.threadPane.composer)
    }

    func testAttachAndTheMicWorkByMouseAndKeyboard() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, _, calls, composer) = threadBox()
            let name = byKeyboard ? "by keyboard" : "by mouse"
            let attach = try button(CatWords.attachRecent, in: composer)
            byKeyboard ? try tabAndSpace(attach, in: panel) : try click(attach, "Attach")
            XCTAssertEqual(calls.attach, 1, name)
            byKeyboard ? try tabAndSpace(composer.mic, in: panel) : try click(composer.mic, "the mic")
            XCTAssertEqual(calls.mic, 1, name)
            XCTAssertTrue(panel.firstResponder === composer.textView, "\(name): what you say goes in this box")
        }
    }

    func testAnAttachmentsCrossTakesItOff() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, _, composer) = threadBox()
            XCTAssertTrue(composer.attach([.bytes(Data("notes".utf8), name: "notes.txt"), .bytes(Data("plan".utf8), name: "plan.txt")]))
            view.threadPane.arrange(force: true)
            view.layoutSubtreeIfNeeded()
            let cross = try button(CatWords.remove("notes.txt"), in: composer)
            byKeyboard ? try tabAndSpace(cross, in: panel) : try click(cross, "✕ on notes.txt")
            XCTAssertEqual(composer.attachments.map(\.name), ["plan.txt"], byKeyboard ? "by keyboard" : "by mouse")
        }
    }

    func testAlsoSendTicksByMouseAndKeyboardAndReturnSendsWithIt() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, _, calls, composer) = threadBox()
            let name = byKeyboard ? "by keyboard" : "by mouse"
            XCTAssertTrue(composer.alsoSend.isHidden, "\(name): Mac thread composer hides Slack-style Also send")
            XCTAssertFalse(composer.alsoSends, name)

            XCTAssertTrue(try Press.hit(composer.textView) === composer.textView, "\(name): a click in the box lands on its words")
            panel.makeFirstResponder(composer.textView)
            composer.textView.insertText("Looks good", replacementRange: composer.textView.selectedRange())
            try returnKey(in: panel)
            guard case .send(let words, let target, let shownIn, let alsoSent, _, _)? = calls.actions.last else { return XCTFail("\(name): Return sent nothing, \(calls.actions)") }
            XCTAssertEqual(words, "Looks good", name)
            XCTAssertEqual(target, .thread(id: "s1", title: "Resume"), name)
            XCTAssertEqual(shownIn, .of(steve), name)
            XCTAssertFalse(alsoSent, name)
            XCTAssertEqual(composer.textView.string, "", "\(name): and the box is empty again")
            XCTAssertFalse(composer.alsoSends, "\(name): and stays false")
        }
    }
}

extension PressChromeTests {
    private func jumpRow(_ index: Int, in box: JumpBoxView) throws -> NSPoint {
        try XCTUnwrap(box.rowPoint(for: index))
    }

    func testCommandKOpensTheJumpBoxWhoseRowsArrowsAndReturnWork() throws {
        let (panel, view, _) = messages(book())
        try key("k", keyCode: 40, modifiers: .command, in: panel)
        XCTAssertFalse(view.jumpBox.isHidden, "⌘K")
        let field = try XCTUnwrap(panel.firstResponder as? NSTextView, "typing goes in its box")
        XCTAssertTrue(field.delegate === view.jumpBox.field)

        field.insertText("budget", replacementRange: field.selectedRange())
        XCTAssertEqual(view.jumpBox.items.first?.title, "Budget")
        try returnKey(in: panel)
        XCTAssertTrue(view.jumpBox.isHidden)
        XCTAssertEqual(view.selection, .thread("p1", in: .channel(.of(pepper))), "Return opens it")

        try key("k", keyCode: 40, modifiers: .command, in: panel)
        XCTAssertEqual(view.jumpBox.highlighted, 0)
        try arrow(false, in: panel)
        try arrow(false, in: panel)
        try arrow(false, in: panel)
        try arrow(true, in: panel)
        XCTAssertEqual(view.jumpBox.highlighted, 2, "↓↓↓↑")
        try returnKey(in: panel)
        XCTAssertEqual(view.selection, .threads, "the Threads row")

        try key("k", keyCode: 40, modifiers: .command, in: panel)
        let titles = view.jumpBox.items.map(\.title)
        let row = try XCTUnwrap(titles.firstIndex(of: "Pepper"))
        let target = try click(at: try jumpRow(row, in: view.jumpBox), in: view.jumpBox)
        XCTAssertTrue(target.isDescendant(of: view.jumpBox), "a click on a row lands inside the command menu")
        XCTAssertTrue(view.jumpBox.isHidden)
        XCTAssertEqual(view.selection, .channel(.of(pepper)), "clicking a row opens it")

        try key("k", keyCode: 40, modifiers: .command, in: panel)
        try click(at: NSPoint(x: 300, y: view.bounds.height - 10), in: view.jumpBox)
        XCTAssertTrue(view.jumpBox.isHidden, "a click outside it closes it")
        try key("k", keyCode: 40, modifiers: .command, in: panel)
        try key("k", keyCode: 40, modifiers: .command, in: panel)
        XCTAssertTrue(view.jumpBox.isHidden, "and ⌘K again")
        try key("k", keyCode: 40, modifiers: .command, in: panel)
        try escape(in: panel)
        XCTAssertTrue(view.jumpBox.isHidden, "and Esc")
        XCTAssertFalse(panel.firstResponder is NSTextView, "taking the keyboard out of it")
    }

    func testCommandFFindsAMessageAndReturnOpensIt() throws {
        let (panel, view, _) = messages(book())
        try key("f", keyCode: 3, modifiers: .command, in: panel)
        XCTAssertFalse(view.jumpBox.isHidden, "⌘F")
        let field = try XCTUnwrap(panel.firstResponder as? NSTextView)
        field.insertText("cover letter", replacementRange: field.selectedRange())
        let messageIndex = try XCTUnwrap(view.jumpBox.items.firstIndex { $0.found?.message.id == "s2-0:ask" })
        for _ in 0..<messageIndex { try arrow(false, in: panel) }
        try returnKey(in: panel)
        XCTAssertEqual(view.selection, .thread("s2", in: .channel(.of(steve))))
        XCTAssertTrue(view.threadPane.shownMessageRows.contains { $0.isFound }, "with the message marked")

        try key("f", keyCode: 3, modifiers: .command, in: panel)
        XCTAssertFalse(view.jumpBox.isHidden, "⌘F opens the unified menu")
        try key("f", keyCode: 3, modifiers: .command, in: panel)
        XCTAssertTrue(view.jumpBox.isHidden, "⌘F again closes it")
    }

    func testCommandSlashShowsTheShortcutsWhichCloseEveryWay() throws {
        let (panel, view, _) = messages(book())
        try key("/", keyCode: 44, modifiers: .command, in: panel)
        XCTAssertFalse(view.cheatsheet.isHidden, "⌘/")
        try click(try button(CatWords.closeThread, in: view.cheatsheet), "the shortcuts' ✕")
        XCTAssertTrue(view.cheatsheet.isHidden)

        try key("/", keyCode: 44, modifiers: .command, in: panel)
        try click(at: NSPoint(x: 300, y: view.bounds.height - 4), in: view.cheatsheet)
        XCTAssertTrue(view.cheatsheet.isHidden, "a click outside it")

        try key("/", keyCode: 44, modifiers: .command, in: panel)
        try key("/", keyCode: 44, modifiers: .command, in: panel)
        XCTAssertTrue(view.cheatsheet.isHidden, "⌘/ again")

        try key("/", keyCode: 44, modifiers: .command, in: panel)
        try escape(in: panel)
        XCTAssertTrue(view.cheatsheet.isHidden, "Esc")

        QuietFocus.fullKeyboardAccess = { true }
        try key("/", keyCode: 44, modifiers: .command, in: panel)
        try tabAndSpace(try button(CatWords.closeThread, in: view.cheatsheet), in: panel)
        XCTAssertTrue(view.cheatsheet.isHidden, "Tab to its ✕ and Space")
    }

    func testEscClosesTheJumpBoxThenTheShortcutsThenTheThread() throws {
        let (panel, view, _) = messages(book())
        view.select(.thread("s1", in: .channel(.of(steve))))
        try key("k", keyCode: 40, modifiers: .command, in: panel)
        try escape(in: panel)
        XCTAssertTrue(view.jumpBox.isHidden)
        XCTAssertNotNil(view.selection.thread)
        try key("/", keyCode: 44, modifiers: .command, in: panel)
        try escape(in: panel)
        XCTAssertTrue(view.cheatsheet.isHidden)
        XCTAssertNotNil(view.selection.thread)
        try escape(in: panel)
        XCTAssertEqual(view.selection, .channel(.of(steve)))

        view.select(.thread("s1", in: .channel(.of(steve))))
        view.threadPane.focusComposer()
        try escape(in: panel)
        XCTAssertEqual(view.selection, .channel(.of(steve)), "and from its box")
    }
}

extension PressChromeTests {
    private func stoppedBook(saidSince: [Exchange] = [], helpers: [String] = []) -> ChannelBook {
        let resume = thread("s1", of: steve, title: "Resume", status: saidSince.isEmpty && helpers.isEmpty ? .failed : .completed)
        let ranOut = Exchange(id: "late", asker: .you, askedAt: at, ask: "Tidy my resume", reply: nil, repliedAt: at.addingTimeInterval(1), failure: "Ran out of time.")
        let working = helpers.map { thread($0, of: steve, title: "Check links", status: .running) }
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: [resume] + working,
            transcripts: ["s1": helpers.isEmpty ? [ranOut] + saidSince : said("s1", "Tidy my resume", at: 0)],
            isReading: false, unreadable: 0, cantReachT3: false,
            stoppedChildren: helpers.isEmpty ? [:] : ["s1": helpers]
        )
    }

    func testEscTakesAwayAStoppedNoticeYouCanSeeBeforeItClosesTheThread() throws {
        let (panel, view, _) = messages(stoppedBook())
        view.open(thread: "s1", from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(nil)
        XCTAssertEqual(view.threadPane.shownStoppedRows.map(\.message), ["Ran out of time."])

        try escape(in: panel)
        XCTAssertEqual(view.threadPane.shownStoppedRows.map(\.message), [], "the notice goes first")
        XCTAssertEqual(view.selection.thread, "s1", "and the thread stays open")

        try escape(in: panel)
        XCTAssertNil(view.selection.thread)
    }

    func testEscWhileYoureTypingClosesTheThreadAndLeavesItsStoppedNotice() {
        let (panel, view, _) = messages(stoppedBook())
        view.open(thread: "s1", from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let composer = view.threadPane.composer
        XCTAssertTrue(panel.makeFirstResponder(composer.textView))

        XCTAssertTrue(composer.textView(composer.textView, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertNil(view.selection.thread)

        view.open(thread: "s1", from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.threadPane.shownStoppedRows.map(\.message), ["Ran out of time."])
    }

    func testEscTakesAwayTheNoticeAboutHelpersAsItsCrossDoes() throws {
        let (panel, view, calls) = messages(stoppedBook(helpers: ["c1"]))
        view.open(thread: "s1", from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(nil)
        XCTAssertEqual(view.threadPane.shownStoppedRows.count, 1)

        try escape(in: panel)
        XCTAssertEqual(calls.actions.filter { $0 == .dismissStoppedChildren("s1") }.count, 1)
        XCTAssertEqual(view.selection.thread, "s1")

        view.show(book())
        try escape(in: panel)
        XCTAssertNil(view.selection.thread)
    }

    func testEscClosesTheThreadWhenItsStoppedNoticeIsOutOfSight() throws {
        let since = said("since", "And the next page", at: 100, count: 20)
        let (panel, view, _) = messages(stoppedBook(saidSince: since))
        view.open(thread: "s1", from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(nil)
        let reading = view.threadPane.inSight
        view.threadPane.layOutPageAbove()
        view.threadPane.keep(reading)
        XCTAssertEqual(view.threadPane.shownStoppedRows.count, 1, "it's there, further up")
        XCTAssertFalse(view.threadPane.inSight.contains { $0.view is StoppedNoticeRow })

        try escape(in: panel)
        XCTAssertNil(view.selection.thread, "nothing you can see would have gone")
    }

    func testNewMessagesTakesYouUpToTheNewLine() throws {
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            var unread = book(exchanges: 30)
            unread.newFrom = ["s1": "s1-2:reply"]
            let (panel, view, _) = messages(unread)
            view.select(.thread("s1", in: .channel(.of(steve))))
            view.layoutSubtreeIfNeeded()
            let title = try XCTUnwrap(view.threadPane.jumpTitle, "the New line is above what you can see")
            let jump = try button(title, in: view.threadPane)
            byKeyboard ? try tabAndSpace(jump, in: panel) : try click(jump, title)
            XCTAssertNil(view.threadPane.jumpTitle, "\(byKeyboard ? "by keyboard" : "by mouse"): the line's in view")
        }
    }

    func testLoadOlderMessagesLoadsThemByMouseAndKeyboard() throws {
        let threads = (0..<40).map { thread("o\($0)", of: steve, title: "Work \($0)") }
        let said = Dictionary(uniqueKeysWithValues: (1..<40).map { ("o\($0)", self.said("o\($0)", "Ask", at: TimeInterval($0 * 10))) })
        let cut = ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false)
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            let (panel, view, calls) = messages(cut)
            view.select(.channel(.of(steve)))
            view.layoutSubtreeIfNeeded()
            let olderButton = try XCTUnwrap(view.kittenPage.loadOlderButton)
            olderButton.scrollToVisible(olderButton.bounds)
            calls.actions = []
            if byKeyboard {
                try tabAndSpace(olderButton, in: panel)
            } else {
                try click(olderButton, CatWords.loadOlder)
            }
            XCTAssertEqual(calls.actions, [.older(.of(steve))], byKeyboard ? "by keyboard" : "by mouse")
        }
    }
}

extension PressChromeTests {
    func testAChannelsBellOpensItsNotificationsWhoseItemsSetThem() throws {
        var opened: [(menu: NSMenu, anchor: NSView)] = []
        let popUp = NotificationsMenu.popUp
        NotificationsMenu.popUp = { opened.append(($0, $1)) }
        defer { NotificationsMenu.popUp = popUp }
        for byKeyboard in [false, true] {
            QuietFocus.fullKeyboardAccess = { byKeyboard }
            opened = []
            var quietPhone = book()
            quietPhone.waiting.phone = true
            let (panel, view, calls) = messages(quietPhone)
            view.select(.channel(.of(steve)))
            let name = byKeyboard ? "by keyboard" : "by mouse"
            let bell = try button(CatWords.notifications, in: view.kittenPage)
            byKeyboard ? try tabAndSpace(bell, in: panel) : try click(bell, "the bell")
            let shown = try XCTUnwrap(opened.first, "\(name): the bell opens its menu")
            XCTAssertEqual(opened.count, 1, name)
            XCTAssertTrue(shown.anchor === bell, "\(name): under the bell")

            let menu = shown.menu
            let picks = menu.items.filter { $0.action != nil }
            XCTAssertEqual(picks.first?.title, CatWords.mute, name)
            XCTAssertGreaterThan(picks.count, NotifyLevel.allCases.count, "\(name): the Mac's levels and the phone's")
            for item in picks {
                menu.performActionForItem(at: menu.index(of: item))
                XCTAssertEqual(calls.actions.last, .notifications(.of(steve), try XCTUnwrap(item.representedObject as? ChannelNotifications)), "\(name): \(item.title)")
            }
            XCTAssertEqual(calls.actions.count, picks.count, name)
            XCTAssertEqual(calls.actions.first, .notifications(.of(steve), ChannelNotifications(muted: true)), "\(name): Mute mutes it")
        }
    }

    private func priorities(focus: String? = "Focus: the garden show, until Sat 9 AM") -> Priorities {
        Priorities(focus: focus, backlogs: [
            steve.id: Backlog(items: [
                Backlog.Item(level: .doing, date: "2026-01-02", what: "Paint the fence", words: "the blue one", thread: "t-1"),
                Backlog.Item(level: .next, date: "2026-01-03", what: "Plant the bulbs", words: "before it freezes", thread: "t-2"),
                Backlog.Item(level: .later, what: "Sweep the porch"),
            ]),
            pepper.id: Backlog(),
        ])
    }

    func testAKittensBacklogOpensFromItsHeaderByMouseAndClosesEveryWay() throws {
        let (_, view, _) = messages(book())
        view.readPriorities = { [unowned self] _ in self.priorities() }
        view.refreshPriorities()
        view.select(.channel(.of(steve)))
        let sheet = view.backlogSheet
        XCTAssertTrue(sheet.isHidden)

        try click(try button(CatWords.backlog(3), in: view.kittenPage), "3 in backlog")
        XCTAssertFalse(sheet.isHidden, "the count opens the backlog")
        XCTAssertEqual(sheet.kitten, steve.id)
        let spoken = try XCTUnwrap(sheet.accessibilityLabel())
        for what in ["Paint the fence", "Plant the bulbs", "Sweep the porch", "before it freezes", "Steve Pawsniak"] {
            XCTAssertTrue(spoken.contains(what), "it shows \(what)")
        }
        XCTAssertGreaterThan(sheet.list.frame.height, 0, "its items are laid out")

        try click(sheet.close, "the sheet's close")
        XCTAssertTrue(sheet.isHidden, "Close closes it")

        try click(try button(CatWords.backlog(3), in: view.kittenPage), "3 in backlog")
        let outside = try Press.click(sheet, at: NSPoint(x: sheet.card.minX - 10, y: sheet.card.midY))
        XCTAssertTrue(outside === sheet, "a click beside the card lands on the sheet, not the window under it")
        XCTAssertTrue(sheet.isHidden, "a click beside it closes it")

        try click(try button(CatWords.backlog(3), in: view.kittenPage), "3 in backlog")
        view.select(.channel(.of(pepper)))
        XCTAssertTrue(sheet.isHidden, "it goes with its channel")
        XCTAssertFalse(subviews(of: view.kittenPage).compactMap { $0.accessibilityLabel() }.contains { $0.hasSuffix(" in backlog") }, "an empty backlog has no count")
        view.select(.channel(.shades))
        XCTAssertFalse(subviews(of: view.kittenPage).compactMap { $0.accessibilityLabel() }.contains { $0.hasSuffix(" in backlog") }, "the cat has no backlog")
    }

    func testAKittensBacklogOpensByKeyboardAndEscClosesIt() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, _) = messages(book())
        view.readPriorities = { [unowned self] _ in self.priorities() }
        view.refreshPriorities()
        view.select(.channel(.of(steve)))
        try tabAndSpace(try button(CatWords.backlog(3), in: view.kittenPage), in: panel)
        XCTAssertFalse(view.backlogSheet.isHidden, "Space on the count opens it")
        try escape(in: panel)
        XCTAssertTrue(view.backlogSheet.isHidden, "Esc closes it")
        XCTAssertEqual(view.selection, .channel(.of(steve)), "and leaves you where you were")

        try tabAndSpace(try button(CatWords.backlog(3), in: view.kittenPage), in: panel)
        try tabAndSpace(view.backlogSheet.close, in: panel)
        XCTAssertTrue(view.backlogSheet.isHidden, "Tab reaches its Close, and Space closes it")
    }

    func testTheFilesAreReadWhenABacklogOpensAndNotForEachUpdate() throws {
        let (_, view, _) = messages(book())
        var reads = 0
        var current = priorities()
        view.readPriorities = { _ in
            reads += 1
            return current
        }
        view.refreshPriorities()
        XCTAssertEqual(reads, 1)
        for _ in 0..<5 { view.show(book()) }
        view.select(.channel(.of(steve)))
        XCTAssertEqual(reads, 1, "a message or a new place reads nothing")

        current.backlogs[steve.id]?.items.removeLast()
        try click(try button(CatWords.backlog(3), in: view.kittenPage), "3 in backlog")
        XCTAssertEqual(reads, 2, "opening it reads it again")
        XCTAssertFalse(try XCTUnwrap(view.backlogSheet.accessibilityLabel()).contains("Sweep the porch"), "so it shows the file as it is now")
        XCTAssertNoThrow(try button(CatWords.backlog(2), in: view.kittenPage), "and the count follows")
    }

    func testTheFocusShowsAtTheTopOfThePanelAndNeverInATooltip() throws {
        let (_, view, _) = messages(book())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.banners.isHidden, "no focus shows nothing")
        let topWithout = view.kittenPage.frame.minY

        view.readPriorities = { [unowned self] _ in self.priorities() }
        view.refreshPriorities()
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.banners.isHidden)
        let banner = try XCTUnwrap(view.banners.banners.first)
        XCTAssertEqual(banner.accessibilityLabel(), "Focus: the garden show, until Sat 9 AM", "as written")
        XCTAssertEqual(view.banners.frame.height, OpalBanner.height)
        XCTAssertGreaterThanOrEqual(view.kittenPage.frame.minY, view.banners.frame.maxY, "the page starts under the banner")
        XCTAssertGreaterThan(view.kittenPage.frame.minY, topWithout)

        // Outside the repo: AppKit shows a tooltip in a window of its own, which a screen share can capture.
        view.showBacklog(of: steve.id)
        let secrets = ["garden show", "Paint the fence", "the blue one", "Sweep the porch"]
        for shown in subviews(of: view) {
            let tip = shown.toolTip ?? ""
            XCTAssertFalse(secrets.contains { tip.contains($0) }, "\(type(of: shown)) has no tooltip of it")
        }

        view.readPriorities = { [unowned self] _ in self.priorities(focus: nil) }
        view.refreshPriorities()
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.banners.isHidden, "a focus that ends goes")
        XCTAssertEqual(view.kittenPage.frame.minY, topWithout)
    }
}
