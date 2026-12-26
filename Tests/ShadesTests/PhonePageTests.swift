@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class PhonePageTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let noon = Date(timeIntervalSince1970: 1_000_000)

    private func thread(_ id: String, of kitten: Kitten, _ status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: "Work", projectTitle: kitten.name, status: status, model: "m", updatedAt: noon, projectPath: kitten.folder)
    }

    private func book(reply: String = "Fine.", waiting: Waiting = Waiting(), sent: [SentMessage] = [], reactions: [String: [Reaction]] = ["e1:reply": [.eyes]]) -> ChannelBook {
        ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve, .waitingForApproval), thread("p", of: pepper, .running)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: reply, repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting, sent: sent, reactions: reactions
        )
    }

    private var steveKey: String { PhonePlace.key(.channel(.of(steve))) }
    private var pepperKey: String { PhonePlace.key(.channel(.of(pepper))) }
    private var threadKey: String { PhonePlace.key(.thread("a", in: .channel(.of(steve)))) }

    private func view(_ key: String, in book: ChannelBook) -> PhoneView {
        PhoneView(PhonePlace(key, in: book), in: book, now: noon, newFrom: book.newFrom, t3: [.mac: "env 1", .server: "srv 1"])
    }

    private func json(_ value: some Encodable) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) ?? [:]
    }

    private func text(_ value: Any) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), as: UTF8.self)
    }

    private final class Mac {
        var book: ChannelBook
        var refusing = false
        var isOutOfReach = false
        var whatStood: String?
        var acts: [PhoneAsk] = []
        var searches: [String] = []
        var sends: [String] { acts.filter { $0.act == "send" }.map { "\($0.key ?? "") \($0.text ?? "")" } }

        init(_ book: ChannelBook) { self.book = book }
    }

    private func open(_ key: String, _ mac: Mac, patch: @escaping ([String: Any]) -> [String: Any] = { $0 }) -> PhoneScript {
        let phone = PhoneScript(at: key)
        phone.mac = serve(mac, patch: patch)
        phone.settle()
        return phone
    }

    private func serve(_ mac: Mac, patch: @escaping ([String: Any]) -> [String: Any] = { $0 }) -> (PhoneScript.Request) -> PhoneScript.Reply? {
        { [unowned self] request in
            if mac.refusing, request.path != "/pair" { return .status(401) }
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let shown = json(view(request.query["key"] ?? PhonePlace.home, in: mac.book)) as? [String: Any] ?? [:]
                return .stream(text(patch(shown)))
            case "/act":
                guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)) else { return .status(400) }
                mac.acts.append(ask)
                if mac.isOutOfReach { return .status(503) }
                if let stood = mac.whatStood { return .json(["stood": stood], status: 409) }
                guard let done = ask.action(in: mac.book, newTopic: { "topic-1" }) else { return .status(409) }
                return .json(done.opens.map { ["open": $0] } ?? [:])
            case "/search":
                let words = request.json["words"] as? String ?? ""
                mac.searches.append(words)
                return .json(json(PhoneFound(words, in: mac.book, now: noon)))
            default:
                return nil
            }
        }
    }

    private func row(_ id: String) -> String {
        "[...document.getElementById('rows').children].find((node) => node.dataset.id === '\(id)')"
    }

    func testThePlacesAreTheWindowsCatsAndIconsOnLitTilesAndSayWhatEachKittenIsDoing() throws {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let mac = Mac(book(waiting: Waiting(approvals: [command], owners: ["ap": steve.id])))
        let phone = open(PhonePlace.home, mac)
        let places = view(PhonePlace.home, in: mac.book).places.filter { $0.key != "activity" && $0.key != "threads" }
        let drawn = phone.read("""
            [...document.querySelectorAll('#rows .place')].map((place) => ({
              label: place.getAttribute('aria-label'), tile: place.children[0].className, light: place.children[0].style['--light'] || '',
              art: place.children[0].children[0].localName, src: place.children[0].children[0].getAttribute('src') || '' }))
            """) as? [[String: String]] ?? []
        XCTAssertEqual(drawn.map { $0["label"] }, ["Shades, \(CatWords.shadesSidebarSubtitle)", "Steve Pawsniak, Needs you, 1 waiting", "Pepper, Working"], "as VoiceOver says the window's sidebar")
        XCTAssertEqual(drawn.map { $0["art"] }, ["img", "img", "img"])
        XCTAssertEqual(drawn.map { $0["src"] }, places.map { "/cat/dark/\($0.cat ?? "").png" }, "each kitten the window's cat, with the outline it has on a dark page")
        XCTAssertEqual(drawn.map { $0["tile"] }, ["tile", "tile", "tile"])
        let jacket = { (kitten: Kitten) in Opal.hex(ChannelSpeakerLook.color(of: kitten)!) }
        XCTAssertEqual(drawn.map { $0["light"] }, ["", jacket(steve), jacket(pepper)], "each kitten in its own colour")
        let tabs = phone.read("""
            [...document.querySelectorAll('#tabs button[data-tab]')].map((tab) => ({
              tab: tab.dataset.tab, label: tab.getAttribute('aria-label'), current: tab.getAttribute('aria-current') || '' }))
            """) as? [[String: String]] ?? []
        XCTAssertEqual(tabs.map { $0["tab"] }, ["home", "threads", "activity"])
        XCTAssertEqual(tabs.map { $0["label"] }, ["Kittens", "Threads", "Activity, 1 waiting"])
        XCTAssertEqual(tabs.map { $0["current"] }, ["page", "", ""])
        XCTAssertEqual(phone.text("tabbadge"), "1")
        XCTAssertFalse(phone.isHidden("tabbadge"))
        XCTAssertEqual(phone.errors, [])
    }

    func testYourPictureIsDrawnFromWhatThePageWasSent() throws {
        MessagesInk.picture = DemoPicture.jpeg
        defer { MessagesInk.picture = nil }
        let earlier = noon.addingTimeInterval(-60)
        let mac = Mac(ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: earlier, ask: "How's it going?", reply: "Fine.", repliedAt: earlier),
                                Exchange(id: "e2", asker: .you, askedAt: noon, ask: "Thanks", reply: nil, repliedAt: nil)]],
            isReading: false, unreadable: 0, cantReachT3: false
        ))
        let phone = open(steveKey, mac)
        let sent = try XCTUnwrap(view(steveKey, in: mac.book).you)
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .msg > .said > img.you').length") as? Int, 0, "your message bubble stands alone without a picture beside it")
        XCTAssertEqual(phone.read("[...document.querySelectorAll('#rows .replybar img.you.small')].map((node) => node.getAttribute('src'))") as? [String], [sent], "and in the reply bar in place of your square")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .face').length") as? Int, 0)
        XCTAssertFalse(phone.requests.contains { $0.path.contains("picture") || $0.path.contains("you") }, "never from an address of its own")
    }

    func testTheErrorStripStaysInTheHeaderWhereVoiceOverReadsItAndIsNeverHidden() {
        let mac = Mac(book())
        var here = true
        let phone = PhoneScript(at: threadKey)
        let served = serve(mac)
        phone.mac = { here ? served($0) : .unreachable }
        phone.settle()
        let strip = "document.getElementById('banner')"
        XCTAssertEqual(phone.read("\(strip).closest('#top') === document.getElementById('top')") as? Bool, true, "at the top of what you see")
        XCTAssertEqual(phone.read("\(strip).getAttribute('role')") as? String, "status", "which VoiceOver reads out")
        XCTAssertEqual(phone.text("banner"), "", "always there, empty, so it reads what comes to say")
        XCTAssertFalse(phone.isHidden("banner"), "and never hidden, from the start")
        phone.run("window.dispatchEvent(Object.assign(new Event('popstate'), { state: { key: '\(steveKey)' } }))")
        phone.settle()
        XCTAssertEqual(phone.key, steveKey)
        XCTAssertFalse(phone.isHidden("banner"), "going somewhere leaves it where it is")
        here = false
        phone.end(phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.text("banner"), "Can't reach your Mac. The Kitty Litter has to be running, and your Mac awake.")
        XCTAssertFalse(phone.isHidden("banner"))
        here = true
        mac.refusing = true
        phone.advance(5)
        XCTAssertFalse(phone.isHidden("pair"), "pairing again")
        XCTAssertFalse(phone.isHidden("banner"), "and the strip isn't hidden with what pairing hides")
    }

    func testAQuestionCardAsksEachPartOnce() {
        let font = AnswerForm.Part(key: "font", text: "Which font?", options: ["Silkscreen", "System"], values: ["s", "y"], takesOwnWords: false)
        let pages = AnswerForm.Part(key: "pages", text: "Which pages?", options: ["Home", "Blog"], values: ["h", "b"], takesOwnWords: false, picksSeveral: true)
        let mac = Mac(book(waiting: Waiting(questions: [
            AgentQuestion(id: "two", threadID: "a", threadTitle: "Work", text: "Which font?", form: AnswerForm(parts: [font, pages])),
            AgentQuestion(id: "one", threadID: "a", threadTitle: "Work", text: "Which font?", form: AnswerForm(parts: [font])),
            AgentQuestion(id: "t3", threadID: "a", threadTitle: "Work", text: "Which font?", form: nil),
        ])))
        let phone = open("activity", mac)
        func asks(_ id: String) -> [String] {
            phone.read("[...\(row(id)).querySelectorAll('.text')].map((node) => node.textContent).filter((text) => text.includes('Which'))") as? [String] ?? []
        }
        XCTAssertEqual(asks("two"), ["1 of 2: Which font?", "2 of 2: Which pages?"])
        XCTAssertEqual(asks("one"), ["Which font?"])
        XCTAssertEqual(asks("t3"), ["Which font?"], "and one answered in T3 still says it")
    }

    func testEveryButtonOnACardCanBePressedAgainWhenYourMacDidntGetTheFirstPress() {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let font = AnswerForm.Part(key: "font", text: "Which font?", options: ["Silkscreen", "System"], values: ["s", "y"], takesOwnWords: false)
        let options = ["Now", "Later"].map { ChoiceRequest.Option(label: $0, does: "Ships \($0.lowercased()).") }
        let reports = [
            InboxEntry(id: "ask", kind: .decision, text: "Ask", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Merge PR 12.", why: "CI green.", review: "Safe.", readFromWords: false)),
            InboxEntry(id: "pick", kind: .decision, text: "Pick", threadID: "a", threadTitle: "Work", at: noon, choice: ChoiceRequest(choose: "When?", options: options, why: "It's ready.")),
        ]
        let mac = Mac(book(waiting: Waiting(
            approvals: [command],
            questions: [AgentQuestion(id: "font", threadID: "a", threadTitle: "Work", text: "Which font?", form: AnswerForm(parts: [font]))],
            owners: ["ap": steve.id, "ask": steve.id, "pick": steve.id],
            reports: reports
        )))
        mac.isOutOfReach = true
        let phone = open("activity", mac)
        for (id, labels) in [
            ("ap", ["Deny", "Allow", "Allow for this session", "Ignore"]),
            ("ask", ["Deny", "Allow", "Ignore"]),
            ("pick", ["Ignore"]),
            ("font", ["Silkscreen", "System"]),
        ] {
            let buttons = "[...\(row(id)).querySelectorAll('.buttons button')]"
            for label in labels {
                mac.acts.removeAll { $0.act != "seen" }
                phone.run("\(buttons).find((b) => b.textContent === '\(label)').onclick()")
                XCTAssertEqual(phone.read("\(buttons).find((b) => b.textContent === '\(label)').disabled") as? Bool, true, "\(label) can't be pressed twice while it's going")
                phone.settle()
                XCTAssertEqual(Set(mac.acts.filter { $0.act != "seen" }.map(\.id)), [id], "\(label) on \(id)")
                XCTAssertEqual(phone.read("\(buttons).some((b) => b.disabled)") as? Bool, false, "\(label) on \(id) can be pressed again")
            }
        }
        XCTAssertEqual(phone.errors, [])
    }

    func testAllowIsTheOnePrimaryOnAnApprovalsCardLitInItsKittensColour() {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let mac = Mac(book(waiting: Waiting(approvals: [command], owners: ["ap": steve.id])))
        let phone = open("activity", mac)
        XCTAssertEqual(phone.read("[...\(row("ap")).querySelectorAll('.buttons button')].map((b) => b.textContent + ':' + (b.className || 'quiet')).join(', ')") as? String,
                       "Deny:quiet, Allow:go, Allow for this session:session, Ignore:quiet, View thread:quiet")
        XCTAssertEqual(phone.read("\(row("ap")).querySelector('.tile').style['--light']") as? String, Opal.hex(ChannelSpeakerLook.color(of: steve)!))
        XCTAssertNil(phone.read("\(row("ap")).querySelector('.card').style['--light']") as? String, "Activity rows light only their kitten tile")
    }

    func testACardWhoseAnswerIsGoingTakesNoOtherAndComesBackSayingSoIfItNeverWent() {
        let options = [ChoiceRequest.Option(label: "Today", does: "Ships it now."), ChoiceRequest.Option(label: "Tomorrow", does: "Waits a day.")]
        let entries = [
            InboxEntry(id: "ask", kind: .decision, text: "Merge it", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Merge pull request #12.", review: "I'd allow it.", readFromWords: false)),
            InboxEntry(id: "pick", kind: .decision, text: "Pick", threadID: "a", threadTitle: "Work", at: noon, choice: ChoiceRequest(choose: "When?", options: options, why: "It's ready.")),
        ]
        let shown = { [unowned self] (entries: [InboxEntry], sending: Set<String>) in
            book(waiting: Waiting(owners: ["ask": steve.id, "pick": steve.id], reports: entries, sendingAnswers: sending))
        }
        let mac = Mac(shown(entries, []))
        for key in ["activity", threadKey] {
            mac.book = shown(entries, ["ask", "pick"])
            var phone = open(key, mac)
            for id in ["ask", "pick"] {
                let answers = "[...\(row(id)).querySelectorAll('.options input, .pair button, button.go')]"
                XCTAssertGreaterThan(phone.read("\(answers).length") as? Int ?? 0, 1, "\(id) on \(key)")
                XCTAssertEqual(phone.read("\(answers).every((b) => b.disabled)") as? Bool, true, "\(id) on \(key) takes no other answer")
                XCTAssertFalse(phone.read("\(row(id)).textContent") as? String ?? "" == "", id)
            }
            var failed = entries
            for index in failed.indices { failed[index].answerFailedAt = noon }
            mac.book = shown(failed, [])
            phone = open(key, mac)
            for id in ["ask", "pick"] {
                XCTAssertEqual(phone.read("[...\(row(id)).querySelectorAll('.options input, .pair button')].some((b) => b.disabled)") as? Bool, false, "\(id) on \(key) can be pressed again")
                XCTAssertTrue((phone.read("\(row(id)).textContent") as? String ?? "").contains(CatWords.answerDidntGo), "\(id) on \(key)")
            }
            XCTAssertEqual(phone.errors, [])
        }
        var once = entries
        once[0].answerFailedAt = noon
        var twice = once
        twice[0].answerFailedAt = noon.addingTimeInterval(5)
        XCTAssertNotEqual(
            view("activity", in: shown(once, [])).rows.first { $0.id == "ask" },
            view("activity", in: shown(twice, [])).rows.first { $0.id == "ask" },
            "each failure draws the card again, so one that was pressed is never left dead"
        )
    }

    private func waitingOnBoth(_ stood: [String: Waiting.Stood] = [:], showing cards: Set<String> = ["ask", "pick", "idea"], asking: String = "Merge pull request #12.") -> ChannelBook {
        let options = [ChoiceRequest.Option(label: "Today", does: "Ships it now."), ChoiceRequest.Option(label: "Tomorrow", does: "Waits a day.")]
        let entries = [
            InboxEntry(id: "ask", kind: .decision, text: "Merge it", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: asking, review: "I'd allow it.", readFromWords: false)),
            InboxEntry(id: "pick", kind: .decision, text: "Pick", threadID: "a", threadTitle: "Work", at: noon, choice: ChoiceRequest(choose: "When?", options: options, why: "It's ready.")),
        ].filter { cards.contains($0.id) }
        var waiting = Waiting(owners: ["ask": steve.id, "pick": steve.id, "idea": steve.id], reports: entries)
        waiting.stood = stood
        return book(waiting: waiting)
    }

    private func press(_ value: String, on id: String, _ phone: PhoneScript) {
        let card = "(view.rows.find((row) => row.id === '\(id)') || { id: '\(id)' })"
        phone.run("act(onCard(\(card), { act: '\(id == "pick" ? "choose" : id)', value: '\(value)' }))")
        phone.settle()
    }

    func testAButtonSendsWhatItsCardShowedAndACardThatChangedIsShownAsItIsNow() {
        let mac = Mac(waitingOnBoth())
        let phone = open("activity", mac)
        let first = mac.book.card("ask").proof
        mac.book = waitingOnBoth(asking: "Close pull request #12.")
        phone.tap("#rows .card.ask button", "Allow")
        phone.settle()
        XCTAssertEqual(mac.acts.map(\.act), ["ask"])
        XCTAssertEqual(mac.acts.last?.shown, first)
        XCTAssertNil(mac.acts.last?.action(in: mac.book, newTopic: { "x" }), "your Mac takes nothing from it")
        XCTAssertEqual(phone.text("banner"), CatWords.changedSince)
        XCTAssertTrue((phone.read("\(row("ask")).textContent") as? String ?? "").contains("Close pull request #12."), "it shows what it asks now")

        phone.tap("#rows .card.ask button", "Allow")
        phone.settle()
        XCTAssertEqual(mac.acts.last?.shown, mac.book.card("ask").proof)
        XCTAssertEqual(mac.acts.last?.action(in: mac.book, newTopic: { "x" })?.action, .inbox(.allow(mac.book.card("ask"))))
        XCTAssertEqual(phone.errors, [])
    }

    func testAPressAfterAnAnswerThatStandsSaysWhichOneStandsWhetherYourMacIsAwakeOrAsleep() {
        for (id, pressed, stood, label) in [("ask", "decline", PressedButton.allow, "Allow"), ("ask", "accept", .deny, "Deny"), ("idea", "no", .doIt, "Do it")] {
            let asleep = Mac(waitingOnBoth())
            asleep.whatStood = stood.value
            var phone = open("activity", asleep)
            press(pressed, on: id, phone)
            XCTAssertEqual(phone.text("banner"), "The thread had already heard “\(label)” from you, so that one stands.", "from the hub")
            XCTAssertEqual(phone.text("banner"), CatWords.stood(stood), "in the same words as your Mac")
            XCTAssertEqual(phone.errors, [])

            guard id == "ask" else { continue }
            let awake = Mac(waitingOnBoth())
            phone = open("activity", awake)
            press(pressed, on: id, phone)
            XCTAssertEqual(phone.text("banner"), "", "your Mac is still sending it")
            awake.book = waitingOnBoth([id: Waiting.Stood(threadID: "a", button: stood)], showing: ["pick"])
            phone.send(text(json(view(phone.key, in: awake.book))), on: phone.streams[0])
            phone.settle()
            XCTAssertEqual(phone.text("banner"), CatWords.stood(stood), "from your Mac")
            XCTAssertEqual(phone.errors, [])
        }
    }

    func testAChoiceThatStandsIsNamedAsItsCardNamedItAndAnUnknownAnswerIsNeverGuessedAt() {
        for (stood, said) in [("1", "The thread had already heard “Tomorrow” from you, so that one stands."), ("", CatWords.stood(nil)), ("7", CatWords.stood(nil))] {
            let mac = Mac(waitingOnBoth())
            mac.whatStood = stood
            let phone = open("activity", mac)
            press("0", on: "pick", phone)
            XCTAssertEqual(phone.text("banner"), said)
        }
    }

    func testAnAnswerThatStandsIsSaidOnlyOnThePhoneThatPressedAndOnlyOnce() {
        let stood = ["ask": Waiting.Stood(threadID: "a", button: .allow)]
        let mac = Mac(waitingOnBoth())
        let phone = open("activity", mac)
        mac.book = waitingOnBoth(stood, showing: ["pick"])
        phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.text("banner"), "", "you pressed it on your Mac, which said so")

        mac.book = waitingOnBoth()
        phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
        phone.settle()
        press("decline", on: "ask", phone)
        for shown in [stood, stood] {
            mac.book = waitingOnBoth(shown, showing: ["pick"])
            phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
            phone.settle()
        }
        XCTAssertEqual(phone.text("banner"), CatWords.stood(.allow))
        press("0", on: "pick", phone)
        XCTAssertEqual(phone.text("banner"), "", "it goes once you press something else")
        phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.text("banner"), "")
    }

    func testThePhoneHearsWhichButtonStoodAndNeverItsWords() throws {
        let choice = ChoiceRequest(choose: "When?", options: [.init(label: "Today", does: "Now."), .init(label: "Tomorrow", does: "Later.")], why: "It's ready.")
        let tomorrow = try XCTUnwrap(PressedButton(in: Prompts.choiceAnswered(choice, option: 1), on: choice))
        XCTAssertEqual(view("activity", in: waitingOnBoth(["pick": Waiting.Stood(threadID: "a", button: tomorrow)], showing: [])).stood, ["pick": "1"])
        XCTAssertNil(view("activity", in: waitingOnBoth()).stood)
        let hidden = ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waitingOnBoth(["pick": Waiting.Stood(threadID: "a", button: tomorrow)], showing: []).waiting, catsWork: ["a"]
        )
        XCTAssertNil(view("activity", in: hidden).stood, "nothing about a thread that stays on your Mac")
    }

    func testAKittensMessageIsBareProseAndYoursIsFilled() {
        let going = SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "c", kind: .reply, speaker: .cat, text: "Hi.", at: noon, threadID: "", threadTitle: "", isStillGoing: true))
        let mac = Mac(book(sent: [going]))
        let phone = open(steveKey, mac)
        let yours = view(steveKey, in: mac.book).rows.first { $0.kind == "parent" }
        let look = { (id: String) in self.read(phone, "\(self.row(id)).querySelector('.bubble')") }
        XCTAssertEqual(look("e1:ask"), "bubble \(text(["--fill": yours?.color ?? ""]))", "yours filled in your colour")
        XCTAssertEqual(look(going.message.id), "bubble faded {}", "the cat's own is bare prose, faded while still going")
        let thread = open(threadKey, mac)
        XCTAssertEqual(read(thread, "\(row("e1:reply")).querySelector('.bubble')"), "bubble {}", "a kitten's reply is bare prose with no lit card")
        XCTAssertEqual(thread.read("[...document.querySelectorAll('.bubble')].filter((node) => node.style.color).length") as? Int, 0, "and never words of its own colour")
    }

    private func read(_ phone: PhoneScript, _ bubble: String) -> String {
        phone.read("(() => { const b = \(bubble); const props = {}; for (const name of ['--fill', '--light']) if (b.style[name]) props[name] = b.style[name]; return b.className.split(' ').filter((name) => name !== 'measured').join(' ') + ' ' + JSON.stringify(props); })()") as? String ?? ""
    }

    func testTheBoxArmsSendOnlyWithSomethingToSendAndOnlyOnceTheMacSaysItsReady() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        XCTAssertEqual(phone.read("document.getElementById('words').localName") as? String, "textarea", "so Return makes a new line")
        XCTAssertEqual(phone.read("document.getElementById('words').getAttribute('rows')") as? String, "1", "starting one line high, as iMessage's does")
        XCTAssertEqual(phone.read("document.querySelectorAll('input[type=file]').length") as? Int, 3, "three pickers behind the attach sheet: library, camera, and files")
        XCTAssertEqual(phone.read("document.getElementById('attachsheet').getAttribute('aria-label')") as? String, "Attach")
        XCTAssertEqual(phone.read("document.querySelector('#send .unseen').textContent") as? String, "Send", "what VoiceOver says for the arrow")
        XCTAssertEqual(phone.read("document.getElementById('send').disabled") as? Bool, true, "nothing to send")
        phone.type("  ", into: "#words")
        XCTAssertEqual(phone.read("document.getElementById('send').disabled") as? Bool, true, "only spaces")
        phone.type("Hi", into: "#words")
        XCTAssertEqual(phone.read("document.getElementById('send').disabled") as? Bool, false)
        var starting = json(view(threadKey, in: mac.book)) as? [String: Any] ?? [:]
        starting["box"] = (starting["box"] as? [String: Any] ?? [:]).merging(["ready": false]) { $1 }
        phone.send(text(starting), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.read("document.getElementById('send').disabled") as? Bool, true, "a new thread that's still starting")
    }

    private func words(_ phone: PhoneScript) -> String {
        phone.read("document.getElementById('words').value") as? String ?? ""
    }

    private func canSend(_ phone: PhoneScript) -> Bool {
        phone.read("document.getElementById('send').disabled") as? Bool == false
    }

    private func go(_ key: String, _ phone: PhoneScript) {
        phone.run("window.dispatchEvent(Object.assign(new Event('popstate'), { state: { key: '\(key)' } }))")
        phone.settle()
    }

    func testWhatYouTypeForOneKittenNeverShowsInAnothersBoxOrGoesToIt() {
        let mac = Mac(book())
        let phone = open(steveKey, mac)
        phone.type("The resume is wrong", into: "#words")
        phone.tap("#back")
        phone.tap("#rows .place", "Pepper")
        XCTAssertEqual(phone.key, pepperKey)
        XCTAssertEqual(words(phone), "", "Pepper's box is empty")
        XCTAssertFalse(canSend(phone), "with nothing to send")
        phone.type("How much is left?", into: "#words")
        phone.tap("#send")
        XCTAssertEqual(mac.sends, ["\(pepperKey) How much is left?"])
        XCTAssertEqual(phone.errors, [])
    }

    func testNothingGoesToTheNextKittenWhileItsPageIsStillComing() {
        let mac = Mac(book())
        let phone = open(steveKey, mac)
        phone.type("The resume is wrong", into: "#words")
        let held = phone.mac
        phone.mac = { $0.path == "/events" ? nil : held($0) }
        go(pepperKey, phone)
        XCTAssertEqual(words(phone), "", "the words went with the page they were typed on")
        XCTAssertFalse(canSend(phone))
        XCTAssertTrue(phone.isHidden("box"), "and so did the box, which still says it's Steve's")
        phone.mac = held
        phone.settle()
        XCTAssertFalse(phone.isHidden("box"), "Pepper's box comes with Pepper's page")
    }

    func testADraftIsThereHoweverYouComeBackToItsThreadAndNeverGoesToTheMacUntilYouSend() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        phone.type("Half a thought", into: "#words")
        go(steveKey, phone)
        XCTAssertEqual(words(phone), "", "the channel's box starts a new thread, so it keeps its own")
        phone.type("A new one", into: "#words")
        go("t:a@threads", phone)
        XCTAssertEqual(words(phone), "Half a thought", "the same thread, from Threads this time")
        XCTAssertTrue(canSend(phone))
        go(steveKey, phone)
        XCTAssertEqual(words(phone), "A new one")

        let again = PhoneScript(at: threadKey, stored: phone.stored)
        again.mac = serve(mac)
        again.settle()
        XCTAssertEqual(words(again), "Half a thought", "an iPhone can throw a page away at any time, and this one was loaded afresh")
        XCTAssertTrue(canSend(again))
        for word in ["Half", "thought", "new one"] {
            XCTAssertFalse((phone.requests + again.requests).contains { $0.body.contains(word) || $0.query.values.contains { $0.contains(word) } }, "\(word) stayed on the phone")
        }
        again.tap("#send")
        XCTAssertEqual(mac.sends, ["\(threadKey) Half a thought"])
        XCTAssertEqual(words(again), "")
        go(steveKey, again)
        go(threadKey, again)
        XCTAssertEqual(words(again), "", "gone once it's sent")
        XCTAssertEqual(phone.errors + again.errors, [])
    }

    func testWhatYouTypeWhileAMessageGoesStaysInTheBoxAndCantSendItTwice() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        let served = phone.mac
        phone.mac = { $0.act == "send" ? nil : served($0) }
        phone.type("Ship it", into: "#words")
        phone.tap("#send")
        phone.type(" and tell Pepper", into: "#words")
        XCTAssertFalse(canSend(phone), "or it'd go again with the rest")
        phone.mac = served
        phone.settle()
        XCTAssertEqual(mac.sends, ["\(threadKey) Ship it"])
        XCTAssertEqual(words(phone), "and tell Pepper")
        phone.tap("#send")
        XCTAssertEqual(mac.sends, ["\(threadKey) Ship it", "\(threadKey) and tell Pepper"])
        XCTAssertEqual(words(phone), "")
    }

    func testASendThatFailsOnceYouveGoneElsewhereIsBackWhereYouTypedItAndOneThatWorksLeavesYouWhereYouAre() throws {
        let mac = Mac(book())
        let phone = open(steveKey, mac)
        let served = phone.mac
        phone.mac = { $0.act == "send" ? nil : served($0) }
        phone.type("Fix the resume", into: "#words")
        phone.tap("#send")
        go(pepperKey, phone)
        phone.type("How much is left?", into: "#words")
        phone.answer(try XCTUnwrap(phone.pending.first { $0.act == "send" }), .unreachable)
        phone.settle()
        XCTAssertEqual(words(phone), "How much is left?")
        go(steveKey, phone)
        XCTAssertEqual(words(phone), "Fix the resume", "it never got there, so it's back in the box it was sent from")

        phone.tap("#send")
        go(pepperKey, phone)
        phone.mac = served
        phone.settle()
        XCTAssertEqual(mac.sends, ["\(steveKey) Fix the resume"])
        XCTAssertEqual(phone.key, pepperKey, "the new thread doesn't take you away from where you went")
        XCTAssertEqual(words(phone), "How much is left?", "or take what you typed there")
        go(steveKey, phone)
        XCTAssertEqual(words(phone), "")
    }

    private func starting(as thread: String = "", listed: [String] = []) -> ChannelBook {
        let topic = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Look over my resume", at: noon, threadID: thread, threadTitle: "")
        return ChannelBook.build(
            kittens: [steve, pepper], threads: ((thread.isEmpty ? [] : [thread]) + listed).map { self.thread($0, of: steve) },
            transcripts: listed.reduce(into: [:]) { $0[$1] = [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Look over my resume")] },
            isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: topic, startsThread: true)]
        )
    }

    func testWordsTypedWhileANewThreadStartsAreInTheThreadItBecomes() {
        let topic = PhonePlace.key(.thread("sent-1", in: .channel(.of(steve))))
        let became = PhonePlace.key(.thread("new", in: .channel(.of(steve))))
        for youStay in [true, false] {
            let mac = Mac(starting())
            let phone = open(topic, mac)
            phone.type("And the cover letter", into: "#words")
            XCTAssertFalse(canSend(phone), "there's no thread to send it to yet")
            if !youStay { go(pepperKey, phone) }
            mac.book = starting(as: "new")
            phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
            phone.settle()
            if !youStay {
                XCTAssertEqual(words(phone), "")
                go(became, phone)
            }
            XCTAssertEqual(phone.key, became)
            XCTAssertEqual(words(phone), "And the cover letter", youStay ? "with the page on it" : "having left before it had one")
            phone.tap("#send")
            XCTAssertEqual(mac.sends, ["\(became) And the cover letter"])
        }
    }

    func testWordsFromWhileAThreadStartedJoinWhatsInItsBoxAndNeverTakeItsPlace() {
        let topic = PhonePlace.key(.thread("sent-1", in: .channel(.of(steve))))
        let became = PhonePlace.key(.thread("new", in: .channel(.of(steve))))
        let mac = Mac(starting())
        let phone = open(topic, mac)
        phone.type("And the cover letter", into: "#words")
        mac.book = starting(listed: ["new"])
        go(became, phone)
        phone.type("It's due Friday", into: "#words")
        mac.book = starting(as: "new")
        phone.send(text(json(view(became, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(words(phone), "It's due Friday\nAnd the cover letter", "T3 can list a thread before the Mac knows what started it")
        go(topic, phone)
        XCTAssertEqual(phone.key, became, "back to where it started, which is the thread by now")
        XCTAssertEqual(words(phone), "It's due Friday\nAnd the cover letter")
    }

    func testWordsForAThreadTheMacRestartedOnBeforeItHadStartedAreInItsKittensBox() {
        let topic = PhonePlace.key(.thread("\(PhonePlace.startingPrefix)1", in: .channel(.of(steve))))
        for back in [topic, steveKey, threadKey] {
            let mac = Mac(starting())
            let phone = open(topic, mac)
            phone.type("And the cover letter", into: "#words")
            if back != topic { go(pepperKey, phone) }
            XCTAssertEqual(phone.stored["shades.drafts"]?.contains("sent-1"), true, "it's still starting, so they wait with it")
            mac.book = book()
            phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
            phone.settle()
            if back != topic {
                XCTAssertEqual(words(phone), "", "never in Pepper's")
                go(back, phone)
            }
            if back == threadKey { go(steveKey, phone) }
            XCTAssertEqual(phone.key, steveKey, "nothing knows the thread any more")
            XCTAssertEqual(words(phone), "And the cover letter")
        }
    }

    func testWhatYouGoOnTypingAfterSendComesAlongToTheNewThread() {
        let mac = Mac(starting())
        let phone = open(steveKey, mac)
        let served = phone.mac
        phone.mac = { $0.act == "send" ? nil : served($0) }
        phone.type("Look over my resume", into: "#words")
        phone.tap("#send")
        phone.type(" and the cov", into: "#words")
        phone.mac = { request in
            if request.act == "send" { return .json(["open": PhonePlace.key(.thread("sent-1", in: .channel(.of(self.steve))))]) }
            return served(request)
        }
        phone.settle()
        XCTAssertEqual(phone.key, PhonePlace.key(.thread("sent-1", in: .channel(.of(steve)))))
        XCTAssertEqual(words(phone), "and the cov", "you're still typing it")
        XCTAssertFalse(phone.isHidden("box"), "with the keyboard still up")
        go(steveKey, phone)
        XCTAssertEqual(words(phone), "")
    }

    func testClearingTheBoxWhileAMessageGoesLeavesWhatYouTypeInsteadWhole() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        let served = phone.mac
        phone.mac = { $0.act == "send" ? nil : served($0) }
        phone.type("no", into: "#words")
        phone.tap("#send")
        phone.run("document.getElementById('words').value = ''; document.getElementById('words').dispatchEvent(new Event('input'))")
        phone.type("not before Friday", into: "#words")
        phone.mac = served
        phone.settle()
        XCTAssertEqual(mac.sends, ["\(threadKey) no"])
        XCTAssertEqual(words(phone), "not before Friday")
    }

    func testTwoTabsOnAThreadShareItsDraftSoNeitherSendsItAgainOrWritesOverIt() {
        let mac = Mac(book())
        let first = open(threadKey, mac)
        first.type("Ship it", into: "#words")
        let second = PhoneScript(at: threadKey, stored: first.stored)
        second.mac = serve(mac)
        second.settle()
        func share(_ from: PhoneScript, _ to: PhoneScript) {
            to.run("localStorage.setItem('shades.drafts', \(text([from.stored["shades.drafts"] ?? "{}"]))[0])")
        }
        second.tap("#send")
        share(second, first)
        first.run("window.dispatchEvent(Object.assign(new Event('storage'), { key: 'shades.drafts' }))")
        XCTAssertEqual(words(first), "", "the other tab sent it")
        XCTAssertFalse(canSend(first))

        second.type("A long and careful reply", into: "#words")
        first.visible(false)
        share(second, first)
        first.visible(true)
        XCTAssertEqual(words(first), "A long and careful reply", "a tab that was asleep takes it up as you come back")
        XCTAssertEqual(mac.sends, ["\(threadKey) Ship it"])
    }

    func testWordsForAReportThatsDealtWithMeanwhileAreInItsThreadsBox() {
        let report = InboxEntry(id: "r1", kind: .decision, text: "Ship it?", threadID: "a", threadTitle: "Work", at: noon)
        let mac = Mac(book(waiting: Waiting(reports: [report])))
        let phone = open(PhonePlace.reply(to: report), mac)
        phone.type("Not before", into: "#words")
        mac.book = book()
        phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.key, "activity", "the report's gone, so its page is too")
        XCTAssertTrue(phone.isHidden("box"))
        go(threadKey, phone)
        XCTAssertEqual(words(phone), "Not before")
    }

    func testWhatCameInWhileYouSelectedWordsNeverComesUpOnAPageThatAsksForACode() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        phone.run("document.getSelection = () => ({ isCollapsed: false, anchorNode: document.querySelector('.bubble') })")
        phone.send(text(json(view(threadKey, in: mac.book))), on: phone.streams[0])
        phone.settle()
        mac.refusing = true
        phone.type("Half a thought", into: "#words")
        phone.tap("#send")
        XCTAssertFalse(phone.isHidden("pair"))
        phone.run("document.getSelection = () => ({ isCollapsed: true, anchorNode: null }); document.dispatchEvent(new Event('selectionchange'))")
        phone.settle()
        XCTAssertEqual(["rows", "box"].allSatisfy(phone.isHidden), true, "a box here would keep what you typed in it")
        XCTAssertEqual(phone.stored, [:])
    }

    func testAPhoneTheMacNoLongerTakesKeepsNothingYouTyped() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        phone.type("Half a thought", into: "#words")
        go(steveKey, phone)
        phone.type("Another", into: "#words")
        XCTAssertTrue(phone.stored.values.contains { $0.contains("Half a thought") && $0.contains("Another") }, "kept on the phone until then")
        mac.refusing = true
        phone.tap("#send")
        XCTAssertFalse(phone.isHidden("pair"))
        XCTAssertEqual(phone.stored, [:], "nothing's kept with the key gone")
        XCTAssertEqual(words(phone), "", "nor in the box it hid")
    }

    func testReactionsComeUpInASheetSoNothingOnThePageMoves() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        let before = phone.read("\(row("e1:reply")).outerHTML") as? String
        phone.tap(".msg:not(.mine) .bubble")
        XCTAssertEqual(phone.read("document.getElementById('reactsheet').open") as? Bool, false, "a single tap never opens the reaction sheet accidentally")
        phone.run("""
            {
              const target = document.querySelector('.msg:not(.mine) .bubble');
              target.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientX: 20, clientY: 20 }));
              target.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 40, clientY: 20 }));
            }
            """)
        phone.advance(0.5)
        XCTAssertEqual(phone.read("document.getElementById('reactsheet').open") as? Bool, false, "moving more than 10px cancels the long press")
        phone.run("""
            {
              const target = document.querySelector('.msg:not(.mine) .bubble');
              target.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientX: 20, clientY: 20 }));
            }
            """)
        phone.advance(0.5)
        XCTAssertEqual(phone.read("document.getElementById('reactsheet').open && document.getElementById('reactsheet').modal") as? Bool, true)
        XCTAssertEqual(phone.read("\(row("e1:reply")).outerHTML") as? String, before, "never into the page beside the message")
    }

    private func withPicture(_ shown: [String: Any]) -> [String: Any] {
        var shown = shown
        shown["rows"] = (shown["rows"] as? [[String: Any]] ?? []).map { row in
            guard row["id"] as? String == "e1:ask" else { return row }
            var row = row
            row["files"] = [["name": "photo.jpg", "picture": "data:image/jpeg;base64,"]]
            return row
        }
        return shown
    }

    func testAPictureThatComesInLateKeepsAConversationAtItsFoot() {
        let mac = Mac(book())
        let phone = open(threadKey, mac, patch: withPicture)
        phone.run("$('scroll').scrollHeight = 1545; $('scroll').scrollTop = 701; $('scroll').dispatchEvent(new Event('scroll'))")
        phone.run("$('scroll').scrollHeight = 1672")
        phone.send(text(withPicture(json(view(threadKey, in: mac.book)) as? [String: Any] ?? [:])), on: phone.streams[0])
        phone.settle()
        phone.run("document.querySelector('.picture').onload()")
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 1672, "back to the foot once it's in, the page having grown under you")
        phone.run("$('scroll').scrollTop = 400; $('scroll').dispatchEvent(new Event('scroll')); document.querySelector('.picture').onload()")
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 400, "and never from where you'd scrolled to")
        phone.run("$('scroll').scrollTop = 828; $('scroll').dispatchEvent(new Event('scroll')); document.querySelector('.picture').onload()")
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 1672, "and scrolling back down comes back to it")
    }

    func testSearchHasTheBarAndCoveringAThreadIsntSeeingIt() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        XCTAssertEqual(phone.read("document.getElementById('searchcancel').closest('form') === document.getElementById('search')") as? Bool, true, "Cancel beside its field")
        phone.tap("#find")
        XCTAssertFalse(phone.isHidden("search"))
        let seen = mac.acts.filter { $0.act == "seen" }.count
        phone.visible(false)
        phone.visible(true)
        phone.run("window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true })); window.dispatchEvent(new Event('online')); window.dispatchEvent(new Event('focus'))")
        phone.run("$('scroll').scrollHeight = 2000; $('scroll').scrollTop = 2000 - $('scroll').clientHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        phone.settle()
        phone.send(text(json(view(threadKey, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(mac.acts.filter { $0.act == "seen" }.count, seen, "coming back by any way, or something new, isn't seeing a thread Search covers")
        phone.tap("#searchcancel")
        XCTAssertEqual(mac.acts.filter { $0.act == "seen" }.count, seen + 1, "until Search is put away")
    }

    func testGoingAnywhereBackIncludedPutsSearchAwayWithTheOldPagesTitleAndButtons() {
        let mac = Mac(book())
        let phone = open(threadKey, mac)
        phone.tap("#find")
        let held = phone.mac
        phone.mac = { $0.path == "/events" ? nil : held($0) }
        phone.run("window.dispatchEvent(Object.assign(new Event('popstate'), { state: { key: 'home' } }))")
        phone.settle()
        XCTAssertTrue(phone.isHidden("search"), "Back put Search away")
        XCTAssertEqual(phone.text("title"), "Kittens", "and shows the destination title instead of the old one")
        XCTAssertEqual(phone.text("subtitle"), "")
        XCTAssertEqual(["back", "pill", "intro", "link", "t3", "unread"].allSatisfy(phone.isHidden), true, "and the old buttons, before the new page comes")
    }

    func testPairingAgainTakesWhatSearchFoundWithIt() {
        let mac = Mac(book())
        let phone = open(steveKey, mac)
        phone.tap("#find")
        phone.type("going", into: "#query")
        phone.advance(0.3)
        XCTAssertEqual(mac.searches, ["going"])
        XCTAssertGreaterThan(phone.read("document.querySelectorAll('#found .hit').length") as? Int ?? 0, 0, "it found the message")
        mac.refusing = true
        phone.type(" fine", into: "#query")
        phone.advance(0.3)
        XCTAssertFalse(phone.isHidden("pair"), "the Mac no longer takes this phone's key")
        XCTAssertNil(phone.stored["shades.key"])
        XCTAssertEqual(phone.read("document.getElementById('found').childElementCount") as? Int, 0, "what it found goes with the pairing")
        XCTAssertEqual(["top", "intro", "notify", "rows", "box", "tabs", "search", "found"].allSatisfy(phone.isHidden), true, "and nothing kittens said shows")
    }

    func testAPhoneYourMacNoLongerTakesForgetsWhatYouTypedInAQuestionAndWhereYouWere() {
        let colour = AnswerForm.Part(key: "colour", text: "Which colour?", options: ["Plum"], values: ["p"], takesOwnWords: true)
        let mac = Mac(book(waiting: Waiting(questions: [AgentQuestion(id: "q", threadID: "a", threadTitle: "Work", text: "Which colour?", form: AnswerForm(parts: [colour]))])))
        let phone = open("activity", mac)
        phone.type("A dusty teal", into: "#rows .part input")
        XCTAssertEqual(phone.read("[...answers.values()].flat(2)") as? [String], ["A dusty teal"])
        go(threadKey, phone)
        XCTAssertEqual(phone.read("document.title") as? String, "\(CatWords.threadTitle) \u{2014} The Kitty Litter")
        mac.refusing = true
        for stream in phone.streams { phone.end(stream) }
        phone.advance(5)
        XCTAssertFalse(phone.isHidden("pair"), "the Mac no longer takes this phone's key")
        XCTAssertEqual(phone.read("answers.size") as? Int, 0, "the answer you'd typed goes with the pairing")
        XCTAssertEqual(phone.read("document.title") as? String, "The Kitty Litter", "and so does the name of the thread you were in")
        XCTAssertEqual(phone.errors, [])
    }

    func testAPhoneYourMacNoLongerTakesForgetsTheCardsYouPressed() throws {
        let mac = Mac(waitingOnBoth())
        let phone = open("activity", mac)
        press("0", on: "pick", phone)
        XCTAssertEqual(phone.read("pressedCards.size") as? Int, 1)
        mac.refusing = true
        for stream in phone.streams { phone.end(stream) }
        phone.advance(5)
        XCTAssertFalse(phone.isHidden("pair"), "the Mac no longer takes this phone's key")
        XCTAssertEqual(phone.read("pressedCards.size") as? Int, 0, "the cards you pressed go with the pairing")
        let choice = ChoiceRequest(
            choose: "When?",
            options: [.init(label: "Today", does: "Ships it now."), .init(label: "Tomorrow", does: "Waits a day.")],
            why: "It's ready."
        )
        let tomorrow = try XCTUnwrap(PressedButton(in: Prompts.choiceAnswered(choice, option: 1), on: choice))
        mac.book = waitingOnBoth(["pick": Waiting.Stood(threadID: "a", button: tomorrow)], showing: [])
        mac.refusing = false
        let served = phone.mac
        phone.mac = { $0.path == "/pair" ? .json(["key": "paired-again"]) : served($0) }
        phone.scan("ABCD-EFGH")
        XCTAssertTrue(phone.isHidden("pair"), "the phone is paired again")
        XCTAssertEqual(phone.text("banner"), "", "a later session's stood card never shows a banner from the pairing before")
        XCTAssertEqual(phone.errors, [])
    }

    func testAPhoneYourMacNoLongerTakesClearsHeaderTargetSearchTimerAndSessionState() {
        let reply = "See https://example.com/spec.pdf and ![a cat](https://example.com/cat.png)"
        let mac = Mac(book(reply: reply))
        let phone = open(threadKey, mac) { payload in
            var copy = payload
            var rows = copy["rows"] as? [[String: Any]] ?? []
            rows.insert(["kind": "older", "title": "Load older"], at: 0)
            copy["rows"] = rows
            return copy
        }
        XCTAssertEqual(phone.read("$('pill').dataset.open") as? String, steveKey)
        phone.tap("#unread")
        XCTAssertEqual(phone.read("keptUnread") as? String, threadKey)
        phone.tap(".older")
        XCTAssertEqual(phone.read("olderAsked !== null") as? Bool, true)
        phone.run("expanded.add('e1:reply')")
        XCTAssertEqual(phone.read("expanded.size") as? Int, 1)
        phone.tap(".bubble .link", "https://example.com/spec.pdf")
        phone.tap("#linkcancel")
        XCTAssertEqual(phone.read("previewing !== null") as? Bool, true)

        mac.refusing = true
        for stream in phone.streams { phone.end(stream) }
        phone.advance(2.9)
        phone.tap("#find")
        phone.type("going", into: "#query")
        XCTAssertEqual(phone.read("finding !== null") as? Bool, true)
        phone.advance(1)
        XCTAssertFalse(phone.isHidden("pair"), "the Mac no longer takes this phone's key")
        XCTAssertNil(phone.read("$('pill').dataset.open") as? String, "the prior kitten's folder path goes with the pairing")
        XCTAssertEqual(phone.read("$('pill').hasAttribute('data-open')") as? Bool, false)
        XCTAssertEqual(phone.read("olderAsked === null") as? Bool, true)
        XCTAssertEqual(phone.read("keptUnread === null") as? Bool, true)
        XCTAssertEqual(phone.read("expanded.size") as? Int, 0)
        XCTAssertEqual(phone.read("previewing === null") as? Bool, true)
        XCTAssertEqual(phone.read("finding === null") as? Bool, true)
        XCTAssertEqual(phone.read("$('found').childElementCount") as? Int, 0)
        XCTAssertEqual(mac.searches, [], "a pending search debounce never fires after unpair")

        mac.acts = []
        mac.refusing = false
        let served = phone.mac
        phone.mac = { $0.path == "/pair" ? .json(["key": "paired-again"]) : served($0) }
        phone.scan("ABCD-EFGH")
        XCTAssertTrue(phone.isHidden("pair"), "the phone is paired again")
        XCTAssertTrue(mac.acts.contains { $0.act == "seen" && $0.key == threadKey }, "a prior session's Mark unread never suppresses seen after re-pairing")

        phone.tap(".file.web")
        phone.tap("#linkcancel")
        XCTAssertEqual(phone.read("showing !== null") as? Bool, true)
        mac.refusing = true
        for stream in phone.streams { phone.end(stream) }
        phone.advance(5)
        XCTAssertFalse(phone.isHidden("pair"))
        XCTAssertEqual(phone.read("showing === null") as? Bool, true)
        XCTAssertEqual(phone.errors, [])
    }

    func testWhatAMessageSaysIsTextAndNoAddressInItLoadsOrOpensByItself() {
        let reply = "See https://example.com/docs and ![a cat](https://example.com/cat.png)\n\n<img src=x onerror=alert(1)> [run me](javascript:alert(1))"
        let mac = Mac(book(reply: reply))
        let phone = open(threadKey, mac)
        let said = phone.text("rows")
        XCTAssertTrue(said.contains("<img src=x onerror=alert(1)>"), "markup in a message is words")
        XCTAssertEqual(phone.read("[...document.querySelectorAll('#rows img')].map((node) => node.getAttribute('src')).filter((src) => !src.startsWith('/cat/') && !src.startsWith('data:'))") as? [String], [], "no picture from anywhere else, the web picture included")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows a, #rows [href]').length") as? Int, 0, "and nothing in a message has an address to follow")
        XCTAssertEqual(phone.read("[...document.querySelectorAll('#rows .link')].map((node) => node.textContent)") as? [String], ["https://example.com/docs"], "only a web address is a link")
        phone.tap(".bubble .link")
        XCTAssertEqual(phone.text("linktitle"), "Open a link to example.com?", "tapping it shows where it goes")
        XCTAssertEqual(phone.read("document.getElementById('linkopen').getAttribute('href')") as? String, "https://example.com/docs")
        XCTAssertEqual(phone.followed, [], "and goes nowhere by itself")
        phone.tap("#linkcancel")
        phone.tap(".file.web")
        XCTAssertEqual(phone.text("linktitle"), "Show a picture from example.com?")
        XCTAssertNil(phone.read("document.getElementById('linkopen').getAttribute('href')") as? String, "Show has no address of its own")
        phone.tap("#linkshow")
        XCTAssertEqual(mac.acts.last?.act, "picture")
        XCTAssertEqual(mac.acts.last?.id, "e1:reply")
        XCTAssertEqual(mac.acts.last?.value, "https://example.com/cat.png", "the Mac fetches the address the sheet showed, for the message that shows it")
        XCTAssertFalse(phone.requests.contains { $0.path.contains("example.com") }, "and the page never does")
        XCTAssertEqual(phone.errors, [])
    }

    func testEveryCatOnEveryPageIsTheWindowsOnADarkPageAndNoneIsAnEmoji() {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let mac = Mac(book(waiting: Waiting(approvals: [command], owners: ["ap": steve.id])))
        for key in [PhonePlace.home, steveKey, threadKey, "activity", "threads"] {
            let phone = open(key, mac)
            let cats = phone.read("[...document.querySelectorAll('img.cat')].map((node) => node.getAttribute('src'))") as? [String] ?? []
            XCTAssertFalse(cats.isEmpty, key)
            XCTAssertEqual(cats.filter { !$0.hasPrefix("/cat/dark/") }, [], "with the outline the window draws on a dark page, small ones in reply bars included: \(key)")
            let words = phone.read("document.body.textContent") as? String ?? ""
            for emoji in ["🔔", "💬"] { XCTAssertFalse(words.contains(emoji), "drawn to match the window instead: \(key)") }
        }
        XCTAssertGreaterThan(open(steveKey, mac).read("document.querySelectorAll('.replybar img.cat.small').length") as? Int ?? 0, 0, "a reply bar's small cats are among them")
    }

    func testTheSheetsSayWhatTheyAreAndAKeyboardMeetsCancelBeforeOpen() {
        let phone = open(threadKey, Mac(book(reply: "See https://example.com/docs and https://example.com/spec.pdf")))
        XCTAssertEqual(phone.read("document.getElementById('linksheet').getAttribute('aria-labelledby')") as? String, "linktitle", "VoiceOver reads the link sheet's question as its name")
        XCTAssertEqual(phone.read("document.getElementById('reactsheet').getAttribute('aria-label')") as? String, "React")
        XCTAssertEqual(phone.read("[...document.getElementById('linksheet').querySelectorAll('button, a')].map((node) => node.id)") as? [String], ["linkcancel", "linkpreview", "linkopen", "linkshow"], "Tab meets Cancel before Preview and Open")
        phone.tap(".bubble .link")
        XCTAssertEqual(phone.read("document.activeElement.id") as? String, "linkcancel", "and the keyboard starts there")
        XCTAssertEqual(phone.read("document.getElementById('linkpreview').hidden") as? Bool, true, "non-file link keeps Preview hidden")
        phone.tap("#linkcancel")
        phone.tap(".bubble .link", "https://example.com/spec.pdf")
        XCTAssertEqual(phone.read("document.getElementById('linkpreview').hidden") as? Bool, false, "direct HTTPS file link reveals Preview")
    }

    func testACutJSONFileSaysItsCutRatherThanBroken() {
        let phone = open(threadKey, Mac(book(reply: "Done.")))
        for (text, truncated, notice) in [
            (#"{"a": 1, "b"#, true, CatWords.previewTruncated),
            (#"{"a": 1, "b"#, false, CatWords.invalidJSONNotice),
            ("42", false, ""),
        ] {
            phone.run("renderFilePreview({ kind: 'json', name: 'a.json', text: '\(text)', truncated: \(truncated) })")
            XCTAssertEqual(phone.text("filenotice"), notice, "\(text), cut: \(truncated)")
        }
        XCTAssertEqual(phone.errors, [])
    }

    func testATableTooWideToShowWholeKeepsItsLastRowAndOneTooLongStopsAtItsLimit() {
        let phone = open(threadKey, Mac(book(reply: "Done.")))
        func show(rows: Int, columns: Int) {
            phone.run("renderFilePreview({ kind: 'csv', name: 'a.csv', text: Array.from({ length: \(rows) }, (_, r) => Array.from({ length: \(columns) }, (_, c) => r + ':' + c).join(',')).join('\\n') })")
        }
        show(rows: 3, columns: 101)
        XCTAssertEqual(phone.read("[...document.querySelectorAll('#filebody tbody tr')].map((row) => row.querySelector('td').textContent)") as? [String], ["1:0", "2:0"])
        XCTAssertEqual(phone.text("filenotice"), CatWords.previewTruncated)
        show(rows: 1002, columns: 1)
        XCTAssertEqual(phone.read("document.querySelectorAll('#filebody tbody tr').length") as? Int, 1000)
        XCTAssertEqual(phone.text("filenotice"), CatWords.previewTruncated)
        XCTAssertEqual(phone.errors, [])
    }

    func testWorkingLinesShowInActivityAndReplyBarsAsPlainText() {
        let payload = "<img src=x onerror=alert(1)> [click](https://evil.com)"
        let working = AgentThread(id: "w", title: "Tidy", projectTitle: steve.name, status: .running, model: "m", updatedAt: noon, projectPath: steve.folder, lastRunID: "r", activeRunID: "r")
        let work = RunWork(
            id: "r", startedAt: noon.addingTimeInterval(-600), endedAt: nil, movedAt: noon,
            latest: RunWork.Latest(kind: .command, inARow: 1, since: noon.addingTimeInterval(-240), endedAt: nil),
            checklist: [RunWork.ListedStep(payload, state: .underWay, since: noon.addingTimeInterval(-720))]
        )
        let built = ChannelBook.build(
            kittens: [steve], threads: [working],
            transcripts: ["w": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Tidy it.")]],
            runs: ["w": [work]], isReading: false, unreadable: 0, cantReachT3: false, now: noon
        )
        let expected = "Step 1 of 1: \(payload), 12 minutes"
        let activity = open("activity", Mac(built))
        XCTAssertEqual(activity.read("[...document.querySelectorAll('.issue small')][0].textContent") as? String, expected)
        XCTAssertEqual(activity.read("document.querySelector('.issue small').children.length") as? Int, 0)

        let channel = open(steveKey, Mac(built))
        XCTAssertEqual(channel.read("document.querySelector('.replybar .working').textContent") as? String, expected)
        XCTAssertEqual(channel.read("document.querySelector('.replybar .working').children.length") as? Int, 0)
        XCTAssertEqual(activity.errors, [])
        XCTAssertEqual(channel.errors, [])
    }

    func testNavigatingBackRestoresTheCachedPageAndScrollPositionWithoutGoingBlank() {
        let mac = Mac(book())
        let phone = open(PhonePlace.home, mac)
        phone.run("$('scroll').scrollTop = 240")
        let lengthBefore = phone.read("history.length") as? Int ?? 0
        phone.tap(".place", "Steve Pawsniak")
        phone.settle()
        XCTAssertEqual(phone.read("history.length") as? Int, lengthBefore + 1)
        XCTAssertEqual(phone.read("history.state.key") as? String, steveKey)
        XCTAssertEqual(phone.read("history.state.from") as? String, PhonePlace.home)

        let held = phone.mac
        phone.mac = { $0.path == "/events" ? nil : held($0) }
        phone.tap("#back")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .place').length") as? Int, 3, "cached home rows draw immediately without going blank")
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 240, "previous scroll position is restored")
        XCTAssertEqual(phone.text("title"), "Kittens")
        XCTAssertEqual(phone.errors, [])
    }

    func testTabsReplaceHistoryAndKeepEachTabsScrollPosition() {
        let mac = Mac(book())
        let phone = open(PhonePlace.home, mac)
        let lengthAtStart = phone.read("history.length") as? Int ?? 0
        phone.run("$('scroll').scrollTop = 120")
        phone.tap("#tabs button[data-tab=\"threads\"]")
        phone.settle()
        XCTAssertEqual(phone.read("history.length") as? Int, lengthAtStart, "switching tabs replaces history instead of stacking")
        XCTAssertEqual(phone.text("title"), "Threads")
        phone.run("$('scroll').scrollTop = 310")
        phone.tap("#tabs button[data-tab=\"activity\"]")
        phone.settle()
        XCTAssertEqual(phone.read("history.length") as? Int, lengthAtStart)
        XCTAssertEqual(phone.text("title"), "Activity")

        let held = phone.mac
        phone.mac = { $0.path == "/events" ? nil : held($0) }
        phone.tap("#tabs button[data-tab=\"threads\"]")
        XCTAssertGreaterThan(phone.read("document.querySelectorAll('#rows .digest').length") as? Int ?? 0, 0)
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 310)
        phone.tap("#tabs button[data-tab=\"home\"]")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .place').length") as? Int, 3)
        XCTAssertEqual(phone.read("$('scroll').scrollTop") as? Int, 120)
        XCTAssertEqual(phone.errors, [])
    }

    func testTheActivityTabBadgeCapsAtNinetyNinePlusAndHidesAtZero() {
        let empty = open(PhonePlace.home, Mac(book()))
        XCTAssertTrue(empty.isHidden("tabbadge"))
        XCTAssertEqual(empty.read("document.querySelector('#tabs button[data-tab=\"activity\"]').getAttribute('aria-label')") as? String, "Activity")

        let approvals = (0..<120).map { i in
            ApprovalRequest(id: "ap\(i)", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        }
        let owners = Dictionary(uniqueKeysWithValues: approvals.map { ($0.id, steve.id) })
        let full = open(PhonePlace.home, Mac(book(waiting: Waiting(approvals: approvals, owners: owners))))
        XCTAssertFalse(full.isHidden("tabbadge"))
        XCTAssertEqual(full.text("tabbadge"), "99+")
        XCTAssertEqual(full.read("document.querySelector('#tabs button[data-tab=\"activity\"]').getAttribute('aria-label')") as? String, "Activity, 120 waiting")
    }

    func testTheThreeHeaderModesAndPushedBackButton() {
        let mac = Mac(book())

        let home = open(PhonePlace.home, mac)
        XCTAssertEqual(home.read("$('top').classList.contains('tab')") as? Bool, true)
        XCTAssertTrue(home.isHidden("back"))
        XCTAssertTrue(home.isHidden("pill"))
        XCTAssertFalse(home.isHidden("tabs"))
        XCTAssertEqual(home.text("title"), "Kittens")

        let backlog = open(PhonePlace.backlog(of: steve.id), mac)
        XCTAssertEqual(backlog.read("$('top').classList.contains('pushed')") as? Bool, true)
        XCTAssertFalse(backlog.isHidden("back"))
        XCTAssertEqual(backlog.text("back"), "", "Back is chevron-only visually")
        XCTAssertEqual(backlog.read("$('back').getAttribute('aria-label')") as? String, "Back to Steve Pawsniak")
        XCTAssertTrue(backlog.isHidden("pill"))
        XCTAssertTrue(backlog.isHidden("tabs"))
        XCTAssertEqual(backlog.text("title"), "Backlog")

        let thread = open(threadKey, mac)
        XCTAssertEqual(thread.read("$('top').classList.contains('chat')") as? Bool, true)
        XCTAssertFalse(thread.isHidden("back"))
        XCTAssertEqual(thread.text("back"), "")
        XCTAssertFalse(thread.isHidden("pill"))
        XCTAssertEqual(thread.text("pillname"), "Steve Pawsniak")
        XCTAssertTrue(thread.isHidden("tabs"))
        XCTAssertFalse(thread.isHidden("intro"))
        XCTAssertEqual(thread.text("introtitle"), view(threadKey, in: mac.book).title)
    }

    func testThreadsShowConversationRowsWithLitTileAgeAndTwoLinePreview() {
        let mac = Mac(book())
        let phone = open("threads", mac)
        let row = phone.read("""
            (() => {
              const node = document.querySelector('#rows .row.chat.digest');
              if (!node) return null;
              return {
                hasTile: Boolean(node.querySelector('.tile img')),
                hasLight: Boolean(node.querySelector('.tile').style['--light']),
                who: node.querySelector('.over .who')?.textContent || '',
                hasTime: Boolean(node.querySelector('.over time')?.textContent),
                name: node.querySelector('.name')?.textContent || '',
                preview: node.querySelector('.preview')?.textContent || '',
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(row?["hasTile"] as? Bool, true)
        XCTAssertEqual(row?["hasLight"] as? Bool, true)
        XCTAssertEqual(row?["who"] as? String, "Steve Pawsniak")
        XCTAssertEqual(row?["hasTime"] as? Bool, true)
        XCTAssertEqual(row?["name"] as? String, "How's it going?")
        XCTAssertFalse((row?["preview"] as? String ?? "").isEmpty)
        XCTAssertEqual(phone.errors, [])
    }

    func testAStalledOrSkippedViewTransitionNeverLeavesThePageStuck() {
        let mac = Mac(book())
        let phone = open(PhonePlace.home, mac)

        phone.run("""
            window.__skipped = 0;
            document.startViewTransition = () => ({
              updateCallbackDone: new Promise(() => {}),
              finished: new Promise(() => {}),
              skipTransition() { window.__skipped += 1; }
            });
            """)
        phone.tap(".place", "Steve Pawsniak")
        phone.settle()
        XCTAssertEqual(phone.read("document.documentElement.dataset.turn") as? String, "push")
        phone.advance(0.7)
        XCTAssertEqual(phone.read("document.documentElement.dataset.turn || ''") as? String, "", "a stalled transition is cleared by the guard timer")
        XCTAssertEqual(phone.read("view && view.key") as? String, steveKey, "the new page and its stream data still apply")
        XCTAssertEqual(phone.read("window.__skipped") as? Int, 1)

        phone.run("""
            document.startViewTransition = () => ({
              updateCallbackDone: Promise.reject(new Error('skipped')),
              finished: Promise.reject(new Error('skipped')),
              skipTransition() {}
            });
            """)
        phone.tap("#back")
        phone.settle()
        XCTAssertEqual(phone.read("document.documentElement.dataset.turn || ''") as? String, "", "a rejected transition clears data-turn")
        XCTAssertEqual(phone.read("view && view.key") as? String, PhonePlace.home, "a rejected transition still draws the destination page")

        phone.run("""
            window.__interrupted = 0;
            document.startViewTransition = (cb) => {
              cb();
              return {
                updateCallbackDone: Promise.resolve(),
                finished: new Promise(() => {}),
                skipTransition() { window.__interrupted += 1; }
              };
            };
            """)
        phone.tap(".place", "Steve Pawsniak")
        phone.settle()
        XCTAssertEqual(phone.read("document.documentElement.dataset.turn") as? String, "push")
        phone.run("go('threads', 'tab')")
        phone.settle()
        XCTAssertEqual(phone.read("document.documentElement.dataset.turn || ''") as? String, "", "a tab switch clears any in-flight push transition")
        XCTAssertEqual(phone.read("window.__interrupted") as? Int, 1)
        XCTAssertEqual(phone.errors, [])
    }

    func testAnAbortedStreamsLateChunkNeverYanksThePageBack() {
        let mac = Mac(book())
        let phone = open(steveKey, mac)
        let staleSteve = text(json(view(steveKey, in: mac.book)))
        let stalePayload = String(decoding: (try? JSONEncoder().encode("data: \(staleSteve)\n\n")) ?? Data(), as: UTF8.self)

        phone.tap(".msg .bubble", "How's it going?")
        phone.settle()
        XCTAssertEqual(phone.read("view && view.key") as? String, threadKey)

        phone.run("""
            window.__deliverLateChunk = null;
            const realFetch = globalThis.fetch;
            globalThis.fetch = (address, options) => {
              if (String(address).includes(encodeURIComponent(\(String(decoding: (try? JSONEncoder().encode(steveKey)) ?? Data(), as: UTF8.self)))) && !window.__deliverLateChunk) {
                return Promise.resolve({
                  status: 200,
                  ok: true,
                  headers: { get: () => null },
                  body: {
                    pipeThrough: () => ({
                      getReader: () => ({
                        read: () => new Promise((resolve) => {
                          window.__deliverLateChunk = () => resolve({ value: \(stalePayload), done: false });
                        })
                      })
                    })
                  }
                });
              }
              return realFetch(address, options);
            };
            """)

        phone.tap("#back")
        phone.settle()
        XCTAssertEqual(phone.read("view && view.key") as? String, steveKey, "cached channel draws immediately")

        phone.tap(".replybar")
        phone.settle()
        XCTAssertEqual(phone.read("view && view.key") as? String, threadKey, "navigated forward to thread")

        phone.run("window.__deliverLateChunk && window.__deliverLateChunk()")
        phone.settle()
        XCTAssertEqual(phone.read("key") as? String, threadKey, "aborted stream's late chunk never overwrites key")
        XCTAssertEqual(phone.read("view && view.key") as? String, threadKey, "aborted stream's late chunk never yanks the page back")
        XCTAssertEqual(phone.errors, [])
    }

    private func reversedKeys(_ value: Any) -> String {
        if let dict = value as? [String: Any] {
            let pairs = dict.keys.sorted(by: >).map { key in
                let encoded = String(decoding: (try? JSONSerialization.data(withJSONObject: key, options: .fragmentsAllowed)) ?? Data(), as: UTF8.self)
                return "\(encoded):\(reversedKeys(dict[key]!))"
            }
            return "{\(pairs.joined(separator: ","))}"
        }
        if let array = value as? [Any] {
            return "[\(array.map(reversedKeys).joined(separator: ","))]"
        }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)) ?? Data(), as: UTF8.self)
    }

    func testTappingTwoKittensQuicklyNeverKeepsOneInTheOthersPlace() {
        let phone = open(PhonePlace.home, Mac(book()))
        phone.run("""
            document.startViewTransition = (draw) => {
              window.drawTurn = draw;
              return { updateCallbackDone: new Promise(() => {}), finished: new Promise(() => {}), skipTransition() {} };
            };
            """)
        phone.tap(".place", "Steve Pawsniak")
        phone.tap(".place", "Pepper")
        phone.run("window.drawTurn(); document.startViewTransition = null")
        phone.settle()
        XCTAssertEqual(phone.key, pepperKey, "the second tap wins")
        phone.tap("#back")
        phone.tap(".place", "Steve Pawsniak")
        XCTAssertEqual(phone.key, steveKey, "and the first kitten still opens")
        XCTAssertEqual(phone.text("pillname"), "Steve Pawsniak")
        XCTAssertEqual(phone.errors, [])
    }

    func testLiveUpdatesPreserveDomNodesAndKeyboardFocus() {
        let mac = Mac(book())

        let channel = open(steveKey, mac)
        channel.run("window.__bar = document.querySelector('.replybar'); window.__bar.focus();")
        XCTAssertEqual(channel.read("document.activeElement === window.__bar") as? Bool, true)
        channel.send(reversedKeys(json(view(steveKey, in: mac.book))), on: channel.streams[0])
        channel.settle()
        XCTAssertEqual(channel.read("document.querySelector('.replybar') === window.__bar") as? Bool, true, "replybar node stays in place")
        XCTAssertEqual(channel.read("document.activeElement === window.__bar") as? Bool, true, "keyboard focus on replybar survives a live update")

        let activity = open("activity", mac)
        activity.run("window.__issue = document.querySelector('.issue'); window.__issue.focus();")
        XCTAssertEqual(activity.read("document.activeElement === window.__issue") as? Bool, true)
        activity.send(reversedKeys(json(view("activity", in: mac.book))), on: activity.streams[0])
        activity.settle()
        XCTAssertEqual(activity.read("document.querySelector('.issue') === window.__issue") as? Bool, true, "issue node stays in place")
        XCTAssertEqual(activity.read("document.activeElement === window.__issue") as? Bool, true, "keyboard focus on issue survives a live update")

        let home = open(PhonePlace.home, mac)
        home.run("window.__place = document.querySelector('.place'); window.__place.focus();")
        XCTAssertEqual(home.read("document.activeElement === window.__place") as? Bool, true)
        home.send(reversedKeys(json(view(PhonePlace.home, in: mac.book))), on: home.streams[0])
        home.settle()
        XCTAssertEqual(home.read("document.querySelector('.place') === window.__place") as? Bool, true, "home place node stays in place")
        XCTAssertEqual(home.read("document.activeElement === window.__place") as? Bool, true, "keyboard focus on home place survives a live update")
    }

    func testConversationShows30MinuteDividersMultiSpeakerHeadersArrivalMotionAndAutoOlder() {
        let t0 = noon.addingTimeInterval(-3600)
        let t1 = t0.addingTimeInterval(600)
        let t2 = t1.addingTimeInterval(2400)
        let oneSpeaker = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve)],
            transcripts: ["a": [
                Exchange(id: "e1", asker: .you, askedAt: t0, ask: "First", reply: "Reply one", repliedAt: t1),
                Exchange(id: "e2", asker: .you, askedAt: t2, ask: "Second", reply: "Reply two", repliedAt: t2.addingTimeInterval(60)),
            ]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let mac = Mac(oneSpeaker)
        let phone = open(threadKey, mac)
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .when').length") as? Int, 1, "only a >=30 minute gap adds a time divider")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .speaker').length") as? Int, 0, "one-on-one thread omits repeated speaker headers")
        XCTAssertEqual(phone.read("document.querySelectorAll('#rows .new-here').length") as? Int, 0, "initial open never triggers arrival motion")
        XCTAssertGreaterThan(phone.read("document.querySelectorAll('#rows .opening').length") as? Int ?? 0, 0, "fresh open uses opening stagger")

        let withThird = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve)],
            transcripts: ["a": [
                Exchange(id: "e1", asker: .you, askedAt: t0, ask: "First", reply: "Reply one", repliedAt: t1),
                Exchange(id: "e2", asker: .you, askedAt: t2, ask: "Second", reply: "Reply two", repliedAt: t2.addingTimeInterval(60)),
                Exchange(id: "e3", asker: .you, askedAt: t2.addingTimeInterval(120), ask: "Third", reply: "Reply three", repliedAt: t2.addingTimeInterval(180)),
            ]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        mac.book = withThird
        phone.send(text(json(view(threadKey, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.read("[...document.querySelectorAll('#rows .new-here')].map((n) => n.dataset.id)") as? [String], ["e3:ask", "e3:reply"])

        let multiSpeaker = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), thread("p", of: pepper)],
            transcripts: ["p": [
                Exchange(id: "m1", asker: .agent(threadID: "a"), askedAt: t0, ask: "Steve asking", reply: "Pepper replying", repliedAt: t1),
            ]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let groupThread = open(PhonePlace.key(.thread("p", in: .channel(.of(pepper)))), Mac(multiSpeaker))
        XCTAssertEqual(groupThread.read("[...document.querySelectorAll('#rows .speaker')].map((n) => n.textContent)") as? [String], ["Steve Pawsniak", "Pepper"])

        var cutBook = oneSpeaker
        if let index = cutBook.channels.firstIndex(where: { $0.id == .of(steve) }) { cutBook.channels[index].isCut = true }
        let cutMac = Mac(cutBook)
        let channel = open(steveKey, cutMac)
        channel.run("$('scroll').scrollHeight = 3000; $('scroll').scrollTop = 600; $('scroll').dispatchEvent(new Event('scroll')); $('scroll').scrollTop = 100; $('scroll').dispatchEvent(new Event('scroll'));")
        channel.settle()
        XCTAssertEqual(cutMac.acts.filter { $0.act == "older" }.count, 1, "upward scroll within half a screen of top loads older")
        XCTAssertEqual(channel.read("document.querySelector('.older').disabled") as? Bool, false, "Load older re-enables once the request finishes")
        XCTAssertEqual(channel.errors, [])

        let tapMac = Mac(cutBook)
        let tappedChannel = open(steveKey, tapMac)
        tappedChannel.run("$('scroll').scrollHeight = 3000; $('scroll').scrollTop = 600; $('scroll').dispatchEvent(new Event('scroll'));")
        tappedChannel.tap(".older")
        tappedChannel.run("$('scroll').scrollTop = 100; $('scroll').dispatchEvent(new Event('scroll'));")
        tappedChannel.settle()
        XCTAssertEqual(tapMac.acts.filter { $0.act == "older" }.count, 1, "tapping Load older prevents the accompanying scroll from firing a duplicate request")
        XCTAssertEqual(tappedChannel.read("document.querySelector('.older').disabled") as? Bool, false, "tapping Load older keeps the button enabled for keyboard activation")
        XCTAssertEqual(tappedChannel.errors, [])
    }

    func testOpenInT3OpensNativeSchemeForHeaderCardsAndUnlistedIssuesAndRejectsInvalidPaths() {
        var serverThread = thread("srv:1", of: steve, .waitingForApproval)
        serverThread.machine = .server
        let serverApproval = ApprovalRequest(id: "ap-s", threadID: "srv:1", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        var waiting = Waiting(approvals: [serverApproval])
        waiting.owners = ["ap-s": steve.id]
        let remoteBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), serverThread],
            transcripts: [
                "a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Hi", reply: "Hello.", repliedAt: noon)],
                "srv:1": [Exchange(id: "e2", asker: .you, askedAt: noon, ask: "Run it", reply: "Ready.", repliedAt: noon)],
            ],
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting
        )
        let mac = Mac(remoteBook)
        let macPhone = open(threadKey, mac)
        macPhone.tap("#t3")
        XCTAssertEqual(macPhone.followed, ["t3code://threads/env%201/a"])
        XCTAssertEqual(macPhone.errors, [])

        let serverKey = PhonePlace.key(.thread("srv:1", in: .channel(.of(steve))))
        let serverPhone = open(serverKey, mac)
        serverPhone.tap("#t3")
        serverPhone.tap("#rows .card button", "Open in T3")
        XCTAssertEqual(serverPhone.followed, [
            "t3code://threads/srv%201/srv%3A1",
            "t3code://threads/srv%201/srv%3A1",
        ])
        XCTAssertEqual(serverPhone.errors, [])

        let activityPhone = open("activity", mac) { payload in
            var copy = payload
            copy["rows"] = [
                ["kind": "report", "id": "ext-card", "title": "External", "text": "Check", "t3": "/srv%201/ext%3A1"],
                ["kind": "issue", "id": "ext-issue", "title": "External run", "detail": "Working", "dot": "#6366f1", "t3": "/srv%201/ext%3A2"],
            ]
            return copy
        }
        activityPhone.tap(".card.report button", "Open in T3")
        activityPhone.tap(".issue")
        XCTAssertEqual(activityPhone.followed, [
            "t3code://threads/srv%201/ext%3A1",
            "t3code://threads/srv%201/ext%3A2",
        ])
        XCTAssertEqual(activityPhone.errors, [])

        let invalidPhone = open(threadKey, mac)
        let badPaths = ["", "//evil.com/x", "/env/a?q=1", "/env/a#frag", "/onlyone", "/env/a/extra", "javascript:alert(1)", "/env 1/a"]
        invalidPhone.run("\(text(badPaths)).forEach((p) => openInT3(p))")
        invalidPhone.settle()
        XCTAssertEqual(invalidPhone.followed, [], "malformed paths never navigate")
        XCTAssertEqual(invalidPhone.errors, [])
    }

    func testChangeAndAskCardsRenderSafelyInActivityAndThreadViewWithReturnBlocked() {
        var valid = ChangeRequest(
            file: "~/k/steve/.claude/settings.json",
            replace: "\"Bash(swift test)\"",
            with: "\"Bash(swift test)\",\n  \"Bash(swift build)\"",
            why: "<b>unsafe</b> [link](https://evil.example)"
        )
        valid.opensScreenBlock = ["Read(~/.t3/userdata/**)"]
        valid.widens = ["Adds `Bash(swift build)` to `permissions.allow`."]
        valid.review = "Opens the screen block."
        var broken = ChangeRequest(file: "~/k/steve/.claude/settings.json", replace: "old", with: "new", why: "Stale.")
        broken.problem = "That file has changed since."
        let validEntry = InboxEntry(id: "chg-ok", kind: .decision, text: "Change", threadID: "a", threadTitle: "Work", at: noon, change: valid)
        let brokenEntry = InboxEntry(id: "chg-bad", kind: .decision, text: "Stale", threadID: "a", threadTitle: "Work", at: noon, change: broken)
        let askEntry = InboxEntry(id: "ask-1", kind: .decision, text: "Ask", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Merge PR 12.", why: "CI green.", review: "Safe.", readFromWords: false))
        let mac = Mac(book(waiting: Waiting(owners: ["chg-ok": steve.id, "chg-bad": steve.id, "ask-1": steve.id], reports: [validEntry, brokenEntry, askEntry])))

        for pageKey in ["activity", threadKey] {
            mac.acts.removeAll()
            let phone = open(pageKey, mac)

            let okState = phone.read("""
            (() => {
              const card = \(row("chg-ok"));
              const radios = [...card.querySelectorAll('input[type="radio"]')];
              const confirm = card.querySelector('button.capsule.go');
              const pre = card.querySelector('pre');
              return {
                radios: radios.map((r) => r.value),
                anyChecked: radios.some((r) => r.checked),
                disabledBefore: confirm.disabled,
                diff: pre ? pre.textContent : '',
                hasBoldTagFromWhy: card.querySelectorAll('b').length,
                hasLinkFromWhy: card.querySelectorAll('[role=link]').length,
                text: card.textContent,
              };
            })()
            """) as? [String: Any]
            let expectedRadios = pageKey == "activity" ? ["decline", "accept"] : ["decline", "accept", "ignore"]
            XCTAssertEqual(okState?["radios"] as? [String], expectedRadios, pageKey)
            XCTAssertEqual(okState?["anyChecked"] as? Bool, false, pageKey)
            XCTAssertEqual(okState?["disabledBefore"] as? Bool, true, pageKey)
            XCTAssertTrue((okState?["diff"] as? String)?.contains("+   \"Bash(swift build)\"") == true, pageKey)
            XCTAssertEqual(okState?["hasBoldTagFromWhy"] as? Int, 0, "HTML in why is never parsed as markup on \(pageKey)")
            XCTAssertEqual(okState?["hasLinkFromWhy"] as? Int, 0, "markdown link in why never becomes a link on \(pageKey)")
            XCTAssertTrue((okState?["text"] as? String)?.contains("This loosens the screen block") == true, pageKey)
            XCTAssertTrue((okState?["text"] as? String)?.contains("Opens the screen block.") == true, pageKey)

            let badRadios = phone.read("[...\(row("chg-bad")).querySelectorAll('input[type=\"radio\"]')].map((r) => r.value)") as? [String]
            let expectedBadRadios = pageKey == "activity" ? ["decline"] : ["decline", "ignore"]
            XCTAssertEqual(badRadios, expectedBadRadios, "problematic change never renders an Allow radio on \(pageKey)")

            let enterBlocked = phone.read("""
            (() => {
              const card = \(row("chg-ok"));
              const allow = [...card.querySelectorAll('input[type="radio"]')].find((r) => r.value === 'accept');
              const confirm = card.querySelector('button.capsule.go');
              allow.checked = true;
              allow.onchange();
              const e1 = new KeyboardEvent('keydown', { key: 'Enter', cancelable: true });
              allow.dispatchEvent(e1);
              const e2 = new KeyboardEvent('keydown', { key: 'Enter', cancelable: true });
              confirm.dispatchEvent(e2);
              return { e1: e1.defaultPrevented, e2: e2.defaultPrevented, label: confirm.textContent, disabled: confirm.disabled };
            })()
            """) as? [String: Any]
            XCTAssertEqual(enterBlocked?["e1"] as? Bool, true, pageKey)
            XCTAssertEqual(enterBlocked?["e2"] as? Bool, true, pageKey)
            XCTAssertEqual(enterBlocked?["label"] as? String, "Allow", pageKey)
            XCTAssertEqual(enterBlocked?["disabled"] as? Bool, false, pageKey)

            phone.run("\(row("chg-ok")).querySelector('button.capsule.go').onclick()")
            phone.settle()
            let sent = mac.acts.filter { $0.act != "seen" }
            XCTAssertEqual(sent.count, 1, pageKey)
            XCTAssertEqual(sent.first?.act, "ask", pageKey)
            XCTAssertEqual(sent.first?.id, "chg-ok", pageKey)
            XCTAssertEqual(sent.first?.value, "accept", pageKey)

            let hasAsk = phone.read("Boolean(\(row("ask-1")))") as? Bool
            XCTAssertEqual(hasAsk, true, "ask card renders on \(pageKey)")
            XCTAssertEqual(phone.errors, [], pageKey)
        }
    }

    func testMacAsleepShowsStatusNoticeOfflineRoutineOfflineKittenAndPausedComposer() {
        let mac = Mac(book())
        let homePhone = open(PhonePlace.home, mac) { payload in
            var copy = payload
            copy["macAsleep"] = true
            copy["macNotice"] = "Mac asleep · server kittens active"
            copy["places"] = [
                ["key": "activity", "title": "Activity", "icon": "activity"],
                ["key": "threads", "title": "Threads", "icon": "threads"],
                ["key": "shades", "title": "Shades", "group": "Kittens", "cat": "sit/shades", "state": "Routes to the right kitten", "featured": true],
                ["key": self.steveKey, "title": "Steve Pawsniak", "group": "Kittens", "cat": "sleep/7fd6ff", "state": "Mac asleep", "dot": "offline"],
            ]
            return copy
        }
        XCTAssertFalse(homePhone.isHidden("macstatus"))
        XCTAssertEqual(homePhone.text("macstatus"), "Mac asleep · server kittens active")
        let offlinePlace = homePhone.read("""
            (() => {
              const p = document.querySelector('#rows .place.offline');
              const d = p && p.querySelector('.dot.offline');
              return { found: Boolean(p), state: p ? p.querySelector('.state').textContent : '', dotBg: d ? (d.style.background || '') : 'missing' };
            })()
            """) as? [String: Any]
        XCTAssertEqual(offlinePlace?["found"] as? Bool, true)
        XCTAssertEqual(offlinePlace?["state"] as? String, "Mac asleep")
        XCTAssertEqual(offlinePlace?["dotBg"] as? String, "")
        XCTAssertEqual(homePhone.errors, [])

        let routinesPhone = open(PhonePlace.allRoutines, mac) { payload in
            var copy = payload
            copy["macAsleep"] = true
            copy["macNotice"] = "Mac asleep · server kittens active"
            copy["rows"] = [
                ["kind": "section", "title": "Mochi · 1 routine"],
                ["kind": "routine", "id": "mac:r1", "title": "Nightly check", "detail": "Paused · Mac asleep · Mac", "text": "offline"],
            ]
            return copy
        }
        let routineInfo = routinesPhone.read("""
            (() => {
              const r = document.querySelector('#rows .routine.offline');
              return { found: Boolean(r), detail: r ? r.querySelector('small').textContent : '', paths: r ? r.querySelectorAll('.well svg path').length : 0 };
            })()
            """) as? [String: Any]
        XCTAssertEqual(routineInfo?["found"] as? Bool, true)
        XCTAssertEqual(routineInfo?["detail"] as? String, "Paused · Mac asleep · Mac")
        XCTAssertEqual(routineInfo?["paths"] as? Int, 2)
        XCTAssertEqual(routinesPhone.errors, [])

        let channelPhone = open(steveKey, mac) { payload in
            var copy = payload
            copy["macAsleep"] = true
            copy["box"] = ["label": "Paused · Mac asleep", "placeholder": "Paused · Mac asleep", "ready": false, "files": false]
            return copy
        }
        XCTAssertEqual(channelPhone.read("document.getElementById('box').classList.contains('paused')") as? Bool, true)
        XCTAssertEqual(channelPhone.read("document.getElementById('words').disabled") as? Bool, true)
        XCTAssertEqual(channelPhone.read("document.getElementById('send').disabled") as? Bool, true)
        XCTAssertEqual(channelPhone.read("document.getElementById('mic').disabled") as? Bool, true)
        XCTAssertEqual(channelPhone.read("document.getElementById('attach').disabled") as? Bool, true)
        XCTAssertEqual(channelPhone.read("document.getElementById('words').placeholder") as? String, "Paused · Mac asleep")
        XCTAssertEqual(channelPhone.errors, [])
    }

    private func openWithAMic(_ key: String, _ mac: Mac) -> PhoneScript {
        let phone = open(key, mac)
        let served = phone.mac
        phone.mac = { $0.path == "/voice" ? .json(["text": "Heard \($0.body)."]) : served($0) }
        phone.run("""
            window.mics = [];
            window.recordersFinish = true;
            navigator.mediaDevices = { getUserMedia: async () => {
              const mic = { on: true };
              mics.push(mic);
              return { take: 'take ' + mics.length, getTracks: () => [{ stop() { mic.on = false; } }] };
            } };
            window.Blob = class {
              constructor(parts, options) {
                this.type = options.type;
                this.size = parts.length;
                this.said = parts.map((part) => part.said).join(' and ');
              }
              async arrayBuffer() { return this.said; }
            };
            window.MediaRecorder = class {
              constructor(stream) { this.take = stream.take; this.state = 'inactive'; }
              start() { this.state = 'recording'; }
              stop() {
                this.state = 'inactive';
                if (!recordersFinish) return;
                if (this.ondataavailable) this.ondataavailable({ data: { size: 1, said: this.take } });
                if (this.onstop) this.onstop();
              }
            };
            """)
        return phone
    }

    private func mics(_ phone: PhoneScript) -> [Bool] {
        phone.read("mics.map((mic) => mic.on)") as? [Bool] ?? []
    }

    func testARecordingYouCancelAsItFinishesNeverStopsTheNextOne() {
        let phone = openWithAMic(steveKey, Mac(book()))
        phone.run("window.recordersFinish = false")
        for button in ["#mic", "#voicedone", "#voicecancel", "#mic"] { phone.tap(button) }
        XCTAssertEqual(mics(phone), [false, true])
        phone.advance(3)
        XCTAssertEqual(mics(phone), [false, true], "the one you cancelled lets go of its own microphone and no other")
        XCTAssertFalse(phone.isHidden("voicerow"))
        phone.run("window.recordersFinish = true")
        phone.tap("#voicedone")
        XCTAssertEqual(words(phone), "Heard take 2.")
        XCTAssertEqual(mics(phone), [false, false])
        XCTAssertEqual(phone.errors, [])
    }

    func testARecordingYouStartAfterSendingGoesIntoTheThreadYourMessageOpens() {
        let topic = PhonePlace.key(.thread("sent-1", in: .channel(.of(steve))))
        let became = PhonePlace.key(.thread("new", in: .channel(.of(steve))))
        let mac = Mac(book())
        let phone = openWithAMic(steveKey, mac)
        let served = phone.mac
        phone.mac = { $0.act == "send" ? nil : served($0) }
        phone.type("Look over my resume", into: "#words")
        phone.tap("#send")
        phone.tap("#mic")
        mac.book = starting()
        phone.mac = { $0.act == "send" ? .json(["open": topic]) : served($0) }
        phone.settle()
        XCTAssertEqual(phone.key, topic)
        XCTAssertEqual(mics(phone), [true], "the page went there by itself, so you're still recording")
        XCTAssertFalse(phone.isHidden("voicerow"), "and the box says so")
        mac.book = starting(as: "new")
        phone.send(text(json(view(phone.key, in: mac.book))), on: phone.streams[0])
        phone.settle()
        XCTAssertEqual(phone.key, became)
        XCTAssertFalse(phone.isHidden("voicerow"), "and still does once the thread has started")
        phone.tap("#voicedone")
        XCTAssertEqual(words(phone), "Heard take 1.")
        phone.tap("#mic")
        XCTAssertEqual(mics(phone), [false, true])
        go(pepperKey, phone)
        XCTAssertEqual(mics(phone), [false, false], "going somewhere yourself still turns the microphone off")
        XCTAssertEqual(words(phone), "")
        XCTAssertEqual(phone.errors, [])
    }

    private func openPDF(_ phone: PhoneScript) {
        phone.run("previewWorkspaceFile({ thread: 'a', path: 'plan.pdf', name: 'plan.pdf', kind: 'PDF' })")
        phone.settle()
    }

    private func pages(_ request: PhoneScript.Request) -> PhoneScript.Reply {
        let from = request.json["page"] as? Int ?? 0
        return .json(["kind": "pdf", "name": "plan.pdf", "pages": (from..<min(from + 2, 5)).map { "data:\($0)" }, "pageCount": 5])
    }

    func testMorePagesOfAPDFComeUnderTheOnesYoureReading() {
        let phone = open(steveKey, Mac(book()))
        let served = phone.mac
        var isReadable = true
        phone.mac = { [unowned self] in $0.path == "/file-preview" ? (isReadable ? pages($0) : .status(500)) : served($0) }
        openPDF(phone)
        let shown = { phone.read("[...document.querySelectorAll('.file-pdf-label')].map((label) => label.textContent)") as? [String] ?? [] }
        let isWhereYouWere = { phone.read("document.querySelector('.file-pdf-page') === firstPage && $('filebody').scrollTop === 900") as? Bool }
        XCTAssertEqual(shown(), ["Page 1 of 5", "Page 2 of 5"])
        phone.run("window.firstPage = document.querySelector('.file-pdf-page'); $('filebody').scrollTop = 900")
        phone.tap(".file-more-pages")
        XCTAssertEqual(shown(), (1...4).map { "Page \($0) of 5" })
        XCTAssertEqual(isWhereYouWere(), true, "the pages you were reading stay as they were")
        isReadable = false
        phone.tap(".file-more-pages")
        XCTAssertEqual(shown().count, 4, "and stay when the next ones can't be read")
        XCTAssertEqual(isWhereYouWere(), true)
        XCTAssertEqual(phone.text("filenotice"), "Couldn't load more pages.")
        isReadable = true
        phone.tap(".file-more-pages")
        XCTAssertEqual(shown(), (1...5).map { "Page \($0) of 5" }, "so you can try again")
        XCTAssertTrue(phone.isHidden("filenotice"))
        XCTAssertEqual(phone.read("document.querySelectorAll('.file-more-pages').length") as? Int, 0)
        XCTAssertEqual(phone.errors, [])
    }

    func testSharingAFileGoesOnWhileMoreOfItLoadsAndStopsWhenYouCloseIt() {
        let phone = open(steveKey, Mac(book()))
        let served = phone.mac
        var isSlow = true
        phone.mac = { [unowned self] request in
            switch request.path {
            case "/file-preview": return pages(request)
            case "/workspace-file": return isSlow ? nil : .json([:])
            default: return served(request)
            }
        }
        phone.run("window.shared = 0; window.File = class {}; navigator.share = async () => { shared += 1; }")
        openPDF(phone)
        phone.tap("#fileshare")
        phone.tap(".file-more-pages")
        isSlow = false
        phone.settle()
        XCTAssertEqual(phone.read("shared") as? Int, 1, "loading more pages meanwhile doesn't lose the file you're sharing")
        XCTAssertEqual(phone.text("fileshare"), "Share")
        isSlow = true
        phone.tap("#fileshare")
        phone.tap("#fileclose")
        isSlow = false
        phone.settle()
        XCTAssertEqual(phone.read("shared") as? Int, 1, "and a file you've closed isn't shared")
        openPDF(phone)
        phone.tap("#fileshare")
        XCTAssertEqual(phone.read("shared") as? Int, 2)
        XCTAssertEqual(phone.errors, [])
    }

    func testDismissingAFileByBackdropEscapeOrSwipeDuringCloseStopsAnInFlightShare() {
        let phone = open(steveKey, Mac(book()))
        let served = phone.mac
        var isSlow = true
        phone.mac = { [unowned self] request in
            switch request.path {
            case "/file-preview": return pages(request)
            case "/workspace-file": return isSlow ? nil : .json([:])
            default: return served(request)
            }
        }
        phone.run("""
            window.shared = 0;
            window.File = class {};
            navigator.share = async () => { shared += 1; };
            document.startViewTransition = (draw) => { draw(); return { finished: Promise.resolve() }; };
            """)

        let dismissSteps: [(String, String)] = [
            ("Escape", "$('filesheet').dispatchEvent(new Event('cancel', { cancelable: true }))"),
            ("backdrop", "$('filesheet').dispatchEvent(new MouseEvent('click', { clientX: -10, clientY: -10 }))"),
            ("swipe", """
                (() => {
                  const grab = $('filesheet').querySelector('.grab');
                  grab.dispatchEvent(new PointerEvent('pointerdown', { button: 0, clientY: 0, timeStamp: 0 }));
                  grab.dispatchEvent(new PointerEvent('pointermove', { clientY: 200, timeStamp: 50 }));
                  grab.dispatchEvent(new PointerEvent('pointerup', { clientY: 200, timeStamp: 50 }));
                })()
                """),
        ]

        for (how, dismiss) in dismissSteps {
            isSlow = true
            openPDF(phone)
            phone.tap("#fileshare")
            phone.run(dismiss)
            XCTAssertEqual(phone.read("$('filesheet').classList.contains('going')") as? Bool, true, how)
            XCTAssertEqual(phone.read("$('filesheet').open") as? Bool, true, how)
            isSlow = false
            phone.settle()
            XCTAssertEqual(phone.read("shared") as? Int, 0, "an in-flight share never fires after \(how) starts closing the sheet")
            phone.advance(0.5)
            XCTAssertEqual(phone.read("$('filesheet').open") as? Bool, false, how)
        }

        openPDF(phone)
        phone.tap("#fileshare")
        XCTAssertEqual(phone.read("shared") as? Int, 1)
        XCTAssertEqual(phone.errors, [])
    }

    private func inOneColour() -> (steve: Kitten, juno: Kitten) {
        var steve = steve
        var juno = Kitten(name: "Juno", role: "Travel", covers: "", folder: "/k/juno")
        steve.color = 0x7C5CFF
        juno.color = 0x7C5CFF
        return (steve, juno)
    }

    func testAThreadSaysWhichKittenItsWithHoweverYouOpenItAndWhateverTheKittenIsDoing() {
        let (steve, juno) = inOneColour()
        let threads = [("a", steve), ("j", juno), ("p", pepper)]
        let mac = Mac(ChannelBook.build(
            kittens: [steve, juno, pepper], threads: [thread("a", of: steve), thread("j", of: juno), thread("p", of: pepper, .running)],
            transcripts: threads.reduce(into: [:]) { $0[$1.0] = [Exchange(id: "e-\($1.0)", asker: .you, askedAt: noon, ask: "How's it going?")] },
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(questions: ["a", "j"].map { AgentQuestion(id: "q-\($0)", threadID: $0, threadTitle: "Work", text: "Which one?") })
        ))
        for (id, kitten) in threads {
            for place in [ChannelPlace.activity, .threads, .channel(.of(kitten))] {
                let phone = open(PhonePlace.key(.thread(id, in: place)), mac)
                XCTAssertEqual(phone.text("pillname"), kitten.name, "\(id) in \(place)")
                phone.tap("#pill")
                XCTAssertEqual(phone.key, PhonePlace.key(.channel(.of(kitten))), "\(id) in \(place)")
                XCTAssertEqual(phone.errors, [])
            }
        }
    }

    func testMessagesAreNamedWhenTwoKittensInOneColourSpeakAndNotWhileOneWorks() {
        let (steve, juno) = inOneColour()
        func speakers(in id: String, of kitten: Kitten, _ status: AgentStatus, _ exchanges: [Exchange]) -> [String] {
            let mac = Mac(ChannelBook.build(
                kittens: [steve, juno], threads: [thread("a", of: steve), thread(id, of: kitten, status)], transcripts: [id: exchanges],
                isReading: false, unreadable: 0, cantReachT3: false
            ))
            let phone = open(PhonePlace.key(.thread(id, in: .channel(.of(kitten)))), mac)
            XCTAssertEqual(phone.errors, [])
            return phone.read("[...document.querySelectorAll('#rows .speaker')].map((node) => node.textContent)") as? [String] ?? []
        }
        let asked = Exchange(id: "e1", asker: .agent(threadID: "a"), askedAt: noon, ask: "Book the train?", reply: "Booked.", repliedAt: noon)
        XCTAssertEqual(speakers(in: "j", of: juno, .completed, [asked]), ["Steve Pawsniak", "Juno"])
        let said = Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Book the train", reply: "Booked.", repliedAt: noon)
        let working = Exchange(id: "e2", asker: .you, askedAt: noon, ask: "And a hotel")
        XCTAssertEqual(speakers(in: "j", of: juno, .running, [said, working]), [], "one kitten isn't two while it works")
    }

    func testThePagesOwnScriptRunsAgainstAStandInMac() {
        let phone = open(threadKey, Mac(book()))
        XCTAssertEqual(phone.errors, [])
        XCTAssertEqual(phone.key, threadKey)
        XCTAssertEqual(phone.read("[...document.querySelectorAll('.msg .bubble')].map((node) => node.textContent)") as? [String], ["How's it going?", "Fine."])
        XCTAssertEqual(phone.requests.map(\.path), ["/hello", "/events", "/act"], "it says hello, looks, and marks the thread seen")
        XCTAssertEqual(phone.requests[1].query["proof"], "1", "and says its presses carry what they were for")
        XCTAssertEqual(phone.requests.last?.act, "seen")
    }

    func testOnlyWhatYouDoTakesAnErrorAway() throws {
        let gone = "That's changed since. Have another look."
        let unreachable = "Can't reach your Mac. The Kitty Litter has to be running, and your Mac awake."
        let book = book()
        var refusing = false
        var holding = false
        var here = true
        let phone = PhoneScript(at: threadKey)
        phone.mac = { [unowned self] request in
            guard here else { return .unreachable }
            guard !holding || request.path != "/act" else { return nil }
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                return .stream(text(json(view(request.query["key"] ?? PhonePlace.home, in: book))))
            case "/act":
                guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)), !refusing,
                      let done = ask.action(in: book, newTopic: { "topic-1" }) else { return .status(409) }
                return .json(done.opens.map { ["open": $0] } ?? [:])
            default:
                return nil
            }
        }
        phone.settle()

        refusing = true
        phone.type("Ship it", into: "#words")
        phone.tap("#send")
        XCTAssertEqual(phone.text("banner"), gone)
        refusing = false
        holding = true
        let stream = try XCTUnwrap(phone.streams.last)
        phone.send(text(json(view(threadKey, in: book))), on: stream)
        phone.settle()
        XCTAssertEqual(phone.text("banner"), gone, "what the Mac sends doesn't take it away")
        XCTAssertEqual(phone.pending.last?.act, "seen", "the page marks what came in seen by itself")
        holding = false
        phone.settle()
        XCTAssertEqual(phone.text("banner"), gone, "and that doesn't take it away either")

        here = false
        phone.end(stream)
        phone.settle()
        XCTAssertEqual(phone.text("banner"), unreachable)
        let writes = phone.read("document.getElementById('banner').textWrites") as? Int
        phone.advance(30)
        XCTAssertGreaterThan(phone.requests.filter { $0.path == "/hello" }.count, 3, "it keeps trying")
        XCTAssertEqual(phone.read("document.getElementById('banner').textWrites") as? Int, writes, "without saying it again each time, which VoiceOver would read out")

        here = true
        phone.advance(5)
        XCTAssertEqual(phone.text("banner"), "", "until the Mac answers")

        refusing = true
        phone.tap("#send")
        XCTAssertEqual(phone.text("banner"), gone)
        refusing = false
        phone.tap("#send")
        XCTAssertEqual(phone.text("banner"), "", "and what you do that works takes it away")
        XCTAssertEqual(phone.errors, [])
    }
}
