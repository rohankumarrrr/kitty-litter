import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class MessageRowTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    // Outside the repo: AppKit won't make a real window key during a test.
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    override func setUp() async throws {
        QuietFocus.fullKeyboardAccess = { false }
    }

    override func tearDown() async throws {
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    private func row(_ speaker: Speaker, text: String = "Sure.", notes: Int = 0, reactions: [Reaction] = []) -> MessageRowView {
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        var message = ChannelMessage(exchangeID: "e", kind: speaker == .you ? .ask : .reply, speaker: speaker, text: text, at: at, threadID: "t", threadTitle: "Work")
        message.earlierNotes = notes
        message.reactions = reactions
        let row = MessageRowView(message: message, look: ChannelSpeakerLook(speaker, in: book))
        row.onReact = { _ in }
        row.onReply = {}
        row.onMarkUnread = {}
        row.onOpen = {}
        return row
    }

    private func drawn(_ row: MessageRowView, width: CGFloat) throws -> (still: NSBitmapImageRep, hovered: NSBitmapImageRep) {
        let height = row.fit(width: width)
        let host = QuietView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        host.appearance = NSAppearance(named: .aqua)
        host.addSubview(row)
        row.frame = host.bounds
        let still = try XCTUnwrap(ChannelImages.bitmap(of: host, scale: 2))
        row.hovering = true
        XCTAssertEqual(row.fit(width: width), height, "the same height while hovered")
        return (still, try XCTUnwrap(ChannelImages.bitmap(of: host, scale: 2)))
    }

    private func changed(from a: NSBitmapImageRep, to b: NSBitmapImageRep) -> NSRect? {
        var box: NSRect?
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide where pixel(a, x, y) != pixel(b, x, y) {
                box = (box ?? NSRect(x: x, y: y, width: 1, height: 1)).union(NSRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return box.map { NSRect(x: $0.minX / 2, y: $0.minY / 2, width: $0.width / 2, height: $0.height / 2) }
    }

    private func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> [UInt8] {
        let start = y * rep.bytesPerRow + x * rep.bitsPerPixel / 8
        return (0..<rep.samplesPerPixel).map { rep.bitmapData![start + $0] }
    }

    private func hasInk(_ rep: NSBitmapImageRep, in rect: NSRect) -> Bool {
        let pixels = NSRect(x: rect.minX * 2, y: rect.minY * 2, width: rect.width * 2, height: rect.height * 2).integral
        for y in Int(pixels.minY)..<min(Int(pixels.maxY), rep.pixelsHigh) {
            for x in Int(pixels.minX)..<min(Int(pixels.maxX), rep.pixelsWide) where pixel(rep, x, y).last != 0 {
                return true
            }
        }
        return false
    }

    func testTheToolbarFloatsOverTheRowWithoutMovingOrCoveringAnythingDrawn() throws {
        let cases: [(name: String, row: () -> MessageRowView, width: CGFloat)] = [
            ("a kitten's, in a channel", { self.row(.kitten(self.steve.id)) }, 640),
            ("yours, whose time is at the right", { self.row(.you) }, 640),
            ("a kitten's, in the narrowest thread pane", { self.row(.kitten(self.steve.id)) }, ChannelsView.threadWidths.lowerBound),
            ("a kitten's with earlier notes, too long for its line", { self.row(.kitten(self.steve.id), notes: 2) }, ChannelsView.threadWidths.lowerBound),
            ("yours, in the narrowest thread pane", { self.row(.you) }, ChannelsView.threadWidths.lowerBound),
            ("yours, also sent to a channel", {
                let row = self.row(.you)
                row.context = CatWords.repliedToThread("Rewrite the pricing copy so it sounds like a person wrote it")
                return row
            }, 640),
        ]
        for (name, make, width) in cases {
            let row = make()
            let (still, hovered) = try drawn(row, width: width)
            let toolbar = try XCTUnwrap(row.toolbar?.frame, "\(name): the toolbar shows")
            XCTAssertNotNil(changed(from: still, to: hovered), name)
            let overTheBubble = NSRect(x: toolbar.minX, y: toolbar.minY, width: toolbar.width, height: max(row.bubble.minY - toolbar.minY, 0))
            XCTAssertFalse(hasInk(still, in: overTheBubble), "\(name): nothing it covers over the bubble is drawn, such as the name or the time, at \(toolbar)")
            for words in row.subviews.compactMap({ $0 as? ChannelTextView }) {
                XCTAssertFalse(toolbar.intersects(words.frame), "\(name): never over the words, at \(toolbar)")
            }
        }
    }

    func testItsButtonsAreIconsThatSayWhatTheyDoAndWhatDoesntFitIsUnderMore() throws {
        let wide = row(.kitten(steve.id))
        _ = try drawn(wide, width: 640)
        let toolbar = try XCTUnwrap(wide.toolbar)
        let col = ChannelRowView.column(in: 640)
        XCTAssertEqual(toolbar.buttons.map { $0.accessibilityLabel() ?? "" }, ["Copy", CatWords.react, "Reply", CatWords.markUnread, CatWords.openInT3], "Copy first, then the message actions")
        for button in toolbar.buttons {
            XCTAssertFalse(button.isHidden)
            XCTAssertNotNil(button.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }, "\(button.accessibilityLabel() ?? "") draws a symbol this Mac has")
            XCTAssertEqual(button.toolTip, button.accessibilityLabel(), "and says its name when you hover it")
        }
        XCTAssertTrue(toolbar.more.isHidden, "nothing to fold when it all fits")
        XCTAssertGreaterThanOrEqual(toolbar.frame.minY, wide.bubble.maxY, "underneath the message, never above it")
        XCTAssertGreaterThanOrEqual(toolbar.frame.minX, col.minX)
        XCTAssertLessThanOrEqual(toolbar.frame.maxX, col.maxX)

        let narrow = row(.kitten(steve.id), notes: 2)
        _ = try drawn(narrow, width: 160)
        let folded = try XCTUnwrap(narrow.toolbar)
        XCTAssertFalse(folded.more.isHidden, "what doesn't fit is under More")
        XCTAssertEqual(folded.more.toolTip, "More")
        XCTAssertTrue(narrow.bounds.contains(folded.frame))
    }

    func testTabReachesTheToolbarOfTheMessageTheArrowKeysAreOnAndShowsIt() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let row = row(.kitten(steve.id))
        row.frame = NSRect(x: 0, y: 0, width: 640, height: row.fit(width: 640))
        window.contentView?.addSubview(row)
        row.hovering = false
        row.isCurrent = true
        let toolbar = try XCTUnwrap(row.toolbar, "there for Tab before any hover")
        let first = try XCTUnwrap(toolbar.buttons.first)
        XCTAssertTrue(first.canBecomeKeyView)
        let hidden = try XCTUnwrap(ChannelImages.png(of: row))

        XCTAssertTrue(window.makeFirstResponder(first))
        XCTAssertNotEqual(ChannelImages.png(of: row), hidden, "shown while one of its buttons has the keyboard")

        window.makeFirstResponder(nil)
        XCTAssertEqual(ChannelImages.png(of: row), hidden, "and gone once Tab moves on")

        row.isCurrent = false
        XCTAssertFalse(first.canBecomeKeyView, "a message the arrow keys aren't on keeps Tab out")
    }

    func testHoveringRevealsTheActionRowWithoutTintingTheWholeRow() throws {
        let row = row(.kitten(steve.id))
        let (still, hovered) = try drawn(row, width: 640)
        let side = NSPoint(x: 8, y: row.bounds.midY)
        XCTAssertFalse(hasInk(still, in: NSRect(origin: side, size: NSSize(width: 1, height: 1))), "nothing behind the margin at rest")
        XCTAssertFalse(hasInk(hovered, in: NSRect(origin: side, size: NSSize(width: 1, height: 1))), "hovering never tints the full row")
        let diff = try XCTUnwrap(changed(from: still, to: hovered))
        let toolbar = try XCTUnwrap(row.toolbar?.frame)
        XCTAssertTrue(diff.intersects(toolbar), "hovering reveals the action row below")
    }

    func testAKittensReplyIsBareProseAndYoursIsAQuietSelectedBubble() throws {
        let reply = row(.kitten(steve.id), text: "Moved the plans onto the new grid, and checked every width the site supports.")
        let (replyStill, _) = try drawn(reply, width: 640)
        XCTAssertNil(reply.light, "no lit edge on a kitten's reply")
        XCTAssertFalse(hasInk(replyStill, in: NSRect(x: reply.bubble.maxX - 3, y: reply.bubble.maxY - 3, width: 2, height: 2)), "no bubble fill behind bare kitten prose")

        let yours = row(.you, text: "Check every width the site supports.")
        let (yoursStill, _) = try drawn(yours, width: 640)
        let corner = try XCTUnwrap(yoursStill.colorAt(x: Int((yours.bubble.minX + 6) * 2), y: Int((yours.bubble.maxY - 3) * 2))?.usingColorSpace(.sRGB))
        XCTAssertLessThan(distance(hex(corner), Opal.selected), 12, "your bubble uses Opal's quiet selected fill")
    }

    func testEarlierNotesAreAWayToSeeThemInT3() throws {
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let row = row(.kitten(steve.id), notes: 2)
        var opened = 0
        row.onOpen = { opened += 1 }
        row.frame = NSRect(x: 0, y: 0, width: 640, height: row.fit(width: 640))
        window.contentView?.addSubview(row)
        XCTAssertTrue(row.accessibilityLabel()?.contains(CatWords.earlierNotes(2)) == true, "VoiceOver hears them")

        let notes = try XCTUnwrap(row.notesFrame)
        let point = row.convert(NSPoint(x: notes.midX, y: notes.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? row.mouseDown(with: event) : row.mouseUp(with: event)
        }
        XCTAssertEqual(opened, 1, "pressing them opens the thread in T3, the only place they are")
    }

    func testNewestFinishedReplyKeepsItsActionRowVisibleWhileEarlierAndStreamingDoNot() throws {
        let finished = row(.kitten(steve.id))
        finished.isNewestFinishedReply = true
        _ = finished.fit(width: 640)
        XCTAssertEqual(finished.toolbar?.isShowing, true, "the newest finished reply keeps its actions visible")

        let earlier = row(.kitten(steve.id))
        _ = earlier.fit(width: 640)
        XCTAssertNotEqual(earlier.toolbar?.isShowing, true, "earlier replies wait for hover or focus")

        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .running, model: "m", updatedAt: at, projectPath: steve.folder)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let streaming = ChannelMessage(exchangeID: "e", kind: .reply, speaker: .kitten(steve.id), text: "Working on it", at: at, threadID: "t", threadTitle: "Work", isStillGoing: true)
        let streamingRow = MessageRowView(message: streaming, look: ChannelSpeakerLook(.kitten(steve.id), in: book))
        streamingRow.onCopy = { _ in }
        streamingRow.isNewestFinishedReply = true
        _ = streamingRow.fit(width: 640)
        XCTAssertNotEqual(streamingRow.toolbar?.isShowing, true, "streaming replies reserve height without showing actions")
    }

    func testPressingAnImageTileOpensLightboxAndCloseOrEscapeDismissesIt() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = ChannelsView(frame: frame)
        window.contentView = view
        let thread = AgentThread(id: "t", title: "Mockup", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let exchange = Exchange(id: "e0", asker: .you, askedAt: at, ask: "Start", reply: "Ready.", repliedAt: at.addingTimeInterval(1))
        let file = ChannelFile(name: "screen.jpg", thumbnail: DemoPicture.jpeg)
        let sent = SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Check this", at: at.addingTimeInterval(2), threadID: "t", threadTitle: "Mockup", files: [file]), isReply: true)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t": [exchange]], isReading: false, unreadable: 0, cantReachT3: false, sent: [sent])
        view.show(book)
        view.select(.thread("t", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        let pane = view.threadPane
        let messageRow = try XCTUnwrap(pane.shownMessageRows.first { $0.message.id == "sent-1:ask" })
        let tile = try XCTUnwrap(messageRow.imageTiles.first, "attached image draws as an equal tile")
        XCTAssertEqual(tile.frame.width, ImageTileButton.side, accuracy: 1)
        XCTAssertEqual(tile.frame.height, ImageTileButton.side, accuracy: 1)
        XCTAssertLessThan(tile.frame.maxY, messageRow.bubble.minY, "your attached tile sits above your words")

        XCTAssertTrue(try Press.click(tile) === tile)
        let lightbox = try XCTUnwrap(pane.lightbox, "clicking the tile opens the lightbox")
        XCTAssertTrue(try Press.click(lightbox.closeButton) === lightbox.closeButton)
        XCTAssertNil(pane.lightbox, "clicking Close dismisses the lightbox")

        try Press.key(" ", keyCode: 49, on: tile)
        XCTAssertNotNil(pane.lightbox, "Space on the image tile opens the lightbox")
        pane.cancelOperation(nil)
        XCTAssertNil(pane.lightbox, "Escape dismisses the lightbox")

        XCTAssertTrue(try Press.click(tile) === tile)
        let reopened = try XCTUnwrap(pane.lightbox)
        let scrim = reopened.convert(NSPoint(x: 4, y: 4), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: scrim, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? reopened.mouseDown(with: event) : reopened.mouseUp(with: event)
        }
        XCTAssertNil(pane.lightbox, "clicking the scrim outside the image dismisses the lightbox")
    }

    func testConversationIntroShowsOnlyWhenOldestPageIsLoaded() throws {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = ChannelsView(frame: frame)
        window.contentView = view
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let short = [Exchange(id: "e0", asker: .you, askedAt: at, ask: "Hi", reply: "Hey", repliedAt: at.addingTimeInterval(1))]
        view.show(ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t": short], isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(view.pane.intro, "intro sits at the top when the oldest page is loaded")

        let many = (0..<80).map { index in
            Exchange(id: "e\(index)", asker: .you, askedAt: at.addingTimeInterval(Double(index) * 60), ask: "Ask \(index)", reply: "Reply \(index)", repliedAt: at.addingTimeInterval(Double(index) * 60 + 1))
        }
        let manyThreads = (0..<80).map { index in
            AgentThread(id: "t\(index)", title: "Work \(index)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at.addingTimeInterval(Double(index) * 60), projectPath: steve.folder)
        }
        let transcripts = Dictionary(uniqueKeysWithValues: zip(manyThreads, many).map { ($0.id, [$1]) })
        view.show(ChannelBook.build(kittens: [steve], threads: manyThreads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false))
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        XCTAssertNil(view.pane.intro, "no intro while older messages are still unloaded")
    }

    func testSpeakerHeaderShowsInMultiKittenPlacesAndHidesInSingleKittenThreads() throws {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = ChannelsView(frame: frame)
        window.contentView = view
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let said = Exchange(id: "e0", asker: .you, askedAt: at, ask: "Hi", reply: "Hey", repliedAt: at.addingTimeInterval(1))
        let cat = AgentThread(id: "c", title: "Talk", projectTitle: "Shades", status: .completed, model: "m", updatedAt: at, projectPath: KittenBoard.shades.folder)
        let catSaid = Exchange(id: "c0", asker: .you, askedAt: at, ask: nil, reply: "Meow", repliedAt: at.addingTimeInterval(1))
        let book = ChannelBook.build(kittens: [steve], threads: [thread, cat], transcripts: ["t": [said], "c": [catSaid]], isReading: false, unreadable: 0, cantReachT3: false, withShades: ["c"])
        view.show(book)

        view.select(.thread("t", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        let single = try XCTUnwrap(view.threadPane.shownMessageRows.first { $0.message.id == "e0:reply" })
        XCTAssertFalse(single.showsSpeaker, "single-kitten thread omits avatar and name over each reply")

        view.select(.channel(.shades))
        view.layoutSubtreeIfNeeded()
        let multi = try XCTUnwrap(view.pane.shownMessageRows.first { $0.message.id == "c0:reply" })
        XCTAssertTrue(multi.showsSpeaker, "multi-kitten place shows speaker avatar and name")
    }

    private func hex(_ color: NSColor) -> UInt32 {
        [color.redComponent, color.greenComponent, color.blueComponent].reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    private func distance(_ a: UInt32, _ b: UInt32) -> Double {
        [16, 8, 0].map { shift -> Double in
            let d = Double((a >> UInt32(shift)) & 0xff) - Double((b >> UInt32(shift)) & 0xff)
            return d * d
        }.reduce(0, +).squareRoot()
    }

    func testReactionsEndWithAWayToAddOneUnderTheMessage() throws {
        let row = row(.kitten(steve.id), reactions: [.thumbsUp, .check])
        _ = try drawn(row, width: 640)
        let chips = row.subviews.compactMap { $0 as? QuietButton }.filter { $0.frame.minY >= row.bubble.maxY }.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(chips.map { $0.accessibilityLabel() ?? "" }, ["👍", "✅", CatWords.react], "after the reactions, as in Slack")
        XCTAssertEqual(chips.last?.symbol, "face.smiling")
        XCTAssertEqual(chips.first?.frame.minX, row.bubble.minX, "from the bubble's side")
    }

    func testAMessagesWordsNeverSlowDownTheRestOfTheWindowOnceTheyreShownOrGone() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        let other = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        func frameChange() -> Double {
            (0..<8).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                for step in 0..<200 { other.setFrameSize(NSSize(width: 10 + step % 2, height: 10)) }
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 200
            }.min()!
        }
        let alone = frameChange()
        let kept = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(kept)
        let shown = (0..<300).map { ChannelTextBlock(NSAttributedString(string: "Message \($0), with a few words in it")) }
        shown.forEach {
            _ = $0.fit(width: 300)
            $0.show(in: kept)
        }
        autoreleasepool {
            let gone = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
            window.contentView?.addSubview(gone)
            for index in 0..<300 {
                let block = ChannelTextBlock(NSAttributedString(string: "Message \(index) in a place you left"))
                _ = block.fit(width: 300)
                block.show(in: gone)
            }
            gone.removeFromSuperview()
        }
        shown.prefix(100).forEach { $0.view.removeFromSuperview() }
        let after = frameChange()
        XCTAssertLessThan(after, alone * 3 + 200, "another view's frame change took \(Int(alone)) ns alone and \(Int(after)) ns with 600 messages' words shown, moved away or gone")
        kept.removeFromSuperview()
    }
}
