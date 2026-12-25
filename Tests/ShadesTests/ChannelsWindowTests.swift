import AppKit
@testable import Shades
@testable import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ChannelsWindowTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let at = Date(timeIntervalSince1970: 1_000_000)
    private let long = (1...41).map { "Line \($0) of something long." }.joined(separator: "\n")

    private func view(height: CGFloat = 560) -> ChannelsView {
        ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: height))
    }

    private func book(exchanges: Int = 1, text: String = "Reply", quiet: Bool = false) -> ChannelBook {
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let said = (0..<exchanges).map { index in
            Exchange(id: "e\(index)", asker: .you, askedAt: at.addingTimeInterval(TimeInterval(index)), ask: "Ask", reply: text, repliedAt: at.addingTimeInterval(TimeInterval(index)))
        }
        return ChannelBook.build(kittens: [steve, pepper], threads: [thread], transcripts: ["t": said], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(doNotDisturb: quiet))
    }

    private func book(threads count: Int) -> ChannelBook {
        let threads = (0..<count).map { AgentThread(id: "t\($0)", title: "Work \($0)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve") }
        let said = Dictionary(uniqueKeysWithValues: (0..<count).map { ("t\($0)", [Exchange(id: "e\($0)", asker: .you, askedAt: at.addingTimeInterval(TimeInterval($0)), ask: "Ask \($0)", reply: "Reply", repliedAt: at.addingTimeInterval(TimeInterval($0)))]) })
        return ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false)
    }

    private let inThread = ChannelSelection.thread("t", in: .channel(.kitten("/k/steve")))

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews)
    }

    func testMainWindowAllowsOSScreenshotsWhilePairingAndOwnCapturesStayHidden() {
        for window in [ChannelsMainWindow(), ChannelsPanel(), ChannelsWindow().window] {
            XCTAssertNotEqual(window.sharingType, .none, "\(type(of: window)): normal macOS screenshots can capture The Kitty Litter")
            XCTAssertEqual(window.level, .normal)
        }
        let channels = ChannelsWindow()
        XCTAssertNil(channels.visibleWindowID, "closed main window has no visibleWindowID")
        let pairing = PairingPanel()
        XCTAssertEqual(pairing.panel.sharingType, .none, "the phone pairing code stays hidden from screen capture")
        XCTAssertNotEqual(pairing.panel.level, .normal, "pairing panel stays off normal window layer")
        XCTAssertTrue(ScreenCapture.shouldHide(pid: 42, bundleID: "dev.shades", me: 42, hidden: []), "Shades' own captures still exclude its own PID")
        XCTAssertFalse(ScreenCapture.isCapturableOwnWindow(id: CGWindowID(max(1, pairing.panel.windowNumber)), ownerPID: 42, layer: pairing.panel.level.rawValue, target: CGWindowID(max(1, pairing.panel.windowNumber)), me: 42))
    }

    func testEveryViewTakesClicksAndOnlyTheBoxesAndWordsYouPressInTakeTheKeyboard() throws {
        let view = view()
        view.show(book())
        view.select(inThread)
        let rows = subviews(of: view).filter { $0 is QuietView || $0 is QuietButton || $0 is QuietScrollView || $0 is QuietCheckbox }
        XCTAssertGreaterThan(rows.count, 10)
        for row in rows {
            XCTAssertTrue(row.acceptsFirstMouse(for: nil), "\(row)")
            XCTAssertFalse(row.acceptsFirstResponder, "\(row)")
            XCTAssertFalse(row.needsPanelToBecomeKey, "\(row)")
        }
        let boxes = Set(([view.jumpBox.field] + subviews(of: view.pane.composer) + subviews(of: view.shadesPage.composer) + subviews(of: view.kittenPage.composer) + subviews(of: view.threadPane.composer) + subviews(of: view.jumpBox) + subviews(of: view.kittensPanel.searchField) + subviews(of: view.threadsPanel.searchField)).map(ObjectIdentifier.init))
        let taking = subviews(of: view).filter { !boxes.contains(ObjectIdentifier($0)) && ($0.acceptsFirstResponder || $0.needsPanelToBecomeKey) }
        XCTAssertFalse(taking.isEmpty, "the words can be selected")
        for taker in taking {
            let words = try XCTUnwrap(taker as? ChannelTextView, "only the boxes and words take the keyboard, not \(type(of: taker))")
            XCTAssertFalse(words.isEditable)
            XCTAssertTrue(words.isSelectable)
            XCTAssertTrue(words.acceptsFirstMouse(for: nil), "the first press starts selecting")
        }
        for composer in [view.shadesPage.composer, view.kittenPage.composer, view.threadPane.composer] {
            XCTAssertTrue(composer.textView.acceptsFirstResponder)
            XCTAssertTrue(composer.textView.needsPanelToBecomeKey)
        }
    }

    func testPartOfAMessageCanBeSelectedAndCopiesAsPlainWords() throws {
        let view = view()
        view.show(book())
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
        let words = try XCTUnwrap(subviews(of: row).compactMap { $0 as? ChannelTextView }.first)
        XCTAssertTrue(row.bubble.contains(words.frame), "the words sit in their bubble, so pressing beside it selects nothing")
        XCTAssertFalse(words.string.isEmpty)

        words.setSelectedRange(NSRange(location: 0, length: 4))
        XCTAssertEqual((words.string as NSString).substring(with: words.selectedRange()), String(words.string.prefix(4)))
        XCTAssertEqual(words.writablePasteboardTypes.map(\.rawValue), ["NSStringPboardType"], "plain words, without the bubble's colours")
        XCTAssertTrue(words.resignFirstResponder())
        XCTAssertEqual(words.selectedRange().length, 0, "one selection at a time")
    }

    func testItStartsOnActivity() {
        let view = view()
        view.show(book())
        XCTAssertEqual(view.selection, .activity)
        XCTAssertEqual(view.strip.button(for: .activity)?.isOpen, true)
        XCTAssertTrue(view.threadPane.isHidden, "with no thread open")
    }

    func testPressingARowSelectsItsChannelAndShowsIt() throws {
        let view = view()
        let book = book()
        view.show(book)
        view.selectSection(.kittens)
        let row = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve)))
        row.press(at: nil)
        XCTAssertEqual(view.selection, .channel(.of(steve)))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(view.strip.button(for: .activity)?.isOpen, false)
        XCTAssertFalse(view.kittenPage.isHidden)
        XCTAssertEqual(view.kittenPage.channelID, .of(steve))
        XCTAssertEqual(view.kittenPage.recentRows.map(\.content.id), ["t"])
        XCTAssertTrue(row.accessibilityPerformPress())
    }

    func testVoiceOverHearsWhichPlaceIsShownAndWhetherDoNotDisturbIsOn() throws {
        let view = view()
        view.show(book())
        let activity = try XCTUnwrap(view.strip.button(for: .activity))
        XCTAssertEqual(activity.accessibilityRole(), .radioButton)
        XCTAssertEqual(activity.accessibilityValue() as? Int, 1)

        view.selectSection(.kittens)
        let steves = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve)))
        XCTAssertEqual(steves.accessibilityRole(), .radioButton)
        XCTAssertEqual(steves.accessibilityValue() as? Int, 0)
        XCTAssertTrue(steves.accessibilityPerformPress())
        XCTAssertEqual(activity.accessibilityValue() as? Int, 0)
        XCTAssertEqual(steves.accessibilityValue() as? Int, 1)

        XCTAssertEqual(view.strip.accountButton.accessibilityRole(), .popUpButton)
        XCTAssertTrue(view.banners.isHidden)
        view.show(book(quiet: true))
        XCTAssertFalse(view.banners.isHidden)
        XCTAssertEqual(view.banners.entries.map(\.id), ["dnd"])
    }

    func testAFinishedThreadIsInItsChannelAndOutOfActivity() throws {
        let view = view()
        view.show(book())
        let issues = { view.pane.shown.compactMap { row -> String? in if case .issue(let thread, _) = row { thread.id } else { nil } } }
        XCTAssertEqual(issues(), [])
        view.selectSection(.kittens)
        try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve))).press(at: nil)
        XCTAssertEqual(view.kittenPage.recentRows.map(\.content.id), ["t"])
    }

    func testTheSidebarHasActivityThreadsThenTheCatAndEachKittenByName() throws {
        let named = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
        let planned = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)
        let built = ChannelBook.build(kittens: [named, pepper, planned], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let groups = ChannelSidebarItem.groups(in: built)
        XCTAssertEqual(groups.map(\.heading), [nil, CatWords.kittensHeading])
        XCTAssertEqual(groups.map { $0.items.map(\.title) }, [["Activity", "Threads"], ["Shades", "Steve Pawsniak", "Pepper"]], "no #general, no slug, and no kitten that's only planned")
        XCTAssertEqual(ChannelSidebarItem.places(in: built), [.activity, .threads, .channel(.shades), .channel(.of(named)), .channel(.of(pepper))])
        XCTAssertFalse(groups.contains { $0.items.contains { ["Done", "Needs you", "Everyone", "general"].contains($0.title) } })
    }

    func testClickingTheCatOrAKittenInTheSidebarOpensIt() throws {
        let named = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 620), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 1040, height: 620))
        window.contentView = view
        view.show(ChannelBook.build(kittens: [named, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()
        for (channel, title) in [(ChannelID.shades, "Shades"), (.of(named), "Steve Pawsniak"), (.of(pepper), "Pepper")] {
            let row = try XCTUnwrap(view.kittensPanel.kittenButton(for: channel))
            XCTAssertTrue(try Press.click(row) === row, "\(title): the click lands on its row")
            XCTAssertEqual(view.selection, .channel(channel), title)
            XCTAssertTrue(row.isSelected, title)
            let headerLabel = channel == .shades ? view.shadesPage.headerView.accessibilityLabel() : view.kittenPage.headerView.accessibilityLabel()
            XCTAssertEqual(headerLabel?.components(separatedBy: ", ").first, title, "the channel page names it as the sidebar does")
        }
        for (code, place) in [(UInt16(20), ChannelPlace.channel(.shades)), (21, .channel(.of(named)))] {
            view.perform(try XCTUnwrap(MessagesShortcut(keyCode: code, characters: nil, modifiers: .command)))
            XCTAssertEqual(view.selection, ChannelSelection(place))
        }
        XCTAssertTrue(try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(pepper))).accessibilityPerformPress())
        XCTAssertEqual(view.selection, .channel(.of(pepper)), "and VoiceOver's press opens it too")
    }

    func testAnAtToTheCatGoesStraightToThatKittenInAThreadThatOpensBeside() throws {
        let named = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
        let planned = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [named, pepper, planned], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.channel(.shades))
        let composer = view.shadesPage.composer
        let line = { composer.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue) }
        XCTAssertTrue(line().contains(CatWords.target(.router)))
        composer.showDraft("@pepper can I afford a new laptop?")
        XCTAssertTrue(line().contains("Straight to Pepper, in a new thread"), "the line says so as you type: \(line())")

        composer.send("@pepper can I afford a new laptop?")
        guard case .startTopic(let words, let kitten, let topic, let files)? = sent.last else { return XCTFail("\(sent)") }
        XCTAssertEqual(words, "@pepper can I afford a new laptop?", "only your words, as you typed them")
        XCTAssertEqual(kitten, pepper)
        XCTAssertTrue(files.isEmpty)
        XCTAssertEqual(view.selection, .thread(topic, in: .channel(.shades)), "it opens beside the cat")

        view.select(.channel(.shades))
        composer.send("Ask @Steve-Pawsniak, and @pepper too, about my resume")
        guard case .startTopic(_, let first, _, _)? = sent.last else { return XCTFail("\(sent)") }
        XCTAssertEqual(first, named, "the first one named, by its name as one word")

        for words in ["Email me@pepper.com", "@pep, what's my balance?", "@cali plan a trip", "Lunch @ 12, can you book it?"] {
            view.select(.channel(.shades))
            composer.send(words)
            XCTAssertEqual(sent.last, .send(words, to: .router, shownIn: .shades), "\(words): an email, a name that's no one's, a kitten that isn't set up and a lone @ go to the cat")
        }
    }

    func testOnlyAKittenThatsWorkingOrNeedsYouMoves() {
        Motion.forced = false
        defer { Motion.forced = nil }
        func moves(_ state: KittenStatus.State) -> Bool {
            let status = KittenStatus(kitten: steve, state: state)
            return KittenRowButton(id: .of(steve), title: "steve", status: status, jacket: nil, needsYou: 0, unread: 0, anyUnread: false).isLive
        }
        XCTAssertTrue(moves(.working(sessions: 1)))
        XCTAssertTrue(moves(.needsYou))
        XCTAssertFalse(moves(.idle))
        XCTAssertFalse(moves(.notSetUp))

        Motion.forced = true
        XCTAssertFalse(moves(.working(sessions: 1)), "Reduce Motion holds every kitten still")
        XCTAssertFalse(moves(.needsYou))
    }

    func testAWorkingKittenRunsInCoreAnimationSoNothingWakesTheAppAndReduceMotionStopsIt() throws {
        Motion.forced = false
        defer { Motion.forced = nil }
        let channels = ChannelsWindow()
        defer { channels.window.close() }
        let running = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .running, model: "m", updatedAt: at, projectPath: "/k/steve")
        channels.show(ChannelBook.build(kittens: [steve, pepper], threads: [running], transcripts: ["t": []], isReading: false, unreadable: 0, cantReachT3: false), centeredIn: NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
        channels.view.selectSection(.kittens)
        channels.view.layoutSubtreeIfNeeded()
        let seen = MotionLoop.isSeen
        MotionLoop.isSeen = { _ in true }
        defer { MotionLoop.isSeen = seen }
        let cats = subviews(of: channels.view).compactMap { $0 as? SidebarCat }
        XCTAssertEqual(cats.count, 2, "Steve's and Pepper's")
        let steves = try XCTUnwrap(cats.first { $0.moves }, "Steve is working")
        XCTAssertTrue(runMainLoop { steves.layer?.animation(forKey: SidebarCat.poseKey) != nil }, "his cat runs in the window server, with no timer in the app")
        let pepper = try XCTUnwrap(cats.first { !$0.moves })
        XCTAssertNotNil(pepper.layer?.contents, "Pepper's cat is there")
        XCTAssertNil(pepper.layer?.animation(forKey: SidebarCat.poseKey), "Pepper is idle and holds still")
        XCTAssertNotNil(ChannelImages.bitmap(of: channels.view, scale: 2))
        XCTAssertNotNil(steves.layer?.animation(forKey: SidebarCat.poseKey), "drawing a picture of the window leaves him running")

        Motion.forced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        XCTAssertTrue(runMainLoop { steves.layer?.animation(forKey: SidebarCat.poseKey) == nil }, "Reduce Motion holds him still")
        XCTAssertNotNil(steves.layer?.contents)
    }

    func testAChannelThatNeedsYouSaysSoOnce() throws {
        let row = KittenRowButton(id: .of(steve), title: "steve", status: KittenStatus(kitten: steve, state: .needsYou), jacket: nil, needsYou: 2, unread: 1, anyUnread: true)
        XCTAssertEqual(row.accessibilityLabel(), "steve, Needs you, 2 waiting, 1 unread")
        let host = QuietView(frame: NSRect(x: 0, y: 0, width: 220, height: 36))
        host.appearance = NSAppearance(named: .darkAqua)
        host.addSubview(row)
        row.frame = host.bounds
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        let catEnds = Int(36 * scale)
        XCTAssertGreaterThanOrEqual(Self.warningMarks(in: rep, rightOf: catEnds), 1, "one warning dot on the right marks needs-you")
    }

    private static func warningMarks(in rep: NSBitmapImageRep, rightOf left: Int) -> Int {
        let warning = OpalDot.Tone.warning.color.usingColorSpace(.sRGB)!
        func isWarning(_ x: Int, _ y: Int) -> Bool {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return abs(color.redComponent - warning.redComponent) < 0.1 && abs(color.greenComponent - warning.greenComponent) < 0.1 && abs(color.blueComponent - warning.blueComponent) < 0.1
        }
        var found = false
        for x in left..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh where isWarning(x, y) {
                found = true
                break
            }
            if found { break }
        }
        return found ? 1 : 0
    }

    private static func redMarks(in rep: NSBitmapImageRep, rightOf left: Int, before right: Int? = nil) -> Int {
        let red = Ink.hex(CatGlint.attention(bright: true).color!)
        func isRed(_ x: Int, _ y: Int) -> Bool {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return abs(color.redComponent - red.redComponent) < 0.1 && abs(color.greenComponent - red.greenComponent) < 0.1 && abs(color.blueComponent - red.blueComponent) < 0.1
        }
        let end = right ?? rep.pixelsWide
        var seen = Set<Int>()
        var patches = 0
        for y in 0..<rep.pixelsHigh {
            for x in left..<end where isRed(x, y) && !seen.contains(y * rep.pixelsWide + x) {
                patches += 1
                var stack = [(x, y)]
                seen.insert(y * rep.pixelsWide + x)
                while let (px, py) = stack.popLast() {
                    for (nx, ny) in [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)]
                    where nx >= left && nx < end && ny >= 0 && ny < rep.pixelsHigh && !seen.contains(ny * rep.pixelsWide + nx) && isRed(nx, ny) {
                        seen.insert(ny * rep.pixelsWide + nx)
                        stack.append((nx, ny))
                    }
                }
            }
        }
        return patches
    }

    func testALongMessageIsCutAndShowMoreSurvivesARefresh() throws {
        let view = view()
        view.show(book(text: long))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.longMessageRow)
        let cutHeight = row.frame.height

        row.pressShowMore()
        XCTAssertFalse(row.isCut)
        XCTAssertGreaterThan(row.frame.height, cutHeight)

        view.show(book(exchanges: 2, text: long))
        let first = view.threadPane.shownMessageRows.first { $0.isExpanded }
        XCTAssertNotNil(first, "still open after new messages came in")
        XCTAssertEqual(view.threadPane.shownMessageRows.filter(\.isCut).count, 1, "and the new one starts cut")
    }

    func testAMessageOfFortyLinesIsntCut() {
        let view = view()
        view.show(book(text: (1...40).map { "Line \($0) of something long." }.joined(separator: "\n")))
        view.select(inThread)
        XCTAssertNil(view.threadPane.longMessageRow, "a Show more would hide only ten lines")
    }

    func testSelectingAChannelGoesToTheBottomAndActivityToTheTop() {
        let view = view()
        view.show(book(threads: 40))
        view.select(.channel(.of(steve)))
        XCTAssertEqual(view.kittenPage.shell.scroll.contentView.bounds.origin.y, 0)

        view.select(.activity)
        XCTAssertEqual(view.pane.scrollOffset, 0)
    }

    func testARefreshKeepsYouAtTheBottomOrLeavesYouAlone() {
        let view = view()
        view.show(book(exchanges: 40))
        view.select(inThread)
        let pane = view.threadPane

        view.show(book(exchanges: 41))
        XCTAssertEqual(pane.distanceFromBottom, 0, accuracy: 1, "at the bottom, you follow along")

        pane.scrollOffset -= 30
        view.show(book(exchanges: 42))
        XCTAssertEqual(pane.distanceFromBottom, 0, accuracy: 1, "close enough counts")

        pane.scrollOffset = 100
        let reading = pane.scrollOffset
        view.show(book(exchanges: 43))
        XCTAssertEqual(pane.scrollOffset, reading, "reading further up, you're left alone")
    }

    func testRowsThatHaventChangedArentRebuilt() {
        let view = view()
        view.show(book(exchanges: 2))
        view.select(inThread)
        let first = view.threadPane.shownMessageRows.first

        view.show(book(exchanges: 2))
        XCTAssertTrue(view.threadPane.shownMessageRows.first === first)
        view.show(book(exchanges: 3))
        XCTAssertTrue(view.threadPane.shownMessageRows.first === first, "new rows don't disturb the ones above")
    }

    private func rowViews(in view: ChannelsView) -> [ChannelRowView] {
        subviews(of: view.threadPane).compactMap { $0 as? ChannelRowView }
    }

    func testALongThreadOnlyHasViewsNearWhatYouCanSee() {
        let view = view()
        view.show(book(exchanges: 300))
        view.select(inThread)
        let pane = view.threadPane
        XCTAssertGreaterThan(pane.shown.count, 400)
        XCTAssertLessThan(rowViews(in: view).count, 60, "only the rows near the bottom are in the window")
        XCTAssertLessThanOrEqual(pane.shownMessageRows.count, ChannelPane.page, "and only the newest page is laid out")
        XCTAssertEqual(pane.distanceFromBottom, 0, accuracy: 1)

        pane.scrollOffset -= 2_000
        XCTAssertLessThan(rowViews(in: view).count, 60, "scrolling swaps rows in and out rather than adding them all")
        XCTAssertTrue(rowViews(in: view).allSatisfy { $0.frame.intersects(NSRect(x: 0, y: pane.scrollOffset - 700, width: 820, height: 1_900)) })
    }

    func testScrollingUpLaysOutOlderRowsWithoutMovingWhatYoureReading() throws {
        let view = view()
        view.show(book(exchanges: 300))
        view.select(inThread)
        let pane = view.threadPane
        let laidOut = pane.shownMessageRows.count

        pane.scrollOffset = pane.visibleHeight + 50
        XCTAssertEqual(pane.shownMessageRows.count, laidOut, "a screen from the top, nothing more is laid out yet")
        let reading = try XCTUnwrap(pane.shownMessageRows.first { $0.superview != nil && $0.frame.maxY > pane.scrollOffset })
        let above = pane.scrollOffset - reading.frame.minY

        pane.scrollOffset -= 100
        XCTAssertGreaterThan(pane.shownMessageRows.count, laidOut, "the page before it is laid out")
        XCTAssertLessThanOrEqual(pane.shownMessageRows.count - laidOut, ChannelPane.page / 4, "a quarter of a page at a time, since a whole page in one step of a scroll took 17 to 27 ms")
        XCTAssertEqual(pane.scrollOffset - reading.frame.minY, above - 100, accuracy: 0.5, "and what you were reading moved only as far as you scrolled")

        for _ in 0..<20 { pane.scrollOffset = 0 }
        XCTAssertEqual(pane.shownMessageRows.count, 600, "every message is there once you've scrolled to the top")
        guard case .message(let parent) = pane.shown.first else { return XCTFail("\(pane.shown.prefix(3))") }
        XCTAssertEqual(parent.id, "e0:ask", "starting with its parent")
    }

    func testScrollingBackToTheTopOfAChannelAsksForItsOlderPosts() throws {
        let threads = (0..<40).map { AgentThread(id: "t\($0)", title: "Work \($0)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve") }
        let said = Dictionary(uniqueKeysWithValues: (1..<40).map { ("t\($0)", [Exchange(id: "e\($0)", asker: .you, askedAt: at.addingTimeInterval(TimeInterval($0)), ask: "Ask \($0)", reply: "Reply", repliedAt: at.addingTimeInterval(TimeInterval($0)))]) })
        let cut = ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false)
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(cut)
        view.select(.channel(.of(steve)))
        XCTAssertNotNil(view.kittenPage.loadOlderButton)
        XCTAssertFalse(sent.contains(.older(.of(steve))), "not until you ask for older threads")

        try pressButton(CatWords.loadOlder, in: view.kittenPage)
        XCTAssertEqual(sent, [.older(.of(steve))], "pressing Load older asks for older threads")
    }

    func testOlderPostsComeInAboveWithoutMovingWhatYoureReading() throws {
        func work(_ id: String, at offset: TimeInterval) -> (AgentThread, [Exchange]) {
            let thread = AgentThread(id: id, title: "Work \(id)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(offset), projectPath: "/k/steve")
            return (thread, [Exchange(id: "e-\(id)", asker: .you, askedAt: at.addingTimeInterval(offset), ask: "Ask \(id)", reply: "Reply", repliedAt: at.addingTimeInterval(offset))])
        }
        let newer = (0..<30).map { work("n\($0)", at: TimeInterval($0) * 60) }
        let older = (0..<30).map { work("o\($0)", at: -TimeInterval($0 + 25) * 3_600) }
        func build(_ read: [(AgentThread, [Exchange])]) -> ChannelBook {
            ChannelBook.build(
                kittens: [steve, pepper], threads: (newer + older).map(\.0),
                transcripts: Dictionary(uniqueKeysWithValues: read.map { ($0.0.id, $0.1) }), isReading: false, unreadable: 0, cantReachT3: false
            )
        }
        let pane = ChannelPane(role: .place)
        pane.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        pane.show(.channel(.of(steve)), in: build(newer), isNewSelection: true)
        pane.layoutSubtreeIfNeeded()
        for _ in 0..<20 { pane.scrollOffset = 0 }
        let reading = try XCTUnwrap(pane.shownMessageRows.first { $0.superview != nil })
        let onScreen = reading.frame.minY - pane.scrollOffset

        pane.show(.channel(.of(steve)), in: build(newer + older), isNewSelection: false)
        XCTAssertNotEqual(pane.shown.first, .older(isLoading: false), "there's nothing older now")
        XCTAssertTrue(reading.superview != nil, "the same row is still there")
        XCTAssertEqual(reading.frame.minY - pane.scrollOffset, onScreen, accuracy: 1, "where it was")
        XCTAssertGreaterThan(pane.scrollOffset, 0, "with what came in above it to scroll up to")
    }

    func testANewMessageInALongThreadOnlyMakesViewsForItself() {
        let view = view()
        view.show(book(exchanges: 200))
        view.select(inThread)
        let before = Set(view.threadPane.shownMessageRows.map(ObjectIdentifier.init))

        view.show(book(exchanges: 201))
        let made = view.threadPane.shownMessageRows.filter { !before.contains(ObjectIdentifier($0)) }
        XCTAssertEqual(made.count, 2, "only the new ask and reply are new views")
        XCTAssertEqual(view.threadPane.distanceFromBottom, 0, accuracy: 1)
    }

    func testTheWindowIsTheKittyLitterAndTheCatIsStillShades() {
        XCTAssertEqual(ChannelsMainWindow().title, "The Kitty Litter", "what VoiceOver, the Window menu and Mission Control call it")
        XCTAssertEqual(CatWords.shortcutGroups.last?.title, "The Kitty Litter")
        XCTAssertTrue(CatWords.shortcutGroups.last?.rows.contains { $0.keys == "⌘W" && $0.does == "Close The Kitty Litter" } == true)
        XCTAssertEqual(CatWords.placeholder(.router), "Message Shades", "the cat keeps its name")
    }

    func testClosingKeepsEverythingSoItOpensAgainAsYouLeftIt() {
        let window = ChannelsWindow()
        var closed = 0
        window.onClose = { closed += 1 }
        window.update(book())
        window.view.select(.channel(.of(steve)))
        window.view.kittenPage.composer.textView.string = "Half a thought"
        let rows = window.view.kittenPage.recentRows.map(ObjectIdentifier.init)
        XCTAssertFalse(rows.isEmpty)

        window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(closed, 1)
        window.update(book())
        XCTAssertEqual(window.view.kittenPage.recentRows.map(ObjectIdentifier.init), rows, "nothing is laid out again")
        XCTAssertEqual(window.view.selection, .channel(.of(steve)))
        XCTAssertEqual(window.view.kittenPage.composer.textView.string, "Half a thought", "a draft waits")
    }

    func testTheFirstOpenIsCentredOnTheCatsScreen() {
        let screen = NSRect(x: 100, y: 50, width: 1440, height: 900)
        let frame = ChannelsWindow.centered(in: screen)
        XCTAssertEqual(frame.size, ChannelsWindow.size)
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, screen.midY, accuracy: 1)
    }

    func testALinkOnlyOpensFromTheBarThatShowsWhereItGoes() throws {
        let view = view()
        var opened: [URL] = []
        view.onOpenLink = { opened.append($0) }
        let link = "https://example.com/a/very/long/path?with=words"
        view.show(book(text: "Read [the docs](\(link)) first.\n\n```\nswift test\n```"))
        view.select(inThread)
        let pane = view.threadPane
        let row = try XCTUnwrap(pane.shownMessageRows.first { !$0.isYours })
        let words = try XCTUnwrap(subviews(of: row).compactMap { $0 as? ChannelTextView }.first)
        let at = (words.string as NSString).range(of: "the docs")
        let rect = words.layoutManager!.boundingRect(forGlyphRange: words.layoutManager!.glyphRange(forCharacterRange: at, actualCharacterRange: nil), in: words.textContainer!)
        XCTAssertNil(words.link(at: NSPoint(x: rect.maxX + 200, y: rect.midY)), "beside it is just the bubble")
        let pressed = try XCTUnwrap(words.link(at: NSPoint(x: rect.midX, y: rect.midY)))
        XCTAssertEqual(pressed.absoluteString, link)

        XCTAssertTrue(pane.linkBar.isHidden)
        XCTAssertTrue(words.tryToPerform(#selector(ChannelPane.ask(toOpen:)), with: pressed), "what pressing it does")
        XCTAssertFalse(pane.linkBar.isHidden)
        XCTAssertEqual(pane.linkBar.link?.absoluteString, link, "the whole address, whatever the link's words say")
        XCTAssertGreaterThan(pane.linkBar.frame.height, 0)
        XCTAssertEqual(opened, [], "nothing opens yet")

        pane.linkBar.cancel.onPress?()
        XCTAssertTrue(pane.linkBar.isHidden)
        XCTAssertEqual(opened, [])

        pane.ask(toOpen: pressed)
        pane.linkBar.open.onPress?()
        XCTAssertEqual(opened.map(\.absoluteString), [link], "only Open opens it")
        XCTAssertTrue(pane.linkBar.isHidden)

        pane.ask(toOpen: URL(string: "file:///etc/hosts")!)
        XCTAssertTrue(pane.linkBar.isHidden, "only web addresses, even if one got this far")
    }

    func testRightClickingWordsOffersNoWayToOpenALink() throws {
        let view = view()
        view.show(book(text: "Read [the docs](https://example.invalid/docs) first."))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
        let words = try XCTUnwrap(subviews(of: row).compactMap { $0 as? ChannelTextView }.first)
        let at = (words.string as NSString).range(of: "the docs")
        let rect = words.layoutManager!.boundingRect(forGlyphRange: words.layoutManager!.glyphRange(forCharacterRange: at, actualCharacterRange: nil), in: words.textContainer!)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: words.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertEqual(words.menu(for: event)?.items.map(\.title), row.accessibilityCustomActions()?.map(\.name), "only its message's own, with no Open Link or Open With, which would skip the bar")
        XCTAssertEqual(row.accessibilityCustomActions()?.map(\.name), [CatWords.openInT3, CatWords.markUnread, "Copy", CatWords.react])

        var opened: [URL] = []
        view.onOpenLink = { opened.append($0) }
        words.clicked(onLink: URL(string: "https://example.invalid/docs")!, at: at.location)
        XCTAssertEqual(view.threadPane.linkBar.link?.absoluteString, "https://example.invalid/docs", "it only shows where it goes")
        XCTAssertEqual(opened, [])
    }

    func testTheBarAlwaysShowsTheHostAndStaysOffTheBox() throws {
        let view = view(height: 400)
        view.show(book())
        view.select(inThread)
        let pane = view.threadPane
        let long = URL(string: "https://evil.example/" + String(repeating: "a", count: 6_000))!
        pane.ask(toOpen: long)
        XCTAssertEqual(pane.linkBar.title, "Open a link to evil.example?", "the host, however long the rest is")
        XCTAssertLessThanOrEqual(pane.linkBar.frame.maxY, pane.composer.frame.minY, "and never over the box")
        XCTAssertTrue(pane.linkBar.clipsToBounds)

        pane.ask(toOpen: URL(string: "https://github.com/example/kittens/pull/31")!)
        view.layoutSubtreeIfNeeded()
        let bar = pane.linkBar
        XCTAssertLessThanOrEqual(bar.cancel.frame.maxX, bar.open.frame.minX, "Cancel, then Open, side by side: \(bar.cancel.frame) \(bar.open.frame) in \(bar.bounds)")
        XCTAssertTrue(bar.bounds.insetBy(dx: ChannelRowView.margin, dy: 0).contains(bar.open.frame), "inside its glass")

        let empty = LinkBar(frame: .zero)
        empty.layoutSubtreeIfNeeded()
        XCTAssertTrue(empty.open.frame.origin.x.isFinite && empty.open.frame.origin.y.isFinite, "an empty bar never puts its buttons at infinity, which AppKit then draws in the wrong place")
    }

    func testACodeBlocksCopyCopiesItsCode() throws {
        let view = view()
        var copied: [String] = []
        view.onCopy = { copied.append($0) }
        view.show(book(text: "Run this:\n\n```\nswift test\n```"))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
        let copy = try XCTUnwrap(row.codeButtons.first)
        XCTAssertFalse(copy.isHidden)
        XCTAssertTrue(row.bubble.contains(copy.frame), "inside its bubble")
        XCTAssertEqual(copy.symbol, "doc.on.doc", "the same mark as Copy over a message")
        XCTAssertEqual(copy.toolTip, "Copy")
        copy.onPress?()
        XCTAssertEqual(copied, ["swift test"], "just the code")
    }

    func testAChipFollowsItsPullRequestsState() throws {
        func book(_ state: String) -> ChannelBook {
            let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, pullRequest: ThreadPullRequest(number: 3, state: state, url: "https://github.com/o/r/pull/3"), projectPath: "/k/steve")
            let said = [Exchange(id: "e", asker: .you, askedAt: at, ask: "Ask", reply: "It's in https://github.com/o/r/pull/3", repliedAt: at)]
            return ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t": said], isReading: false, unreadable: 0, cantReachT3: false)
        }
        func chip(in view: ChannelsView) throws -> String {
            let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
            return try XCTUnwrap(subviews(of: row).compactMap { $0 as? ChannelTextView }.first).string
        }
        let view = view()
        view.show(book("open"))
        view.select(inThread)
        XCTAssertTrue(try chip(in: view).contains("o/r\u{00A0}#3\u{00A0}·\u{00A0}open"))
        view.show(book("merged"))
        XCTAssertTrue(try chip(in: view).contains("o/r\u{00A0}#3\u{00A0}·\u{00A0}merged"), "drawn again once it's merged")
    }

    func testTextThatIsntMarkdownStillComesThrough() {
        XCTAssertEqual(ChannelMarkdown.attributed("plain words").string, "plain words")
        XCTAssertEqual(ChannelMarkdown.attributed("a * b ` c [d").string, "a * b ` c [d")
    }

    func testACutBlockNeverEndsOnABlankLine() {
        let block = ChannelTextBlock(ChannelMarkdown.attributed("```\none\n\nthree\nfour\n```"))
        let full = block.fit(width: 400)
        XCTAssertFalse(block.isCut)
        let cut = block.fit(width: 400, maxLines: 2)
        XCTAssertTrue(block.isCut)
        XCTAssertLessThan(cut, full)
        XCTAssertEqual(block.fit(width: 400, maxLines: 1), cut, "stopping at the blank line leaves just the first")
    }

    func testTheCheckPrintsOnlyCounts() {
        let secret = "SENTINEL"
        let kitten = Kitten(name: secret, role: secret, covers: secret, folder: "/k/\(secret)")
        let thread = AgentThread(id: secret, title: "\(secret): \(secret)", projectTitle: secret, status: .running, model: secret, updatedAt: at)
        let built = ChannelBook.build(
            kittens: [kitten],
            threads: [thread],
            transcripts: [secret: [
                Exchange(id: secret, asker: .you, askedAt: at, ask: secret, reply: secret, repliedAt: at),
                Exchange(id: "2", asker: .agent(threadID: nil), askedAt: at, ask: secret),
            ]],
            isReading: false,
            unreadable: 1,
            cantReachT3: false
        )
        let line = DevFlags.checkLine(built, threadsRead: 7, milliseconds: 9)
        XCTAssertFalse(line.contains(secret))
        for expected in ["threads read: 7", "unreadable: 1", "channels with threads: 1", "threads: 1", "replies: 3", "messages: 4", "asked by you: 1", "asked by a kitten: 0", "asked by someone else: 1", "replies with no ask: 0", "issues: 1", "milliseconds: 9"] {
            XCTAssertTrue(line.contains(expected), expected)
        }
    }

    private func header(in view: NSView) -> String? {
        subviews(of: view).compactMap { $0 as? ChannelHeader }.first?.accessibilityLabel()
    }

    private func pressButton(_ title: String, in view: NSView) throws {
        let buttons = subviews(of: view).compactMap { $0 as? QuietButton }
        let button = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == title }, "no \(title) in \(buttons.compactMap { $0.accessibilityLabel() })")
        XCTAssertTrue(button.accessibilityPerformPress())
    }

    func testOnlyAChannelsHeaderHasNotificationsAndItSaysWhenItsMuted() {
        let view = view()
        var muted = book()
        muted.waiting.notifications = [ChannelID.of(steve).settingsKey: ChannelNotifications(muted: true)]
        view.show(muted)
        let kittenTitles = { self.subviews(of: view.kittenPage).compactMap { ($0 as? QuietButton)?.accessibilityLabel() } }
        let paneTitles = { self.subviews(of: view.pane).compactMap { ($0 as? QuietButton)?.accessibilityLabel() } }
        view.select(.channel(.of(steve)))
        XCTAssertTrue(kittenTitles().contains("Muted"), "\(kittenTitles())")
        view.select(.channel(.of(pepper)))
        XCTAssertTrue(kittenTitles().contains("Notifications"), "\(kittenTitles())")
        view.select(.activity)
        XCTAssertFalse(paneTitles().contains { $0 == "Notifications" || $0 == "Muted" })
    }

    func testTheCatsOwnThreadOffersToShowOnYourPhoneWhileMessagesIsThere() throws {
        let fix = AgentThread(id: "fix", title: "Fix: it", projectTitle: nil, status: .completed, model: "m", updatedAt: at)
        let steves = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let said = [Exchange(id: "e", asker: .you, askedAt: at, ask: "Ask", reply: "Reply", repliedAt: at)]
        func book(onPhone: Set<String> = [], hasPhone: Bool = true) -> ChannelBook {
            ChannelBook.build(kittens: [steve], threads: [fix, steves], transcripts: ["fix": said, "t": said], isReading: false, unreadable: 0, cantReachT3: false, catsWork: ["fix"], onPhone: onPhone, hasPhone: hasPhone)
        }
        func buttons(in view: NSView) -> [String] {
            subviews(of: view).compactMap { $0 as? QuietButton }.compactMap { $0.accessibilityLabel() }
        }
        let view = view()
        var pressed: [String] = []
        var acted: [MessagesAction] = []
        view.onShowOnPhone = { pressed.append($0) }
        view.onAction = { acted.append($0) }
        view.show(book())
        view.select(.thread("fix", in: .channel(.shades)))
        try pressButton("Show on phone", in: view.threadPane)
        XCTAssertEqual(pressed, ["fix"])
        XCTAssertEqual(acted, [], "it's no action a phone could ask for")

        view.show(book(onPhone: ["fix"]))
        XCTAssertTrue(buttons(in: view.threadPane).contains("Hide from phone"))
        view.show(book(hasPhone: false))
        XCTAssertFalse(buttons(in: view.threadPane).contains("Show on phone"), "with Messages off your phone, there's nowhere to show it")
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        XCTAssertFalse(buttons(in: view.threadPane).contains("Show on phone"), "a kitten's thread is on your phone already")
    }

    func testAChannelsBoxStartsANewThreadAndOpensItInThePane() {
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book())
        view.select(.channel(.of(steve)))
        XCTAssertEqual(view.kittenPage.composer.target, .newThread(steve), "the box on the kitten page never guesses a thread")

        view.kittenPage.composer.send("  Write a cover letter  ")
        guard case .startTopic("Write a cover letter", steve, let topic, _)? = sent.last else { return XCTFail("\(sent)") }
        XCTAssertEqual(view.selection, .thread(topic, in: .channel(.of(steve))), "so what you add next goes into it")
        XCTAssertFalse(view.threadPane.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden)
        XCTAssertEqual(view.kittenPage.composer.textView.string, "")

        view.kittenPage.composer.send("   ")
        XCTAssertEqual(sent.count, 1, "nothing to send")
    }

    func testAThreadsBoxRepliesOnlyIntoItAndStaysThere() {
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book())
        view.select(inThread)
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Work"))

        view.threadPane.composer.send("Make it shorter")
        XCTAssertEqual(sent, [.send("Make it shorter", to: .thread(id: "t", title: "Work"), shownIn: .of(steve))])
        XCTAssertEqual(view.selection, inThread)
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Work"))
        view.closeThread()
        XCTAssertEqual(view.kittenPage.composer.target, .newThread(steve), "and the kitten page's own box still starts something new")
    }

    func testCommandReturnInAThreadsBoxSendsItTheOtherWay() throws {
        let view = view()
        let window = keyWindow(showing: view)
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book())
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        let box = view.threadPane.composer.textView
        XCTAssertTrue(window.makeFirstResponder(box))
        box.insertText("Make it blue", replacementRange: NSRange(location: NSNotFound, length: 0))
        try Press.key("\r", keyCode: 36, on: box)
        box.insertText("Then the footer", replacementRange: NSRange(location: NSNotFound, length: 0))
        try Press.key("\r", keyCode: 36, modifiers: .command, on: box)
        XCTAssertEqual(sent, [
            .send("Make it blue", to: .thread(id: "t", title: "Work"), shownIn: .of(steve)),
            .send("Then the footer", to: .thread(id: "t", title: "Work"), shownIn: .of(steve), alternate: true),
        ])
        XCTAssertEqual(box.string, "")
    }

    func testAlsoSendToTheChannelGoesWithTheReplyAndThenUnticks() {
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book())
        view.select(inThread)
        let also = view.threadPane.composer.alsoSend
        XCTAssertTrue(also.isHidden, "Mac thread composer omits Slack-style Also send")
        XCTAssertFalse(also.isOn)

        view.threadPane.composer.send("Only in the thread")
        XCTAssertEqual(sent.last, .send("Only in the thread", to: .thread(id: "t", title: "Work"), shownIn: .of(steve), alsoSent: false))
        XCTAssertTrue(view.kittenPage.composer.alsoSend.isHidden, "a kitten page's own box has none")
    }

    func testAThreadMessagesStartedOffersItsKittenByName() {
        let named = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let said = Exchange(id: "e", asker: .you, askedAt: at, ask: "Ask", reply: "Reply", repliedAt: at)
        let built = ChannelBook.build(kittens: [named], threads: [thread], transcripts: ["t": [said]], isReading: false, unreadable: 0, cantReachT3: false, messagesThreads: ["t": at])
        let view = view()
        view.show(built)
        view.select(.thread("t", in: .channel(.of(named))))
        XCTAssertTrue(view.threadPane.composer.alsoSend.isHidden)
        XCTAssertTrue(header(in: view.threadPane)?.contains("Steve Pawsniak") == true)
    }

    func testClickingAParentOpensItsThreadBesideTheChannel() throws {
        let view = view()
        var opened: [String] = []
        view.onOpenThread = { opened.append($0) }
        view.show(book())
        view.select(.channel(.of(steve)))
        let row = try XCTUnwrap(view.kittenPage.recentRows.first)
        XCTAssertEqual(row.content.id, "t")

        row.press(at: nil)
        XCTAssertEqual(view.selection, inThread)
        XCTAssertFalse(view.threadPane.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden, "opening a thread fills the inset page")
        XCTAssertTrue(view.pane.isHidden)
        XCTAssertEqual(header(in: view.threadPane), "Steve, Work · Done")
        XCTAssertTrue(view.kittensPanel.threadRow(for: "t")?.isSelected == true, "its thread row is selected")
        guard case .message(let first) = view.threadPane.shown.first else { return XCTFail("\(view.threadPane.shown)") }
        XCTAssertEqual(first.id, "e0:ask")
        XCTAssertEqual(view.threadPane.shown[1], .replies(1))

        try pressButton(CatWords.openInT3, in: view.threadPane)
        XCTAssertEqual(opened, ["t"])
        try pressButton(CatWords.closeThread, in: view.threadPane)
        XCTAssertEqual(view.selection, .channel(.of(steve)))
        XCTAssertTrue(view.threadPane.isHidden)
        XCTAssertFalse(view.kittenPage.isHidden)
    }

    func testEscInTheBoxClosesTheThreadPane() {
        let view = view()
        view.show(book())
        view.select(inThread)
        let composer = view.threadPane.composer
        XCTAssertTrue(composer.textView(composer.textView, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(view.selection, .channel(.of(steve)))
    }

    func testThePaneFitsBesideTheChannelEvenAtItsNarrowest() {
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.minimumSize))
        view.show(book())
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.kittenPage.isHidden)
        XCTAssertTrue(view.pane.isHidden)
        XCTAssertTrue(view.threadEdge.isHidden)
        XCTAssertGreaterThanOrEqual(view.threadPane.frame.width, ChannelsView.threadWidths.lowerBound)
        XCTAssertEqual(view.threadPane.frame.minX, view.panel.minX)
        XCTAssertEqual(view.threadPane.frame.maxX, ChannelsWindow.minimumSize.width - Opal.Space.small, "in the panel, inset from the window")
    }

    func testADraggedThreadPaneKeepsItsWidthWithinLimitsAndAcrossALaunch() throws {
        let window = ChannelsWindow(defaults: nil)
        window.window.setContentSize(ChannelsWindow.size)
        window.view.show(book(threads: 2))
        window.view.select(.thread("t0", in: .channel(.of(steve))))
        window.view.layoutSubtreeIfNeeded()
        let view = window.view
        XCTAssertEqual(view.threadPane.frame.width, view.panel.width, "full-page thread fills the inset panel")
        XCTAssertTrue(view.threadEdge.isHidden)

        window.window.setContentSize(ChannelsWindow.minimumSize)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.threadPane.frame.width, view.panel.width)
        XCTAssertEqual(view.threadPane.frame.maxX, ChannelsWindow.minimumSize.width - Opal.Space.small)
        window.window.setContentSize(ChannelsWindow.size)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.threadPane.frame.width, view.panel.width)
    }

    func testADraggedSidebarKeepsItsWidthWithinLimitsHidesAsAMacsDoesAndStaysThatWayAcrossALaunch() throws {
        let suite = "ChannelsWindowTests.sidebarWidth"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func opened(_ window: ChannelsWindow) -> ChannelsView {
            window.window.setContentSize(ChannelsWindow.size)
            window.view.show(book(threads: 2))
            window.view.select(.thread("t0", in: .channel(.of(steve))))
            window.view.layoutSubtreeIfNeeded()
            return window.view
        }
        func edge(of view: ChannelsView) throws -> ResizeEdge {
            let frame = try XCTUnwrap(view.superview)
            let found = frame.hitTest(view.convert(NSPoint(x: view.panel.minX, y: 200), to: nil))
            XCTAssertTrue(found === view.sidebarEdge, "the pointer meets the sidebar's edge, not a row or the place")
            return try XCTUnwrap(found as? ResizeEdge)
        }
        func send(_ type: NSEvent.EventType, to edge: ResizeEdge, at x: CGFloat) throws {
            let at = edge.superview?.convert(NSPoint(x: x, y: 200), to: nil) ?? .zero
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: edge.mouseDown(with: event)
            case .leftMouseDragged: edge.mouseDragged(with: event)
            default: edge.mouseUp(with: event)
            }
            edge.superview?.layoutSubtreeIfNeeded()
        }
        func drag(_ view: ChannelsView, to x: CGFloat) throws {
            let edge = try edge(of: view)
            try send(.leftMouseDown, to: edge, at: view.panel.minX)
            try send(.leftMouseDragged, to: edge, at: x)
            try send(.leftMouseUp, to: edge, at: x)
        }
        let window = ChannelsWindow(defaults: defaults)
        let view = opened(window)
        XCTAssertEqual(view.sidebarHost.frame.width, ChannelsView.defaultSidebarWidth, "default sidebar width until dragged")

        try drag(view, to: 300)
        XCTAssertEqual(view.sidebarHost.frame.width, 300)
        XCTAssertEqual(view.threadPane.frame.minX, 300, "the page sits flush against it")
        XCTAssertEqual(view.threadPane.frame.maxX, ChannelsWindow.size.width - Opal.Space.small)

        try drag(view, to: 1000)
        XCTAssertLessThanOrEqual(view.sidebarHost.frame.width, min(ChannelsView.sidebarWidths.upperBound, floor(ChannelsWindow.size.width * 0.4)))
        try drag(view, to: 140)
        XCTAssertEqual(view.sidebarHost.frame.width, ChannelsView.sidebarWidths.lowerBound, "no narrower than its names can read")
        XCTAssertFalse(view.isSidebarHidden)

        let held = try edge(of: view)
        try send(.leftMouseDown, to: held, at: view.panel.minX)
        try send(.leftMouseDragged, to: held, at: 40)
        XCTAssertTrue(view.isSidebarHidden, "past half its narrowest it hides")
        XCTAssertEqual(view.threadPane.frame.minX, ChannelsView.collapsedPanelLeft, "panel collapses beside the strip")
        try send(.leftMouseDragged, to: held, at: 320)
        try send(.leftMouseUp, to: held, at: 320)
        XCTAssertFalse(view.isSidebarHidden, "coming back in the same drag shows it again")
        XCTAssertEqual(view.sidebarHost.frame.width, 320)

        XCTAssertTrue(view.perform(.toggleSidebar))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isSidebarHidden, "⌘B hides it")
        XCTAssertEqual(view.panel, NSRect(x: ChannelsView.collapsedPanelLeft, y: Opal.Space.small, width: ChannelsWindow.size.width - ChannelsView.collapsedPanelLeft - Opal.Space.small, height: ChannelsWindow.size.height - Opal.Space.small * 2))
        XCTAssertTrue(view.threadPane.showsSidebarButton, "Show sidebar appears in header when hidden")
        XCTAssertEqual(view.threadPane.frame.minY, view.panel.minY + ChannelsView.topWindowClearance, "40pt top clearance keeps controls below traffic lights")

        XCTAssertTrue(view.perform(.toggleSidebar))
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isSidebarHidden)
        XCTAssertEqual(view.sidebarHost.frame.width, 320, "and shows it again as wide as it was")
        XCTAssertFalse(view.threadPane.showsSidebarButton)

        window.window.setContentSize(NSSize(width: 780, height: 600))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.sidebarHost.frame.width, floor(780 * 0.4), "clamped to 40% of a narrower wide window")
        window.window.setContentSize(ChannelsWindow.size)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.sidebarHost.frame.width, 320, "and remembers the chosen width when widened")

        view.perform(.toggleSidebar)
        let relaunched = opened(ChannelsWindow(defaults: defaults))
        XCTAssertTrue(relaunched.isSidebarHidden, "still hidden after a launch")
        relaunched.perform(.toggleSidebar)
        relaunched.layoutSubtreeIfNeeded()
        XCTAssertEqual(relaunched.sidebarHost.frame.width, 320, "and as wide as you left it")
    }

    func testCommandBHidesTheSidebarFromABoxWithWordsInItAndLeavesThemThere() throws {
        QuietFocus.fullKeyboardAccess = { true }
        defer { QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled } }
        let view = view()
        let window = keyWindow(showing: view)
        view.show(book())
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        let box = view.threadPane.composer.textView
        XCTAssertTrue(window.makeFirstResponder(box))
        box.insertText("Half a thought", replacementRange: NSRange(location: NSNotFound, length: 0))
        let key = try XCTUnwrap(MessagesShortcut(keyCode: 11, characters: "b", modifiers: .command))
        XCTAssertFalse(key == .escape || key.movesInText, "the box doesn't keep it for itself")
        XCTAssertTrue(view.perform(key))
        XCTAssertTrue(view.isSidebarHidden)
        XCTAssertTrue(window.firstResponder === box, "the box keeps the keyboard")
        XCTAssertEqual(box.string, "Half a thought", "and its words, none of them bold")

        view.perform(key)
        view.layoutSubtreeIfNeeded()
        let steveButton = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve)))
        XCTAssertTrue(window.makeFirstResponder(steveButton), "Tab can reach the sidebar's buttons")
        view.perform(key)
        XCTAssertFalse((window.firstResponder as? NSView)?.isDescendant(of: view.kittensPanel) ?? false, "and none keeps the keyboard once it's hidden")
    }

    func testThreadsOpensEachThreadBesideTheList() throws {
        let view = view()
        view.show(book(exchanges: 3))
        view.select(.threads)
        let digest = try XCTUnwrap(subviews(of: view.pane).compactMap { $0 as? ThreadDigestRowView }.first)
        digest.press()
        XCTAssertEqual(view.selection, .thread("t", in: .threads), "Threads stays its back destination")
    }

    func testAReplyAlsoSentToTheChannelOpensItsThread() throws {
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let reply = ChannelMessage(exchangeID: "sent", kind: .ask, speaker: .you, text: "Keep the FAQ", at: at.addingTimeInterval(5), threadID: "t", threadTitle: "")
        let built = ChannelBook.build(
            kittens: [steve], threads: [thread], transcripts: ["t": [Exchange(id: "e", asker: .you, askedAt: at, ask: "Rewrite it", reply: "Done.", repliedAt: at)]],
            isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: reply, alsoSent: true)]
        )
        let view = view()
        view.show(built)
        view.select(.channel(.of(steve)))
        let row = try XCTUnwrap(view.kittenPage.recentRows.first { $0.content.id == "t" })
        row.press(at: nil)
        XCTAssertEqual(view.selection, inThread)
    }

    func testActivityStaysAtTheTopWhenMoreComesIn() {
        let view = view(height: 300)
        let report = InboxEntry(id: "r", kind: .decision, text: "Ship it?", threadID: "t", threadTitle: "Work", at: at)
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: true, unreadable: 0, cantReachT3: false, waiting: Waiting(reports: [report])))
        let busy = (0..<12).map { AgentThread(id: "w\($0)", title: "Work \($0)", projectTitle: "Steve", status: .running, model: "m", updatedAt: at, projectPath: "/k/steve") }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: busy, transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(reports: [report])))
        XCTAssertEqual(view.pane.scrollOffset, 0, "what's waiting is at the top, so In progress growing mustn't scroll it away")
    }

    func testAThreadOpensAtItsLatestLikeAConversation() {
        let view = view(height: 300)
        view.show(book(exchanges: 30))
        view.select(inThread)
        XCTAssertGreaterThan(view.threadPane.scrollOffset, 0)
        XCTAssertLessThanOrEqual(view.threadPane.distanceFromBottom, 1)
    }

    func testReplyOnAParentOpensItsThreadReadyToType() throws {
        let view = view()
        view.show(book())
        view.select(.channel(.of(steve)))
        let row = try XCTUnwrap(view.kittenPage.recentRows.first)
        row.press(at: nil)
        XCTAssertEqual(view.selection, inThread)
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Work"))
        XCTAssertNil(view.threadPane.shownMessageRows.last?.onReply, "in the thread, the box already replies")
    }

    func testReplyingToAReportOpensItsThreadBesideItsChannel() throws {
        let report = InboxEntry(id: "r", kind: .decision, text: "Merged. Say ship it.", threadID: "t", threadTitle: "Work", at: at)
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let built = ChannelBook.build(kittens: [steve, pepper], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(reports: [report]))
        let view = view()
        view.show(built)
        XCTAssertTrue(view.pane.composer.isHidden)
        XCTAssertNil(view.pane.composer.target)

        let row = try XCTUnwrap(view.activityPage.allBoardRows.first)
        XCTAssertTrue(try XCTUnwrap(row.buttons.first { $0.accessibilityLabel() == "Reply" }).accessibilityPerformPress())
        XCTAssertEqual(view.selection, inThread, "in its home channel")
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Work", report: "r"), "and the answer goes under that report")
        XCTAssertFalse(view.threadPane.composer.isHidden)

        view.select(.channel(.of(steve)))
        view.select(inThread)
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Work"), "coming back some other way is just the thread")
    }

    func testLookingAtAConversationCountsAsSeeingIt() {
        let view = view()
        var seen: [ChannelSelection] = []
        view.onSeen = { seen.append($0) }
        view.show(book())
        view.select(.channel(.of(steve)))
        view.select(inThread)
        XCTAssertEqual(seen, [.activity, .channel(.of(steve)), inThread])
    }

    private var pagesOverTheConversation: [(name: String, open: (ChannelsView) -> Void)] {
        let form = SettingsForm(settings: Settings(), channels: [])
        return [
            ("Settings", { $0.openSettings(form) }),
            ("Routines", { $0.selectCustomSection(ChannelsView.routinesSectionID) }),
            ("Usage", { $0.openUsage() }),
            ("Settings over Usage", { $0.openUsage(); $0.openSettings(form) }),
            ("Settings over Routines", { $0.selectCustomSection(ChannelsView.routinesSectionID); $0.openSettings(form) }),
        ]
    }

    func testANotificationsThreadShowsOverWhateverPageWasOpen() {
        for page in pagesOverTheConversation {
            for place in [inThread, .channel(.of(pepper)), .activity] {
                let view = view()
                view.show(book())
                view.select(inThread)
                page.open(view)
                view.show(book())
                XCTAssertTrue(view.isShowingCustomPage, "\(page.name) stays while kittens talk")

                view.show(book(), selecting: place)
                XCTAssertFalse(view.isShowingCustomPage, "\(page.name) makes way for \(place)")
                XCTAssertFalse(view.isSettingsOpen, page.name)
                XCTAssertNil(view.activeCustomSection, page.name)
                XCTAssertEqual(view.selection, place, page.name)
            }
        }
    }

    func testNothingCountsAsSeenUnderAPageUntilItCloses() async {
        for page in pagesOverTheConversation {
            let view = view()
            view.show(book())
            view.select(inThread)
            var seen: [ChannelSelection] = []
            view.onSeen = { seen.append($0) }
            page.open(view)
            view.show(book(exchanges: 2))
            await nextTurn()
            XCTAssertEqual(seen, [], "\(page.name) covers what just came in")

            view.perform(.activity)
            await nextTurn()
            XCTAssertEqual(seen, [.activity], "going elsewhere from \(page.name) never passes the thread it covered off as read")
        }

        let view = view()
        view.show(book())
        view.select(inThread)
        var seen: [ChannelSelection] = []
        view.onSeen = { seen.append($0) }
        view.openSettings(SettingsForm(settings: Settings(), channels: []))
        view.show(book(exchanges: 2))
        view.closeSettings()
        await nextTurn()
        XCTAssertEqual(seen, [inThread], "closing Settings shows the thread again")
    }

    private func nextTurn() async {
        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
    }

    func testTheNewLineStaysWhereItWasWithAWayUpToItUntilYouMoveOn() throws {
        let view = view()
        var unread = book(exchanges: 30)
        unread.newFrom = ["t": "e2:reply"]
        view.show(unread)
        view.select(inThread)
        XCTAssertTrue(view.threadPane.shown.contains(.new(55)), "over e2's reply, with all 55 messages from it on under it")
        XCTAssertEqual(view.threadPane.jumpTitle, "↑  55 new messages", "it opens at the latest, so the line is above what you can see")

        view.threadPane.jumpToNew()
        XCTAssertNil(view.threadPane.jumpTitle, "the line's in view")
        let line = try XCTUnwrap(view.threadPane.shown.firstIndex(of: .new(55)))
        XCTAssertEqual(view.threadPane.shown[line + 1], .message(try XCTUnwrap(unread.threads["t"]?.replies[4])))

        view.show(book(exchanges: 30))
        XCTAssertTrue(view.threadPane.shown.contains(.new(55)), "once it's all seen, it stays while you're still here")
        view.select(.channel(.of(steve)))
        view.select(inThread)
        XCTAssertFalse(view.threadPane.shown.contains(.new(55)), "and goes once you come back")
    }

    func testMarkUnreadOnAMessageKeepsItsThreadUnreadUntilYouMoveOn() throws {
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book(exchanges: 3))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.last { $0.onMarkUnread != nil })
        row.onMarkUnread?()
        XCTAssertEqual(sent, [.markUnread("t", from: "e2:reply")])
        XCTAssertEqual(view.keptUnread, ["t"], "so looking at it now doesn't count")
        XCTAssertTrue(row.accessibilityCustomActions()?.contains { $0.name == CatWords.markUnread } == true)
        view.select(.channel(.of(steve)))
        XCTAssertEqual(view.keptUnread, [])
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testARightClickOffersWhatTheButtonsOnHoverDo() throws {
        let pane = ChannelPane(role: .place)
        pane.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        var sent: [MessagesAction] = []
        var opened: [String] = []
        pane.onAction = { sent.append($0) }
        pane.onMarkUnread = { sent.append(.markUnread($0, from: $1)) }
        pane.onOpen = { thread, _, _, _ in opened.append(thread) }
        pane.show(.channel(.of(steve)), in: book(exchanges: 2), isNewSelection: true)
        pane.layoutSubtreeIfNeeded()
        let parent = try XCTUnwrap(pane.shownMessageRows.first { $0.replyBar != nil })
        let menu = try XCTUnwrap(parent.menu(for: try mouse(.rightMouseDown, at: NSPoint(x: 30, y: 10), in: parent)))
        XCTAssertEqual(menu.items.map(\.title), parent.accessibilityCustomActions()?.map(\.name), "the same as VoiceOver's, in the same order")
        XCTAssertEqual(menu.items.map(\.title), [CatWords.threadTitle, "Reply", CatWords.openInT3, CatWords.markUnread, "Copy", CatWords.react])

        let react = try XCTUnwrap(menu.item(withTitle: CatWords.react)?.submenu, "the marks themselves, as a menu inside it")
        XCTAssertEqual(react.items.map(\.title), Reaction.allCases.map(\.emoji))
        react.performActionForItem(at: 0)
        XCTAssertEqual(sent, [.react(parent.message.id, Reaction.allCases[0])], "only ever a mark")

        menu.performActionForItem(at: menu.indexOfItem(withTitle: CatWords.markUnread))
        XCTAssertEqual(sent.last, .markUnread("t", from: parent.message.id))
        menu.performActionForItem(at: menu.indexOfItem(withTitle: CatWords.threadTitle))
        XCTAssertEqual(opened, ["t"])
    }

    func testRightClickingWordsOffersTheirMessagesMenuWithCopyForWhatYouPicked() throws {
        let view = view()
        view.show(book(text: "Read this first."))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
        let words = try XCTUnwrap(subviews(of: row).compactMap { $0 as? ChannelTextView }.first)
        let event = try mouse(.rightMouseDown, at: NSPoint(x: 4, y: 4), in: words)
        let copy = try XCTUnwrap(words.menu(for: event)?.item(withTitle: "Copy"))
        XCTAssertFalse(copy.target === words, "with nothing picked, the whole message")
        words.setSelectedRange(NSRange(location: 0, length: 4))
        let picked = try XCTUnwrap(words.menu(for: event)?.item(withTitle: "Copy"))
        XCTAssertTrue(picked.target === words)
        XCTAssertEqual(picked.action, #selector(NSText.copy(_:)))
    }

    func testPressingARowShowsBeforeYouLetGo() throws {
        let view = view()
        view.show(book(exchanges: 2))
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap(view.kittenPage.recentRows.first)
        let inside = NSPoint(x: 30, y: 10)
        row.mouseDown(with: try mouse(.leftMouseDown, at: inside, in: row))
        XCTAssertTrue(row.isPressed)
        row.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: 30, y: -40), in: row))
        XCTAssertFalse(row.isPressed, "dragged off it, letting go won't press it")
        row.mouseDragged(with: try mouse(.leftMouseDragged, at: inside, in: row))
        XCTAssertTrue(row.isPressed)
        row.mouseUp(with: try mouse(.leftMouseUp, at: inside, in: row))
        XCTAssertFalse(row.isPressed)
        XCTAssertEqual(view.selection, inThread)

        let reply = try XCTUnwrap(view.threadPane.shownMessageRows.first { $0.onPress == nil })
        reply.mouseDown(with: try mouse(.leftMouseDown, at: inside, in: reply))
        XCTAssertFalse(reply.isPressed, "only a row that does something when pressed")
    }

    func testASecondRevealLastsAsLongAsTheFirst() throws {
        let view = view()
        view.show(book(exchanges: 2))
        view.select(inThread)
        let row = try XCTUnwrap(view.threadPane.shownMessageRows.first { !$0.isYours })
        func wait(_ seconds: TimeInterval) {
            let waited = expectation(description: "waited")
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
            self.wait(for: [waited], timeout: seconds + 2)
        }
        XCTAssertTrue(view.threadPane.reveal(row.message.id))
        XCTAssertTrue(row.isFound)
        wait(1.5)
        view.threadPane.reveal(row.message.id)
        wait(1.5)
        XCTAssertTrue(row.isFound, "the first one's time is up, and the second still has a second to go")
        runMainLoop { !row.isFound }
        XCTAssertFalse(row.isFound)
    }

    private func work(_ id: String, title: String, updated: TimeInterval = 0) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(updated), projectPath: "/k/steve")
    }

    private func said(_ id: String, ask: String, reply: String, at offset: TimeInterval) -> Exchange {
        Exchange(id: id, asker: .you, askedAt: at.addingTimeInterval(offset), ask: ask, reply: reply, repliedAt: at.addingTimeInterval(offset + 1))
    }

    func testTheBoxDoesntChangeWhileYoureTyping() {
        let threads = [work("t", title: "Resume")]
        let transcripts = ["t": [said("e1", ask: "Tidy my resume", reply: "Done.", at: 0)]]
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false))
        view.select(inThread)
        view.threadPane.composer.textView.string = "Make the summary shorter"

        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Resume", text: "Which font?", form: AnswerForm(parts: [AnswerForm.Part(key: "k", text: "Which font?", options: [], values: [], takesOwnWords: true)]))
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        view.threadPane.composer.send(view.threadPane.composer.textView.string)
        XCTAssertEqual(sent, [.send("Make the summary shorter", to: .thread(id: "t", title: "Resume"), shownIn: .of(steve))])
        XCTAssertEqual(view.threadPane.composer.target, .question(question), "with nothing typed, it goes on to what needs answering")
    }

    func testTheBoxShowsItsWordsWholeAtEveryTextSize() throws {
        defer { MessagesInk.textSize = .standard }
        let view = view()
        view.show(book())
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        func pick(_ size: TextSize) {
            MessagesInk.textSize = size
            view.restyle()
            view.layoutSubtreeIfNeeded()
        }
        func shown(_ box: ChannelComposer) throws -> CGFloat { try XCTUnwrap(box.textView.enclosingScrollView).frame.height }
        func line(_ box: ChannelComposer) throws -> CGFloat { try NSLayoutManager().defaultLineHeight(for: XCTUnwrap(box.textView.font)) }

        for size in TextSize.allCases {
            pick(size)
            XCTAssertGreaterThanOrEqual(try shown(view.kittenPage.composer), try line(view.kittenPage.composer), "\(size): kitten page placeholder")
        }
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        for size in TextSize.allCases {
            pick(size)
            XCTAssertGreaterThanOrEqual(try shown(view.threadPane.composer), try line(view.threadPane.composer), "\(size): thread placeholder")
        }
        let reply = view.threadPane.composer
        reply.textView.insertText(Array(repeating: "Keep the pricing page as it is", count: 8).joined(separator: "\n"), replacementRange: NSRange(location: 0, length: 0))
        for size in TextSize.allCases {
            pick(size)
            XCTAssertGreaterThanOrEqual(try shown(reply), try line(reply) * 5, "\(size): five whole lines of what's typed")
        }
    }

    func testANewTopicHoldsTheBoxUntilItsThreadExistsAndThenCarriesOnThere() {
        let threads = [work("t", title: "Resume")]
        let transcripts = ["t": [said("e", ask: "Tidy my resume", reply: "Done.", at: 0)]]
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.channel(.of(steve)))
        view.kittenPage.composer.send("Write a cover letter")
        guard case .startTopic(_, _, let topic, _)? = sent.last else { return XCTFail("\(sent)") }

        var echo = ChannelMessage(exchangeID: topic, kind: .ask, speaker: .you, text: "Write a cover letter", at: at.addingTimeInterval(60), threadID: "", threadTitle: "")
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: echo, startsThread: true)]))
        XCTAssertEqual(view.threadPane.composer.target, .starting(steve))
        let said = view.threadPane.shown.compactMap { row -> String? in
            if case .message(let message) = row { return message.text }
            return nil
        }
        XCTAssertEqual(said, ["Write a cover letter"], "only the new topic, not the resume")
        view.threadPane.composer.send("Keep it to one page")
        XCTAssertEqual(sent.count, 1, "nothing goes anywhere while it starts")

        echo.threadID = "n"
        echo.threadTitle = "Write a cover letter"
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: echo, startsThread: true)]))
        XCTAssertEqual(view.selection, .thread("n", in: .channel(.of(steve))))
        view.threadPane.composer.send(view.threadPane.composer.textView.string)
        XCTAssertEqual(sent.last, .send("Keep it to one page", to: .thread(id: "n", title: "Write a cover letter"), shownIn: .of(steve)))
    }

    func testAPaneOnTheCatsThreadFollowsTheQuestionToTheThreadThatGotItOnceTheCatArchivesItsOwn() {
        let talk = AgentThread(id: "talk", title: "What's this?", projectTitle: "Shades router", status: .running, model: "m", updatedAt: at, projectPath: "/shades/router")
        let asked = Exchange(id: "a", asker: .you, askedAt: at, ask: "What's this?", reply: nil, repliedAt: nil)
        let view = view()
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [talk], transcripts: ["talk": [asked]], isReading: false, unreadable: 0, cantReachT3: false, withShades: ["talk"]))
        view.select(.thread("talk", in: .channel(.shades)))

        let work = work("n", title: "What's this?")
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [work], transcripts: ["n": [said("e", ask: "What's this?", reply: "A Dock setting.", at: 1)]], isReading: false, unreadable: 0, cantReachT3: false, passedOn: ["talk": "n"]))
        XCTAssertEqual(view.selection.thread, "n")
        XCTAssertFalse(view.threadPane.shown.contains(.note(CatWords.threadNotListed)), "never archived or deleted")
        XCTAssertTrue(view.threadPane.shown.contains { if case .message(let message) = $0 { message.text == "A Dock setting." } else { false } })
    }

    func testANewTopicHoldsTheBoxEvenIfAnotherThreadAnswersFirst() {
        var threads = [AgentThread(id: "t", title: "Resume", projectTitle: "Steve", status: .running, model: "m", updatedAt: at, projectPath: "/k/steve")]
        var transcripts = ["t": [Exchange(id: "e", asker: .you, askedAt: at, ask: "Tidy my resume", reply: nil, repliedAt: nil)]]
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        let echo = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Write a cover letter", at: at.addingTimeInterval(60), threadID: "", threadTitle: "")
        let pending = [SentMessage(channel: .of(steve), message: echo, startsThread: true)]
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, sent: pending))
        view.select(.thread("sent-1", in: .channel(.of(steve))))
        XCTAssertEqual(view.threadPane.composer.target, .starting(steve))
        view.threadPane.composer.textView.string = "Keep it to one page"

        threads[0].status = .completed
        threads[0].updatedAt = at.addingTimeInterval(61)
        transcripts["t"] = [Exchange(id: "e", asker: .you, askedAt: at, ask: "Tidy my resume", reply: "Done.", repliedAt: at.addingTimeInterval(61))]
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, sent: pending))
        XCTAssertEqual(view.threadPane.composer.target, .starting(steve))
        view.threadPane.composer.send(view.threadPane.composer.textView.string)
        XCTAssertEqual(sent, [], "the follow-up to the new topic went to the old thread")
    }

    func testANewTopicThatDidntStartOffersToStartAgain() {
        var echo = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Write a cover letter", at: at, threadID: "", threadTitle: "")
        echo.failure = CatWords.didntStart
        let view = view()
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: echo, startsThread: true)]))
        view.select(.thread("sent-1", in: .channel(.of(steve))))
        XCTAssertEqual(view.threadPane.composer.target, .newThread(steve))
    }

    func testClosingWhileANewTopicStartsKeepsItForNextTime() {
        let window = ChannelsWindow()
        let echo = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Write a cover letter", at: at, threadID: "", threadTitle: "")
        window.update(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: echo, startsThread: true)]))
        window.view.select(.thread("sent-1", in: .channel(.of(steve))))
        window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(window.view.selection, .thread("sent-1", in: .channel(.of(steve))), "what you sent is still known, so it's still there")
    }

    private func twoPartQuestion() -> AgentQuestion {
        AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which month?", options: ["December", "January"], moreCount: 1, form: AnswerForm(parts: [
            AnswerForm.Part(key: "month", text: "Which month?", options: ["December", "January"], values: ["dec", "jan"], takesOwnWords: true),
            AnswerForm.Part(key: "currency", text: "Which currency?", options: ["USD", "EUR"], values: ["usd", "eur"], takesOwnWords: true),
        ]))
    }

    private func openAnswerDialog(in view: ChannelsView) throws -> AnswerDialogView {
        let row = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.buttons.contains { $0.accessibilityLabel() == "Answer" } })
        let answerButton = try XCTUnwrap(row.buttons.first { $0.accessibilityLabel() == "Answer" })
        XCTAssertTrue(answerButton.accessibilityPerformPress())
        return try XCTUnwrap(view.answerDialog)
    }

    func testAQuestionInSeveralPartsIsAnsweredOneAtATimeAndSentWhole() throws {
        let question = twoPartQuestion()
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        let dialog = try openAnswerDialog(in: view)
        XCTAssertFalse(dialog.sendButton.isArmed, "starts with nothing picked")
        let jan = try XCTUnwrap(dialog.choiceRows.first { $0.title == "January" })
        XCTAssertTrue(jan.accessibilityPerformPress())
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(sent, [], "nothing goes until every part has an answer")
        XCTAssertNil(dialog.choiceRows.first { $0.title == "January" })

        dialog.textView.string = "Pounds, please"
        dialog.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(sent, [.answer(question, [["jan"], ["Pounds, please"]])])
    }

    func testGoingBackInAQuestionShowsWhatYouTypedOnEveryPart() throws {
        let question = twoPartQuestion()
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        let dialog = try openAnswerDialog(in: view)
        func type(_ words: String) {
            dialog.textView.string = words
            dialog.textDidChange(Notification(name: NSText.didChangeNotification))
        }

        type("Sometime in spring")
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(dialog.textView.string, "", "the next part starts empty")
        type("Pounds, ple")
        XCTAssertTrue(dialog.backButton.accessibilityPerformPress())
        XCTAssertEqual(dialog.textView.string, "Sometime in spring")
        XCTAssertTrue(dialog.sendButton.isArmed)

        type("")
        XCTAssertFalse(dialog.sendButton.isArmed, "words you took out aren't still the answer")
        type("Sometime in autumn")
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(dialog.textView.string, "Pounds, ple", "even words you hadn't finished")
        type("Pounds, please")
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(sent, [.answer(question, [["Sometime in autumn"], ["Pounds, please"]])])
    }

    func testPickingAChoiceWhenYouGoBackReplacesTheWordsYouHadThere() throws {
        let question = twoPartQuestion()
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        let dialog = try openAnswerDialog(in: view)
        dialog.textView.string = "Sometime in spring"
        dialog.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertTrue(dialog.backButton.accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "January" }).accessibilityPerformPress())
        XCTAssertEqual(dialog.textView.string, "")
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "EUR" }).accessibilityPerformPress())
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(sent, [.answer(question, [["jan"], ["eur"]])])
    }

    func testPickingSeveralChoicesSendsOnlyThoseOnceYouSaySo() throws {
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which month?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "month", text: "Which month?", options: ["December", "January"], values: ["dec", "jan"], takesOwnWords: true),
            AnswerForm.Part(key: "days", text: "Which days?", options: ["Mon", "Tue", "Wed"], values: ["1", "2", "3"], takesOwnWords: true, picksSeveral: true),
        ]))
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        let dialog = try openAnswerDialog(in: view)
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "January" }).accessibilityPerformPress())
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(dialog.choiceRows.map(\.title), ["Mon", "Tue", "Wed"])
        XCTAssertFalse(dialog.sendButton.isArmed, "nothing's picked yet")

        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "Wed" }).accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "Mon" }).accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "Tue" }).accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(dialog.choiceRows.first { $0.title == "Tue" }).accessibilityPerformPress())
        XCTAssertEqual(sent, [], "picking says nothing")
        XCTAssertEqual(dialog.choiceRows.map { $0.accessibilityValue() as? Int }, [1, 0, 1])
        XCTAssertTrue(dialog.sendButton.accessibilityPerformPress())
        XCTAssertEqual(sent, [.answer(question, [["jan"], ["1", "3"]])], "in the order they're offered")
    }

    func testAThreadAnotherKittenStartedTakesYourReplyOnlyIntoIt() {
        let older = AgentThread(id: "old", title: "Old budget", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let between = AgentThread(id: "asked", title: "From Pepper", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(120), projectPath: "/k/steve")
        let pepperThread = AgentThread(id: "p", title: "Plans", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: at, projectPath: "/k/pepper")
        let threads = [older, between, pepperThread]
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        let asked = Exchange(id: "x", asker: .agent(threadID: "p"), askedAt: at.addingTimeInterval(100), ask: "Which font?", reply: "Silkscreen.", repliedAt: at.addingTimeInterval(101))
        let mine = Exchange(id: "e", asker: .you, askedAt: at, ask: "Old question", reply: "Old answer", repliedAt: at.addingTimeInterval(1))
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: ["old": [mine], "asked": [asked], "p": []], isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.thread("asked", in: .channel(.of(steve))))
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "asked", title: "From Pepper"))
        view.threadPane.composer.send("Make the summary shorter")
        XCTAssertEqual(sent, [.send("Make the summary shorter", to: .thread(id: "asked", title: "From Pepper"), shownIn: .of(steve))], "only your words, and only into that thread")
    }
}

