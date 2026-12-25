import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class WindowShellTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Jobs", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "", folder: "/k/pepper")
    private let claude = Kitten(name: "Clawde", role: "Code", covers: "", folder: "/k/clawde")
    private let kiwi = Kitten(name: "Kiwi", role: "Notes", covers: "", folder: "/k/kiwi")
    private let at = Date(timeIntervalSince1970: 1_700_000_000)

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            Motion.during(event) { super.performKeyEquivalent(with: event) }
        }
    }

    private func makeBook(
        threads: [AgentThread]? = nil,
        transcripts: [String: [Exchange]]? = nil,
        unread: Set<String> = [],
        pinned: Set<String> = [],
        cantReachT3: Bool = false,
        doNotDisturb: Bool = false,
        lockdown: Lockdown? = nil
    ) -> ChannelBook {
        let defaultThreads = threads ?? [
            AgentThread(id: "t-steve-1", title: "Resume review", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(-120), projectPath: steve.folder),
            AgentThread(id: "t-pepper-1", title: "Budget check", projectTitle: "Pepper", status: .running, model: "m", updatedAt: at.addingTimeInterval(-30), projectPath: pepper.folder),
            AgentThread(id: "t-shades-1", title: "Quick question", projectTitle: "Shades", status: .completed, model: "m", updatedAt: at.addingTimeInterval(-600), projectPath: "/k/shades"),
        ]
        let defaultTranscripts = transcripts ?? Dictionary(uniqueKeysWithValues: defaultThreads.map { thread in
            (thread.id, [Exchange(id: "\(thread.id)-e", asker: .you, askedAt: thread.updatedAt, ask: "Prompt \(thread.title)", reply: "Reply \(thread.title)", repliedAt: thread.updatedAt)])
        })
        let withShades: Set<String> = Set(defaultThreads.filter { $0.projectPath == "/k/shades" }.map(\.id))
        var waiting = Waiting()
        waiting.doNotDisturb = doNotDisturb
        waiting.lockdown = lockdown
        return ChannelBook.build(
            kittens: [steve, pepper, claude, kiwi],
            threads: defaultThreads,
            transcripts: defaultTranscripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: cantReachT3,
            waiting: waiting,
            isUnread: { unread.contains($0.id) },
            withShades: withShades,
            pinnedThreads: pinned
        )
    }

    private func host(_ book: ChannelBook, size: NSSize = ChannelsWindow.size) -> (KeyWindow, ChannelsView) {
        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = ChannelsView(frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        window.setContentSize(size)
        view.show(book)
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    private func press(_ control: NSView, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        view.layoutSubtreeIfNeeded()
        let hit = try Press.hit(control, file: file, line: line)
        XCTAssertTrue(hit === control || hit.isDescendant(of: control), "hit lands on control", file: file, line: line)
        try Press.click(control, file: file, line: line)
        view.layoutSubtreeIfNeeded()
    }

    func testSectionStripTogglesPanelsLeavesPageAloneAndSlidesOpenBar() throws {
        let (_, view) = host(makeBook(unread: ["t-pepper-1"]))
        XCTAssertEqual(view.activeSection, .activity)
        XCTAssertFalse(view.isPanelShown)
        XCTAssertEqual(view.panel.minX, ChannelsView.collapsedPanelLeft)
        let activityBarY = view.strip.openBarCenterY

        let kittensBtn = try XCTUnwrap(view.strip.button(for: .kittens))
        try press(kittensBtn, in: view)
        XCTAssertEqual(view.activeSection, .kittens)
        XCTAssertTrue(view.isPanelShown)
        XCTAssertEqual(view.selection, .activity, "switching to Kittens panel leaves current page untouched")
        XCTAssertFalse(view.kittensPanel.isHidden)
        XCTAssertTrue(view.threadsPanel.isHidden)
        XCTAssertGreaterThan(view.strip.openBarCenterY, activityBarY)

        view.kittensPanel.searchField.text = "Steve"
        view.kittensPanel.searchField.onChange?("Steve")
        let threadsBtn = try XCTUnwrap(view.strip.button(for: .threads))
        try press(threadsBtn, in: view)
        XCTAssertEqual(view.activeSection, .threads)
        XCTAssertTrue(view.isPanelShown)
        XCTAssertTrue(view.kittensPanel.isHidden)
        XCTAssertFalse(view.threadsPanel.isHidden)
        XCTAssertEqual(view.selection, .activity, "switching to Threads panel leaves current page untouched")

        try press(kittensBtn, in: view)
        XCTAssertEqual(view.kittensPanel.searchField.text, "Steve", "Kittens panel preserves search state across section switches")

        try press(kittensBtn, in: view)
        XCTAssertTrue(view.isSidebarHidden, "clicking the active panel section hides the panel")
        XCTAssertFalse(view.isPanelShown)

        try press(kittensBtn, in: view)
        XCTAssertFalse(view.isSidebarHidden, "clicking it again reopens the panel")
        XCTAssertTrue(view.isPanelShown)

        let activityBtn = try XCTUnwrap(view.strip.button(for: .activity))
        try press(activityBtn, in: view)
        XCTAssertEqual(view.activeSection, .activity)
        XCTAssertFalse(view.isPanelShown, "clicking Activity folds the panel away")
    }

    func testCommandBLightsTheSectionYouSeeWhateverPageYouPressItOn() throws {
        let (_, view) = host(makeBook())
        func lit() -> [AppSection] { [.activity, .kittens, .threads].filter { view.strip.button(for: $0)?.isOpen == true } }
        func routinesIsLit() -> Bool { view.strip.customButtons[ChannelsView.routinesSectionID]?.isOpen == true }

        XCTAssertEqual(lit(), [.activity])
        view.perform(.toggleSidebar)
        XCTAssertTrue(view.isPanelShown)
        XCTAssertEqual(lit(), [.kittens], "its panel is what opened")
        view.perform(.toggleSidebar)
        XCTAssertFalse(view.isPanelShown)
        XCTAssertEqual(lit(), [.activity], "the page that's left")

        let kittens = try XCTUnwrap(view.strip.button(for: .kittens))
        try press(kittens, in: view)
        try press(kittens, in: view)
        XCTAssertFalse(view.isPanelShown)
        XCTAssertEqual(lit(), [.activity], "pressing a lit section puts its panel away the same way")

        view.selectCustomSection(ChannelsView.routinesSectionID)
        XCTAssertEqual(lit(), [])
        XCTAssertTrue(routinesIsLit())
        view.perform(.toggleSidebar)
        XCTAssertTrue(view.isPanelShown)
        XCTAssertNil(view.customPage)
        XCTAssertEqual(lit(), [.kittens])
        XCTAssertFalse(routinesIsLit())

        view.selectCustomSection(ChannelsView.routinesSectionID)
        view.dragSidebarEdge(to: 300)
        XCTAssertTrue(view.isPanelShown, "dragging the edge out opens it as ⌘B does")
        XCTAssertNil(view.customPage)
        XCTAssertEqual(lit(), [.kittens])
        XCTAssertFalse(routinesIsLit())
    }

    func testInANarrowWindowTheStripLightsTheListOverRoutinesWhileItsOpen() throws {
        let (window, view) = host(makeBook(), size: NSSize(width: 740, height: 600))
        let routines = ChannelsView.routinesSectionID
        view.selectSection(.threads)
        view.setSheetOpen(false)
        view.selectCustomSection(routines)

        view.perform(.toggleSidebar)
        XCTAssertTrue(view.isSheetOpen)
        XCTAssertTrue(view.isShowingCustomPage, "Routines stays under it")
        XCTAssertEqual(view.strip.button(for: .threads)?.isOpen, true, "Threads is the list that opened")
        XCTAssertEqual(view.strip.customButtons[routines]?.isOpen, false)

        window.setContentSize(ChannelsWindow.size)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isSheetOpen)
        XCTAssertTrue(view.isShowingCustomPage)
        XCTAssertEqual(view.strip.button(for: .threads)?.isOpen, false)
        XCTAssertEqual(view.strip.customButtons[routines]?.isOpen, true, "Routines is what's left in a wider window")
    }

    func testNewThreadInANarrowWindowAlwaysShowsTheBoxYouTypeIn() throws {
        let (window, view) = host(makeBook(), size: NSSize(width: 740, height: 600))
        let pages: [(name: String, open: () -> Void)] = [
            ("Activity", { view.select(.activity) }),
            ("Routines", { view.selectCustomSection(ChannelsView.routinesSectionID) }),
            ("Usage", { view.openUsage() }),
        ]
        for place in [ChannelID.shades, .of(steve)] {
            for page in pages {
                view.select(.channel(place))
                view.selectSection(.threads)
                view.setSheetOpen(false)
                page.open()
                view.perform(.toggleSidebar)
                XCTAssertTrue(view.isSheetOpen, page.name)
                XCTAssertEqual(view.activeSection, .threads, page.name)
                view.threadsPanel.onNewThread?()
                view.layoutSubtreeIfNeeded()

                XCTAssertFalse(view.isSheetOpen, page.name)
                XCTAssertNil(view.customPage, "\(page.name) isn't over it")
                let expected: ChannelID = page.name == "Activity" ? .shades : place
                XCTAssertEqual(view.selection, .channel(expected), page.name)
                let shown: NSView = expected == .shades ? view.shadesPage : view.kittenPage
                let box = expected == .shades ? view.shadesPage.composer : view.kittenPage.composer
                XCTAssertFalse(shown.isHidden, page.name)
                XCTAssertTrue(window.firstResponder === box.textView, page.name)
            }
        }
    }

    func testFoldingAKittenWhileYouSearchShowsAtOnceAndChangesNothingYouKeep() throws {
        QuietFocus.fullKeyboardAccess = { true }
        defer { QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled } }
        let (window, view) = host(makeBook())
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()
        let panel = view.kittensPanel
        var kept: [Set<String>] = []
        panel.onExpandedChanged = { kept.append($0) }
        func search(_ words: String) {
            panel.searchField.text = words
            panel.searchField.onChange?(words)
        }

        search("pawsniak")
        XCTAssertNotNil(panel.threadRow(for: "t-steve-1"))
        let caret = try XCTUnwrap(panel.caretButton(for: .of(steve)))
        XCTAssertTrue(window.makeFirstResponder(caret))
        try Press.key(" ", keyCode: 49, on: caret)
        XCTAssertNil(panel.threadRow(for: "t-steve-1"), "it folds, as it does with nothing typed")
        XCTAssertNotNil(panel.kittenButton(for: .of(steve)), "and stays a match")
        XCTAssertTrue(window.firstResponder === panel.caretButton(for: .of(steve)), "with the keyboard still on it")
        try press(try XCTUnwrap(panel.caretButton(for: .of(steve))), in: view)
        XCTAssertNotNil(panel.threadRow(for: "t-steve-1"))
        try press(try XCTUnwrap(panel.caretButton(for: .of(steve))), in: view)

        search("paw")
        XCTAssertNotNil(panel.threadRow(for: "t-steve-1"), "new words show every match")
        try press(try XCTUnwrap(panel.caretButton(for: .of(steve))), in: view)
        search("")
        XCTAssertNotNil(panel.threadRow(for: "t-steve-1"), "Steve was open before the search")
        XCTAssertEqual(kept, [], "nothing pressed in a search is remembered")
    }

    func testKittensPanelKeepsFixedOrderExpandsTopThreeAndShowsHangingThreads() throws {
        var manyThreads: [AgentThread] = []
        for index in 0..<7 {
            manyThreads.append(AgentThread(
                id: "s-\(index)",
                title: "Steve task \(index)",
                projectTitle: "Steve",
                status: .completed,
                model: "m",
                updatedAt: at.addingTimeInterval(Double(index) * 10),
                projectPath: steve.folder
            ))
        }
        manyThreads.append(AgentThread(
            id: "k-recent",
            title: "Brand new Kiwi thread",
            projectTitle: "Kiwi",
            status: .running,
            model: "m",
            updatedAt: at.addingTimeInterval(9999),
            projectPath: kiwi.folder
        ))

        let (_, view) = host(makeBook(threads: manyThreads, pinned: ["s-0"]))
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()

        let yShades = try XCTUnwrap(view.kittensPanel.kittenButton(for: .shades)).frame.minY
        let ySteve = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve))).frame.minY
        let yPepper = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(pepper))).frame.minY
        let yClawde = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(claude))).frame.minY
        let yKiwi = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(kiwi))).frame.minY
        XCTAssertLessThan(yShades, ySteve, "Shades is always first")
        XCTAssertLessThan(ySteve, yPepper, "kittens stay in fixed order")
        XCTAssertLessThan(yPepper, yClawde)
        XCTAssertLessThan(yClawde, yKiwi, "most recent thread never reorders kittens")

        XCTAssertTrue(view.kittensPanel.isExpanded(.shades))
        XCTAssertTrue(view.kittensPanel.isExpanded(.of(steve)))
        XCTAssertTrue(view.kittensPanel.isExpanded(.of(pepper)))
        XCTAssertFalse(view.kittensPanel.isExpanded(.of(claude)), "only top 3 expand by default")
        XCTAssertFalse(view.kittensPanel.isExpanded(.of(kiwi)))

        let steveRows = view.kittensPanel.threadRows.filter { $0.entry.home == .of(steve) }
        XCTAssertEqual(steveRows.count, KittensPanel.defaultVisibleThreads, "shows newest 5 threads before Show more")
        XCTAssertEqual(steveRows.first?.entry.id, "s-0", "pinned thread sits first")

        let pinnedRow = try XCTUnwrap(view.kittensPanel.threadRow(for: "s-0"))
        try press(pinnedRow, in: view)
        XCTAssertEqual(view.selection, .thread("s-0", in: .channel(.of(steve))))
        XCTAssertEqual(view.activeSection, .kittens, "opening a thread from Kittens keeps the Kittens panel open")

        var persisted: Set<String> = []
        view.kittensPanel.onExpandedChanged = { persisted = $0 }
        let steveCaret = try XCTUnwrap(view.kittensPanel.caretButton(for: .of(steve)))
        try press(steveCaret, in: view)
        XCTAssertFalse(view.kittensPanel.isExpanded(.of(steve)))
        XCTAssertFalse(persisted.contains(ChannelID.of(steve).settingsKey))
    }

    func testThreadsPanelShowsPinnedRecentsStatusContextMenuAndSearch() throws {
        let (_, view) = host(makeBook(unread: ["t-steve-1"], pinned: ["t-shades-1"]))
        var actions: [MessagesAction] = []
        var openedInT3: [String] = []
        view.onAction = { actions.append($0) }
        view.onOpenThread = { openedInT3.append($0) }
        view.selectSection(.threads)
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.threadsPanel.rows.map(\.entry.id), ["t-shades-1", "t-pepper-1", "t-steve-1"], "pinned first, then recents newest-first")
        let pepperRow = try XCTUnwrap(view.threadsPanel.row(for: "t-pepper-1"))
        XCTAssertEqual(pepperRow.entry.statusText, "Working")
        XCTAssertEqual(pepperRow.frame.height, SidebarThreadRow.height, "row height never shifts when working")

        try press(pepperRow, in: view)
        XCTAssertEqual(view.selection, .thread("t-pepper-1", in: .channel(.of(pepper))))
        XCTAssertEqual(view.activeSection, .threads)

        let menu = pepperRow.openContextMenu(at: NSPoint(x: 80, y: 80), in: view)
        let pinIndex = try XCTUnwrap(menu.entries.firstIndex {
            if case .action(let action) = $0 { return action.title == "Pin" }
            return false
        })
        let pinRect = menu.rowFrames[pinIndex]
        try Press.click(menu, at: NSPoint(x: pinRect.midX, y: pinRect.midY))
        XCTAssertEqual(actions, [.togglePin("t-pepper-1")])

        let menu2 = pepperRow.openContextMenu(at: NSPoint(x: 80, y: 80), in: view)
        let unreadIndex = try XCTUnwrap(menu2.entries.firstIndex {
            if case .action(let action) = $0 { return action.title == CatWords.markUnread }
            return false
        })
        let unreadRect = menu2.rowFrames[unreadIndex]
        try Press.click(menu2, at: NSPoint(x: unreadRect.midX, y: unreadRect.midY))
        XCTAssertEqual(actions.last, .markThreadUnread("t-pepper-1"))

        view.threadsPanel.searchField.text = "Resume"
        view.threadsPanel.searchField.onChange?("Resume")
        XCTAssertEqual(view.threadsPanel.rows.map(\.entry.id), ["t-steve-1"])
    }

    func testNarrowWindowUses288ptSheetAndShowSidebarButton() throws {
        let (window, view) = host(makeBook(), size: NSSize(width: 740, height: 600))
        XCTAssertTrue(view.isNarrow)
        XCTAssertFalse(view.isPanelShown)
        XCTAssertEqual(view.panel.minX, Opal.Space.small)
        XCTAssertEqual(view.activityPage.frame.minY, view.panel.minY + ChannelsView.topWindowClearance)
        XCTAssertTrue(view.activityPage.showsSidebarButton)
        XCTAssertTrue(view.sheetScrim.isHidden)

        try press(view.activityPage.sidebarButton, in: view)
        XCTAssertTrue(view.isSheetOpen)
        XCTAssertFalse(view.sheetScrim.isHidden)
        XCTAssertEqual(view.sheetCard.frame.width, ChannelsView.sheetWidth)

        XCTAssertTrue(view.perform(.escape))
        XCTAssertFalse(view.isSheetOpen)
        XCTAssertTrue(view.sheetScrim.isHidden)

        XCTAssertTrue(view.perform(.toggleSidebar))
        XCTAssertTrue(view.isSheetOpen)
        window.setContentSize(ChannelsWindow.size)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isNarrow)
        XCTAssertFalse(view.isSheetOpen)
        XCTAssertTrue(view.sheetScrim.isHidden)
    }

    func testWindowBannersStackCleanlyAndLockdownDimsOtherSections() throws {
        let (_, view) = host(makeBook(cantReachT3: true, doNotDisturb: true, lockdown: Lockdown(kitten: steve.id)))
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.banners.banners.count, 3, "offline, lockdown, and DND banners stack")
        XCTAssertEqual(view.banners.frame.height, OpalBanner.height * 3)
        XCTAssertEqual(view.activityPage.frame.minY, view.banners.frame.maxY)

        XCTAssertEqual(try XCTUnwrap(view.strip.button(for: .kittens)).alphaValue, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(view.strip.button(for: .activity)).alphaValue, 0.5, accuracy: 0.01, "Lockdown dims other sections to 50%")
        XCTAssertEqual(try XCTUnwrap(view.strip.button(for: .threads)).alphaValue, 0.5, accuracy: 0.01)

        let lockdownTurnOff = try XCTUnwrap(view.banners.banners[1].actionButton)
        try press(lockdownTurnOff, in: view)
        XCTAssertEqual(actions, [.lockdownOff])
    }

    func testInboxPinAndMarkThreadUnreadPersistAcrossReload() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("inbox.json")
        let thread = AgentThread(id: "t1", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")

        var inbox = Inbox.load(from: file, now: at)
        inbox.togglePin("t1", at: at)
        XCTAssertTrue(inbox.pinnedThreads.contains("t1"))
        inbox.markRead([thread])
        XCTAssertFalse(inbox.isUnread(thread))
        inbox.markThreadUnread("t1")
        XCTAssertTrue(inbox.isUnread(thread))
        try inbox.save(to: file)

        var reloaded = Inbox.load(from: file, now: at)
        XCTAssertTrue(reloaded.pinnedThreads.contains("t1"))
        XCTAssertTrue(reloaded.isUnread(thread))
        reloaded.togglePin("t1", at: at)
        XCTAssertFalse(reloaded.pinnedThreads.contains("t1"))
    }

    func testM4AndFeature5HooksSwapSidebarPageAndCustomSections() throws {
        let (_, view) = host(makeBook())
        var pickedCustom: [String] = []
        view.onSelectCustomSection = { pickedCustom.append($0) }
        view.strip.extraSections = [
            SectionStrip.CustomSection(id: "routines", title: "Routines", symbol: "clock", hasPanel: false, badge: 1),
        ]
        view.layoutSubtreeIfNeeded()
        let routinesBtn = try XCTUnwrap(view.strip.customButtons["routines"])
        try press(routinesBtn, in: view)
        XCTAssertEqual(pickedCustom, ["routines"])
        XCTAssertEqual(view.activeCustomSection, "routines")

        let settingsSidebar = QuietView()
        let settingsPage = QuietView()
        view.setCustomSidebar(settingsSidebar, hidesStrip: true)
        view.setCustomPage(settingsPage)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.strip.isHidden)
        XCTAssertTrue(view.activityPage.isHidden)
        XCTAssertEqual(settingsSidebar.frame, view.sidebarHost.bounds)
        XCTAssertEqual(settingsPage.frame.width, view.panel.width)

        view.setCustomSidebar(nil)
        view.setCustomPage(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.strip.isHidden)
        XCTAssertFalse(view.activityPage.isHidden)
    }

    func testRoutinesPageHidesSidebarButtonOnWideWindowAndShowsOnNarrow() {
        let (window, view) = host(makeBook(), size: ChannelsWindow.size)
        view.selectCustomSection(ChannelsView.routinesSectionID)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isNarrow)
        XCTAssertFalse(view.routinesPage.showsSidebarButton)

        window.setContentSize(NSSize(width: 720, height: 600))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isNarrow)
        XCTAssertTrue(view.routinesPage.showsSidebarButton)
    }

    func testSectionStripScalesWidthAndHeightForLargerTextWithoutCollision() throws {
        let original = MessagesInk.textSize
        defer { MessagesInk.textSize = original }

        MessagesInk.textSize = .standard
        let (_, view) = host(makeBook())
        view.layoutSubtreeIfNeeded()
        let standardWidth = SectionStrip.width
        let standardActivity = try XCTUnwrap(view.strip.button(for: .activity)).frame.height

        MessagesInk.textSize = .larger
        view.restyle()
        view.layoutSubtreeIfNeeded()
        let largerWidth = SectionStrip.width
        let largerActivity = try XCTUnwrap(view.strip.button(for: .activity)).frame
        let largerKittens = try XCTUnwrap(view.strip.button(for: .kittens)).frame

        XCTAssertGreaterThan(largerWidth, standardWidth)
        XCTAssertGreaterThan(largerActivity.height, standardActivity)
        XCTAssertLessThan(largerActivity.maxY, largerKittens.minY)
        let routinesWidth = ceil(TypeRole.section.words(CatWords.routinesTitle, MessagesInk.strong).size().width)
        XCTAssertLessThanOrEqual(routinesWidth, largerWidth)
    }

    func testActivityNonWaitingBoardsOmitWaitingPrefix() {
        let noteReport = InboxEntry(
            id: "note-1",
            kind: .note,
            text: "Checked the layout and left a summary.",
            threadID: "t-steve-1",
            threadTitle: "Steve Pawsniak: Tidy pricing",
            at: at
        )
        let decisionReport = InboxEntry(
            id: "dec-1",
            kind: .decision,
            text: "Should I ship the draft?",
            threadID: "t-pepper-1",
            threadTitle: "Pepper: Review draft",
            at: at
        )
        var waiting = Waiting()
        waiting.reports = [noteReport, decisionReport]
        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [
                AgentThread(id: "t-steve-1", title: "Steve Pawsniak: Tidy pricing", projectTitle: "Steve Pawsniak", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve"),
                AgentThread(id: "t-pepper-1", title: "Pepper: Review draft", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: at, projectPath: "/k/pepper"),
            ],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            now: at
        )
        let page = ActivityPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 720))
        page.now = { self.at }
        page.show(book)

        let waitingBoard = page.boardViews.first { $0.kittenName == pepper.name }
        let noteBoard = page.boardViews.first { $0.kittenName == steve.name }
        XCTAssertTrue(waitingBoard?.waitingText?.hasPrefix("waiting ") == true)
        XCTAssertFalse(noteBoard?.waitingText?.hasPrefix("waiting ") == true)
    }

    func testThreadHeaderDeduplicatesProjectMatchingKittenName() {
        let sameProject = AgentThread(
            id: "t-same",
            title: "Steve Pawsniak: Choose the heading font",
            projectTitle: "Steve Pawsniak",
            status: .completed,
            model: "m",
            updatedAt: at,
            projectPath: "/k/steve"
        )
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [sameProject],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(),
            now: at
        )
        let phone = ChannelHeader.words(forThread: "t-same", in: book)
        let mac = ChannelHeader.macWords(forThread: "t-same", in: book)
        XCTAssertEqual(phone.subtitle?.components(separatedBy: "Steve Pawsniak").count, 2, "kitten name appears once on phone")
        XCTAssertEqual(mac.title, "Steve Pawsniak")
        XCTAssertNil(mac.subtitle?.range(of: "Steve Pawsniak"), "kitten name isn't repeated in Mac subtitle")
    }

    func testPhonePageIncludesClearMotionFallbackReducedTransparencyAndFocusVisible() {
        XCTAssertTrue(PhonePage.script.contains("setTimeout(finish, maxMs)"))
        XCTAssertTrue(PhonePage.style.contains("prefers-reduced-transparency: reduce"))
        XCTAssertTrue(PhonePage.style.contains(":focus-visible"))
        XCTAssertTrue(PhonePage.style.contains(".capsule:not(:disabled):active"))
        XCTAssertTrue(PhonePage.style.contains("scroll-padding-top"))
    }
}
