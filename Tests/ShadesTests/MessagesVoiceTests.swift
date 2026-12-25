import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class MessagesVoiceTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    private func controller(stage: FakeStage, voice: VoiceEngine) -> AppController {
        AppController(dependencies: AppDependencies(
            backend: FakeBackend(),
            context: FakeContext(log: stage.log),
            voice: voice,
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: Settings(),
            saveSettings: { _ in },
            kittens: { [] }
        ), stage: stage)
    }

    private func thread(_ id: String, kitten: Kitten) -> AgentThread {
        AgentThread(id: id, title: "Work", projectTitle: kitten.name, status: .completed, model: "m", updatedAt: at, projectPath: kitten.folder)
    }

    private func book(questions: [AgentQuestion] = []) -> ChannelBook {
        let exchange = Exchange(id: "e", asker: .you, askedAt: at, ask: "Choose a font", reply: "Ready", repliedAt: at)
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("t", kitten: steve), thread("p", kitten: pepper)],
            transcripts: ["t": [exchange], "p": []],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(questions: questions, owners: Dictionary(uniqueKeysWithValues: questions.map { ($0.id, steve.id) }))
        )
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews)
    }

    func testCancellingWhileItsStillWorkingOutWhatYouSaidLetsTheBoxGoAtOnce() async {
        let stage = FakeStage(log: Log())
        stage.isMessagesBoxTyping = true
        let voice = HeldVoice()
        let controller = controller(stage: stage, voice: voice)
        controller.talkDown()
        XCTAssertTrue(stage.messagesBoxHeld)

        let finishing = Task { await controller.talkUp() }
        while voice.pending == nil { await Task.yield() }
        controller.cancelListening()
        XCTAssertFalse(stage.messagesBoxHeld)

        voice.pending?.resume(returning: Transcript(raw: "never mind", cleaned: "Never mind.", audioSeconds: 1, latencySeconds: 0.1))
        await finishing.value
        XCTAssertEqual(stage.sentInMessages, [], "what you cancelled isn't sent when it's worked out")
        XCTAssertFalse(stage.log.all.contains("snapshot"), "and it doesn't turn into asking the cat")
    }

    func testEveryWayOfStoppingLetsTheBoxGo() async {
        for exit in ["cancel", "begin error", "end error", "empty", "focus lost", "closed"] {
            let stage = FakeStage(log: Log())
            stage.isMessagesBoxTyping = true
            let voice = FakeVoice()
            if exit == "begin error" { voice.beginError = URLError(.cannotConnectToHost) }
            if exit == "end error" { voice.endError = URLError(.cannotConnectToHost) }
            if exit == "empty" { voice.transcript = Transcript(raw: "", cleaned: "", audioSeconds: 1, latencySeconds: 0.1) }
            let controller = controller(stage: stage, voice: voice)
            controller.talkDown()
            switch exit {
            case "cancel": controller.cancelListening()
            case "begin error": break
            default:
                if exit == "focus lost" { stage.isMessagesBoxTyping = false }
                if exit == "closed" { controller.channelsClosed() }
                await controller.talkUp()
            }
            XCTAssertFalse(stage.messagesBoxHeld, exit)
            XCTAssertTrue(stage.sentInMessages.isEmpty, exit)
            XCTAssertFalse(stage.log.all.contains("snapshot"), exit)
        }
    }

    func testWhatYouSaidForOnePartOfAQuestionDoesntAnswerTheNext() throws {
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which month?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "month", text: "Which month?", options: ["January"], values: ["jan"], takesOwnWords: true),
            AnswerForm.Part(key: "currency", text: "Which currency?", options: ["USD"], values: ["usd"], takesOwnWords: true),
        ]))
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent: [MessagesAction] = []
        view.onAction = { sent.append($0) }
        view.show(book(questions: [question]))
        view.select(.thread("t", in: .channel(.of(steve))))
        view.threadPane.startSpeaking()

        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        let january = try XCTUnwrap(card.optionRows.first { $0.title == "January" })
        XCTAssertTrue(january.accessibilityPerformPress())
        XCTAssertTrue(card.submitButton.accessibilityPerformPress())
        view.threadPane.spoke("February")
        XCTAssertTrue(sent.isEmpty, "February was said for the month, not the currency")
        XCTAssertEqual(view.threadPane.composer.textView.string, "February")
    }

    func testABoxThatGoesAwayAfterYouStopTalkingLeavesNoGap() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        view.threadPane.startSpeaking()
        view.show(ChannelBook.build(kittens: [steve, pepper], threads: [thread("p", kitten: pepper)], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        XCTAssertNotNil(view.threadPane.composer.target, "held while you talk")

        view.threadPane.stopSpeaking()
        view.layoutSubtreeIfNeeded()
        XCTAssertNil(view.threadPane.composer.target, "a thread nothing is known of has nowhere to send")
        let scroll = try XCTUnwrap(view.threadPane.subviews.compactMap { $0 as? QuietScrollView }.first)
        XCTAssertEqual(scroll.frame.maxY, view.threadPane.bounds.height, accuracy: 1)
    }

    func testLiveDictationStreamsIntoMessagesAndFinishesOrSendsCleanly() async {
        let stage = FakeStage(log: Log())
        stage.isMessagesBoxTyping = true
        let voice = FakeVoice()
        voice.transcript = Transcript(raw: "check the build", cleaned: "Check the build.", audioSeconds: 1, latencySeconds: 0.1)
        let controller = controller(stage: stage, voice: voice)

        controller.micPressed(in: .messages)
        XCTAssertTrue(stage.messagesBoxHeld)
        controller.heardSoFar("check")
        controller.heardSoFar("check the build")
        XCTAssertEqual(stage.streamedInMessages, ["check", "check the build"])

        controller.finishDictationInMessages(send: false)
        await controller.voiceTask?.value
        XCTAssertEqual(stage.finishedDictationInMessages, ["Check the build."])
        XCTAssertTrue(stage.sentInMessages.isEmpty)
        XCTAssertFalse(stage.messagesBoxHeld)

        voice.transcript = Transcript(raw: "ship it now", cleaned: "Ship it now.", audioSeconds: 1, latencySeconds: 0.1)
        controller.micPressed(in: .messages)
        controller.heardSoFar("ship it")
        controller.finishDictationInMessages(send: true)
        await controller.voiceTask?.value
        XCTAssertEqual(stage.sentInMessages, ["Ship it now."])
        XCTAssertFalse(stage.messagesBoxHeld)
    }

    func testLiveDictationInChannelPaneNeverDuplicatesStreamedWordsAndRestoresOnCancel() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent: [String] = []
        view.onAction = { action in
            if case .send(let text, _, _, _, _, _) = action { sent.append(text) }
        }
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane

        pane.composer.textView.string = "Please check"
        pane.startSpeaking()
        pane.composer.mic.showListening(true)
        pane.streamDictation("the tests")
        XCTAssertEqual(pane.composer.textView.string, "Please check the tests")

        pane.composer.mic.showListening(false)
        pane.finishDictation("the tests now.")
        XCTAssertEqual(pane.composer.textView.string, "Please check the tests now.")
        XCTAssertTrue(sent.isEmpty)

        pane.startSpeaking()
        pane.composer.mic.showListening(true)
        pane.streamDictation("and ship it")
        XCTAssertEqual(pane.composer.textView.string, "Please check the tests now. and ship it")
        pane.composer.mic.showListening(false)
        pane.spoke("and ship it.")
        XCTAssertEqual(sent, ["Please check the tests now. and ship it."])

        pane.composer.textView.string = "Draft"
        pane.startSpeaking()
        pane.composer.mic.showListening(true)
        pane.streamDictation("accidental words")
        XCTAssertEqual(pane.composer.textView.string, "Draft accidental words")
        pane.composer.mic.showListening(false)
        pane.stopSpeaking()
        XCTAssertEqual(pane.composer.textView.string, "Draft")
    }

    private func typeAtTheEnd(_ words: String, in composer: ChannelComposer) {
        composer.textView.insertText(words, replacementRange: NSRange(location: (composer.textView.string as NSString).length, length: 0))
    }

    private func startListening(in pane: ChannelPane) {
        pane.startSpeaking()
        pane.composer.mic.showListening(true)
    }

    func testWhatYouTypeWhileTheMicIsOnStaysHoweverTheTakeEnds() throws {
        for ending in ["finished", "sent", "cancelled"] {
            let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
            var sent: [String] = []
            view.onAction = { if case .send(let text, _, _, _, _, _) = $0 { sent.append(text) } }
            view.show(book())
            view.select(.thread("t", in: .channel(.of(steve))))
            let pane = view.threadPane

            startListening(in: pane)
            pane.streamDictation("check the tests")
            typeAtTheEnd(", all of them", in: pane.composer)
            pane.streamDictation("check the tests again")
            XCTAssertEqual(pane.composer.textView.string, "check the tests again, all of them")
            pane.composer.mic.showListening(false)
            switch ending {
            case "finished":
                pane.finishDictation("Check the tests again")
                XCTAssertEqual(pane.composer.textView.string, "Check the tests again, all of them")
            case "sent":
                pane.spoke("Check the tests again")
                XCTAssertEqual(sent, ["Check the tests again, all of them"])
            default:
                pane.stopSpeaking()
                XCTAssertEqual(pane.composer.textView.string, ", all of them")
            }
        }
    }

    private func box(of page: ChannelSelection, in view: ChannelsView) -> any SpeechComposerTarget {
        if page.thread != nil { return view.threadPane }
        if page == .channel(.shades) { return view.shadesPage }
        return view.kittenPage
    }

    func testWhatYouSaidStaysInTheBoxWhenYouGoToAPageThatHidesIt() {
        let pages: [ChannelSelection] = [
            .channel(.shades), .channel(.of(steve)), .thread("t", in: .channel(.of(steve))), .activity, .threads,
        ]
        for page in pages.prefix(3) {
            for away in pages where away != page {
                for isWorkingOutTheWords in [false, true] {
                    let what = "\(page) to \(away), working out the words: \(isWorkingOutTheWords)"
                    let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
                    view.show(book())
                    view.select(page)
                    let target = box(of: page, in: view)
                    var isListening = true
                    view.onStopListening = {
                        isListening = false
                        target.stopSpeaking()
                        target.composer.mic.showListening(false)
                    }
                    target.composer.textView.string = "Please"
                    target.startSpeaking()
                    target.composer.mic.showListening(true)
                    target.streamDictation("check the build")
                    target.composer.textView.insertText(" today", replacementRange: NSRange(location: 22, length: 0))
                    if isWorkingOutTheWords { target.composer.mic.showListening(false) }

                    view.select(away)
                    if isListening { target.finishDictation("check the build") }
                    view.select(page)
                    XCTAssertEqual(target.composer.textView.string, "Please check the build today", what)
                }
            }
        }
    }

    func testClosingTheWindowMidwayKeepsWhatYouSaidInItsBox() {
        let messages = ChannelsWindow()
        let view = messages.view
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        messages.onClose = {
            pane.stopSpeaking()
            pane.composer.mic.showListening(false)
        }
        pane.composer.textView.string = "Please"
        startListening(in: pane)
        pane.streamDictation("check the build")
        messages.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(pane.composer.textView.string, "Please check the build")
    }

    func testWhatWasHeardStaysInTheBoxUnsentWhenTheTakeFails() async {
        let stage = FakeStage(log: Log())
        stage.isMessagesBoxTyping = true
        let voice = FakeVoice()
        voice.endError = URLError(.cannotConnectToHost)
        let controller = controller(stage: stage, voice: voice)
        controller.talkDown()
        await controller.talkUp()
        XCTAssertEqual(stage.keptInMessages, [""], "what was heard before it failed stays")

        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        view.onAction = { if case .send = $0 { XCTFail("a take that failed was sent") } }
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        startListening(in: pane)
        pane.streamDictation("check the build")
        pane.composer.mic.showListening(false)
        XCTAssertTrue(pane.composer.actionButton.accessibilityPerformPress())
        pane.keepDictation("")
        XCTAssertEqual(pane.composer.textView.string, "check the build")
    }

    func testATakeYouLeaveMidwayIsThereOnceInTheBoxItStartedIn() throws {
        for isBackBeforeItEnds in [false, true] {
            let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
            view.show(book())
            view.select(.thread("t", in: .channel(.of(steve))))
            let pane = view.threadPane
            pane.composer.textView.string = "Please"
            startListening(in: pane)
            pane.streamDictation("check the")

            view.select(.thread("p", in: .channel(.of(pepper))))
            XCTAssertEqual(pane.composer.textView.string, "", "another thread's box shows words said in the first")
            if isBackBeforeItEnds {
                view.select(.thread("t", in: .channel(.of(steve))))
                pane.streamDictation("check the build")
                XCTAssertEqual(pane.composer.textView.string, "Please check the build")
            }
            pane.finishDictation("check the build.")
            view.select(.thread("t", in: .channel(.of(steve))))
            XCTAssertEqual(pane.composer.textView.string, "Please check the build.")
        }
    }

    private func replace(_ words: String, with new: String, in composer: ChannelComposer) {
        composer.textView.insertText(new, replacementRange: (composer.textView.string as NSString).range(of: words))
    }

    func testChangingHeardWordsThenLeavingMidwayNeverDoublesThem() throws {
        let changes = [
            (name: "fixed", old: "bild", new: "build", box: "Please check the build", ends: "Please check the build and ship it."),
            (name: "cleared", old: "Please check the bild", new: "", box: "", ends: "and ship it."),
        ]
        for change in changes {
            for isBackBeforeItEnds in [false, true] {
                for sends in [false, true] {
                    let what = "\(change.name), back: \(isBackBeforeItEnds), sends: \(sends)"
                    let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
                    var sent: [String] = []
                    view.onAction = { if case .send(let text, _, _, _, _, _) = $0 { sent.append(text) } }
                    view.show(book())
                    view.select(.thread("t", in: .channel(.of(steve))))
                    let pane = view.threadPane
                    pane.composer.textView.string = "Please"
                    startListening(in: pane)
                    pane.streamDictation("check the bild")
                    replace(change.old, with: change.new, in: pane.composer)

                    view.select(.thread("p", in: .channel(.of(pepper))))
                    XCTAssertEqual(pane.composer.textView.string, "", what)
                    if isBackBeforeItEnds {
                        view.select(.thread("t", in: .channel(.of(steve))))
                        XCTAssertEqual(pane.composer.textView.string, change.box, what)
                    }
                    let final = "Check the bild and ship it."
                    if sends { pane.spoke(final) } else { pane.finishDictation(final) }
                    view.select(.thread("t", in: .channel(.of(steve))))
                    let isSent = sends && isBackBeforeItEnds
                    XCTAssertEqual(sent, isSent ? [change.ends] : [], what)
                    XCTAssertEqual(pane.composer.textView.string, isSent ? "" : change.ends, what)
                }
            }
        }
    }

    func testATakeThatAddsNothingToABoxYouClearedLeavesItClear() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        startListening(in: pane)
        pane.streamDictation("never mind that")
        replace("never mind that", with: "", in: pane.composer)
        view.select(.thread("p", in: .channel(.of(pepper))))
        pane.finishDictation("Never mind that.")
        XCTAssertNil(pane.drafts[.thread("t")])
        view.select(.thread("t", in: .channel(.of(steve))))
        XCTAssertEqual(pane.composer.textView.string, "")
    }

    func testCommandReturnWhileTalkingSendsTheFinalWordsOnceTheOtherWay() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent: [(words: String, alternate: Bool)] = []
        view.onAction = { if case .send(let text, _, _, _, _, let alternate) = $0 { sent.append((text, alternate)) } }
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        pane.composer.onStopDictationAndSend = {}
        startListening(in: pane)
        pane.streamDictation("check the build")
        pane.composer.textView.onCommandReturn?()
        XCTAssertTrue(sent.isEmpty, "it waits for the final words")
        pane.composer.mic.showListening(false)
        pane.spoke("Check the build.")
        XCTAssertEqual(sent.map(\.words), ["Check the build."])
        XCTAssertEqual(sent.map(\.alternate), [true])
    }

    func testSendingBeforeTheFinalWordsArriveSendsThemOnce() throws {
        for (stopped, words, alternate) in [("released", "Check the build.", false), ("released", "Check the build.", true), ("done", "Check the build.", false)] {
            let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
            var sent: [(words: String, alternate: Bool)] = []
            view.onAction = { if case .send(let text, _, _, _, _, let alternate) = $0 { sent.append((text, alternate)) } }
            view.show(book())
            view.select(.thread("t", in: .channel(.of(steve))))
            let pane = view.threadPane
            startListening(in: pane)
            pane.streamDictation("check the build")
            pane.composer.mic.showListening(false)
            if alternate {
                pane.composer.textView.onCommandReturn?()
            } else {
                XCTAssertTrue(pane.composer.textView(pane.composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
                XCTAssertTrue(pane.composer.actionButton.accessibilityPerformPress())
            }
            XCTAssertTrue(sent.isEmpty, "it waits for the final words")
            if stopped == "released" { pane.spoke(words) } else { pane.finishDictation(words) }
            XCTAssertEqual(sent.map(\.words), [words], stopped)
            XCTAssertEqual(sent.map(\.alternate), [alternate], stopped)
            XCTAssertEqual(pane.composer.textView.string, "", stopped)
            pane.composer.send("And the next one")
            XCTAssertEqual(sent.count, 2, "the box is free again")
        }
    }

    func testWordsWaitingToBeSentStayInTheBoxWhenTheFinalOnesNeverCome() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent = 0
        view.onAction = { if case .send = $0 { sent += 1 } }
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        startListening(in: pane)
        pane.streamDictation("check the build")
        pane.composer.mic.showListening(false)
        XCTAssertTrue(pane.composer.actionButton.accessibilityPerformPress())
        pane.stopSpeaking()
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(pane.composer.textView.string, "check the build")
        XCTAssertTrue(pane.composer.actionButton.accessibilityPerformPress())
        XCTAssertEqual(sent, 1)
    }

    func testATakeThatLeavesTheBoxEmptySendsNothing() throws {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent = 0
        view.onAction = { if case .send = $0 { sent += 1 } }
        view.show(book())
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        startListening(in: pane)
        pane.streamDictation("never mind that")
        replace("never mind that", with: "", in: pane.composer)
        pane.composer.mic.showListening(false)
        pane.spoke("Never mind that.")
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(pane.composer.textView.string, "")
    }

    func testTalkingWhileAQuestionTakesOnlyItsOptionsStillSendsToTheThread() throws {
        let form = AnswerForm(parts: [
            .init(key: "branch", text: "Which branch?", options: ["Main", "Staging"], values: ["main", "staging"], takesOwnWords: false),
        ])
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which branch?", form: form)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var sent: [String] = []
        view.onAction = { if case .send(let text, .thread("t", _, _), _, _, _, _) = $0 { sent.append(text) } }
        view.show(book(questions: [question]))
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane
        XCTAssertEqual(pane.composer.questionDrawer.question?.id, "q")

        startListening(in: pane)
        pane.streamDictation("check the build first")
        pane.composer.mic.showListening(false)
        pane.spoke("Check the build first.")
        XCTAssertEqual(sent, ["Check the build first."])
        XCTAssertEqual(pane.composer.textView.string, "")
    }

    func testTalkingToTheSecondPartOfAQuestionAnswersTheSecondPart() throws {
        let form = AnswerForm(parts: [
            .init(key: "where", text: "Which environment?", options: [], values: [], takesOwnWords: true),
            .init(key: "why", text: "Why?", options: [], values: [], takesOwnWords: true),
        ])
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which environment?", form: form)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var answered: [[[String]]] = []
        view.onAction = { if case .answer(_, let answers) = $0 { answered.append(answers) } }
        view.show(book(questions: [question]))
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane

        XCTAssertTrue(pane.composer.questionDrawer.answerCurrentPart(with: "Staging"))
        pane.startSpeaking()
        pane.spoke("The totals are wrong")
        XCTAssertEqual(answered, [[["Staging"], ["The totals are wrong"]]])
        XCTAssertEqual(pane.composer.textView.string, "")
    }

    func testWordsSaidToOnePartNeverAnswerThePartYouMovedToMeanwhile() throws {
        let form = AnswerForm(parts: [
            .init(key: "where", text: "Which environment?", options: [], values: [], takesOwnWords: true),
            .init(key: "why", text: "Why?", options: [], values: [], takesOwnWords: true),
        ])
        let question = AgentQuestion(id: "q", threadID: "t", threadTitle: "Work", text: "Which environment?", form: form)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        var answered: [[[String]]] = []
        view.onAction = { if case .answer(_, let answers) = $0 { answered.append(answers) } }
        view.show(book(questions: [question]))
        view.select(.thread("t", in: .channel(.of(steve))))
        let pane = view.threadPane

        pane.startSpeaking()
        XCTAssertTrue(pane.composer.questionDrawer.answerCurrentPart(with: "Staging"))
        pane.spoke("Production")
        XCTAssertEqual(answered, [])
        XCTAssertEqual(pane.composer.questionDrawer.partIndex, 1)
        XCTAssertEqual(pane.composer.textView.string, "Production", "it waits in the box for you to say where it goes")
    }
}

private final class HeldVoice: VoiceEngine {
    let partials = AsyncStream<String> { $0.finish() }
    let levels = AsyncStream<Float> { $0.finish() }
    var pending: CheckedContinuation<Transcript, Error>?

    func prepare() async throws {}
    func setVocabulary(_ words: [String]) {}
    func begin() throws {}
    func end() async throws -> Transcript {
        try await withCheckedThrowingContinuation { pending = $0 }
    }
    func cancel() {}
}