extension ChannelsWindowTests {
    private func bubbles(in view: NSView) -> [MessageRowView] {
        subviews(of: view).compactMap { $0 as? MessageRowView }
    }

    func testYourBubblesAreOnTheRightAndAKittensOnTheLeftInItsColour() throws {
        let red = Kitten(name: "Ruby", role: "Finance", covers: "", folder: "/k/ruby", color: 0xb3261e)
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Ruby", status: .completed, model: "m", updatedAt: at, projectPath: "/k/ruby")
        let said = Exchange(id: "e", asker: .you, askedAt: at, ask: "Hi", reply: "Hello there, this is a longer answer.", repliedAt: at.addingTimeInterval(1))
        let view = view()
        view.show(ChannelBook.build(kittens: [red], threads: [thread], transcripts: ["t": [said]], isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.thread("t", in: .channel(.of(red))))
        let rows = bubbles(in: view.threadPane)
        let yours = try XCTUnwrap(rows.first(where: \.isYours))
        let theirs = try XCTUnwrap(rows.first { !$0.isYours })
        let yoursCol = ChannelRowView.column(in: yours.bounds.width)
        let theirsCol = ChannelRowView.column(in: theirs.bounds.width)

        XCTAssertEqual(yours.bubble.maxX, yoursCol.maxX, accuracy: 1)
        XCTAssertEqual(theirs.bubble.minX, theirsCol.minX, accuracy: 1)
        XCTAssertLessThan(yours.bubble.width, yoursCol.width / 2, "a short message makes a short bubble")
        XCTAssertEqual(yours.fill, Ink.hex(ChannelSpeakerLook.yours))
        XCTAssertNil(theirs.light, "a kitten's reply is bare prose with no lit edge")
    }

    func testAKittenWithoutAColourStillGetsItsOwnEveryTimeAndTheTextReads() {
        let plain = Kitten(name: "Sam", role: "", covers: "", folder: "/k/sam")
        XCTAssertEqual(ChannelSpeakerLook.color(of: plain), ChannelSpeakerLook.color(of: plain))
        XCTAssertNotNil(ChannelSpeakerLook.color(of: plain))
        XCTAssertNotEqual(ChannelSpeakerLook.color(of: plain), ChannelSpeakerLook.yours, "your colour is yours")
        XCTAssertNil(ChannelSpeakerLook.color(of: KittenBoard.shades), "the cat keeps its black jacket")

        let book = ChannelBook.build(kittens: [plain, Kitten(name: "Sunny", role: "", covers: "", folder: "/k/sunny", color: 0xffcc00)], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        XCTAssertEqual(ChannelSpeakerLook(.kitten("/k/sunny"), in: book).bubbleText, MessagesInk.text, "Opal's body words on its dark bubble, lit at its edge")
        XCTAssertEqual(ChannelSpeakerLook(.kitten("/k/sunny"), in: book).words, 0x000000, "while a phone fills it in its colour, with dark words")
        XCTAssertEqual(ChannelSpeakerLook(.you, in: book).bubbleText, MessagesInk.text, "Opal's body words on your selected violet-black")
    }
}

extension ChannelsWindowTests {
    private static func luminance(_ color: NSColor) -> Double {
        let c = color.usingColorSpace(.sRGB)!
        let linear = { (value: CGFloat) -> Double in
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    private static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func resolved(_ color: NSColor, in name: NSAppearance.Name) -> NSColor {
        var solid = color
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance { solid = color.usingColorSpace(.sRGB)! }
        return solid
    }

    private func looks() -> [(String, ChannelSpeakerLook)] {
        let colours = ChannelSpeakerLook.palette + Demo.kittens.compactMap(ChannelSpeakerLook.color(of:))
        let kittens = colours.enumerated().map { Kitten(name: "K\($0.offset)", role: "", covers: "", folder: "/k/k\($0.offset)", color: $0.element) }
        let book = ChannelBook.build(kittens: kittens, threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        return [("yours", ChannelSpeakerLook(.you, in: book))] + kittens.map { (String(format: "%06x", $0.color!), ChannelSpeakerLook(.kitten($0.id), in: book)) }
    }

    func testWordsOnEveryBubbleReadWell() {
        for (name, look) in looks() {
            let ratio = Self.contrast(look.bubbleText, look.bubbleFill)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) gives \(ratio)")
        }
    }

    func testWordsStillReadWhileAReplyIsStillComing() {
        for (name, look) in looks() {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let ratio = Self.contrast(resolved(look.text(fadedTo: 0.55), in: appearance), resolved(look.fill(fadedTo: 0.55), in: appearance))
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) in \(appearance.rawValue) gives \(ratio)")
            }
        }
    }

    func testAStillComingBubbleIsDrawnInTheColourItsWordsWerePickedFor() throws {
        let kitten = Kitten(name: "K", role: "", covers: "", folder: "/k/k", color: 0x30b0c7)
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "K", status: .running, model: "m", updatedAt: at, projectPath: kitten.folder)
        let book = ChannelBook.build(kittens: [kitten], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let pageHost = { () -> QuietView in
            let host = QuietView(frame: NSRect(x: 0, y: 0, width: 640, height: 200))
            host.appearance = NSAppearance(named: .aqua)
            host.wantsLayer = true
            host.layer?.backgroundColor = MessagesInk.paper.cgColor
            return host
        }
        for speaker in [Speaker.kitten(kitten.id), .you] {
            let message = ChannelMessage(exchangeID: "e", kind: speaker == .you ? .ask : .reply, speaker: speaker, text: "Moved the plans onto the new grid.", at: at, threadID: "t", threadTitle: "Work", isStillGoing: true)
            let look = ChannelSpeakerLook(message.speaker, in: book)
            let row = MessageRowView(message: message, look: look)
            let host = pageHost()
            host.addSubview(row)
            row.frame = NSRect(x: 0, y: 0, width: 640, height: row.fit(width: 640))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / host.bounds.width
            let pixel = try XCTUnwrap(rep.colorAt(x: Int((row.bubble.minX + 5) * scale), y: Int((row.bubble.maxY - 3) * scale))?.usingColorSpace(.sRGB))
            let ratio = Self.contrast(resolved(look.text(fadedTo: 0.55), in: .aqua), pixel)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(speaker) still-going contrast was \(ratio)")
        }
    }
}

extension ChannelsWindowTests {
    func testWordsYouStartedSayingStayWhereTheBoxPointedWhenAQuestionArrives() {
        let threads = [work("t", title: "Resume")]
        let transcripts = ["t": [said("e1", ask: "Tidy my resume", reply: "Done.", at: 0)]]
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false))
        view.select(inThread)
        view.threadPane.startSpeaking()

        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Resume", text: "Which font?", form: AnswerForm(parts: [AnswerForm.Part(key: "k", text: "Which font?", options: [], values: [], takesOwnWords: true)]))
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "t", title: "Resume"), "the box doesn't move while you talk")
        view.threadPane.spoke("Make the summary shorter")
        XCTAssertEqual(sent, [.send("Make the summary shorter", to: .thread(id: "t", title: "Resume"), shownIn: .of(steve))])
        XCTAssertEqual(view.threadPane.composer.target, .question(question), "and once it's sent, it goes on to the question")
    }

    func testWhatYouSayGoesAfterWhatYouTyped() {
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book())
        view.select(inThread)
        view.threadPane.composer.textView.string = "Make the summary"
        view.threadPane.startSpeaking()
        view.threadPane.spoke("shorter, and keep it to one page")
        XCTAssertEqual(sent, [.send("Make the summary shorter, and keep it to one page", to: .thread(id: "t", title: "Work"), shownIn: .of(steve))])
        XCTAssertEqual(view.threadPane.composer.textView.string, "")
    }

    func testWordsForAQuestionAnsweredMeanwhileWaitInTheBox() {
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which font?", form: AnswerForm(parts: [AnswerForm.Part(key: "k", text: "Which font?", options: [], values: [], takesOwnWords: true)]))
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id])))
        view.select(inThread)
        XCTAssertEqual(view.threadPane.composer.target, .question(question))
        view.threadPane.startSpeaking()
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        view.threadPane.spoke("Silkscreen")
        XCTAssertEqual(sent, [], "it was answered in T3 meanwhile, so the words don't go to the thread instead")
        XCTAssertEqual(view.threadPane.composer.textView.string, "Silkscreen")
    }

    func testReplyingToAReportWhoseThreadT3NoLongerListsStillHasABox() throws {
        let report = InboxEntry(id: "r", kind: .decision, text: "Merged. Say ship it.", threadID: "gone", threadTitle: "Work", at: at)
        let built = ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(reports: [report]))
        let view = view()
        view.show(built)
        let card = try XCTUnwrap(view.activityPage.allBoardRows.first)
        XCTAssertTrue(try XCTUnwrap(card.buttons.first { $0.accessibilityLabel() == "Reply" }).accessibilityPerformPress())
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "gone", title: "Work", report: "r"), "an archived thread still takes a reply to its report")
        XCTAssertFalse(view.threadPane.composer.isHidden)
    }

    func testTypeAnAnswerWorksInAThreadAnotherKittenStarted() throws {
        let between = AgentThread(id: "asked", title: "From Pepper", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let pepperThread = AgentThread(id: "p", title: "Plans", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: at, projectPath: "/k/pepper")
        let asked = Exchange(id: "x", asker: .agent(threadID: "p"), askedAt: at, ask: "Can you draft the budget email?", reply: "Before I send it, which tone?", repliedAt: at.addingTimeInterval(1))
        let question = AgentQuestion(id: "q", threadID: "asked", threadTitle: "From Pepper", text: "Which tone?", options: ["Formal"], form: AnswerForm(parts: [
            AnswerForm.Part(key: "tone", text: "Which tone?", options: ["Formal"], values: ["formal"], takesOwnWords: true),
        ]))
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        let built = ChannelBook.build(kittens: [steve, pepper], threads: [between, pepperThread], transcripts: ["asked": [asked], "p": []], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id], listed: ["q": "asked"]))
        view.show(built)
        let dialog = try openAnswerDialog(in: view)
        XCTAssertTrue(try XCTUnwrap(dialog.viewThreadButton).accessibilityPerformPress())
        XCTAssertEqual(view.selection, .thread("asked", in: .channel(.of(steve))))
        XCTAssertEqual(view.threadPane.composer.target, .question(question))
        view.threadPane.composer.send("Warm but brief")
        XCTAssertEqual(sent, [.answer(question, [["Warm but brief"]])])

        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [between, pepperThread], transcripts: ["asked": [asked], "p": []], isReading: false, unreadable: 0, cantReachT3: false))
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "asked", title: "From Pepper"), "once it's answered, the box replies in that thread, as Slack's does")
    }
}

