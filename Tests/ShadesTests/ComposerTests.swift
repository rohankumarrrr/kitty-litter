import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import XCTest

@MainActor
final class ComposerTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    private final class KeyWindow: ChannelsMainWindow {
        override var isKeyWindow: Bool { true }
    }

    override func tearDown() async throws {
        Motion.forced = nil
        MessagesInk.textSize = .standard
    }

    private func png(_ side: Int = 8) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func hostComposer(width: CGFloat = 960, height: CGFloat = 520) -> (KeyWindow, ChannelComposer) {
        let window = KeyWindow()
        let root = QuietView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let composer = ChannelComposer(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.addSubview(composer)
        window.contentView = root
        window.setContentSize(NSSize(width: width, height: height))
        composer.show(.newThread(steve))
        composer.frame = NSRect(x: 0, y: height - composer.height, width: width, height: composer.height)
        composer.layoutSubtreeIfNeeded()
        return (window, composer)
    }

    private func layout(_ composer: ChannelComposer, in window: NSWindow) {
        let height = composer.height
        let rootHeight = window.contentView?.bounds.height ?? height
        composer.frame = NSRect(x: 0, y: rootHeight - height, width: window.contentView?.bounds.width ?? composer.bounds.width, height: height)
        composer.layoutSubtreeIfNeeded()
    }

    func testAnatomyCenteredWidthTwoLineStartAndGrowthToCap() throws {
        let (window, composer) = hostComposer(width: 1100)
        XCTAssertEqual(composer.surface.frame.width, 768, accuracy: 1)
        XCTAssertEqual(composer.surface.frame.midX, composer.bounds.midX, accuracy: 1)
        XCTAssertEqual(composer.surface.frame.height, 111, accuracy: 2)
        XCTAssertEqual(composer.textView.accessibilityLabel(), "Message")
        XCTAssertEqual(composer.textView.placeholder, "Message Steve Pawsniak")
        XCTAssertNil(composer.noticeView.text)

        let scroll = try XCTUnwrap(composer.textView.enclosingScrollView)
        let startHeight = scroll.frame.height
        XCTAssertEqual(startHeight, ceil(TypeRole.said.line * 2), accuracy: 1)
        XCTAssertLessThanOrEqual(scroll.frame.maxY, composer.attachButton.frame.minY)
        XCTAssertEqual(composer.attachButton.frame.midY, composer.mic.frame.midY, accuracy: 1)
        XCTAssertEqual(composer.mic.frame.midY, composer.actionButton.frame.midY, accuracy: 1)

        composer.textView.string = Array(repeating: "Line of text", count: 14).joined(separator: "\n")
        layout(composer, in: window)
        let grownHeight = scroll.frame.height
        XCTAssertGreaterThan(grownHeight, startHeight)
        XCTAssertEqual(grownHeight, 160, accuracy: 1)
        XCTAssertLessThanOrEqual(scroll.frame.maxY, composer.attachButton.frame.minY)
    }

    func testOpalGlowRequiresFocusAndContentAndHonorsReduceMotion() throws {
        let (window, composer) = hostComposer()
        XCTAssertFalse(composer.surface.isLit)
        XCTAssertTrue(window.makeFirstResponder(composer.textView))
        XCTAssertFalse(composer.surface.isLit)

        composer.textView.insertText("Hello", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(composer.surface.isLit)

        composer.textView.string = ""
        composer.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertFalse(composer.surface.isLit)

        XCTAssertTrue(composer.attach([.bytes(Data("hi".utf8), name: "notes.txt")]))
        XCTAssertTrue(composer.surface.isLit)

        window.makeFirstResponder(nil)
        XCTAssertFalse(composer.surface.isLit)

        Motion.forced = true
        XCTAssertTrue(window.makeFirstResponder(composer.textView))
        XCTAssertTrue(composer.surface.isLit)
    }

    func testControlsRowHitTestingForAttachAlsoSendActionAndStop() throws {
        let (window, composer) = hostComposer()
        composer.show(.thread(id: "t", title: "Work"), alsoSendTo: "Also send to Steve", replyToName: "Steve")
        layout(composer, in: window)

        XCTAssertEqual(composer.textView.placeholder, "Reply to Steve")
        XCTAssertFalse(composer.actionButton.isArmed)
        XCTAssertEqual(composer.actionButton.alphaValue, 0.5, accuracy: 0.01)

        var attachCount = 0
        var sent: [(String, MessageTarget, [Drop], Bool)] = []
        var stopCount = 0
        composer.onAttach = { _ in attachCount += 1 }
        composer.onSend = { sent.append(($0, $1, $2, $3)) }
        composer.onStopWorking = { stopCount += 1 }

        try Press.click(composer.attachButton)
        XCTAssertEqual(attachCount, 1)

        try Press.click(composer.alsoSend)
        XCTAssertTrue(composer.alsoSends)

        composer.isWorking = true
        layout(composer, in: window)
        XCTAssertEqual(composer.actionButton.accessibilityLabel(), "Stop")
        XCTAssertTrue(composer.actionButton.isArmed)
        try Press.click(composer.actionButton)
        XCTAssertEqual(stopCount, 1)

        composer.followUpBehavior = .queue
        composer.textView.insertText("Check the tests", replacementRange: NSRange(location: 0, length: 0))
        layout(composer, in: window)
        XCTAssertEqual(composer.actionButton.accessibilityLabel(), "Queue message")
        XCTAssertTrue(composer.actionButton.isArmed)

        composer.isWorking = false
        layout(composer, in: window)
        XCTAssertEqual(composer.actionButton.accessibilityLabel(), "Send")
        try Press.click(composer.actionButton)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.0, "Check the tests")
    }

    func testAttachmentsTilesRemovalAndRefusedFilesDismissal() throws {
        let (window, composer) = hostComposer()
        let drops: [Drop] = [
            .bytes(png(), name: "shot.png"),
            .bytes(Data("hello".utf8), name: "spec.txt"),
            .bytes(Data("video-bytes".utf8), name: "clip.mp4"),
        ]
        XCTAssertTrue(composer.attach(drops))
        layout(composer, in: window)

        XCTAssertEqual(composer.attachmentStrip.tiles.count, 3)
        XCTAssertTrue(composer.attachmentStrip.tiles[0].isPicture)
        XCTAssertFalse(composer.attachmentStrip.tiles[0].isVideo)
        XCTAssertEqual(composer.attachmentStrip.tiles[0].frame.width, 80, accuracy: 1)
        XCTAssertFalse(composer.attachmentStrip.tiles[1].isPicture)
        XCTAssertEqual(composer.attachmentStrip.tiles[1].frame.width, 160, accuracy: 1)
        XCTAssertTrue(composer.attachmentStrip.tiles[2].isVideo)
        XCTAssertEqual(composer.attachmentStrip.tiles[0].remove.accessibilityLabel(), CatWords.remove("shot.png"))

        try Press.click(composer.attachmentStrip.tiles[0].remove)
        layout(composer, in: window)
        XCTAssertEqual(composer.attachments.map(\.name), ["spec.txt", "clip.mp4"])

        XCTAssertFalse(composer.attach([.bytes(Data(), name: "empty.txt")]))
        XCTAssertEqual(composer.refusedFiles.map(\.name), ["empty.txt"])

        let overflow = (0..<11).map { Drop.bytes(Data("x\($0)".utf8), name: "f\($0).txt") }
        XCTAssertTrue(composer.attach(overflow))
        layout(composer, in: window)
        XCTAssertEqual(composer.attachments.count, ChannelComposer.maxAttachments)
        XCTAssertEqual(composer.refusedFiles.count, 3)
        XCTAssertFalse(composer.refusedView.isHidden)

        try Press.click(composer.refusedView.dismiss)
        layout(composer, in: window)
        XCTAssertTrue(composer.refusedFiles.isEmpty)
        XCTAssertTrue(composer.refusedView.isHidden)
    }

    func testQuestionDrawerMultiPartChoicesNumberKeysAndNeverPreSelects() throws {
        let (window, composer) = hostComposer()
        let question = AgentQuestion(
            id: "q1",
            threadID: "t1",
            threadTitle: "Release",
            text: "Which branch?",
            form: AnswerForm(parts: [
                AnswerForm.Part(key: "branch", text: "Which branch?", options: ["Main", "Staging"], values: ["main", "staging"], takesOwnWords: false),
                AnswerForm.Part(key: "note", text: "Any release note?", options: ["Short", "Detailed"], values: ["short", "detailed"], takesOwnWords: true),
            ])
        )
        var submitted: [(AgentQuestion, [[String]])] = []
        var dismissed: [String] = []
        composer.onAnswerQuestion = { submitted.append(($0, $1)) }
        composer.onDismissQuestion = { dismissed.append($0) }

        composer.show(.question(question))
        composer.showQuestion(question, kittenName: "Steve", jacket: nil)
        layout(composer, in: window)

        XCTAssertEqual(composer.textView.placeholder, "Type your answer…")
        XCTAssertEqual(composer.questionDrawer.frame.maxY, composer.surface.frame.minY + QuestionDrawerView.tuck, accuracy: 1)
        XCTAssertEqual(composer.questionDrawer.frame.width, composer.surface.frame.width - QuestionDrawerView.sideInset * 2, accuracy: 1)
        XCTAssertFalse(composer.questionDrawer.advance.isArmed)
        XCTAssertTrue(composer.questionDrawer.choiceRows.allSatisfy { !$0.isChosen })

        _ = composer.textView(composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(submitted.isEmpty)

        XCTAssertTrue(window.makeFirstResponder(composer.textView))
        try Press.key("2", on: composer.textView)
        XCTAssertEqual(composer.questionDrawer.choiceRows.map(\.isChosen), [false, true])
        XCTAssertTrue(composer.questionDrawer.advance.isArmed)
        XCTAssertEqual(composer.questionDrawer.advance.accessibilityLabel(), "Next")

        try Press.click(composer.questionDrawer.advance)
        layout(composer, in: window)
        XCTAssertEqual(composer.questionDrawer.partIndex, 1)
        XCTAssertFalse(composer.questionDrawer.back.isHidden)
        XCTAssertEqual(composer.questionDrawer.advance.accessibilityLabel(), "Send answers")

        try Press.click(composer.questionDrawer.back)
        layout(composer, in: window)
        XCTAssertEqual(composer.questionDrawer.partIndex, 0)

        try Press.click(composer.questionDrawer.advance)
        layout(composer, in: window)
        composer.textView.insertText("Ship it quietly", replacementRange: NSRange(location: 0, length: 0))
        _ = composer.textView(composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(submitted.count, 1)
        XCTAssertEqual(submitted.first?.1, [["staging"], ["Ship it quietly"]])

        try Press.click(composer.questionDrawer.dismiss)
        layout(composer, in: window)
        XCTAssertEqual(dismissed, ["q1"])
        XCTAssertTrue(composer.questionDrawer.isHidden)
    }

    func testBackInAQuestionStaysBackWhateverT3SaysNext() throws {
        let (window, composer) = hostComposer()
        let parts = ["Which branch?", "Which day?", "Any note?"].map {
            AnswerForm.Part(key: $0, text: $0, options: ["One", "Two"], values: ["one", "two"], takesOwnWords: false)
        }
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Release", text: "Which branch?", form: AnswerForm(parts: parts))
        composer.show(.question(question))
        composer.showQuestion(question, kittenName: "Steve", jacket: nil, existingAnswers: [["one"]])
        layout(composer, in: window)
        XCTAssertEqual(composer.questionDrawer.partIndex, 1)

        try Press.click(composer.questionDrawer.back)
        composer.showQuestion(question, kittenName: "Steve", jacket: nil, existingAnswers: [["one"]])
        XCTAssertEqual(composer.questionDrawer.partIndex, 0, "an update with nothing new in it undid Back")
        XCTAssertTrue(composer.questionDrawer.pickNumberKey(2))
        composer.showQuestion(question, kittenName: "Steve", jacket: nil, existingAnswers: [["one"]])
        XCTAssertEqual(composer.questionDrawer.selections[0], ["two"], "nor does it undo what you picked instead")

        composer.showQuestion(question, kittenName: "Steve", jacket: nil, existingAnswers: [["one"], ["two"]])
        XCTAssertEqual(composer.questionDrawer.partIndex, 2, "a part answered in the thread still moves it on")
        XCTAssertEqual(composer.questionDrawer.selections[0], ["two"], "and leaves the answer you changed as you changed it")
        XCTAssertEqual(composer.questionDrawer.selections[1], ["two"])
    }

    func testQueueingSendNowRemoveFlushAndRestore() throws {
        let (window, composer) = hostComposer()
        var sent: [(String, Bool)] = []
        composer.onSend = { words, _, _, alt in sent.append((words, alt)) }
        composer.show(.thread(id: "t1", title: "Work"))
        composer.isWorking = true
        composer.followUpBehavior = .queue
        layout(composer, in: window)

        composer.send("First queued")
        composer.send("Second queued")
        composer.send("Third queued")
        layout(composer, in: window)

        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(composer.queuedMessages.count, 3)
        XCTAssertEqual(composer.queueView.rows.count, 3)

        try Press.click(composer.queueView.rows[1].remove)
        layout(composer, in: window)
        XCTAssertEqual(composer.queuedMessages.map(\.text), ["First queued", "Third queued"])

        try Press.click(composer.queueView.rows[0].sendNow)
        layout(composer, in: window)
        XCTAssertEqual(sent.map(\.0), ["First queued"])
        XCTAssertEqual(sent.map(\.1), [true])
        XCTAssertEqual(composer.queuedMessages.map(\.text), ["Third queued"])

        composer.send("Fourth queued")
        layout(composer, in: window)
        XCTAssertTrue(composer.flushQueuedMessages())
        XCTAssertEqual(sent.last?.0, "Third queued\nFourth queued")
        XCTAssertTrue(composer.queuedMessages.isEmpty)

        composer.restoreQueuedMessages([QueuedMessage(id: "r1", text: "Retry me", attachments: [], target: .thread(id: "t1", title: "Work"), alsoSent: false)], notice: "Couldn't send queued message.")
        layout(composer, in: window)
        XCTAssertEqual(composer.queuedMessages.map(\.text), ["Retry me"])
        XCTAssertEqual(composer.noticeView.text, "Couldn't send queued message.")
        XCTAssertTrue(composer.noticeView.isDestructive)
    }

    func testDictationReturnKeepsWordsAndSendWaitsForFinalWords() throws {
        let (window, composer) = hostComposer()
        var stopped = 0
        var stopAndSend = 0
        var sent: [String] = []
        composer.onStopListening = { stopped += 1 }
        composer.onStopDictationAndSend = { stopAndSend += 1 }
        composer.onSend = { words, _, _, _ in sent.append(words) }
        layout(composer, in: window)

        composer.mic.showListening(true)
        XCTAssertTrue(composer.mic.isLit)
        XCTAssertEqual(composer.mic.symbol, "stop.fill")

        composer.streamDictation("Draft by voice")
        XCTAssertEqual(composer.textView.string, "Draft by voice")

        _ = composer.textView(composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(stopped, 1)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(composer.textView.string, "Draft by voice")

        try Press.click(composer.actionButton)
        XCTAssertEqual(stopAndSend, 1)
        XCTAssertTrue(sent.isEmpty)

        composer.mic.showListening(false)
        composer.finishDictation(finalText: "Draft by voice finished")
        XCTAssertEqual(sent, ["Draft by voice finished"])
        XCTAssertFalse(composer.mic.isLit)
        XCTAssertFalse(composer.mic.isPulsing)
        XCTAssertEqual(composer.mic.symbol, "mic")
    }

    func testCommandReturnWhileTheMicIsOnSendsTheFinalWordsOnceTheOtherWay() throws {
        for setting in [FollowUpBehavior.steer, .queue] {
            let (window, composer) = hostComposer()
            var sent: [(words: String, alternate: Bool)] = []
            var stopAndSend = 0
            composer.onStopDictationAndSend = { stopAndSend += 1 }
            composer.onSend = { words, _, _, alternate in sent.append((words, alternate)) }
            composer.show(.thread(id: "t1", title: "Work"))
            composer.isWorking = true
            composer.followUpBehavior = setting
            layout(composer, in: window)

            composer.mic.showListening(true)
            composer.streamDictation("check the build")
            composer.textView.onCommandReturn?()
            XCTAssertEqual(stopAndSend, 1)
            composer.mic.showListening(false)
            composer.textView.onCommandReturn?()
            XCTAssertTrue(sent.isEmpty, "it waits for the final words, however often you press it")
            XCTAssertTrue(composer.queuedMessages.isEmpty)

            composer.finishDictation(finalText: "Check the build.")
            XCTAssertEqual(composer.textView.string, "")
            XCTAssertEqual(composer.queuedMessages.map(\.text), setting == .steer ? ["Check the build."] : [])
            XCTAssertEqual(sent.map(\.words), setting == .queue ? ["Check the build."] : [])
            XCTAssertEqual(sent.map(\.alternate), setting == .queue ? [true] : [])
        }
    }

    func testIMECompositionAndShiftReturnDoNotSend() throws {
        let (window, composer) = hostComposer()
        var sent: [String] = []
        composer.onSend = { words, _, _, _ in sent.append(words) }
        XCTAssertTrue(window.makeFirstResponder(composer.textView))

        composer.textView.setMarkedText("nihon", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(composer.textView.hasMarkedText())
        XCTAssertFalse(composer.textView(composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(sent.isEmpty)

        try Press.key("\r", keyCode: 36, modifiers: [.command], on: composer.textView)
        XCTAssertTrue(sent.isEmpty)

        composer.textView.unmarkText()
        XCTAssertFalse(InputPanel.returnSends([.shift]))
    }

    func testLinkBarCenteredWithComposerAndRequiresConfirmation() throws {
        let window = KeyWindow()
        let root = QuietView(frame: NSRect(x: 0, y: 0, width: 1100, height: 220))
        let linkBar = LinkBar(frame: NSRect(x: 0, y: 0, width: 1100, height: 120))
        root.addSubview(linkBar)
        window.contentView = root
        window.setContentSize(NSSize(width: 1100, height: 220))

        let url = try XCTUnwrap(URL(string: "https://example.com/docs/spec"))
        var opened: [URL] = []
        var cancelled = 0
        linkBar.onOpen = { opened.append($0) }
        linkBar.onCancel = { cancelled += 1 }
        linkBar.show(url)
        linkBar.frame.size.height = linkBar.height(for: 1100)
        linkBar.layoutSubtreeIfNeeded()

        let column = ChannelComposer.column(in: 1100)
        XCTAssertEqual(linkBar.open.frame.maxX, column.x + column.width - Opal.Space.medium, accuracy: 1)
        XCTAssertTrue(opened.isEmpty)

        try Press.click(linkBar.open)
        XCTAssertEqual(opened, [url])

        try Press.click(linkBar.cancel)
        XCTAssertEqual(cancelled, 1)
    }
}
