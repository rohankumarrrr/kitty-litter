import AppKit
import XCTest
@testable import Shades
@testable import ShadesContext
@testable import ShadesCore

@MainActor
final class KittenPageTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_750_000_000)

    private var steve: Kitten {
        Kitten(name: "Steve", role: "Design & frontend", covers: "", folder: "/k/steve")
    }

    private var pepper: Kitten {
        Kitten(name: "Pepper", role: "Operations", covers: "", folder: "/k/pepper")
    }

    private func makeBook(
        pinned: Set<String> = [],
        mutedSteve: Bool = false,
        issueCount: Int = 0,
        extraThreads: Int = 0,
        longDoneThread: Bool = false
    ) -> ChannelBook {
        let running = AgentThread(
            id: "t-run",
            title: "Audit sidebar motion",
            projectTitle: "shades",
            status: .running,
            model: "m",
            updatedAt: at.addingTimeInterval(300),
            projectPath: steve.folder
        )
        let recent = AgentThread(
            id: "t-done",
            title: "Polish kitten header",
            projectTitle: "shades",
            status: .completed,
            model: "m",
            updatedAt: at.addingTimeInterval(120),
            projectPath: steve.folder
        )
        let doneExchanges: [Exchange] = longDoneThread
            ? (0..<12).map { index in
                Exchange(
                    id: "e-done-\(index)",
                    asker: .you,
                    askedAt: at.addingTimeInterval(TimeInterval(index * 10)),
                    ask: "Check layout section \(index) across widths",
                    reply: "Verified spacing, typography, and focus rings for section \(index).\n\nAll margins match the Opal scale and resize cleanly.",
                    repliedAt: at.addingTimeInterval(TimeInterval(index * 10 + 5))
                )
            }
            : [
                Exchange(
                    id: "e-done",
                    asker: .you,
                    askedAt: at,
                    ask: "Use intro role for title",
                    reply: "Updated the kitten header to use TypeRole.intro with the 40pt tile.",
                    repliedAt: at.addingTimeInterval(100)
                ),
                Exchange(
                    id: "e-done-2",
                    asker: .you,
                    askedAt: at.addingTimeInterval(110),
                    ask: "Looks good, check spacing",
                    reply: "Spacing matches the Opal scale.",
                    repliedAt: at.addingTimeInterval(120)
                )
            ]

        var threads = [running, recent]
        var transcripts: [String: [Exchange]] = [
            "t-run": [
                Exchange(
                    id: "e-run",
                    asker: .you,
                    askedAt: at.addingTimeInterval(240),
                    ask: "Check spring timing",
                    reply: "Measuring collapse spring now.",
                    repliedAt: at.addingTimeInterval(280)
                )
            ],
            "t-done": doneExchanges
        ]

        for index in 0..<extraThreads {
            let id = "t-old-\(index)"
            let time = at.addingTimeInterval(TimeInterval(-60 * (index + 1)))
            threads.append(AgentThread(
                id: id,
                title: "Older thread \(index)",
                projectTitle: "shades",
                status: .completed,
                model: "m",
                updatedAt: time,
                projectPath: steve.folder
            ))
        }

        for index in 0..<issueCount {
            let id = "i-\(index)"
            let time = at.addingTimeInterval(TimeInterval(400 + index))
            threads.append(AgentThread(
                id: id,
                title: "Issue \(index)",
                projectTitle: "shades",
                status: .waitingForApproval,
                model: "m",
                updatedAt: time,
                projectPath: steve.folder
            ))
            transcripts[id] = [
                Exchange(id: "e-issue-\(index)", asker: .you, askedAt: time, ask: "Run build", reply: "Waiting", repliedAt: time)
            ]
        }

        var waiting = Waiting()
        if mutedSteve {
            waiting.notifications = [ChannelID.of(steve).settingsKey: ChannelNotifications(muted: true)]
        }

        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: threads,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            pinnedThreads: pinned,
            now: at.addingTimeInterval(400)
        )
    }

    private func makeView(width: CGFloat = 1120, height: CGFloat = 860) -> ChannelsView {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.kittenPage.now = { [at] in at.addingTimeInterval(400) }
        return view
    }

    private func allButtons(in root: NSView) -> [QuietButton] {
        var found: [QuietButton] = []
        for subview in root.subviews {
            if let button = subview as? QuietButton { found.append(button) }
            found.append(contentsOf: allButtons(in: subview))
        }
        return found
    }

    func testKittenPageHeaderShowsTileNamePurposeAndControls() throws {
        let view = makeView()
        let backlog = Backlog(items: [
            Backlog.Item(level: .doing, what: "Finish M3 layout"),
            Backlog.Item(level: .next, what: "Run perf check")
        ])
        view.readPriorities = { _ in Priorities(backlogs: [self.steve.id: backlog]) }
        view.show(makeBook(mutedSteve: true, issueCount: 1))
        view.refreshPriorities()
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        XCTAssertFalse(view.kittenPage.isHidden)
        XCTAssertTrue(view.pane.isHidden)
        XCTAssertTrue(view.threadPane.isHidden)
        XCTAssertEqual(view.kittenPage.channelID, .of(steve))
        XCTAssertTrue(view.kittenPage.headerView.accessibilityLabel()?.contains("Steve") == true)
        XCTAssertTrue(view.kittenPage.headerView.accessibilityLabel()?.contains("Design & frontend") == true)

        let buttons = allButtons(in: view.kittenPage.headerView)
        let bell = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == CatWords.muted })
        XCTAssertEqual(bell.leadingSymbol, "bell.slash")

        let issues = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == CatWords.issues(2) })
        XCTAssertTrue(issues.accessibilityPerformPress())
        XCTAssertEqual(view.selection, .activity)

        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.kittenPage.sidebarButton.isHidden)
        view.isSidebarHidden = true
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.kittenPage.sidebarButton.isHidden)
        XCTAssertTrue(view.kittenPage.sidebarButton.accessibilityPerformPress())
        XCTAssertFalse(view.isSidebarHidden)

        let backlogButton = try XCTUnwrap(allButtons(in: view.kittenPage.headerView).first { $0.accessibilityLabel() == CatWords.backlog(2) })
        XCTAssertTrue(backlogButton.accessibilityPerformPress())
        XCTAssertFalse(view.backlogSheet.isHidden)
    }

    func testKittenPageListsInProgressAndRecentThreadsWithPreviewsAndMenus() throws {
        let view = makeView()
        var actions: [MessagesAction] = []
        var openedInT3: [String] = []
        view.onAction = { actions.append($0) }
        view.onOpenThread = { openedInT3.append($0) }
        view.show(makeBook(pinned: ["t-done"], extraThreads: 2))
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.kittenPage.inProgressRows.map(\.content.id), ["t-run"])
        let recentRow = try XCTUnwrap(view.kittenPage.recentRows.first { $0.content.id == "t-done" })
        XCTAssertEqual(recentRow.content.title, "Polish kitten header")
        XCTAssertEqual(recentRow.content.preview, "Spacing matches the Opal scale.")
        XCTAssertTrue(recentRow.content.isPinned)

        let menu = recentRow.openContextMenu(at: NSPoint(x: 20, y: 20), in: view)
        let titles = menu.entries.compactMap { entry -> String? in
            if case .action(let action) = entry { return action.title }
            return nil
        }
        XCTAssertTrue(titles.contains("Unpin"))
        XCTAssertTrue(titles.contains(CatWords.openInT3))

        for case .action(let action) in menu.entries where action.title == "Unpin" {
            action.run?()
        }
        XCTAssertEqual(actions.last, .togglePin("t-done"))

        for case .action(let action) in menu.entries where action.title == CatWords.openInT3 {
            action.run?()
        }
        XCTAssertEqual(openedInT3, ["t-done"])
        menu.dismiss()

        let loadOlder = try XCTUnwrap(view.kittenPage.loadOlderButton)
        XCTAssertTrue(loadOlder.accessibilityPerformPress())
        XCTAssertTrue(actions.contains(.older(.of(steve))))

        recentRow.press(at: nil)
        XCTAssertEqual(view.selection, .thread("t-done", in: .channel(.of(steve))))
    }

    func testKittenPageShowsInlineBacklogGroupsFlat() {
        let view = makeView()
        let backlog = Backlog(items: [
            Backlog.Item(level: .doing, what: "Ship Wave M3"),
            Backlog.Item(level: .next, what: "Verify PNG captures"),
            Backlog.Item(level: .later, what: "Add theme preview")
        ])
        view.readPriorities = { _ in Priorities(backlogs: [self.steve.id: backlog]) }
        view.show(makeBook())
        view.refreshPriorities()
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.kittenPage.backlogRows.map(\.item.what), [
            "Ship Wave M3",
            "Verify PNG captures",
            "Add theme preview"
        ])

        view.select(.channel(.shades))
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.shadesPage.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden)
    }

    func testKittenPageComposerStartsThreadAndPersistsDrafts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kitten-page-drafts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("drafts.enc")
        let store = DraftStore(fileURL: file, keys: MemoryDraftKeys(), now: { self.at }, debounce: 0)

        let view = makeView()
        view.draftStore = store
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(makeBook())

        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        view.kittenPage.composer.textView.string = "Draft for Steve"
        view.kittenPage.composer.textDidChange(Notification(name: NSText.didChangeNotification, object: view.kittenPage.composer.textView))
        view.kittenPage.flushDraft()

        view.select(.channel(.of(pepper)))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.kittenPage.composer.textView.string, "")

        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.kittenPage.composer.textView.string, "Draft for Steve")

        view.kittenPage.composer.send("Start new design audit")
        guard case .startTopic(let words, let kitten, let topicID, _)? = actions.last else {
            return XCTFail("Expected .startTopic action, got \(actions)")
        }
        XCTAssertEqual(words, "Start new design audit")
        XCTAssertEqual(kitten.id, steve.id)
        XCTAssertEqual(view.selection, .thread(topicID, in: .channel(.of(steve))))
        XCTAssertFalse(view.threadPane.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden)
    }

    func testOpenThreadFillsInsetPageShowsHeaderActionsAndTranscriptRailAtWideWidth() throws {
        let view = makeView(width: 1280, height: 640)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(makeBook(longDoneThread: true))
        view.select(.thread("t-done", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        XCTAssertFalse(view.threadPane.isHidden)
        XCTAssertTrue(view.pane.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden)
        XCTAssertTrue(view.threadEdge.isHidden)
        XCTAssertTrue(view.threadPane.composer.alsoSend.isHidden)
        XCTAssertEqual(view.threadPane.frame.width, view.panel.width, accuracy: 1)

        XCTAssertGreaterThanOrEqual(view.threadPane.frame.width, TranscriptRail.minimumPaneWidth)
        XCTAssertNotNil(view.threadPane.transcriptRail)

        let pin = try XCTUnwrap(view.threadPane.header.buttons.first { $0.accessibilityLabel() == "Pin" })
        XCTAssertTrue(pin.accessibilityPerformPress())
        XCTAssertEqual(actions.last, .togglePin("t-done"))

        view.setFrameSize(NSSize(width: 960, height: 640))
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThan(view.threadPane.frame.width, TranscriptRail.minimumPaneWidth)
        XCTAssertNil(view.threadPane.transcriptRail)

        view.isSidebarHidden = true
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.threadPane.header.sidebarButton.isHidden)
        XCTAssertTrue(view.threadPane.header.sidebarButton.accessibilityPerformPress())
        XCTAssertFalse(view.isSidebarHidden)

        let close = try XCTUnwrap(view.threadPane.header.buttons.first { $0.accessibilityLabel() == CatWords.closeThread })
        XCTAssertTrue(close.accessibilityPerformPress())
        XCTAssertEqual(view.selection, .channel(.of(steve)))
        XCTAssertTrue(view.threadPane.isHidden)
        XCTAssertFalse(view.kittenPage.isHidden)
    }

    func testHeaderExtraActionsAccessoryViewAndUsageBannerHooks() throws {
        let view = makeView()
        view.show(makeBook())
        view.select(.thread("t-done", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        var extraRan = false
        view.threadPane.header.extraTrailingActions = [
            ChannelHeader.ExtraAction("Compare", symbol: "arrow.left.arrow.right") { extraRan = true }
        ]
        let accessory = QuietView(frame: NSRect(x: 0, y: 0, width: 80, height: 24))
        view.threadPane.header.accessoryView = accessory
        view.layoutSubtreeIfNeeded()

        let compare = try XCTUnwrap(view.threadPane.header.buttons.first { $0.accessibilityLabel() == "Compare" })
        XCTAssertTrue(compare.accessibilityPerformPress())
        XCTAssertTrue(extraRan)
        XCTAssertTrue(accessory.superview === view.threadPane.header)
        XCTAssertLessThanOrEqual(accessory.frame.maxX, compare.frame.minX)

        var usageClicked = false
        view.setUsageLine("Claude 5h usage at 84%", symbol: "gauge.with.needle", tone: .warning, action: (title: "Details", run: { usageClicked = true }))
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.banners.entries.map(\.id), ["usage"])
        XCTAssertEqual(view.banners.entries.first?.message, "Claude 5h usage at 84%")
        let actionButton = try XCTUnwrap(allButtons(in: view.banners).first { $0.accessibilityLabel() == "Details" })
        XCTAssertTrue(actionButton.accessibilityPerformPress())
        XCTAssertTrue(usageClicked)

        view.setUsageLine(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.banners.entries.isEmpty)
    }

    func testFixingAHeardWordThenGoingToAnotherKittensPageNeverDoublesIt() {
        for isBackBeforeItEnds in [false, true] {
            let view = makeView()
            view.show(makeBook())
            view.select(.channel(.of(steve)))
            let page = view.kittenPage
            page.startSpeaking()
            page.composer.mic.showListening(true)
            page.streamDictation("check the bild")
            let bild = (page.composer.textView.string as NSString).range(of: "bild")
            page.composer.textView.insertText("build", replacementRange: bild)

            view.select(.channel(.of(pepper)))
            XCTAssertEqual(page.composer.textView.string, "")
            if isBackBeforeItEnds {
                view.select(.channel(.of(steve)))
                XCTAssertEqual(page.composer.textView.string, "check the build")
            }
            page.finishDictation("Check the bild and ship it.")
            view.select(.channel(.of(steve)))
            XCTAssertEqual(page.composer.textView.string, "check the build and ship it.")
        }
    }

    func testLiveDictationStreamsFinishesSendsAndCancelsOnKittenPage() {
        let view = makeView()
        var started: [String] = []
        var finished = 0
        var stoppedAndSent = 0
        view.onAction = { action in
            if case .startTopic(let words, _, _, _) = action { started.append(words) }
        }
        view.onFinishDictation = { finished += 1 }
        view.onStopDictationAndSend = { stoppedAndSent += 1 }

        view.show(makeBook())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        let page = view.kittenPage
        page.composer.textView.string = "Check"
        page.startSpeaking()
        page.composer.mic.showListening(true)
        page.streamDictation("the release")
        XCTAssertEqual(page.composer.textView.string, "Check the release")

        page.composer.onFinishDictation?()
        XCTAssertEqual(finished, 1)
        page.composer.mic.showListening(false)
        page.finishDictation("the release notes.")
        XCTAssertEqual(page.composer.textView.string, "Check the release notes.")
        XCTAssertTrue(started.isEmpty)

        page.startSpeaking()
        page.composer.mic.showListening(true)
        page.streamDictation("now")
        XCTAssertEqual(page.composer.textView.string, "Check the release notes. now")
        page.composer.onStopDictationAndSend?()
        XCTAssertEqual(stoppedAndSent, 1)
        page.composer.mic.showListening(false)
        page.spoke("now.")
        XCTAssertEqual(started, ["Check the release notes. now."])

        view.select(.channel(.of(steve)))
        page.composer.textView.string = "Keep"
        page.startSpeaking()
        page.composer.mic.showListening(true)
        page.streamDictation("discard me")
        XCTAssertEqual(page.composer.textView.string, "Keep discard me")
        page.composer.mic.showListening(false)
        page.stopSpeaking()
        XCTAssertEqual(page.composer.textView.string, "Keep")
    }
    func testAgesOnAKittensPageKeepUpWhileItsShowingAndStopWhileItIsnt() throws {
        let view = makeView()
        var clock = at.addingTimeInterval(400)
        view.kittenPage.now = { clock }
        view.show(makeBook())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let page = view.kittenPage
        let ages = { (page.inProgressRows + page.recentRows).map(\.content.age) }
        XCTAssertEqual(ages(), ["1m", "4m"])

        clock += 300
        page.refreshTimes()
        XCTAssertEqual(ages(), ["6m", "9m"], "five minutes later")

        page.isHidden = true
        clock += 300
        page.refreshTimes()
        XCTAssertEqual(ages(), ["6m", "9m"], "nobody can see it")

        page.isHidden = false
        page.show(.of(steve), in: makeBook(), isNewSelection: true)
        XCTAssertEqual(ages(), ["11m", "14m"], "right as soon as you're back")
    }

    func testAgesOnAKittensPageAreRightAsSoonAsSettingsCloses() {
        let view = makeView()
        var clock = at.addingTimeInterval(400)
        view.kittenPage.now = { clock }
        view.show(makeBook())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let page = view.kittenPage
        let ages = { (page.inProgressRows + page.recentRows).map(\.content.age) }

        view.setCustomPage(NSView())
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        clock += 300
        view.setCustomPage(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(), ["6m", "9m"])
    }

    func testAgesOnAKittensPageUpdateWhenUnhiddenWithinAMinuteAcrossAMinuteBoundary() {
        let view = makeView()
        var clock = at.addingTimeInterval(350)
        view.kittenPage.now = { clock }
        view.show(makeBook())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let page = view.kittenPage
        let ages = { (page.inProgressRows + page.recentRows).map(\.content.age) }
        XCTAssertEqual(ages(), ["now", "3m"])

        view.setCustomPage(NSView())
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        clock += 25
        view.setCustomPage(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(), ["1m", "4m"])
    }

    func testAKittensPageShowsANewestAnswerInPlainWords() throws {
        let cases: [(String, String)] = [
            ("**Done.** The *header* is live in `Header.swift`.", "Done. The header is live in Header.swift."),
            ("## What changed\n\n- **Header:** smaller\n- **Footer:** gone\n- A third thing", "What changed Header: smaller Footer: gone"),
            ("---\n\n> See [the page](https://example.com/page) first.", "See the page first."),
            ("```swift\nlet width = height * 2\n```\nThat's all.", "let width = height * 2 That's all."),
            ("The header is live.", "The header is live."),
        ]
        for (index, (reply, preview)) in cases.enumerated() {
            let id = "plain-\(index)"
            let thread = AgentThread(id: id, title: "Header", projectTitle: nil, status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
            let said = Exchange(id: "e-\(id)", asker: .you, askedAt: at, ask: "Check the header.", reply: reply, repliedAt: at)
            let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: [id: [said]], isReading: false, unreadable: 0, cantReachT3: false)
            XCTAssertEqual(KittenPageView.newestPreview(for: id, in: book), preview)
        }
    }
}