extension ChannelsWindowTests {
    func testAskingAboutAReportDoesntAnswerAQuestionWaitingInItsThread() throws {
        let report = InboxEntry(id: "shipped", kind: .shipped, text: "The staging backup is ready.", threadID: "t", threadTitle: "Work", at: at)
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which account?", form: AnswerForm(parts: [AnswerForm.Part(key: "k", text: "Which account?", options: [], values: [], takesOwnWords: true)]))
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: at, projectPath: "/k/steve")
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [question], owners: ["q": steve.id], reports: [report])))
        let card = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.accessibilityLabel()?.contains(report.text) == true })
        XCTAssertTrue(try XCTUnwrap(card.buttons.first { $0.accessibilityLabel() == "Ask" }).accessibilityPerformPress())
        view.threadPane.composer.send("Where is the staging backup stored?")
        XCTAssertEqual(sent, [.send("Where is the staging backup stored?", to: .thread(id: "t", title: "Work", report: "shipped"), shownIn: .of(steve))])

        let decision = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        XCTAssertTrue(try XCTUnwrap(decision.secondaryButtons.first { $0.accessibilityLabel() == CatWords.answerInWords }).accessibilityPerformPress())
        XCTAssertEqual(view.threadPane.composer.target, .question(question), "Type an answer is how to answer it")
    }
}

