import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class ActivityAndDecisionsTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Website", covers: "Your site", folder: "/k/steve", usesInbox: true)
    private let clawde = Kitten(name: "Clawde", role: "Code", covers: "Your apps", folder: "/k/clawde", usesInbox: true)
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private final class TestWindow: ChannelsPanel {
        override var isKeyWindow: Bool { true }
    }

    private func hostWindow(_ view: ChannelsView, size: NSSize = NSSize(width: 1120, height: 800)) -> ChannelsPanel {
        view.frame = NSRect(origin: .zero, size: size)
        let window = TestWindow()
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func sendKey(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        window.sendEvent(event)
    }

    func testInThreadDecisionCardStartsUnpickedAndReturnNeverConfirms() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: now, projectPath: "/k/steve")
        let approval = ApprovalRequest(id: "ap1", threadID: "t1", threadTitle: "Deploy site", kind: .command, summary: "npm run deploy --prod", createdAt: now.addingTimeInterval(-300))
        let book = ChannelBook.build(
            kittens: [steve, clawde],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Deploy the site.", reply: "Ready to run deploy.", repliedAt: now.addingTimeInterval(-300))]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [approval], owners: ["ap1": steve.id], listed: ["ap1": "t1"])
        )

        let view = ChannelsView()
        let window = hostWindow(view)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        XCTAssertTrue(card.pickedOptionIDs.isEmpty, "starts with NO row picked")
        XCTAssertFalse(card.submitButton.isArmed, "submit starts disabled")
        XCTAssertEqual(card.submitButton.accessibilityLabel(), DecisionCardView.chooseTitle)
        XCTAssertTrue(card.accessibilityLabel()?.contains("npm run deploy --prod") == true, "exact command shown whole")

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertEqual(actions, [], "Return never confirms with nothing picked")

        try sendKey("1", keyCode: 18, in: window)
        XCTAssertEqual(card.pickedOptionIDs, ["allow"], "number key 1 picks the first row when not typing")
        XCTAssertTrue(card.submitButton.isArmed)
        XCTAssertEqual(card.submitButton.accessibilityLabel(), "Allow once")

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertEqual(actions, [], "Return NEVER confirms even after a row is picked")
        XCTAssertFalse(card.isFolded)

        window.makeFirstResponder(view.threadPane.composer.textView)
        try sendKey("3", keyCode: 20, in: window)
        XCTAssertEqual(card.pickedOptionIDs, ["allow"], "number keys do not pick while typing in composer")

        window.makeFirstResponder(nil)
        try Press.click(card.submitButton)
        XCTAssertEqual(actions, [.approval(approval, .accept)], "only explicit click on button sends")
        XCTAssertTrue(card.isFolded, "folds into a single summary line once answered")
        XCTAssertEqual(card.answeredSummary, "Allowed once: Run a command")

        card.toggleExpandedWhenFolded()
        XCTAssertTrue(card.isExpandedWhenFolded, "folded summary expands to view the answered card read-only")
        XCTAssertTrue(card.optionRows.allSatisfy(\.isReadOnly))
    }

    private func aBook(about thread: AgentThread, _ waiting: Waiting) -> ChannelBook {
        ChannelBook.build(
            kittens: [steve, clawde],
            threads: [thread],
            transcripts: [thread.id: [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Fix it.", reply: "Fixed.", repliedAt: now.addingTimeInterval(-300))]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting
        )
    }

    func testAThreadOnlySaysWhatYouAnsweredOnceItWentAndNeverWhatWasPressedTooLate() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: "/k/steve")
        let entry = InboxEntry(id: "ask1", kind: .decision, text: "Merge it", threadID: "t1", threadTitle: "Deploy site", at: now, ask: AskRequest(ask: "Merge pull request #12.", review: "I'd allow it.", readFromWords: false))
        let book = { [unowned self] (entries: [InboxEntry], sending: Set<String>) in
            aBook(about: thread, Waiting(owners: ["ask1": steve.id], reports: entries, sendingAnswers: sending))
        }
        let view = ChannelsView()
        _ = hostWindow(view)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book([entry], []))
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        let pane = view.threadPane
        let press = { (index: Int) in
            let card = try XCTUnwrap(pane.shownDecisionCards.first { !$0.isFolded })
            card.toggleOption(at: index)
            card.confirmPicked()
        }
        let saidAnswers = { pane.shownDecisionCards.filter(\.isFolded).compactMap(\.answeredSummary) }

        view.show(book([entry], ["ask1"]))
        try press(1)
        XCTAssertEqual(actions, [], "it's already being answered from somewhere else")
        view.show(book([], []))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(saidAnswers(), [], "so the thread doesn't say you denied it")

        view.show(book([entry], []))
        view.layoutSubtreeIfNeeded()
        try press(0)
        XCTAssertEqual(actions, [.inbox(.allow(entry.shown))])
        view.show(book([entry], ["ask1"]))
        var failed = entry
        failed.answerFailedAt = now
        view.show(book([failed], []))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(pane.shownDecisionCards.map(\.isFolded), [false], "it never went, so it's there to press again")
        view.show(book([], []))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(saidAnswers(), [], "and what you pressed isn't what was answered elsewhere")

        view.show(book([entry], []))
        view.layoutSubtreeIfNeeded()
        try press(0)
        view.show(book([entry], ["ask1"]))
        view.show(book([], []))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(saidAnswers(), ["Allowed: Merge pull request #12."])

        view.show(book([entry], []))
        view.layoutSubtreeIfNeeded()
        try press(1)
        view.show(book([entry], ["ask1"]))
        view.show(aBook(about: thread, Waiting(owners: ["ask1": steve.id], stood: ["ask1": Waiting.Stood(threadID: "t1", button: .allow)])))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(saidAnswers(), ["“Allow” stands: Merge pull request #12."], "the thread heard Allow first, so it never says Denied")
    }

    func testAQuestionInSeveralPartsSaysEveryAnswerHoweverYouGaveThem() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: now, projectPath: "/k/steve")
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Deploy site", text: "Which font?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "font", text: "Which font?", options: ["Serif", "Sans"], values: ["s", "n"], takesOwnWords: false),
            AnswerForm.Part(key: "pages", text: "Which pages?", options: ["Home", "Pricing", "Blog"], values: ["h", "p", "b"], takesOwnWords: true, picksSeveral: true),
        ]))
        let book = { [unowned self] (questions: [AgentQuestion], sending: Set<String>) in
            ChannelBook.build(
                kittens: [steve],
                threads: [thread],
                transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Change the font.", reply: "Which one?", repliedAt: now.addingTimeInterval(-300))]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(questions: questions, owners: ["q1": steve.id], listed: ["q1": "t1"], sendingAnswers: sending)
            )
        }
        let finishes: [(name: String, answer: String, sent: [String], finish: (ChannelPane) throws -> Void)] = [
            ("on the card", "Home, Blog", ["h", "b"], { pane in
                let card = try XCTUnwrap(pane.shownDecisionCards.last { !$0.isFolded })
                card.toggleOption(at: 2)
                card.toggleOption(at: 0)
                card.confirmPicked()
            }),
            ("in your own words", "Only the blog", ["Only the blog"], { pane in
                XCTAssertTrue(pane.composer.questionDrawer.answerCurrentPart(with: "Only the blog"))
            }),
        ]
        for (name, answer, sent, finish) in finishes {
            let view = ChannelsView()
            let window = hostWindow(view)
            var actions: [MessagesAction] = []
            view.onAction = { actions.append($0) }
            view.show(book([question], []))
            view.select(.thread("t1", in: .channel(.of(steve))))
            view.layoutSubtreeIfNeeded()
            let pane = view.threadPane

            let card = try XCTUnwrap(pane.shownDecisionCards.first)
            card.toggleOption(at: 1)
            card.confirmPicked()
            XCTAssertEqual(actions, [], "there's another part")
            view.show(book([question], []))
            try finish(pane)
            XCTAssertEqual(actions, [.answer(question, [["n"], sent])])
            view.show(book([question], ["q1"]))
            view.show(book([], []))
            view.layoutSubtreeIfNeeded()

            let row = try XCTUnwrap(pane.shownDecisionCards.first(where: \.isFolded), "nothing says what you answered \(name)")
            XCTAssertEqual(row.answeredSummary, "Answered: Sans · \(answer)", name)
            row.toggleExpandedWhenFolded()
            let words = row.textBlocks.map(\.string).joined(separator: "\n")
            for part in ["Which font?", "Sans", "Which pages?", answer] { XCTAssertTrue(words.contains(part), "\(part) isn't in [\(words)]") }
            withExtendedLifetime(window) {}
        }
    }

    func testAQuestionInSeveralPartsAnsweredInTheDrawerSaysEveryAnswer() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: now, projectPath: "/k/steve")
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Deploy site", text: "Which font?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "font", text: "Which font?", options: ["Serif", "Sans"], values: ["s", "n"], takesOwnWords: true),
            AnswerForm.Part(key: "pages", text: "Which pages?", options: ["Home", "Pricing", "Blog"], values: ["h", "p", "b"], takesOwnWords: true, picksSeveral: true),
        ]))
        let book = { [unowned self] (questions: [AgentQuestion], sending: Set<String>) in
            ChannelBook.build(
                kittens: [steve],
                threads: [thread],
                transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Change the font.", reply: "Which one?", repliedAt: now.addingTimeInterval(-300))]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(questions: questions, owners: ["q1": steve.id], listed: ["q1": "t1"], sendingAnswers: sending)
            )
        }
        let paths: [(name: String, expectedSummary: String, expectedAnswers: [[String]], expectedWords: [String], answer: (ChannelsView, ChannelPane) throws -> Void)] = [
            ("picked in the drawer", "Answered: Sans · Home, Blog", [["n"], ["h", "b"]], ["Which font?", "Sans", "Which pages?", "Home, Blog"], { view, pane in
                let drawer = pane.composer.questionDrawer
                XCTAssertTrue(drawer.pickNumberKey(2))
                try Press.click(drawer.advance)
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(drawer.partIndex, 1)
                XCTAssertTrue(drawer.pickNumberKey(3))
                XCTAssertTrue(drawer.pickNumberKey(1))
                try Press.click(drawer.advance)
            }),
            ("typed in the drawer", "Answered: Mono · Only the blog", [["Mono"], ["Only the blog"]], ["Which font?", "Mono", "Which pages?", "Only the blog"], { _, pane in
                let drawer = pane.composer.questionDrawer
                XCTAssertTrue(drawer.answerCurrentPart(with: "Mono"))
                XCTAssertEqual(drawer.partIndex, 1)
                XCTAssertTrue(drawer.answerCurrentPart(with: "Only the blog"))
            }),
        ]
        for (name, expectedSummary, expectedAnswers, expectedWords, answer) in paths {
            let view = ChannelsView()
            let window = hostWindow(view)
            var actions: [MessagesAction] = []
            view.onAction = { actions.append($0) }
            view.show(book([question], []))
            view.select(.thread("t1", in: .channel(.of(steve))))
            view.layoutSubtreeIfNeeded()
            let pane = view.threadPane

            XCTAssertTrue(pane.parts.answers.isEmpty)
            try answer(view, pane)
            XCTAssertEqual(actions, [.answer(question, expectedAnswers)], name)
            view.show(book([question], ["q1"]))
            view.show(book([], []))
            view.layoutSubtreeIfNeeded()

            let row = try XCTUnwrap(pane.shownDecisionCards.first(where: \.isFolded), "nothing says what you answered \(name)")
            XCTAssertEqual(row.answeredSummary, expectedSummary, name)
            row.toggleExpandedWhenFolded()
            let words = row.textBlocks.map(\.string).joined(separator: "\n")
            for part in expectedWords { XCTAssertTrue(words.contains(part), "\(part) isn't in [\(words)]") }
            withExtendedLifetime(window) {}
        }
    }

    func testASinglePartQuestionAnsweredInTheDrawerOrComposerSaysYourAnswer() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: now, projectPath: "/k/steve")
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Deploy site", text: "Which font?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "font", text: "Which font?", options: ["Serif", "Sans"], values: ["s", "n"], takesOwnWords: true),
        ]))
        let book = { [unowned self] (questions: [AgentQuestion], sending: Set<String>) in
            ChannelBook.build(
                kittens: [steve],
                threads: [thread],
                transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Change the font.", reply: "Which one?", repliedAt: now.addingTimeInterval(-300))]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(questions: questions, owners: ["q1": steve.id], listed: ["q1": "t1"], sendingAnswers: sending)
            )
        }
        let paths: [(name: String, expectedSummary: String, expectedAnswers: [[String]], expectedWord: String, answer: (ChannelsView, ChannelPane) throws -> Void)] = [
            ("picked in the drawer", "Answered: Sans", [["n"]], "Sans", { _, pane in
                let drawer = pane.composer.questionDrawer
                XCTAssertTrue(drawer.pickNumberKey(2))
                try Press.click(drawer.advance)
            }),
            ("typed in the drawer", "Answered: Mono", [["Mono"]], "Mono", { _, pane in
                XCTAssertTrue(pane.composer.questionDrawer.answerCurrentPart(with: "Mono"))
            }),
            ("typed in the composer after dismissing the drawer", "Answered: Mono", [["Mono"]], "Mono", { view, pane in
                try Press.click(pane.composer.questionDrawer.dismiss)
                view.layoutSubtreeIfNeeded()
                XCTAssertTrue(pane.composer.questionDrawer.isHidden)
                pane.composer.textView.string = "Mono"
                XCTAssertTrue(pane.composer.textView(pane.composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            }),
        ]
        for (name, expectedSummary, expectedAnswers, expectedWord, answer) in paths {
            let view = ChannelsView()
            let window = hostWindow(view)
            var actions: [MessagesAction] = []
            view.onAction = { actions.append($0) }
            view.show(book([question], []))
            view.select(.thread("t1", in: .channel(.of(steve))))
            view.layoutSubtreeIfNeeded()
            let pane = view.threadPane

            try answer(view, pane)
            XCTAssertEqual(actions, [.answer(question, expectedAnswers)], name)
            XCTAssertEqual(pane.answeredDecisions["t1"]?.count, 1, name)
            view.show(book([question], ["q1"]))
            view.show(book([], []))
            view.layoutSubtreeIfNeeded()

            let folded = pane.shownDecisionCards.filter(\.isFolded)
            XCTAssertEqual(folded.count, 1, name)
            let row = try XCTUnwrap(folded.first, "nothing says what you answered \(name)")
            XCTAssertEqual(row.answeredSummary, expectedSummary, name)
            XCTAssertEqual(row.title, "Which font?", name)
            row.toggleExpandedWhenFolded()
            let words = row.textBlocks.map(\.string).joined(separator: "\n")
            XCTAssertTrue(words.contains(expectedWord), "\(expectedWord) isn't in [\(words)]")
            withExtendedLifetime(window) {}
        }
    }

    func testASinglePartQuestionAnsweredOnItsCardRecordsOnce() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: now, projectPath: "/k/steve")
        let singlePick = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Deploy site", text: "Which font?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "font", text: "Which font?", options: ["Serif", "Sans"], values: ["s", "n"], takesOwnWords: false),
        ]))
        let multiPick = AgentQuestion(id: "q2", threadID: "t1", threadTitle: "Deploy site", text: "Which pages?", form: AnswerForm(parts: [
            AnswerForm.Part(key: "pages", text: "Which pages?", options: ["Home", "Pricing", "Blog"], values: ["h", "p", "b"], takesOwnWords: false, picksSeveral: true),
        ]))
        let book = { [unowned self] (questions: [AgentQuestion], sending: Set<String>) in
            ChannelBook.build(
                kittens: [steve],
                threads: [thread],
                transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: now.addingTimeInterval(-600), ask: "Update site.", reply: "Which?", repliedAt: now.addingTimeInterval(-300))]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(questions: questions, owners: Dictionary(uniqueKeysWithValues: questions.map { ($0.id, steve.id) }), listed: Dictionary(uniqueKeysWithValues: questions.map { ($0.id, "t1") }), sendingAnswers: sending)
            )
        }
        let cases: [(name: String, question: AgentQuestion, expectedAnswers: [[String]], expectedSummary: String, pick: (DecisionCardView) -> Void)] = [
            ("single pick", singlePick, [["n"]], "Answered: Which font?", { card in
                card.toggleOption(at: 1)
                card.confirmPicked()
            }),
            ("multi pick", multiPick, [["h", "b"]], "Answered: Home, Blog", { card in
                card.toggleOption(at: 2)
                card.toggleOption(at: 0)
                card.confirmPicked()
            }),
        ]
        for (name, question, expectedAnswers, expectedSummary, pick) in cases {
            let view = ChannelsView()
            let window = hostWindow(view)
            var actions: [MessagesAction] = []
            view.onAction = { actions.append($0) }
            view.show(book([question], []))
            view.select(.thread("t1", in: .channel(.of(steve))))
            view.layoutSubtreeIfNeeded()
            let pane = view.threadPane

            let card = try XCTUnwrap(pane.shownDecisionCards.first)
            pick(card)
            XCTAssertEqual(actions, [.answer(question, expectedAnswers)], name)
            XCTAssertEqual(pane.answeredDecisions["t1"]?.count, 1, name)
            view.show(book([question], [question.id]))
            view.show(book([], []))
            view.layoutSubtreeIfNeeded()

            let folded = pane.shownDecisionCards.filter(\.isFolded)
            XCTAssertEqual(folded.count, 1, name)
            XCTAssertEqual(folded.first?.answeredSummary, expectedSummary, name)
            withExtendedLifetime(window) {}
        }
    }

    func testAnAnswerToOnePartIsNeverSaidWhenTheRestWasAnsweredSomewhereElse() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForAnswer, model: "m", updatedAt: now, projectPath: "/k/steve")
        let parts = ["Which font?", "Which page?"].map { AnswerForm.Part(key: $0, text: $0, options: ["One", "Two"], values: ["1", "2"], takesOwnWords: false) }
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Deploy site", text: "Which font?", form: AnswerForm(parts: parts))
        let book = { [unowned self] (questions: [AgentQuestion]) in
            ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": []], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: questions, owners: ["q1": steve.id], listed: ["q1": "t1"]))
        }
        let view = ChannelsView()
        let window = hostWindow(view)
        view.show(book([question]))
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        card.toggleOption(at: 0)
        card.confirmPicked()

        view.show(book([]))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.threadPane.shownDecisionCards.compactMap(\.answeredSummary), [], "that answer never went")
        withExtendedLifetime(window) {}
    }

    func testActivityCountsAndTimesOnlyWhatStillWaitsOnYou() throws {
        let ago = { [now] (hours: Double) in now.addingTimeInterval(-hours * 3_600) }
        let threads = ["done", "deploy"].map { id in
            AgentThread(id: id, title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: ago(5), projectPath: "/k/steve")
        }
        let said = ["done": [Exchange(id: "e1", asker: .you, askedAt: ago(6), ask: "Tidy it.", reply: "Tidied.", repliedAt: ago(5))]]
        let approval = ApprovalRequest(id: "ap1", threadID: "deploy", threadTitle: "Work", kind: .command, summary: "npm test", createdAt: ago(2))
        let shipped = InboxEntry(id: "s1", kind: .shipped, text: "Shipped it.", threadID: "deploy", threadTitle: "Work", at: ago(4))
        let page = ActivityPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        page.now = { [now] in now }
        let show = { [unowned self] (waiting: Waiting) in
            page.show(ChannelBook.build(kittens: [steve], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting, now: now))
        }

        show(Waiting(away: [.thread("done")]))
        XCTAssertNil(page.titleSummary, "a reply you missed isn't waiting on you")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["5h ago"])

        show(Waiting(owners: ["s1": steve.id], reports: [shipped], away: [.thread("deploy")]))
        XCTAssertNil(page.titleSummary, "nor is something that shipped")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["4h ago"])

        show(Waiting(approvals: [approval], owners: ["ap1": steve.id], away: [.thread("done"), .approval("ap1")]))
        XCTAssertEqual(page.titleSummary, "1 waiting")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["waiting 2h ago"], "since the approval came, not the reply above it")
    }

    func testTheTimeOnAnInProgressRowKeepsUpWhileYouCanSeeIt() throws {
        let started = now.addingTimeInterval(-3_600 - 300)
        let thread = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .running, model: "m", updatedAt: started, projectPath: "/k/steve", lastRunID: "r", activeRunID: "r")
        let run = RunWork(id: "r", startedAt: started, movedAt: started, latest: RunWork.Latest(kind: .command, since: started))
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: started, ask: "Tidy it.")]],
            runs: ["t1": [run]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            now: now
        )
        var clock = now
        let page = ActivityPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        page.now = { clock }
        page.show(book)
        XCTAssertEqual(page.progressRows.map(\.statusText), ["Running a command, 1 hour 5 minutes"])

        clock += 600
        page.refreshTimes()
        XCTAssertEqual(page.progressRows.map(\.statusText), ["Running a command, 1 hour 15 minutes"], "ten minutes later")

        page.isHidden = true
        let row = try XCTUnwrap(page.progressRows.first)
        clock += 600
        page.refreshTimes()
        XCTAssertTrue(page.progressRows.first === row, "nothing's drawn again while nobody can see it")

        page.isHidden = false
        page.show(book)
        XCTAssertEqual(page.progressRows.map(\.statusText), ["Running a command, 1 hour 25 minutes"])
    }

    func testActivityTimesAreRightAsSoonAsItUnhidesWithoutAnotherShow() throws {
        let started = now.addingTimeInterval(-3_600 - 300)
        let working = AgentThread(id: "t1", title: "Tidy", projectTitle: "Steve", status: .running, model: "m", updatedAt: started, projectPath: "/k/steve", lastRunID: "r", activeRunID: "r")
        let waitingThread = AgentThread(id: "t2", title: "Deploy", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: now.addingTimeInterval(-300), projectPath: "/k/steve")
        let run = RunWork(id: "r", startedAt: started, movedAt: started, latest: RunWork.Latest(kind: .command, since: started))
        let approval = ApprovalRequest(id: "ap1", threadID: "t2", threadTitle: "Deploy", kind: .command, summary: "npm test", createdAt: now.addingTimeInterval(-300))
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [working, waitingThread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: started, ask: "Tidy it.")], "t2": []],
            runs: ["t1": [run]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [approval], owners: ["ap1": steve.id], listed: ["ap1": "t2"]),
            now: now
        )
        var clock = now
        let view = ChannelsView()
        let window = hostWindow(view)
        let page = view.activityPage
        page.now = { clock }
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        let workingStatus = { page.progressRows.first { $0.thread.id == "t1" }?.statusText }
        XCTAssertEqual(workingStatus(), "Running a command, 1 hour 5 minutes")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["waiting 5m ago"])

        view.setCustomPage(NSView())
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        clock += 600
        page.refreshTimes()
        XCTAssertEqual(workingStatus(), "Running a command, 1 hour 5 minutes", "nothing changes while Settings covers it")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["waiting 5m ago"])

        view.setCustomPage(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(page.isHidden)
        XCTAssertEqual(workingStatus(), "Running a command, 1 hour 15 minutes")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["waiting 15m ago"])

        page.isHidden = true
        clock += 600
        page.isHidden = false
        XCTAssertEqual(workingStatus(), "Running a command, 1 hour 25 minutes")
        XCTAssertEqual(page.boardViews.map(\.waitingText), ["waiting 25m ago"])
        withExtendedLifetime(window) {}
    }

    func testNumberKeysOnlyTargetTheNewestWaitingDecisionCard() throws {
        let thread = AgentThread(id: "t1", title: "Deploy site", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: now, projectPath: "/k/steve")
        let first = ApprovalRequest(id: "ap1", threadID: "t1", threadTitle: "Deploy site", kind: .command, summary: "ls", createdAt: now.addingTimeInterval(-300))
        let second = ApprovalRequest(id: "ap2", threadID: "t1", threadTitle: "Deploy site", kind: .command, summary: "pwd", createdAt: now.addingTimeInterval(-60))
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": []],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [first, second], owners: ["ap1": steve.id, "ap2": steve.id], listed: ["ap1": "t1", "ap2": "t1"])
        )

        let view = ChannelsView()
        let window = hostWindow(view)
        view.show(book)
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        let cards = view.threadPane.shownDecisionCards
        XCTAssertEqual(cards.count, 2)
        try sendKey("1", keyCode: 18, in: window)
        XCTAssertTrue(cards[0].pickedOptionIDs.isEmpty, "older waiting card untouched")
        XCTAssertEqual(cards[1].pickedOptionIDs, ["allow"], "newest waiting card receives digit key")
    }

    func testActivityGroupsByKittenWrapsNarrowActionsAndSupportsIdeasAndProgressHooks() throws {
        let t1 = AgentThread(id: "t1", title: "Publish pricing page", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: now.addingTimeInterval(-1000), projectPath: "/k/steve")
        let t2 = AgentThread(id: "t2", title: "Driver check", projectTitle: "Clawde", status: .running, model: "m", updatedAt: now.addingTimeInterval(-120), projectPath: "/k/clawde")
        let approval = ApprovalRequest(id: "ap1", threadID: "t1", threadTitle: "Publish pricing page", kind: .command, summary: "npm run deploy", createdAt: now.addingTimeInterval(-1000))
        let question = AgentQuestion(id: "q1", threadID: "t2", threadTitle: "Driver check", text: "Which simulator?", options: ["iPhone 16", "iPad Air"])
        var change = ChangeRequest(file: ".claude/settings.json", replace: "{\"a\":1}", with: "{\"a\":2}", why: "Allow simulator")
        change.review = "Looks narrow."
        let changeEntry = InboxEntry(id: "ch1", kind: .decision, text: "Settings change", threadID: "t2", threadTitle: "Driver check", at: now.addingTimeInterval(-120), change: change)

        let book = ChannelBook.build(
            kittens: [steve, clawde],
            threads: [t1, t2],
            transcripts: ["t1": [], "t2": []],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(
                approvals: [approval],
                questions: [question],
                owners: ["ap1": steve.id, "q1": clawde.id, "ch1": clawde.id],
                listed: ["ap1": "t1", "q1": "t2"],
                reports: [changeEntry]
            ),
            now: now
        )

        let view = ChannelsView()
        let window = hostWindow(view, size: NSSize(width: 1120, height: 800))
        var stopped: [String] = []
        var carriedAll = false
        var ideaClicked = false
        view.activityPage.inProgressRowActions = { thread, _ in
            [ActivityRowAction(title: "Stop", style: .quiet) { stopped.append(thread.id) }]
        }
        view.activityPage.inProgressHeaderAction = { _ in
            ("Carry on all", { carriedAll = true })
        }
        view.activityPage.ideasProvider = { _ in
            [ActivityIdeaGroup(
                id: "idea-steve",
                name: "Steve Pawsniak",
                jacket: nil,
                subtitle: "1 found",
                items: [ActivityIdeaItem(
                    id: "i1",
                    title: "Compress hero image",
                    detail: "Saves 420 KB on mobile.",
                    actions: [ActivityRowAction(title: "Work on it", style: .outlined) { ideaClicked = true }]
                )]
            )]
        }

        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.activityPage.boardViews.prefix(2).map(\.kittenName), ["Steve Pawsniak", "Clawde"], "grouped by kitten in fixed order")
        XCTAssertEqual(view.activityPage.ideasCount, 1)
        XCTAssertEqual(view.strip.sectionButtons[.activity]?.badge, 3, "Ideas never count in the Needs you badge")

        let approvalRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "ap1" })
        XCTAssertTrue(approvalRow.alwaysShowsFullDetail, "approvals always show details whole")
        XCTAssertFalse(approvalRow.wrapsActions(for: 736))
        XCTAssertTrue(approvalRow.wrapsActions(for: 560), "actions wrap below under 640pt width")

        let questionRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "q1" })
        XCTAssertFalse(questionRow.isExpanded)
        questionRow.toggleExpanded()
        XCTAssertTrue(questionRow.isExpanded, "non-approval detail expands in place")

        let progressRow = try XCTUnwrap(view.activityPage.progressRows.first { $0.thread.id == "t2" })
        let stopButton = try XCTUnwrap(progressRow.actions.first { $0.accessibilityLabel() == "Stop" })
        stopButton.scrollToVisible(stopButton.bounds)
        try Press.click(stopButton)
        XCTAssertEqual(stopped, ["t2"])

        let ideaRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "i1" })
        let workOnIt = try XCTUnwrap(ideaRow.buttons.first { $0.accessibilityLabel() == "Work on it" })
        workOnIt.scrollToVisible(workOnIt.bounds)
        try Press.click(workOnIt)
        XCTAssertTrue(ideaClicked)

        let carryButton = try XCTUnwrap(allButtons(in: view.activityPage).first { $0.accessibilityLabel() == "Carry on all" })
        carryButton.scrollToVisible(carryButton.bounds)
        try Press.click(carryButton)
        XCTAssertTrue(carriedAll)

        let answerButton = try XCTUnwrap(questionRow.buttons.first { $0.accessibilityLabel() == "Answer" })
        answerButton.scrollToVisible(answerButton.bounds)
        try Press.click(answerButton)
        let dialog = try XCTUnwrap(view.answerDialog)
        XCTAssertEqual(dialog.card.frame.width, AnswerDialogView.maxWidth, accuracy: 1, "576pt answer dialog")

        try sendKey("\u{1b}", keyCode: 53, in: window)
        XCTAssertNil(view.answerDialog, "Escape dismisses answer dialog")
    }

    func testNoActivityActionButtonsOverlapEachOtherOrTextAtAnyTextSizeOrWidth() throws {
        defer { MessagesInk.textSize = .standard }

        let thread = AgentThread(id: "t1", title: "Release build", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: now, projectPath: "/k/steve")
        let approval = ApprovalRequest(id: "ap1", threadID: "t1", threadTitle: "Release build", kind: .command, summary: "npm run deploy --prod", createdAt: now.addingTimeInterval(-300))
        let question = AgentQuestion(id: "q1", threadID: "t1", threadTitle: "Release build", text: "Which environment should I target for the rollout?", options: ["Staging", "Prod"], moreCount: 0)
        let decision = InboxEntry(id: "d1", kind: .decision, text: "Ready to merge the release branch. Reply if you want any tweaks before tagging.", threadID: "t1", threadTitle: "Release build", at: now.addingTimeInterval(-120))
        let ask = InboxEntry(
            id: "a1",
            kind: .decision,
            text: "Merge pull request 42?",
            threadID: "t1",
            threadTitle: "Release build",
            at: now.addingTimeInterval(-90),
            ask: AskRequest(ask: "Merge pull request 42.", why: "All checks passed.", review: "Safe to merge.", readFromWords: true)
        )
        var change = ChangeRequest(file: "CLAUDE.md", replace: "old line", with: "new line", why: "Keep instructions current.")
        change.review = "Looks safe."
        let changeEntry = InboxEntry(id: "c1", kind: .decision, text: "Update kitten instructions.", threadID: "t1", threadTitle: "Release build", at: now.addingTimeInterval(-60), change: change)
        let book = ChannelBook.build(
            kittens: [steve, clawde],
            threads: [thread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(
                approvals: [approval],
                questions: [question],
                owners: ["ap1": steve.id, "q1": steve.id, "d1": steve.id, "a1": clawde.id, "c1": clawde.id],
                listed: ["ap1": "t1", "q1": "t1"],
                reports: [decision, ask, changeEntry]
            )
        )

        let sizes: [TextSize] = [.small, .standard, .large, .larger]
        let widths: [CGFloat] = [480, 620, 840, 1120]

        for textSize in sizes {
            MessagesInk.textSize = textSize
            for width in widths {
                let view = ChannelsView()
                let _ = hostWindow(view, size: NSSize(width: width, height: 820))
                view.show(book)
                view.select(.activity)
                view.layoutSubtreeIfNeeded()

                let rows = view.activityPage.allBoardRows
                XCTAssertEqual(rows.count, 5, "size=\(textSize) width=\(width)")

                for row in rows {
                    row.scrollToVisible(row.bounds)
                    view.layoutSubtreeIfNeeded()
                    let allButtons = row.buttons + (row.overflowButton.map { [$0] } ?? [])
                    for index in allButtons.indices {
                        let first = allButtons[index]
                        let firstName = first.accessibilityLabel() ?? ""
                        XCTAssertTrue(row.bounds.contains(first.frame), "button \(firstName) inside row bounds at size=\(textSize) width=\(width)")
                        XCTAssertFalse(first.frame.intersects(row.textTapRect), "button \(firstName) never overlaps text at size=\(textSize) width=\(width)")
                        for otherIndex in (index + 1)..<allButtons.count {
                            let second = allButtons[otherIndex]
                            let secondName = second.accessibilityLabel() ?? ""
                            XCTAssertFalse(first.frame.intersects(second.frame), "buttons \(firstName) and \(secondName) never overlap at size=\(textSize) width=\(width)")
                        }
                        let hit = try Press.hit(first)
                        XCTAssertTrue(hit === first, "hitTest on \(firstName) lands on button at size=\(textSize) width=\(width), got \(type(of: hit))")
                    }
                }
            }
        }

        MessagesInk.textSize = .larger
        let view = ChannelsView()
        let _ = hostWindow(view, size: NSSize(width: 620, height: 820))
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()

        let decisionRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "d1" })
        decisionRow.scrollToVisible(decisionRow.bounds)
        view.layoutSubtreeIfNeeded()
        let doneButton = try XCTUnwrap(decisionRow.buttons.first { $0.accessibilityLabel() == "Done" })
        let replyButton = try XCTUnwrap(decisionRow.buttons.first { $0.accessibilityLabel() == "Reply" })
        try Press.click(doneButton)
        XCTAssertEqual(actions, [.inbox(.done(book.card("d1")))])
        try Press.click(replyButton)
        XCTAssertEqual(view.selection, .thread("t1", in: .channel(.of(steve))))
    }

    private func allButtons(in view: NSView) -> [QuietButton] {
        var found: [QuietButton] = []
        if let button = view as? QuietButton { found.append(button) }
        for child in view.subviews { found.append(contentsOf: allButtons(in: child)) }
        return found
    }
}