extension ChannelsWindowTests {
    private func reportInAThreadBetweenKittens() -> (ChannelBook, InboxEntry) {
        let asked = AgentThread(id: "asked", title: "From Pepper", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        let plans = AgentThread(id: "p", title: "Plans", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: at, projectPath: "/k/pepper")
        let exchange = Exchange(id: "x", asker: .agent(threadID: "p"), askedAt: at, ask: "Can you draft the budget email?", reply: "Drafted. Ship it?", repliedAt: at.addingTimeInterval(1))
        let report = InboxEntry(id: "r", kind: .decision, text: "Drafted the budget email. Ship it?", threadID: "asked", threadTitle: "From Pepper", at: at)
        let book = ChannelBook.build(kittens: [steve, pepper], threads: [asked, plans], transcripts: ["asked": [exchange], "p": []], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(reports: [report]))
        return (book, report)
    }

    func testSayingAReplyToAReportGoesWhereTypingItWouldEvenInAThreadBetweenKittens() throws {
        let (book, report) = reportInAThreadBetweenKittens()
        let view = view()
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book)
        let card = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.accessibilityLabel()?.contains(report.text) == true })
        XCTAssertTrue(try XCTUnwrap(card.buttons.first { $0.accessibilityLabel() == "Reply" }).accessibilityPerformPress())
        XCTAssertEqual(view.threadPane.composer.target, .thread(id: "asked", title: "From Pepper", report: "r"))
        view.threadPane.startSpeaking()
        view.threadPane.spoke("Ship it")
        XCTAssertEqual(sent, [.send("Ship it", to: .thread(id: "asked", title: "From Pepper", report: "r"), shownIn: .of(steve))], "saying it counts as pressing Return")
        XCTAssertEqual(view.threadPane.composer.textView.string, "")
    }
}

extension ChannelsWindowTests {
    func testYourMessagesSitOnOpalsSelectedAndEveryKittenKeepsItsOwnColour() throws {
        let colours = ChannelSpeakerLook.palette + Demo.kittens.compactMap(ChannelSpeakerLook.color(of:))
        let kittens = colours.enumerated().map { Kitten(name: "K\($0.offset)", role: "", covers: "", folder: "/k/k\($0.offset)", color: $0.element) }
        let book = ChannelBook.build(kittens: kittens, threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let yours = ChannelSpeakerLook(.you, in: book)
        XCTAssertEqual(yours.bubble, Opal.selected)
        XCTAssertGreaterThanOrEqual(Opal.contrast(try XCTUnwrap(yours.words), Opal.selected), 4.5)
        for kitten in kittens {
            let look = ChannelSpeakerLook(.kitten(kitten.id), in: book)
            XCTAssertEqual(look.bubble, kitten.color, "\(kitten.name) keeps its colour")
            XCTAssertGreaterThan(Self.distance(look.bubble!, Opal.selected), 100, "\(kitten.name) against yours")
        }
    }

    func testTheCatsOwnWindowsAreOpalGlass() throws {
        let away = NSRect(x: -20_000, y: -20_000, width: 800, height: 600)
        let cat = NSRect(x: away.midX, y: away.minY, width: 64, height: 64)
        let bubble = BubbleController()
        bubble.anchor = { (cat, away) }
        let input = InputPanel()
        let kittens = KittenPanel()
        kittens.anchor = { (cat, away) }
        let pairing = PairingPanel()
        let pill = SayPill()
        defer { [bubble.hide, kittens.hide, pairing.hide, pill.hide].forEach { $0() } }
        let request = ApprovalRequest(id: "r", threadID: "t", threadTitle: "Work", kind: .command, summary: "npm test", createdAt: Date())
        bubble.show(.approval(request, position: 1, total: 1))
        kittens.show([KittenStatus(kitten: steve, state: .idle)])
        pairing.show(PhonePairingCard(address: "http://example.test", code: "123456"), centeredIn: away)
        pill.say("Purr", over: cat, in: away, seconds: nil)

        let windows: [(String, QuietPanel, NSPoint, UInt32)] = [
            ("bubble", bubble.panel, NSPoint(x: bubble.view.bounds.midX, y: 4), Opal.cardTop),
            ("Ask box", input.panel, NSPoint(x: input.boxFrame.minX + 6, y: input.boxFrame.midY), Opal.raised),
            ("kittens", kittens.panel, NSPoint(x: 4, y: kittens.frame.height / 2), Opal.raised),
            ("pairing", pairing.panel, NSPoint(x: 12, y: 12), Opal.raised),
            ("pill", pill.panel, NSPoint(x: 4, y: pill.panel.frame.height / 2), Opal.raised),
        ]
        for (window, panel, point, want) in windows {
            let root = try XCTUnwrap(panel.contentView)
            let picture = try XCTUnwrap(ChannelImages.bitmap(of: root, scale: 1))
            let got = try XCTUnwrap(picture.colorAt(x: Int(point.x), y: Int(point.y))?.usingColorSpace(.sRGB))
            let wanted = Ink.hex(want)
            let off = [got.redComponent - wanted.redComponent, got.greenComponent - wanted.greenComponent, got.blueComponent - wanted.blueComponent].map { abs($0) * 255 }
            XCTAssertLessThanOrEqual(off.max() ?? 0, 3, "\(window) drew \(got), not \(wanted)")
        }
        XCTAssertEqual(bubble.view.textView.textColor, MessagesInk.text, "what the bubble says")
    }

    private static func distance(_ a: UInt32, _ b: UInt32) -> Double {
        let channels = { (color: UInt32) in [16, 8, 0].map { Double((color >> UInt32($0)) & 0xff) } }
        return zip(channels(a), channels(b)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }
}

extension ChannelsWindowTests {
    private func drawn(_ row: MessageRowView, width: CGFloat = 640) throws -> (NSBitmapImageRep, CGFloat) {
        let host = QuietView(frame: NSRect(x: 0, y: 0, width: width, height: 120))
        host.appearance = NSAppearance(named: .aqua)
        host.addSubview(row)
        row.frame = NSRect(x: 0, y: 0, width: width, height: row.fit(width: width))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return (rep, CGFloat(rep.pixelsWide) / host.bounds.width)
    }

    private static func isVioletStandIn(_ color: NSColor) -> Bool {
        abs(color.redComponent - 0.54) < 0.1 && abs(color.greenComponent - 0.42) < 0.1 && abs(color.blueComponent - 1) < 0.1
    }

    func testYourPictureSitsBesideYoursWhereAKittensCatSitsBesideTheirs() throws {
        let book = book()
        let mine = ChannelMessage(exchangeID: "e", kind: .ask, speaker: .you, text: "Can you tidy the pricing page?", at: at, threadID: "t", threadTitle: "Work")
        MessagesInk.picture = DemoPicture.jpeg
        defer { MessagesInk.picture = nil }
        XCTAssertNil(ChannelSpeakerLook(.kitten(steve.id), in: book).picture, "a kitten keeps its cat")

        let row = MessageRowView(message: mine, look: ChannelSpeakerLook(.you, in: book))
        let (rep, scale) = try drawn(row)
        let col = ChannelRowView.column(in: 640)
        XCTAssertEqual(row.bubble.maxX, col.maxX, accuracy: 1, "your bubble reaches the column's right edge with no avatar beside it")
        let x = col.maxX - 4
        let y = row.bubble.midY
        let pixel = try XCTUnwrap(rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
        XCTAssertFalse(Self.isVioletStandIn(pixel), "no avatar picture sits on your side, was \(pixel)")
    }
}

extension ChannelsWindowTests {
    func testOlderPostsFromTheSameDayComeInWithoutMovingWhatYoureReading() throws {
        func work(_ id: String, at offset: TimeInterval) -> (AgentThread, [Exchange]) {
            let thread = AgentThread(id: id, title: "Work \(id)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(offset), projectPath: "/k/steve")
            return (thread, [Exchange(id: "e-\(id)", asker: .you, askedAt: at.addingTimeInterval(offset), ask: "Ask \(id)", reply: "Reply", repliedAt: at.addingTimeInterval(offset))])
        }
        let newer = (0..<30).map { work("n\($0)", at: TimeInterval($0) * 60) }
        let older = (0..<30).map { work("o\($0)", at: -TimeInterval($0 + 1) * 60) }
        func build(_ read: [(AgentThread, [Exchange])]) -> ChannelBook {
            ChannelBook.build(
                kittens: [steve, pepper], threads: (newer + older).map(\.0),
                transcripts: Dictionary(uniqueKeysWithValues: read.map { ($0.0.id, $0.1) }), isReading: false, unreadable: 0, cantReachT3: false
            )
        }
        let pane = ChannelPane(role: .place)
        pane.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        pane.show(.channel(.of(steve)), in: build(newer), isNewSelection: true)
        pane.layoutSubtreeIfNeeded()
        for _ in 0..<20 { pane.scrollOffset = 0 }
        let reading = try XCTUnwrap(pane.shownMessageRows.first { $0.superview != nil })
        let onScreen = reading.frame.minY - pane.scrollOffset

        pane.show(.channel(.of(steve)), in: build(newer + older), isNewSelection: false)
        let now = reading.frame.minY - pane.scrollOffset
        XCTAssertTrue(reading.superview != nil, "the same row is still there")
        XCTAssertEqual(now, onScreen, accuracy: 1, "where it was")
    }
}

extension ChannelsWindowTests {
    func testTypingInTheBoxNeverLoadsOlderPosts() throws {
        for height: CGFloat in [560, 800, 1000, 1200] {
            let threads = (0..<31).map { AgentThread(id: "t\($0)", title: "Work \($0)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve") }
            let said = Dictionary(uniqueKeysWithValues: (1..<31).map { ("t\($0)", [Exchange(id: "e\($0)", asker: .you, askedAt: at.addingTimeInterval(TimeInterval($0)), ask: "Ask \($0)", reply: "Reply", repliedAt: at.addingTimeInterval(TimeInterval($0)))]) })
            let cut = ChannelBook.build(kittens: [steve, pepper], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false)
            let view = view(height: height)
            var sent: [MessagesAction] = []
            view.onAction = { sent.append($0) }
            view.show(cut)
            view.select(.channel(.of(steve)))
            view.kittenPage.composer.textView.string = "Line one\nLine two\nLine three"
            view.kittenPage.composer.onResize?()
            XCTAssertFalse(sent.contains(.older(.of(steve))), "typing three lines in the box at height \(height) asked for older posts")
        }
    }
}

extension ChannelsWindowTests {
    func testOlderThreadsThatStartedAmongWhatYoureReadingDontPushItDown() throws {
        func work(_ id: String, asked: TimeInterval, updated: TimeInterval) -> (AgentThread, [Exchange]) {
            let thread = AgentThread(id: id, title: "Work \(id)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(updated), projectPath: "/k/steve")
            return (thread, [Exchange(id: "e-\(id)", asker: .you, askedAt: at.addingTimeInterval(asked), ask: "Ask \(id)", reply: "Reply", repliedAt: at.addingTimeInterval(updated))])
        }
        let day: TimeInterval = 86_400
        let newer = [work("long", asked: -2 * day, updated: 3_600)] + (0..<29).map { work("n\($0)", asked: TimeInterval($0) * 60, updated: TimeInterval($0) * 60) }
        let older = (0..<30).map { work("o\($0)", asked: -day + TimeInterval($0) * 60, updated: -day + TimeInterval($0) * 60) }
        func build(_ read: [(AgentThread, [Exchange])]) -> ChannelBook {
            ChannelBook.build(
                kittens: [steve, pepper], threads: (newer + older).map(\.0),
                transcripts: Dictionary(uniqueKeysWithValues: read.map { ($0.0.id, $0.1) }), isReading: false, unreadable: 0, cantReachT3: false
            )
        }
        let pane = ChannelPane(role: .place)
        pane.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        pane.show(.channel(.of(steve)), in: build(newer), isNewSelection: true)
        pane.layoutSubtreeIfNeeded()
        for _ in 0..<20 { pane.scrollOffset = 0 }
        let long = try XCTUnwrap(pane.shownMessageRows.first { $0.accessibilityLabel()?.contains("Ask long") == true })
        pane.scrollOffset = long.frame.minY
        let next = try XCTUnwrap(pane.shownMessageRows.first { $0.accessibilityLabel()?.contains("Ask n0") == true })
        let onScreen = next.frame.minY - pane.scrollOffset

        pane.show(.channel(.of(steve)), in: build(newer + older), isNewSelection: false)
        let now = next.frame.minY - pane.scrollOffset
        XCTAssertEqual(now, onScreen, accuracy: 1, "what you were reading stays where it was")
    }
}

extension ChannelsWindowTests {
    private func color(_ rep: NSBitmapImageRep, at point: NSPoint, in view: NSView) throws -> NSColor {
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        return try XCTUnwrap(rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.sRGB))
    }

    private func panel(of view: ChannelsView) -> NSRect {
        view.panel
    }

    private func isClose(_ color: NSColor, to hex: UInt32) -> Bool {
        let want = Ink.hex(hex).usingColorSpace(.sRGB)!
        return abs(color.redComponent - want.redComponent) < 0.02 && abs(color.greenComponent - want.greenComponent) < 0.02 && abs(color.blueComponent - want.blueComponent) < 0.02
    }

    func testTheSidebarSitsOnTheChromeAndThePlaceOnAPlainInsetPanel() throws {
        let view = view()
        view.show(book())
        view.select(.activity)
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(ChannelImages.bitmap(of: view, scale: 2))
        let panel = panel(of: view)
        XCTAssertEqual(view.activityPage.frame, panel, "the place fills the panel")

        XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: 110, y: view.bounds.height - 110), in: view), to: Opal.chrome), "the sidebar is flush on the chrome")
        XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: view.bounds.width - 3, y: view.bounds.midY), in: view), to: Opal.chrome), "with the chrome round the panel")
        XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: panel.midX, y: 3), in: view), to: Opal.chrome))
        XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: panel.minX + 1, y: panel.minY + 1), in: view), to: Opal.chrome), "the panel's corners are round")
        XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: panel.maxX - 30, y: panel.minY + ChannelHeader.height + 30), in: view), to: Opal.page), "the place is on the page")
        for up in [4, 16, 28, 48] {
            XCTAssertTrue(isClose(try color(rep, at: NSPoint(x: panel.midX, y: panel.maxY - CGFloat(up)), in: view), to: Opal.page), "its foot is plain page, \(up) points up, with nothing drawn across it")
        }
    }

    func testTheSidebarGrowsWithYourTextSize() throws {
        defer { MessagesInk.textSize = .standard }
        let view = view()
        view.show(book())
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()
        let standard = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve))).frame.height
        let featuredStandard = try XCTUnwrap(view.kittensPanel.kittenButton(for: .shades)).frame.height
        let line = TypeRole.body.line
        let featuredLines = TypeRole.name.line + TypeRole.caption.line
        MessagesInk.textSize = .larger
        view.restyle()
        view.layoutSubtreeIfNeeded()
        let larger = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve))).frame.height
        let featuredLarger = try XCTUnwrap(view.kittensPanel.kittenButton(for: .shades)).frame.height
        XCTAssertEqual(larger - standard, TypeRole.body.line - line, "a row grows as its name does")
        XCTAssertEqual(featuredLarger - featuredStandard, (TypeRole.name.line + TypeRole.caption.line) - featuredLines, "featured Shades row grows as both its lines do")
    }

    func testTheToolbarsActionsAreIconsThatSayWhatTheyDo() throws {
        let view = view()
        var muted = book()
        muted.waiting.notifications = [ChannelID.of(steve).settingsKey: ChannelNotifications(muted: true)]
        view.show(muted)
        let buttons = { self.subviews(of: view.kittenPage).compactMap { $0 as? QuietButton } + self.subviews(of: view.threadPane).compactMap { $0 as? QuietButton } }
        view.select(.channel(.of(steve)))
        let bell = try XCTUnwrap(buttons().first { $0.accessibilityLabel() == CatWords.muted })
        XCTAssertEqual(bell.leadingSymbol, "bell.slash", "struck through while it's muted")
        view.select(.channel(.of(pepper)))
        XCTAssertEqual(buttons().first { $0.accessibilityLabel() == CatWords.notifications }?.leadingSymbol, "bell")

        view.select(inThread)
        for name in ["Pin", CatWords.openInT3, CatWords.closeThread] {
            let button = try XCTUnwrap(buttons().first { $0.accessibilityLabel() == name }, name)
            XCTAssertNotNil(button.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }, name)
            XCTAssertEqual(button.toolTip, name)
        }
    }
}

extension ChannelsWindowTests {
    // Outside the repo: AppKit won't make a real window key during a test.
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private func keyWindow(showing view: ChannelsView) -> KeyWindow {
        let window = KeyWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    private func arrow(_ keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
        let key = String(Character(UnicodeScalar(keyCode == 126 ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!))
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode))
    }

    func testAMessageIsOneTabStopAndTheArrowKeysMoveBetweenMessages() throws {
        QuietFocus.fullKeyboardAccess = { true }
        defer { QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled } }
        let view = view()
        let window = keyWindow(showing: view)
        var copied: [String] = []
        view.onCopy = { copied.append($0) }
        view.show(book(exchanges: 3, text: "Reply"))
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(subviews(of: view.threadPane).compactMap { $0 as? NSScrollView }.first?.documentView)
        let stops = { self.subviews(of: list).filter(\.canBecomeKeyView) }
        XCTAssertTrue(list.canBecomeKeyView, "the messages are one stop for Tab, as a list is")
        XCTAssertFalse(subviews(of: list).contains { $0 is ChannelTextView && $0.canBecomeKeyView }, "and their words aren't stops of their own")

        XCTAssertTrue(window.makeFirstResponder(list))
        let messages = view.threadPane.shownMessageRows
        let newest = try XCTUnwrap(messages.last)
        XCTAssertFalse(stops().isEmpty, "Tab goes on into the message you're on")
        XCTAssertTrue(stops().allSatisfy { $0.isDescendant(of: newest) }, "the newest, and only its buttons")

        list.keyDown(with: try arrow(126, in: window))
        let above = messages[messages.count - 2]
        XCTAssertTrue(stops().allSatisfy { $0.isDescendant(of: above) } && !stops().isEmpty, "↑ moves to the message above")
        XCTAssertTrue(NSApp.sendAction(#selector(NSText.copy(_:)), to: list, from: nil))
        XCTAssertEqual(copied, [above.message.text ?? ""], "and ⌘C copies what it said")

        list.keyDown(with: try arrow(125, in: window))
        XCTAssertTrue(stops().allSatisfy { $0.isDescendant(of: newest) }, "↓ goes back")
    }

    func testTheBoxLightsOnlyWhileYouTypeInItAndItsAttachIsBesideTheMic() throws {
        let view = view()
        let window = keyWindow(showing: view)
        view.show(book())
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        let composer = view.threadPane.composer
        let words = try XCTUnwrap(composer.textView.enclosingScrollView).frame
        let field = composer.surface.frame
        let attach = try XCTUnwrap(subviews(of: composer).compactMap { $0 as? QuietButton }.first { $0.accessibilityLabel() == CatWords.attachRecent })
        XCTAssertTrue(field.contains(attach.frame), "Attach is in the card")
        XCTAssertGreaterThanOrEqual(attach.frame.minY, words.maxY, "controls sit on their own row under the words")
        XCTAssertEqual(attach.frame.midY, composer.mic.frame.midY, accuracy: 1, "on the same row as the mic")

        XCTAssertTrue(window.makeFirstResponder(composer.textView))
        XCTAssertFalse(composer.surface.isLit, "having the keyboard isn't enough, since a conversation's box always has it")
        composer.textView.insertText("If it wraps", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(composer.surface.isLit, "words in it and the keyboard are")
        window.makeFirstResponder(nil)
        XCTAssertFalse(composer.surface.isLit, "and it goes flat when you leave it")
        window.makeFirstResponder(composer.textView)
        XCTAssertTrue(composer.surface.isLit)
        composer.send("If it wraps, make the label shorter")
        XCTAssertFalse(composer.surface.isLit, "or once they're sent")
    }
}

extension ChannelsWindowTests {
    private func longThread(width: CGFloat = 820) -> ChannelsView {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: width, height: 620))
        let said = (1...6).map { "Paragraph \($0) says what changed on the pricing page, which plan moved where, why the button reads better now, and what the team decided to keep." }
        view.show(book(exchanges: 300, text: said.joined(separator: "\n\n")))
        view.select(inThread)
        view.layoutSubtreeIfNeeded()
        return view
    }

    func testALiveResizeLaysOutOnlyWhatsInSightAndEndsWhereAFreshLayoutWould() throws {
        let live = longThread()
        let pane = live.threadPane
        let outOfSight = try XCTUnwrap(pane.shownMessageRows.first { $0.superview != nil && $0.frame.maxY < pane.scrollOffset && !$0.isYours }, "a message above what you can see")
        let before = outOfSight.frame.height
        live.viewWillStartLiveResize()
        live.setFrameSize(NSSize(width: 1400, height: 620))
        live.layoutSubtreeIfNeeded()
        XCTAssertEqual(outOfSight.frame.height, before, "while resizing, a message out of sight isn't measured again")
        XCTAssertNotEqual(outOfSight.fit(width: pane.frame.width), before, "though at that width its words wrap differently")
        live.viewDidEndLiveResize()
        live.layoutSubtreeIfNeeded()
        let fresh = longThread(width: live.frame.width)
        let attached = { (view: ChannelsView) in view.threadPane.shownMessageRows.filter { $0.superview != nil }.map(\.frame) }
        XCTAssertFalse(attached(live).isEmpty)
        XCTAssertEqual(attached(live), attached(fresh), "once it ends, every row is where a fresh layout puts it")
        XCTAssertEqual(live.threadPane.scrollOffset, fresh.threadPane.scrollOffset, "still at the newest")
    }

    func testResizingKeepsTheMessageYoureReadingWhereItWas() throws {
        let view = longThread()
        let pane = view.threadPane
        pane.scrollOffset = pane.scrollOffset / 2
        view.layoutSubtreeIfNeeded()
        let reading = try XCTUnwrap(pane.shownMessageRows.first { $0.superview != nil && $0.frame.maxY > pane.scrollOffset }, "the message at the top of what you can see")
        let below = reading.frame.minY - pane.scrollOffset
        view.setFrameSize(NSSize(width: 980, height: 620))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(reading.frame.minY - pane.scrollOffset, below, accuracy: 1, "the same message stays at the same place in the pane as the words rewrap")
    }

    func testDraggingAnEdgeIsAResizeUntilYouLetGoAndDrawsQuicklyMeanwhile() throws {
        let view = longThread()
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        let rows = view.threadPane.shownMessageRows
        XCTAssertFalse(rows.isEmpty)
        let at = view.convert(NSPoint(x: view.panel.minX, y: 200), to: nil)
        let dragged = view.convert(NSPoint(x: view.panel.minX + 12, y: 200), to: nil)
        let edge = try XCTUnwrap(window.contentView?.hitTest(at) as? ResizeEdge, "the pointer meets the sidebar's edge")
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: dragged, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        edge.mouseDown(with: down)
        edge.mouseDragged(with: drag)
        XCTAssertTrue(view.threadPane.isResizing && view.pane.isResizing, "dragging the edge starts a resize")
        XCTAssertTrue(rows.allSatisfy(\.drawsQuickly), "and its messages draw quickly while it lasts")
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: dragged, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        edge.mouseUp(with: up)
        XCTAssertFalse(view.threadPane.isResizing || view.pane.isResizing, "letting go ends it")
        XCTAssertFalse(rows.contains(where: \.drawsQuickly), "and they draw in full once more")
    }
}
