import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import WebKit
import XCTest

@MainActor
final class PressPhoneTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let noon = Date(timeIntervalSince1970: 1_000_000)
    private var phone: Phone!

    override func tearDown() async throws {
        phone?.close()
        phone = nil
    }

    private func thread(_ id: String, of kitten: Kitten, _ status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: "Work", projectTitle: kitten.name, status: status, model: "m", updatedAt: noon, projectPath: kitten.folder)
    }

    private func book(reactions: [String: [Reaction]] = ["e1:reply": [.eyes]], unread: Set<String> = []) -> ChannelBook {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let font = AnswerForm(parts: [AnswerForm.Part(key: "font", text: "Which font?", options: ["Silkscreen", "System"], values: ["s", "y"], takesOwnWords: false)])
        let question = AgentQuestion(id: "q", threadID: "p", threadTitle: "Work", text: "Which font?", form: font)
        let pages = AnswerForm(parts: [
            AnswerForm.Part(key: "pages", text: "Which pages?", options: ["Home", "Blog"], values: ["h", "b"], takesOwnWords: false, picksSeveral: true),
            AnswerForm.Part(key: "else", text: "Anything else?", options: [], values: [], takesOwnWords: true),
        ])
        let twoParts = AgentQuestion(id: "q2", threadID: "p", threadTitle: "Work", text: "Which pages?", form: pages)
        let decision = InboxEntry(id: "r1", kind: .decision, text: "Ship it?", threadID: "p", threadTitle: "Work", at: noon)
        let shipped = InboxEntry(id: "s1", kind: .shipped, text: "Live.", threadID: "a", threadTitle: "Work", at: noon)
        let ask = InboxEntry(id: "k1", kind: .decision, text: "Asks for your yes to: Send it.", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Send it.", readFromWords: false))
        let change = InboxEntry(id: "c1", kind: .decision, text: "Asks to change ~/k/.claude/settings.json.", threadID: "settings", threadTitle: "Settings", at: noon, change: ChangeRequest(file: "~/k/.claude/settings.json", replace: "a", with: "b", why: nil))
        var waiting = Waiting(approvals: [command], questions: [question, twoParts], reports: [decision, shipped, ask, change])
        waiting.owners = ["ap": steve.id, "q": pepper.id, "q2": pepper.id, "r1": pepper.id, "s1": steve.id]
        var failed = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "And then?", at: noon, threadID: "a", threadTitle: "Work")
        failed.failure = "I can't reach T3 Code. Open it and try again."
        let forEveryone = ChannelMessage(exchangeID: "sent-2", kind: .ask, speaker: .you, text: "For everyone", at: noon, threadID: "a", threadTitle: "Work")
        var book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve, .running), thread("p", of: pepper), thread("n", of: steve)],
            transcripts: [
                "a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "See https://example.com/docs and ![a cat](https://example.com/cat.png)\n\n```\nswift test\n```", repliedAt: noon)],
                "p": [Exchange(id: "e2", asker: .agent(threadID: "a"), askedAt: noon, ask: "Numbers?", reply: (1...60).map { "Line \($0)" }.joined(separator: "\n\n"), repliedAt: noon)],
                "n": [Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Nobody answered. See https://example.com/notes")],
            ],
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting,
            sent: [SentMessage(channel: .of(steve), message: failed, isReply: true), SentMessage(channel: .of(steve), message: forEveryone, alsoSent: true, isReply: true)],
            reactions: reactions
        )
        if let steves = book.channels.firstIndex(where: { $0.id == .of(steve) }) { book.channels[steves].isCut = true }
        book.newFrom["p"] = "e2:reply"
        book.unreadThreads = unread
        return book
    }

    private var steveKey: String { PhonePlace.key(.channel(.of(steve))) }
    private var threadKey: String { PhonePlace.key(.thread("a", in: .channel(.of(steve)))) }

    private func open(at key: String = PhonePlace.home, paired: Bool = true, priorities: Priorities = Priorities(), unread: Set<String> = []) async throws {
        phone = Phone(book: book(unread: unread), now: noon, paired: paired)
        phone.priorities = priorities
        phone.open(key)
        if paired { try await shows(key) }
    }

    private func shows(_ key: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await phone.until("the page shows \(key)", file: file, line: line) {
            try await phone.read("!window.stale && !document.documentElement.dataset.turn && view && view.key") as? String == key
        }
    }

    private func did(_ act: String, file: StaticString = #filePath, line: UInt = #line) async throws -> MessagesAction? {
        try await phone.until("the page asks the Mac to \(act)", file: file, line: line) { phone.acts.contains { $0.ask.act == act } }
        let asked = try XCTUnwrap(phone.acts.last { $0.ask.act == act }, file: file, line: line)
        XCTAssertNotNil(asked.action, "the Mac takes \(act) as the page sent it", file: file, line: line)
        return asked.action
    }

    private func asked(_ act: String) -> Int {
        phone.acts.filter { $0.ask.act == act }.count
    }

    private func isOpen(_ sheet: String) async throws -> Bool {
        try await phone.read("$('\(sheet)').open") as? Bool == true
    }

    private let focus = "document.activeElement && (document.activeElement.id || document.activeElement.textContent.trim())"

    private func expect<Value: Equatable>(_ expression: String, _ expected: Value, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) async throws {
        let value = try await phone.read(expression) as? Value
        XCTAssertEqual(value, expected, message, file: file, line: line)
    }

    private func expectOpen(_ sheet: String, _ open: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) async throws {
        try await expect("$('\(sheet)').open", open, message, file: file, line: line)
    }

    private func sheetReady(_ sheet: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await phone.until("\(sheet) has slid in", file: file, line: line) {
            try await phone.read("$('\(sheet)').open && !$('\(sheet)').classList.contains('going') && Math.round($('\(sheet)').getBoundingClientRect().bottom) <= window.innerHeight") as? Bool == true
        }
    }

    private func sheetClosed(_ sheet: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await phone.until("\(sheet) closed", file: file, line: line) {
            try await isOpen(sheet) == false
        }
    }

    private func did(_ act: String, _ expected: MessagesAction, file: StaticString = #filePath, line: UInt = #line) async throws {
        let action = try await did(act, file: file, line: line)
        XCTAssertEqual(action, expected, file: file, line: line)
    }

    func testNothingUnderASheetTakesATap() async throws {
        try await open(at: threadKey)
        try await phone.tap(".bubble .link")
        let reached = try await phone.reach("#back")
        XCTAssertTrue(reached.hasPrefix("covered by <dialog id=\"linksheet\""), reached)
    }

    func testTheCodeFieldAndPairPairThisPhone() async throws {
        try await open(paired: false)
        try await phone.until("the page asks for a code") { try await phone.read("!$('pair').hidden") as? Bool == true }
        try await phone.tap("#code")
        try await phone.type("WXYZ-1234")
        try await phone.tap("#pairform button", "Pair")
        try await phone.until("a wrong code says so") { try await phone.read("$('pairnote').textContent") as? String != "" }
        try await expect("!$('pair').hidden", true, "still asking")

        try await phone.run("$('code').value = ''")
        try await phone.tap("#code")
        try await phone.type(Phone.code)
        try await phone.press(.returnKey)
        try await shows(PhonePlace.home)
        try await expect("$('pair').hidden", true)
        try await expect("document.querySelectorAll('.place').length", 3, "Shades plus each kitten")
        try await expect("document.querySelectorAll('#tabs button[data-tab]').length", 3, "Kittens, Threads and Activity tabs")
    }

    func testScanningTheCodeOpensThePagePaired() async throws {
        try await open(paired: false)
        phone.open(PhonePlace.home, hash: "#pair=\(Phone.code)")
        try await shows(PhonePlace.home)
        try await expect("location.hash", "", "the code doesn't stay in the address")
    }

    func testScanningANewCodeIntoThePageAlreadyOpenPairsIt() async throws {
        try await open(paired: false)
        phone.open(PhonePlace.home, hash: "#pair=WXYZ-1234")
        try await phone.until("a wrong code says so") { try await phone.read("!window.stale && $('pairnote').textContent.length > 0") as? Bool == true }
        try await phone.run("window.stillHere = true; location.hash = '#pair=\(Phone.code)'")
        try await shows(PhonePlace.home)
        try await expect("window.stillHere", true, "the page wasn't loaded again")
        try await expect("$('pair').hidden", true)
        try await expect("$('pairnote').textContent", "")
        try await expect("location.hash", "", "the code doesn't stay in the address")
    }

    func testACodeUsedAlreadyLeavesAPairedPhonePaired() async throws {
        try await open()
        try await phone.run("location.hash = '#pair=WXYZ-1234'")
        try await phone.until("it says the code didn't work") { try await phone.read("$('banner').textContent") as? String == "That code didn't work, but this phone is still paired." }
        try await expect("$('pair').hidden", true, "still paired")
        try await expect("localStorage.getItem('shades.key')", Phone.pass, "with its key")
        try await expect("location.hash", "")
        try await phone.tap(".place", "Steve Pawsniak")
        try await shows(steveKey)

        try await phone.run("pass = 'gone'; localStorage.setItem('shades.key', 'gone'); location.hash = '#pair=WXYZ-1234'")
        try await phone.until("a key that's gone and a code that didn't work ask to pair") { try await phone.read("!$('pair').hidden") as? Bool == true }
        try await expect("$('pairnote').textContent", "That code didn't work. Turn pairing on again in The Kitty Litter on your Mac for a new one.")
    }

    func testTheHomeScreenAppSaysToTypeTheCode() async throws {
        try await open(paired: false)
        try await phone.until("the page asks for a code") { try await phone.read("!window.stale && !$('pair').hidden") as? Bool == true }
        try await expect("$('pairhow').textContent.includes('Scan it with your camera')", true, "in Safari, scanning works")
        try await phone.run("Object.defineProperty(navigator, 'standalone', { configurable: true, value: true }); pairing()")
        try await expect("$('pairhow').textContent", "Turn on The Kitty Litter on my phone in Settings on your Mac, and it shows a code. Type it here, since scanning it opens Safari rather than this app.")
    }

    func testPairTakesATap() async throws {
        try await open(paired: false)
        try await phone.until("the page asks for a code") { try await phone.read("!$('pair').hidden") as? Bool == true }
        try await phone.tap("#code")
        try await phone.type(Phone.code)
        try await phone.tap("#pairform button", "Pair")
        try await shows(PhonePlace.home)

        try await phone.run("localStorage.clear()")
        phone.open(PhonePlace.home)
        try await phone.until("the page asks again") { try await phone.read("!window.stale && !$('pair').hidden") as? Bool == true }
        try await phone.tap("#code")
        try await phone.type(Phone.code)
        try await phone.press(.space, on: "#pairform button", "Pair")
        try await shows(PhonePlace.home)
    }

    func testTappingAPlaceOpensItAndBackComesHome() async throws {
        try await open()
        try await phone.tap(".place", "Steve Pawsniak")
        try await shows(steveKey)
        try await expect("$('pillname').textContent", "Steve Pawsniak")
        try await expect("$('tabs').hidden", true, "pushed pages cover the tab bar")
        try await phone.tap("#back")
        try await shows(PhonePlace.home)
        try await expect("$('tabs').hidden", false)
        try await phone.press(.returnKey, on: ".place", "Steve Pawsniak")
        try await shows(steveKey)
        try await phone.press(.space, on: "#back")
        try await shows(PhonePlace.home)
        try await phone.tap(".place", "Pepper")
        try await shows(PhonePlace.key(.channel(.of(pepper))))
        try await phone.tap("#back")
        try await shows(PhonePlace.home)
        for (tab, title) in [("threads", "Threads"), ("activity", "Activity")] {
            try await phone.tap("#tabs button[data-tab=\"\(tab)\"]")
            try await shows(tab)
            try await expect("$('title').textContent", title)
            try await expect("$('back').hidden", true, "top-level tabs have no Back button")
            try await expect("$('tabs').hidden", false)
        }
        try await phone.tap("#tabs button[data-tab=\"home\"]")
        try await shows(PhonePlace.home)
    }

    // Outside the repo: an iPhone's WebKit doesn't always redraw what changes in a fixed bar unless it's on its own layer.
    func testWhatChangesInTheBarIsOnItsOwnLayerSoAnIPhoneDrawsIt() async throws {
        try await open(at: steveKey)
        try await expect("$('back').hidden", false)
        for part in ["back", "title", "pill", "actions"] {
            try await expect("getComputedStyle($('\(part)')).willChange", "transform", part)
        }
    }

    func testTheChatHeaderHidesOnDownwardDragAndReturnsOnUpwardDrag() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = 0; $('scroll').dispatchEvent(new Event('scroll'))")
        try await expect("$('top').classList.contains('away')", false, "shown at the top")
        try await phone.run("""
            $('scroll').scrollTop = 140;
            $('scroll').dispatchEvent(new Event('touchstart'));
            $('scroll').scrollTop = 220;
            $('scroll').dispatchEvent(new Event('scroll'));
            window.dispatchEvent(new Event('touchend'));
            """)
        try await phone.until("downward finger drag hides the chat header") { try await phone.read("$('top').classList.contains('away')") as? Bool == true }
        try await phone.run("window.pushedShows = 0; const origShow = show; show = (next, cached) => { window.pushedShows += 1; return origShow(next, cached); };")
        phone.push()
        try await phone.until("the stream update arrived") { try await phone.read("window.pushedShows") as? Int ?? 0 >= 1 }
        try await expect("$('top').classList.contains('away')", true, "a stream update doesn't drop the header back down")
        try await phone.run("""
            $('scroll').dispatchEvent(new Event('touchstart'));
            $('scroll').scrollTop = 190;
            $('scroll').dispatchEvent(new Event('scroll'));
            window.dispatchEvent(new Event('touchend'));
            """)
        try await phone.until("upward finger drag brings the chat header back") { try await phone.read("$('top').classList.contains('away')") as? Bool == false }
        try await phone.run("""
            $('scroll').scrollTop = 220;
            $('scroll').dispatchEvent(new Event('touchstart'));
            $('scroll').scrollTop = 300;
            $('scroll').dispatchEvent(new Event('scroll'));
            window.dispatchEvent(new Event('touchend'));
            """)
        try await phone.until("hidden again") { try await phone.read("$('top').classList.contains('away')") as? Bool == true }
        try await phone.run("$('scroll').scrollTop = 20; $('scroll').dispatchEvent(new Event('scroll'))")
        try await phone.until("always returns near the top") { try await phone.read("$('top').classList.contains('away')") as? Bool == false }
    }

    func testTheBarAndTheBoxStayInSightWithTheKeyboardUp() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        let box = "Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)"
        try await expect("Math.round($('top').getBoundingClientRect().top)", 0)
        try await expect(box, 0)
        try await expect("$('scroll').getBoundingClientRect().bottom <= $('box').getBoundingClientRect().top + 1", true, "scroll area never extends behind the composer")
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 300, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 400, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'))
            """)
        try await phone.until("the bar comes down to the top of what you see") { try await phone.read("Math.round($('top').getBoundingClientRect().top)") as? Int == 300 }
        try await expect(box, 100, "the box sits on the keyboard")
        try await expect("$('scroll').getBoundingClientRect().bottom <= $('box').getBoundingClientRect().top + 1", true, "scroll area stays above the composer with keyboard up")
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 0, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'))
            """)
        try await phone.until("the bar goes back once the keyboard does") { try await phone.read("Math.round($('top').getBoundingClientRect().top)") as? Int == 0 }
        try await expect(box, 0)
    }

    func testAChannelsInProgressOpensActivity() async throws {
        try await open(at: steveKey)
        try await expect("$('link').textContent", "1 in progress")
        try await phone.tap("#link")
        try await shows("activity")
        try await phone.tap("#tabs button[data-tab=\"home\"]")
        try await shows(PhonePlace.home)
        try await phone.tap(".place", "Steve Pawsniak")
        try await shows(steveKey)
        try await phone.press(.returnKey, on: "#link")
        try await shows("activity")
    }

    func testAParentOpensItsThreadFromItsWordsOrItsReplyBar() async throws {
        try await open(at: steveKey)
        try await phone.tap(".msg .bubble", "How's it going?")
        try await shows(threadKey)
        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.tap(".replybar")
        try await shows(threadKey)
        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.press(.returnKey, on: ".replybar")
        try await shows(threadKey)
    }

    func testAParentWithNoRepliesOpensFromTheKeyboardToo() async throws {
        let quiet = PhonePlace.key(.thread("n", in: .channel(.of(steve))))
        try await open(at: steveKey)
        try await phone.tap(".msg .bubble", "Nobody answered. See https://example.com/notes")
        try await shows(quiet)
        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.press(.returnKey, on: ".open", "Open thread")
        try await shows(quiet)
    }

    func testALinkInAParentAsksWithoutOpeningTheThread() async throws {
        try await open(at: steveKey)
        try await phone.tap(".msg .bubble .link")
        try await phone.until("the link asks") { try await isOpen("linksheet") }
        try await Task.sleep(nanoseconds: 300_000_000)
        try await expect("view.key", steveKey, "still on the channel")
        XCTAssertEqual(phone.watched.last, steveKey)
    }

    func testAReplyAlsoSentToTheChannelOpensItsThread() async throws {
        try await open(at: steveKey)
        try await phone.tap(".context")
        try await shows(threadKey)
        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.press(.returnKey, on: ".context")
        try await shows(threadKey)
    }

    func testTheWayUpGoesToTheNewLine() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.until("the way up shows") { try await phone.read("!$('jumpnew').hidden") as? Bool == true }
        try await phone.tap("#jumpnew")
        try await phone.until("the New line is in sight") { try await phone.read("$('jumpnew').hidden") as? Bool == true }
        try await expect("document.querySelector('.new').getBoundingClientRect().top >= $('top').getBoundingClientRect().bottom", true)
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        try await phone.until("the way up shows again") { try await phone.read("!$('jumpnew').hidden") as? Bool == true }
        try await phone.press(.returnKey, on: "#jumpnew")
        try await phone.until("Return goes up too") { try await phone.read("$('jumpnew').hidden") as? Bool == true }
    }

    func testLoadOlderAsksForOlderPosts() async throws {
        try await open(at: steveKey)
        try await phone.tap(".older")
        try await did("older", .older(.of(steve)))
        try await phone.press(.returnKey, on: ".older")
        try await phone.until("Return asks again") { asked("older") == 2 }
    }

    func testSearchFindsAMessageAndOpensItsPage() async throws {
        try await open(at: steveKey)
        try await phone.tap("#find")
        try await expect("$('search').hidden", false)
        try await expect(focus, "query", "the keyboard goes to the field")
        try await phone.type("going")
        try await phone.until("it finds the message") { try await phone.read("document.querySelectorAll('#found .hit').length") as? Int ?? 0 > 0 }
        XCTAssertEqual(phone.searches.last, "going")
        try await phone.press(.returnKey)
        try await expect("document.querySelectorAll('#found .hit').length > 0", true, "Return keeps what it found")
        try await phone.tap("#found .hit")
        try await phone.until("Search goes away") { try await phone.read("$('search').hidden") as? Bool == true }
        try await phone.until("its page shows it") { try await phone.read("!!document.querySelector('.msg.landed')") as? Bool == true }
    }

    func testSearchFromTheKeyboard() async throws {
        try await open(at: steveKey)
        try await phone.press(.returnKey, on: "#find")
        try await phone.until("Search opens") { try await phone.read("$('search').hidden") as? Bool == false }
        try await phone.type("going")
        try await phone.until("it finds the message") { try await phone.read("document.querySelectorAll('#found .hit').length") as? Int ?? 0 > 0 }
        try await phone.press(.returnKey, on: "#found .hit")
        try await phone.until("its page shows it") { try await phone.read("!!document.querySelector('.msg.landed')") as? Bool == true }
    }

    func testCancelPutsSearchAway() async throws {
        try await open(at: steveKey)
        let seen = asked("seen")
        try await phone.tap("#find")
        try await phone.tap("#searchcancel")
        try await expect("$('search').hidden", true)
        try await expect("$('bar').hidden", false)
        try await expect("view.key", steveKey)
        try await phone.until("the channel counts as seen again") { asked("seen") > seen }
        try await phone.tap("#find")
        try await phone.press(.space, on: "#searchcancel")
        try await phone.until("Space puts it away too") { try await phone.read("$('search').hidden") as? Bool == true }
    }

    func testTheArrowSendsWhatYouTyped() async throws {
        try await open(at: threadKey)
        try await expect("$('send').disabled", true, "nothing to send yet")
        try await phone.tap("#words")
        try await phone.type("Ship it")
        try await phone.tap("#send")
        guard case .send(let words, _, _, let also, let files, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertEqual(words, "Ship it")
        XCTAssertFalse(also)
        XCTAssertEqual(files, [])
        try await phone.until("the box empties") { try await phone.read("$('words').value") as? String == "" }
    }

    func testSendingFromHigherUpTakesYouToWhatYouSent() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = 0; $('scroll').dispatchEvent(new Event('scroll'))")
        try await phone.until("it's at the top") { try await phone.read("Math.round($('scroll').scrollTop)") as? Int == 0 }
        try await expect("$('scroll').clientHeight + $('scroll').scrollTop < $('scroll').scrollHeight - 200", true, "a long way from the foot")
        try await phone.tap("#words")
        try await phone.type("Ship it")
        try await phone.tap("#send")
        _ = try await did("send")
        try await phone.until("it goes to the foot, where what you sent is") { try await phone.read("$('scroll').clientHeight + $('scroll').scrollTop >= $('scroll').scrollHeight - 2") as? Bool == true }
        try await expect("Math.round(window.scrollY)", 0, "root window never scrolls on send")
    }

    func testReturnMakesANewLineAndTheArrowTakesTheKeyboard() async throws {
        try await open(at: threadKey)
        try await phone.tap("#words")
        try await phone.type("One")
        try await phone.press(.returnKey)
        try await phone.type("Two")
        try await expect("$('words').value", "One\nTwo")
        XCTAssertEqual(asked("send"), 0, "Return didn't send")
        try await phone.press(.returnKey, on: "#send")
        guard case .send(let words, _, _, _, _, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertEqual(words, "One\nTwo")
    }

    func testEachKittensBoxHasWhatYouTypedThereInTheRoomItTakesAndThroughAReload() async throws {
        try await open(at: steveKey)
        let height = "Math.round($('words').getBoundingClientRect().height)"
        let empty = try await phone.read(height) as? Int ?? 0
        XCTAssertGreaterThanOrEqual(empty, 40)
        try await phone.tap("#words")
        for line in ["One", "Two"] {
            try await phone.type(line)
            try await phone.press(.returnKey)
        }
        try await phone.type("Three")
        let tall = try await phone.read(height) as? Int ?? 0
        XCTAssertGreaterThan(tall, empty + 30, "three lines")

        try await phone.tap("#back")
        try await shows(PhonePlace.home)
        try await phone.tap(".place", "Pepper")
        try await shows(PhonePlace.key(.channel(.of(pepper))))
        try await expect("$('words').value", "", "nothing of Steve's")
        try await expect(height, empty, "in a box one line high")
        try await expect("$('send').disabled", true)

        try await phone.tap("#back")
        try await shows(PhonePlace.home)
        try await phone.tap(".place", "Steve Pawsniak")
        try await shows(steveKey)
        try await expect("$('words').value", "One\nTwo\nThree")
        try await expect(height, tall, "with room for all of it, though the box was hidden when the words came back")
        try await phone.tap("#find")
        try await phone.tap("#searchcancel")
        try await expect(height, tall, "and after Search")

        phone.open(steveKey)
        try await shows(steveKey)
        try await expect("$('words').value", "One\nTwo\nThree", "the page was thrown away and loaded again")
        try await expect(height, tall)
        try await phone.tap("#send")
        guard case .startTopic(let words, with: _, id: _, files: _)? = try await did("send") else { return XCTFail("not a new thread") }
        XCTAssertEqual(words, "One\nTwo\nThree")
    }

    func testPastingOverAMessageThatsOnItsWayLeavesWhatYouPastedWhole() async throws {
        try await open(at: threadKey)
        phone.holdingActs = true
        try await phone.tap("#words")
        try await phone.type("no")
        try await phone.tap("#send")
        try await phone.run("$('words').focus(); $('words').select(); document.execCommand('insertText', false, 'not before Friday')")
        try await expect("$('words').value", "not before Friday")
        phone.letActsGo()
        _ = try await did("send")
        try await phone.until("the send is answered") { try await phone.read("going.size") as? Int == 0 }
        try await expect("$('words').value", "not before Friday", "not cut where the old words were")
        try await expect("$('send').disabled", false)
    }

    func testAlsoSendToTheChannelGoesWithTheReply() async throws {
        try await open(at: threadKey)
        try await expect("$('alsotext').textContent", "Also send to Steve Pawsniak")
        try await phone.tap("#alsolabel")
        try await expect("$('also').checked", true)
        try await phone.tap("#words")
        try await phone.type("For everyone")
        try await phone.tap("#send")
        guard case .send(_, _, _, let also, _, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertTrue(also)
        try await phone.until("it's for one message") { try await phone.read("$('also').checked") as? Bool == false }
        try await phone.press(.space, on: "#also")
        try await expect("$('also').checked", true, "Space ticks it")
    }

    func testPlusAttachesAPhotoThatGoesWithTheMessage() async throws {
        try await open(at: threadKey)
        phone.picks = [try picture()]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("the photo is attached") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        XCTAssertEqual(phone.panels, 1)
        XCTAssertEqual(phone.uploads.map(\.type), ["image/jpeg"], "made smaller here first")
        try await expect("$('send').disabled", false, "a photo alone can go")
        try await phone.tap(".attachment button")
        try await phone.until("✕ takes it off") { try await phone.read("document.querySelectorAll('.attachment').length") as? Int == 0 }

        try await phone.press(.returnKey, on: "#attach")
        try await sheetReady("attachsheet")
        try await phone.press(.returnKey, on: "#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("Return attaches one too") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        XCTAssertEqual(phone.panels, 2)
        try await phone.press(.returnKey, on: ".attachment button")
        try await phone.until("Return on ✕ takes it off") { try await phone.read("document.querySelectorAll('.attachment').length") as? Int == 0 }
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("and on again") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        try await phone.tap("#send")
        guard case .send(_, _, _, _, let files, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertEqual(files.count, 1)
    }

    func testAPhotoShowsAtOnceAndSaysHowFarItsGotUntilItsUp() async throws {
        try await open(at: threadKey)
        phone.holdingUploads = true
        phone.picks = [try picture()]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("its chip shows while it's still going up") { try await phone.read("document.querySelectorAll('.attachment.going img').length") as? Int == 1 }
        try await expect("/^(\\d+%|Sending…)$/.test(document.querySelector('.attachment.going .state').textContent)", true, "saying how far it's got")
        try await expect("$('send').disabled", true, "with nothing to send until it's up")
        phone.letUploadsGo()
        try await phone.until("then it's attached") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        try await expect("document.querySelector('.attachment span').textContent", phone.uploads.last?.name)
        try await expect("document.querySelectorAll('.attachment .state').length", 0, "and only its name once it's up")
        try await expect("$('send').disabled", false)
    }

    func testAPhotosLongNameGivesWaySoHowFarItsGotReadsWhole() async throws {
        try await open(at: threadKey)
        phone.holdingUploads = true
        phone.picks = [try picture(named: "A photo with a very long name from a camera roll somewhere.png")]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("its chip shows while it's going up") { try await phone.read("document.querySelectorAll('.attachment.going .state').length") as? Int == 1 }
        try await expect("(() => { const state = document.querySelector('.attachment .state'); return state.scrollWidth <= state.clientWidth })()", true, "how far it's got reads whole")
        try await expect("(() => { const name = document.querySelector('.attachment .name'); return name.scrollWidth > name.clientWidth })()", true, "and the name is what's cut")
        try await expect("document.querySelector('.attachment').getBoundingClientRect().right <= $('box').getBoundingClientRect().right", true, "inside the box")
        phone.letUploadsGo()
    }

    func testAPhotoGoesUpNoBiggerThanAModelReadsIt() async throws {
        try await open(at: threadKey)
        for (width, height) in [(4032, 3024), (3024, 4032), (4032, 2268), (8000, 2000), (800, 600)] {
            let made = try await phone.run("""
                const canvas = document.createElement('canvas');
                canvas.width = width; canvas.height = height;
                canvas.getContext('2d').fillRect(0, 0, width, height);
                const photo = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
                const shrunk = await shrink(new File([photo], 'photo.png', { type: 'image/png' }));
                const bitmap = await createImageBitmap(shrunk);
                return [bitmap.width, bitmap.height, shrunk.type];
                """, ["width": width, "height": height]) as? [Any]
            let size = try XCTUnwrap(made?.prefix(2).compactMap { ($0 as? NSNumber)?.intValue }, "\(width)×\(height)")
            XCTAssertEqual(made?.last as? String, "image/jpeg")
            XCTAssertLessThanOrEqual(size.max() ?? .max, 1568, "\(width)×\(height) went up as \(size)")
            XCTAssertLessThanOrEqual(size.reduce(1, *), 1_150_000, "\(width)×\(height) went up as \(size)")
            if width * height <= 1_150_000 { XCTAssertEqual(size, [width, height], "a small one stays as it is") }
        }
    }

    func testFilesStillGoingUpWhenYouLeaveNeverAttachWhereYouWent() async throws {
        for comesBack in [false, true] {
            try await open(at: threadKey)
            phone.holdingUploads = true
            phone.picks = try (1...3).map { try picture(named: "photo-\($0).png") }
            try await phone.tap("#attach")
            try await sheetReady("attachsheet")
            try await phone.tap("#attachmedia")
            try await sheetClosed("attachsheet")
            try await phone.until("the first is going up") { phone.uploads.count == 1 }

            try await phone.run("go('shades', 'cut')")
            try await shows("shades")
            if comesBack {
                try await phone.run("go(place, 'cut')", ["place": threadKey])
                try await shows(threadKey)
            }
            phone.letUploadsGo()
            try await phone.until("it's done with the files you picked") { try await phone.read("uploading") as? Bool == false }
            try await expect("attached.length", 0, "nothing you picked for the thread is in a box you never put it in")
            XCTAssertEqual(phone.uploads.count, 1, "and the rest never go up")
            try await expect("$('attach').disabled", false, "you can attach something here")
        }
    }

    func testTakingOffAPhotoWhileItGoesUpStopsIt() async throws {
        try await open(at: threadKey)
        phone.holdingUploads = true
        phone.picks = [try picture()]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("its chip shows") { try await phone.read("document.querySelectorAll('.attachment.going').length") as? Int == 1 }
        try await phone.until("it's going up") { phone.uploads.count == 1 }
        try await phone.tap(".attachment.going button")
        try await phone.until("✕ takes it off") { try await phone.read("document.querySelectorAll('.attachment').length") as? Int == 0 }
        try await phone.until("and stops it going up") { phone.stoppedUploads == 1 }
        phone.letUploadsGo()

        phone.holdingUploads = false
        phone.picks = [try picture()]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("another one goes up") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        try await expect("document.querySelectorAll('.attachment').length", 1, "and the first doesn't come back once the Mac answers")
        try await phone.tap(".attachment button")
        try await phone.until("the Mac is told to forget the one it has") { asked("unattach") > 0 }
        XCTAssertEqual(phone.acts.filter { $0.ask.act == "unattach" }.map(\.ask.id), ["file-2"], "it never had the first, so there was nothing to forget")
    }

    private func picture(width: Int = 40, height: Int = 30, named name: String? = nil) throws -> URL {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PressPhoneTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name ?? "picture.png")
        try png.write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return file
    }

    func testAnApprovalsButtonsAnswerIt() async throws {
        try await open(at: "activity")
        try await phone.tap(".card.approval button", "Allow")
        guard case .approval(let request, let decision)? = try await did("approval") else { return XCTFail("not an approval") }
        XCTAssertEqual(request.id, "ap")
        XCTAssertEqual(decision, .accept)
        try await expect("[...document.querySelectorAll('.card.approval button')].every((b) => b.disabled)", true)

        phone.open("activity")
        try await shows("activity")
        try await phone.press(.returnKey, on: ".card.approval button", "Deny")
        try await phone.until("Return denies it") { asked("approval") == 2 }
        guard case .approval(_, .decline)? = phone.acts.last?.action else { return XCTFail("not denied") }

        phone.open("activity")
        try await shows("activity")
        try await phone.press(.space, on: ".card.approval button", "Allow for this session")
        try await phone.until("Space allows it for the session") { asked("approval") == 3 }
        guard case .approval(_, .acceptForSession)? = phone.acts.last?.action else { return XCTFail("not for the session") }

        phone.open("activity")
        try await shows("activity")
        try await phone.tap(".card.approval button", "Ignore")
        try await phone.until("Ignore takes it away") { asked("approval") == 4 }
        guard case .ignore(let ignored)? = phone.acts.last?.action else { return XCTFail("not ignored") }
        XCTAssertEqual(ignored.id, "ap")
        try await expect("[...document.querySelectorAll('.card.approval .footer')].map((p) => p.textContent).includes('\(CatWords.ignoreLeavesItWaiting)')", true)
    }

    func testAnAsksButtonsAnswerIt() async throws {
        try await open(at: "activity")
        try await phone.tap(".card.ask button", "Allow")
        try await did("ask", .inbox(.allow(phone.book.card("k1"))))
        try await expect("[...document.querySelectorAll('.card.ask button')].every((b) => b.disabled)", true)

        phone.open("activity")
        try await shows("activity")
        try await phone.press(.returnKey, on: ".card.ask button", "Deny")
        try await phone.until("Return denies it") { asked("ask") == 2 }
        XCTAssertEqual(phone.acts.last?.action, .inbox(.deny(phone.book.card("k1"))))

        phone.open("activity")
        try await shows("activity")
        try await phone.tap(".card.ask button", "Ignore")
        try await phone.until("Ignore takes it away") { asked("ask") == 3 }
        XCTAssertEqual(phone.acts.last?.action, .inbox(.ignore(phone.book.card("k1"))))
    }

    func testASettingsChangeCardTakesRadioConfirmAndIgnoreOnAPhone() async throws {
        try await open(at: "activity")
        try await expect("[...document.querySelectorAll('.card.change input[type=radio]')].map((r) => r.value)", ["decline", "accept"])
        try await expect("[...document.querySelectorAll('.card.change input[type=radio]')].every((r) => !r.checked)", true)
        try await expect("document.querySelector('.card.change button.capsule.go').disabled", true)
        try await expect("document.querySelector('.card.change pre').textContent", "- a\n+ b")

        try await phone.tap(".card.change .opt-name", "Allow")
        try await expect("document.querySelector('.card.change button.capsule.go').disabled", false)
        try await expect("document.querySelector('.card.change button.capsule.go').textContent", "Allow")
        try await phone.tap(".card.change button.capsule.go", "Allow")
        try await did("ask", .inbox(.allow(phone.book.card("c1"))))
        try await expect("[...document.querySelectorAll('.card.change input[type=radio]')].every((r) => r.disabled)", true)

        phone.open("activity")
        try await shows("activity")
        try await phone.tap(".card.change .opt-name", "Deny")
        try await phone.tap(".card.change button.capsule.go", "Deny")
        try await phone.until("Deny answers the change") { asked("ask") == 2 }
        XCTAssertEqual(phone.acts.last?.action, .inbox(.deny(phone.book.card("c1"))))

        phone.open("activity")
        try await shows("activity")
        try await phone.tap(".card.change button", "Ignore")
        try await phone.until("Ignore dismisses the change") { asked("ask") == 3 }
        XCTAssertEqual(phone.acts.last?.action, .inbox(.ignore(phone.book.card("c1"))))
        try await expect("[...document.querySelectorAll('.card.change button')].every((b) => b.disabled)", true)
    }

    func testInlineChangeAndAskCardsWorkInsideThreadViewOnPhone() async throws {
        let change = InboxEntry(
            id: "c-inline",
            kind: .decision,
            text: "Asks to change ~/k/steve/kitten.json.",
            threadID: "a",
            threadTitle: "Work",
            at: noon,
            change: ChangeRequest(file: "~/k/steve/kitten.json", replace: "\"a\"", with: "\"b\"", why: "Update profile.")
        )
        let ask = InboxEntry(
            id: "k-inline",
            kind: .decision,
            text: "Asks for your yes to: Merge PR.",
            threadID: "a",
            threadTitle: "Work",
            at: noon,
            ask: AskRequest(ask: "Merge PR.", readFromWords: false)
        )
        let waiting = Waiting(owners: ["c-inline": steve.id, "k-inline": steve.id], reports: [change, ask])
        let customBook = ChannelBook.build(
            kittens: [steve],
            threads: [thread("a", of: steve)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Update it", reply: "Ready.", repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting
        )
        phone = Phone(book: customBook, now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)

        try await expect("document.querySelectorAll('.card.decision.change').length", 1)
        try await expect("document.querySelectorAll('.card.decision.ask').length", 1)
        try await expect("document.querySelector('.card.decision.change pre').textContent", "- \"a\"\n+ \"b\"")
        try await expect("document.querySelector('.card.decision.change button.capsule.go').disabled", true)
        try await expect("document.querySelector('.card.decision.ask button.capsule.go').disabled", true)

        try await phone.tap(".card.decision.change .opt-name", "Allow")
        try await phone.tap(".card.decision.change button.capsule.go", "Allow")
        try await did("ask", .inbox(.allow(phone.book.card("c-inline"))))

        try await phone.tap(".card.decision.ask .opt-name", "Deny")
        try await phone.tap(".card.decision.ask button.capsule.go", "Deny")
        try await phone.until("inline ask denies") { asked("ask") == 2 }
        XCTAssertEqual(phone.acts.last?.action, .inbox(.deny(phone.book.card("k-inline"))))
    }

    func testAQuestionsChoiceAnswersItOnTheTap() async throws {
        try await open(at: "activity")
        try await phone.tap(".card.question button", "System")
        guard case .answer(let question, let answers)? = try await did("answer") else { return XCTFail("not an answer") }
        XCTAssertEqual(question.id, "q")
        XCTAssertEqual(answers, [["y"]])

        phone.open("activity")
        try await shows("activity")
        try await phone.press(.returnKey, on: ".card.question button", "Silkscreen")
        try await phone.until("Return answers it") { asked("answer") == 2 }
        guard case .answer(_, [["s"]])? = phone.acts.last?.action else { return XCTFail("not Silkscreen") }
    }

    func testAQuestionWithPartsTakesEveryPartAndThenSendAnswer() async throws {
        try await open(at: "activity")
        try await expect("[...document.querySelectorAll('.card.question button')].find((b) => b.textContent === 'Send answer').disabled", true)
        try await phone.tap(".card.question button", "Home")
        try await phone.tap(".card.question button", "Blog")
        try await phone.tap(".card.question input")
        try await phone.type("No")
        try await phone.tap(".card.question button", "Send answer")
        guard case .answer(let question, let answers)? = try await did("answer") else { return XCTFail("not an answer") }
        XCTAssertEqual(question.id, "q2")
        XCTAssertEqual(answers, [["h", "b"], ["No"]])

        phone.open("activity")
        try await shows("activity")
        try await phone.press(.space, on: ".card.question button", "Blog")
        try await expect("[...document.querySelectorAll('.card.question button')].find((b) => b.textContent === 'Blog').getAttribute('aria-pressed')", "true")
        try await phone.tap(".card.question input")
        try await phone.type("Yes")
        try await phone.press(.returnKey, on: ".card.question button", "Send answer")
        try await phone.until("Return sends the answer") { asked("answer") == 2 }
        guard case .answer(_, [["b"], ["Yes"]])? = phone.acts.last?.action else { return XCTFail("not the second answer") }
    }

    func testAReportsReplyOpensItsThreadAndDoneClearsIt() async throws {
        try await open(at: "activity")
        try await phone.tap(".card.report button", "Done")
        try await did("done", .inbox(.done(phone.book.card("r1"))))
        try await phone.tap(".card.report button", "Reply")
        try await shows("r:r1@p")
        try await expect("$('box').hidden", false, "with a box to reply in")
        try await phone.tap("#back")
        try await shows("activity")
        try await phone.press(.returnKey, on: ".card.report button", "Ask")
        try await shows("r:s1@a")
    }

    func testClearAndAnIssueInActivity() async throws {
        try await open(at: "activity")
        try await phone.tap(".section button", "Clear")
        try await did("clear", .inbox(.clear(.shipped)))
        try await phone.press(.space, on: ".section button", "Clear")
        try await phone.until("Space clears too") { asked("clear") == 2 }
        try await phone.tap(".issue")
        try await shows(PhonePlace.key(.thread("a", in: .activity)))
        try await phone.tap("#back")
        try await shows("activity")
        try await phone.press(.returnKey, on: ".issue")
        try await shows(PhonePlace.key(.thread("a", in: .activity)))
    }

    func testThreadsOpensEachThread() async throws {
        try await open(at: "threads")
        try await phone.tap(".digest")
        try await phone.until("a thread opens") { (try await phone.read("!document.documentElement.dataset.turn && view && view.key") as? String)?.hasPrefix("t:") == true }
        try await phone.tap("#back")
        try await shows("threads")
        try await phone.press(.returnKey, on: ".digest")
        try await phone.until("Return opens it too") { (try await phone.read("!document.documentElement.dataset.turn && view && view.key") as? String)?.hasPrefix("t:") == true }
    }

    func testMarkAsReadMarksAChannelsNewThreadsRead() async throws {
        let pepperKey = PhonePlace.key(.channel(.of(pepper)))
        try await open(at: pepperKey, unread: ["p"])
        let count = try await phone.read("view.places.find((place) => place.key === '\(pepperKey)').unread") as? Int
        XCTAssertEqual(count, 1, "the list says how much is new")
        try await phone.until("Mark as read shows") { try await phone.read("$('read').hidden") as? Bool == false }
        try await phone.tap("#read")
        try await did("read", .markRead(["p"]))
        try await phone.press(.returnKey, on: "#read")
        try await phone.until("Return marks it too") { asked("read") == 2 }

        try await open(at: steveKey, unread: ["p"])
        let hidden = try await phone.read("$('read').hidden") as? Bool
        XCTAssertEqual(hidden, true, "a channel with nothing new has nothing to mark")
    }

    func testMarkUnreadMarksTheLatestReplyNew() async throws {
        try await open(at: threadKey)
        try await phone.tap("#unread")
        try await did("unread", .markUnread("a", from: "e1:reply"))
        try await phone.press(.returnKey, on: "#unread")
        try await phone.until("Return marks it too") { asked("unread") == 2 }
    }

    // Outside the repo: the Mac's web view has no push, and an iPhone ends the page before its unsubscribe resolves.
    func testNotificationsTheMacTurnsAwaySaySoAndOfferTurnOnAgain() async throws {
        try await open(at: "activity")
        func turnOn() async throws {
            try await phone.run("""
                window.unsubscribed = false;
                Notification.requestPermission = async () => 'granted';
                Object.defineProperty(navigator, 'serviceWorker', { configurable: true, value: { ready: Promise.resolve({ pushManager: { subscribe: async () => ({
                    toJSON: () => ({ endpoint: 'https://push.example/phone', keys: { p256dh: 'key', auth: 'auth' } }),
                    unsubscribe: () => { window.unsubscribed = true; return new Promise(() => {}); },
                }) } }) } });
                pushKey = 'AAAA';
                offer(words.notifyAsk, true);
                """)
            try await phone.tap("#notifybutton")
        }
        phone.pushAnswer = 400
        try await turnOn()
        try await phone.until("it says notifications didn't turn on") { try await phone.read("$('banner').textContent") as? String == "Notifications didn't turn on, since your Mac couldn't use this phone's push service." }
        try await expect("!$('notify').hidden && !$('notifybutton').hidden && !$('notifybutton').checked", true, "the switch stays off and ready to try again")
        try await expect("$('notifybutton').type === 'checkbox' && $('notifybutton').hasAttribute('switch')", true, "native iOS switch")
        try await expect("window.unsubscribed", false, "and what the Mac turned away is left alone")

        phone.pushAnswer = 204
        try await turnOn()
        try await phone.until("taken, the note goes") { try await phone.read("$('notify').hidden") as? Bool == true }
        try await expect("window.unsubscribed", false)
    }

    func testTryAgainSendsItAgain() async throws {
        try await open(at: threadKey)
        try await phone.tap(".retry")
        try await did("retry", .tryAgain("sent-1"))
        phone.open(threadKey)
        try await shows(threadKey)
        try await phone.press(.returnKey, on: ".retry")
        try await phone.until("Return tries again") { asked("retry") == 2 }
    }

    func testAKittensParagraphsHeadingsAndQuotesHaveRoomBetweenThemAndAListsItemsStayClose() async throws {
        let reply = "First.\n\nSecond.\n\n## Heading\n\nThird.\n\n- One\n- Two\n\n> Quote\n\nLast."
        phone = Phone(book: ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: reply, repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false
        ), now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)
        let blocks = "[...document.querySelector('.msg:not(.mine) .bubble').children]"
        try await expect("\(blocks).map((block) => block.localName).join(' ')", "p p h4 p div div blockquote p")
        let gaps = try await phone.read("\(blocks).slice(1).map((block, i) => block.getBoundingClientRect().top - \(blocks)[i].getBoundingClientRect().bottom)") as? [Double] ?? []
        XCTAssertEqual(gaps.count, 7)
        for (index, gap) in gaps.enumerated() {
            if index == 4 { XCTAssertEqual(gap, 4.0, accuracy: 0.5, "a list's items stay close") } else { XCTAssertEqual(gap, 16.0, accuracy: 0.5, "16px between block \(index + 1) and the next") }
        }
        try await expect("\(blocks)[0].getBoundingClientRect().top - document.querySelector('.msg:not(.mine) .bubble').getBoundingClientRect().top", 0.0, "bare prose has no bubble padding above the first block")
    }

    func testShowMoreOpensALongMessageAndShowLessCutsIt() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await expect("document.querySelectorAll('.bubble.cut').length", 1)
        try await phone.tap(".more", "Show more")
        try await expect("document.querySelectorAll('.bubble.cut').length", 0)
        try await phone.press(.returnKey, on: ".more", "Show less")
        try await expect("document.querySelectorAll('.bubble.cut').length", 1)
        try await phone.press(.space, on: ".more", "Show more")
        try await expect("document.querySelectorAll('.bubble.cut').length", 0)
    }

    func testATableOfLongCellsIsCutLikeAnyLongMessage() async throws {
        let cell = "Moved every section onto the new grid and checked it on a phone, a tablet and a laptop."
        let table = "| Before | After |\n|---|---|\n" + (1...10).map { "| \($0). \(cell) | \(cell) |" }.joined(separator: "\n")
        phone = Phone(book: ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "What changed?", reply: table, repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false
        ), now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)
        try await expect("document.querySelectorAll('.bubble.cut table').length", 1)
        try await phone.tap(".more", "Show more")
        try await expect("document.querySelectorAll('.bubble.cut').length", 0)
    }

    func testScrollingUpALongConversationMovesWhatYouReadOnlyAsFarAsYouScrolled() async throws {
        func reply(_ index: Int) -> String {
            switch index % 3 {
            case 0: return (1...90).map { "Point \($0) of reply \(index)." }.joined(separator: "\n\n")
            case 1: return "Short reply \(index)."
            default: return (1...12).map { "Line \($0) of a middling reply \(index), long enough to wrap on a phone." }.joined(separator: "\n")
            }
        }
        let exchanges = (0..<30).map { index in
            Exchange(id: "e\(index)", asker: .you, askedAt: noon.addingTimeInterval(Double(index)), ask: "Question \(index)?", reply: reply(index), repliedAt: noon.addingTimeInterval(Double(index)))
        }
        phone = Phone(book: ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)],
            transcripts: ["a": exchanges],
            isReading: false, unreadable: 0, cantReachT3: false
        ), now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)
        try await phone.until("the conversation is long enough to scroll up through and done opening") {
            try await phone.read("scrollYPos() > 6000 && !document.querySelector('.opening')") as? Bool == true
        }
        let drifts = try await phone.run("""
            const frame = () => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(done, 30))));
            const box = scroller();
            const reading = () => [...$('rows').children].find((row) => row.getBoundingClientRect().bottom > box.getBoundingClientRect().top + 40);
            const drifts = [];
            await frame();
            while (box.scrollTop > 0) {
              const row = reading();
              const before = row.getBoundingClientRect().top;
              const from = box.scrollTop;
              box.scrollTop = from - 300;
              await frame();
              const moved = from - box.scrollTop;
              const drift = row.getBoundingClientRect().top - before - moved;
              if (Math.abs(drift) > 2) drifts.push(Math.round(drift));
            }
            return drifts;
            """) as? [Double]
        XCTAssertEqual(drifts, [], "what you read moves by what you scrolled and nothing more")
    }

    func testCopyCopiesTheCode() async throws {
        try await open(at: threadKey)
        try await phone.run("window.copied = []; Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (text) => { copied.push(text); } } });")
        try await phone.tap(".copy")
        try await phone.until("Copy copies the code") { try await phone.read("copied.join()") as? String == "swift test" }
        try await expect("document.querySelector('.copy').textContent", "Copied")
        XCTAssertEqual(asked("react"), 0, "and doesn't offer reactions")
        try await phone.press(.returnKey, on: ".copy")
        try await phone.until("Return copies it too") { try await phone.read("copied.length") as? Int == 2 }
    }

    func testLongPressingAMessageOffersReactionsAndSingleTapDoesNot() async throws {
        try await open(at: threadKey)
        try await phone.tap(".msg:not(.mine) .bubble pre")
        try await expectOpen("reactsheet", false, "a single tap never opens reactions accidentally")
        try await phone.hold(".msg:not(.mine) .bubble pre", until: { try await self.isOpen("reactsheet") })
        try await sheetReady("reactsheet")
        try await expect(focus, "👍", "the keyboard goes to the first mark")
        try await phone.tap("#marks button", "🎉")
        try await did("react", .react("e1:reply", .tada))
        try await sheetClosed("reactsheet")
        try await phone.tap(".reactions button", "👀")
        try await phone.until("a reaction's pill takes it off") { asked("react") == 2 }
        XCTAssertEqual(phone.acts.last?.action, .react("e1:reply", .eyes))
        try await phone.press(.returnKey, on: ".reactions button", "👀")
        try await phone.until("Return on a pill does too") { asked("react") == 3 }
    }

    func testReactFromTheKeyboardAndPutTheSheetAway() async throws {
        try await open(at: threadKey)
        try await phone.press(.returnKey, on: ".msg:not(.mine) .react")
        try await sheetReady("reactsheet")
        try await phone.press(.escape)
        try await sheetClosed("reactsheet")
        try await phone.press(.space, on: ".msg:not(.mine) .react")
        try await sheetReady("reactsheet")
        try await phone.tap("#reactsheet", at: CGPoint(x: Phone.size.width / 2, y: 40))
        try await sheetClosed("reactsheet")
        try await phone.press(.returnKey, on: ".msg:not(.mine) .react")
        try await sheetReady("reactsheet")
        try await phone.press(.returnKey, on: "#marks button", "❤️")
        try await did("react", .react("e1:reply", .heart))
    }

    func testATapOnALinkUnderTheBarScrollsToItFirstAsAPersonWould() async throws {
        try await open(at: threadKey)
        let under = try await phone.run("""
            const link = document.querySelector('.bubble .link');
            const bar = document.getElementById('pill');
            for (let i = 0; i < 40; i++) {
                const l = link.getBoundingClientRect(), b = bar.getBoundingClientRect();
                const delta = (l.top + l.height / 2) - (b.top + b.height / 2);
                if (Math.abs(delta) < 1) break;
                $('scroll').scrollTop += delta;
            }
            const l = link.getBoundingClientRect();
            return document.elementFromPoint(l.left + l.width / 2, l.top + l.height / 2)?.closest('#pill')?.id;
            """) as? String
        XCTAssertEqual(under, "pill", "the link starts under the bar")
        try await phone.tap(".bubble .link")
        try await expectOpen("linksheet", true)
    }

    func testALinkAsksBeforeItOpens() async throws {
        try await open(at: threadKey)
        try await phone.tap(".bubble .link")
        try await sheetReady("linksheet")
        try await expect("$('linktitle').textContent", "Open a link to example.com?")
        try await expect("$('linkaddress').textContent", "https://example.com/docs")
        try await expect(focus, "linkcancel", "the keyboard is on Cancel, never Open")
        XCTAssertEqual(asked("react"), 0)
        try await phone.tap("#linkcancel")
        try await sheetClosed("linksheet")
        XCTAssertEqual(phone.followed, [])

        try await phone.tap(".bubble .link")
        try await sheetReady("linksheet")
        try await phone.tap("#linkopen")
        try await phone.until("Open goes to the link") { phone.followed == [URL(string: "https://example.com/docs")!] }
        try await sheetClosed("linksheet")

        try await phone.tap(".bubble .link")
        try await sheetReady("linksheet")
        try await phone.tap("#linksheet", at: CGPoint(x: Phone.size.width / 2, y: 40))
        try await sheetClosed("linksheet")

        try await phone.press(.returnKey, on: ".bubble .link")
        try await sheetReady("linksheet")
        try await expect(focus, "linkcancel")
        try await expectOpen("reactsheet", false, "and the same Return doesn't press anything else")
        try await phone.press(.escape)
        try await sheetClosed("linksheet")
        try await phone.press(.returnKey, on: ".bubble .link")
        try await sheetReady("linksheet")
        try await phone.press(.returnKey)
        try await sheetClosed("linksheet")
        XCTAssertEqual(phone.followed.count, 1, "only Open went anywhere")
        try await phone.press(.returnKey, on: ".bubble .link")
        try await sheetReady("linksheet")
        try await phone.press(.returnKey, on: "#linkopen")
        try await phone.until("Return on Open goes there") { phone.followed.count == 2 }
        try await sheetClosed("linksheet")
    }

    func testAWebPictureShowsOnlyOnceYouPressShow() async throws {
        try await open(at: threadKey)
        try await phone.tap(".file.web")
        try await sheetReady("linksheet")
        try await expect("$('linktitle').textContent", "Show a picture from example.com?")
        try await expect("$('linkopen').hidden && !$('linkshow').hidden", true)
        try await phone.tap("#linkcancel")
        try await sheetClosed("linksheet")
        XCTAssertEqual(asked("picture"), 0)
        try await phone.tap(".file.web")
        try await sheetReady("linksheet")
        try await phone.tap("#linkshow")
        try await did("picture", .showPicture(URL(string: "https://example.com/cat.png")!))
        try await sheetClosed("linksheet")
        try await phone.press(.returnKey, on: ".file.web")
        try await sheetReady("linksheet")
        try await phone.press(.returnKey, on: "#linkshow")
        try await phone.until("Return on Show shows it") { asked("picture") == 2 }
        XCTAssertEqual(phone.followed, [], "the page never goes there itself")
    }

    private var priorities: Priorities {
        Priorities(focus: "Focus: the launch, until Friday", backlogs: [steve.id: Backlog(reading: "## Doing\n- 2026-11-12 · Tidy the footer · \"the footer is a mess\"\n## Next\n- A dark pricing page\n")])
    }

    func testTheFocusShowsOverThePlaces() async throws {
        try await open(priorities: priorities)
        try await expect("$('subtitle').textContent", "Focus: the launch, until Friday")
    }

    func testABacklogOpensFromItsChannelToReadAndBackGoesToTheChannel() async throws {
        try await open(at: steveKey, priorities: priorities)
        try await expect("$('backlog').textContent", "2 in backlog")
        try await phone.tap("#backlog")
        try await shows(PhonePlace.backlog(of: steve.id))
        try await expect("[...document.querySelectorAll('.backlog p')].map((p) => p.textContent).join(' | ')", "Tidy the footer | A dark pricing page")
        try await expect("$('box').hidden", true, "only to read")
        try await expect("$('backlog').hidden", true)
        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.press(.returnKey, on: "#backlog")
        try await shows(PhonePlace.backlog(of: steve.id))
    }

    func testOpenInT3OpensAKittensThreadInTheT3App() async throws {
        try await open(at: threadKey)
        try await phone.tap("#t3")
        try await phone.until("the page opens the thread in the T3 app") { phone.followed.count == 1 }
        XCTAssertEqual(phone.followed.last?.absoluteString, "t3code://threads/env%201/a")
        XCTAssertEqual(phone.popups, [], "never opens an in-app browser popup")
        try await phone.press(.returnKey, on: "#t3")
        try await phone.until("and from the keyboard") { phone.followed.count == 2 }
        XCTAssertEqual(phone.followed.last?.absoluteString, "t3code://threads/env%201/a")
        XCTAssertEqual(phone.popups, [])
        try await phone.tap(".card.approval button", "Open in T3")
        try await phone.until("inline decision card Open in T3 uses the native scheme too") { phone.followed.count == 3 }
        XCTAssertEqual(phone.followed.last?.absoluteString, "t3code://threads/env%201/a")
        XCTAssertEqual(phone.popups, [])

        var remote = thread("remote:1", of: steve)
        remote.machine = .server
        let remoteBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), remote],
            transcripts: ["remote:1": [Exchange(id: "er", asker: .you, askedAt: noon, ask: "Check", reply: "Done.", repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let remoteKey = PhonePlace.key(.thread("remote:1", in: .channel(.of(steve))))
        phone = Phone(book: remoteBook, now: noon, paired: true)
        phone.open(remoteKey)
        try await shows(remoteKey)
        try await phone.tap("#t3")
        try await phone.until("a server thread opens with the server environment ID") { phone.followed.count == 1 }
        XCTAssertEqual(phone.followed.last?.absoluteString, "t3code://threads/srv%201/remote%3A1")
        XCTAssertEqual(phone.popups, [])
    }

    func testAnActivityCardOpensItsThreadInAppAndItsHeaderStillOpensInT3() async throws {
        try await open(at: "activity")
        try await expect("$('t3').hidden", true, "Activity itself isn't a thread")
        try await phone.tap(".card.approval button", "View thread")
        try await shows(PhonePlace.key(.thread("a", in: .activity)))
        XCTAssertEqual(phone.followed, [], "tapping View thread stays inside The Kitty Litter")
        try await phone.tap("#t3")
        try await phone.until("Open in T3 in the thread header still opens T3") { phone.followed.count == 1 }
        XCTAssertEqual(phone.followed.last?.absoluteString, "t3code://threads/env%201/a")
        XCTAssertEqual(phone.popups, [])
    }

    func testTappingAWorkerIssueAndActivityCardsOpensThreadsInAppOnPhone() async throws {
        let worker = AgentThread(id: "worker", title: "Fix nav", projectTitle: "shades", status: .running, model: "m", updatedAt: noon, projectPath: "/code/shades")
        let settingsThread = thread("settings", of: steve)
        let question = AgentQuestion(id: "q", threadID: "p", threadTitle: "Work", text: "Which font?", form: AnswerForm(parts: [AnswerForm.Part(key: "font", text: "Which font?", options: ["Silkscreen"], values: ["s"], takesOwnWords: false)]))
        let report = InboxEntry(id: "r1", kind: .decision, text: "Ship it?", threadID: "p", threadTitle: "Work", at: noon)
        let ask = InboxEntry(id: "k1", kind: .decision, text: "Asks for your yes to: Send it.", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Send it.", readFromWords: false))
        let change = InboxEntry(id: "c1", kind: .decision, text: "Asks to change ~/k/.claude/settings.json.", threadID: "settings", threadTitle: "Settings", at: noon, change: ChangeRequest(file: "~/k/.claude/settings.json", replace: "a", with: "b", why: nil))
        var waiting = Waiting(questions: [question], reports: [report, ask, change])
        waiting.owners = ["q": pepper.id, "r1": pepper.id, "k1": steve.id, "c1": steve.id]
        func makeBook(workerLoaded: Bool) -> ChannelBook {
            var transcripts: [String: [Exchange]] = [
                "a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Check it", reply: "Checked.", repliedAt: noon)],
                "p": [Exchange(id: "e2", asker: .you, askedAt: noon, ask: "Font?", reply: "Ready.", repliedAt: noon)],
                "settings": [Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Settings?", reply: "Updated.", repliedAt: noon)],
            ]
            if workerLoaded {
                transcripts["worker"] = [Exchange(id: "ew", asker: .agent(threadID: "a"), askedAt: noon, ask: "Fix the Activity click.", reply: "Fixed.", repliedAt: noon)]
            }
            return ChannelBook.build(
                kittens: [steve, pepper],
                threads: [thread("a", of: steve), thread("p", of: pepper), settingsThread, worker],
                transcripts: transcripts,
                isReading: false,
                readingThreads: workerLoaded ? [] : ["worker"],
                unreadable: 0,
                cantReachT3: false,
                waiting: waiting,
                record: WorkRecord(doing: ["worker": steve.id])
            )
        }
        phone = Phone(book: makeBook(workerLoaded: false), now: noon, paired: true)
        phone.open("activity")
        try await shows("activity")

        try await phone.tap(".issue")
        try await shows(PhonePlace.key(.thread("worker", in: .activity)))
        XCTAssertEqual(phone.followed, [], "tapping a worker issue never opens T3")
        try await expect("document.querySelector('.note').textContent", CatWords.readingMessages)

        phone.book = makeBook(workerLoaded: true)
        phone.push()
        try await phone.until("worker messages render once loaded") {
            try await phone.read("document.body.textContent.includes('Fix the Activity click.')") as? Bool == true
        }

        for (selector, target) in [
            (".card.question button", "p"),
            (".card.report button", "p"),
            (".card.ask button", "a"),
            (".card.change button", "settings"),
        ] {
            try await phone.tap("#back")
            try await shows("activity")
            try await phone.tap(selector, "View thread")
            try await shows(PhonePlace.key(.thread(target, in: .activity)))
            XCTAssertEqual(phone.followed, [], "\(selector) stays in-app")
        }
    }

    private func streams(of key: String) -> Int {
        phone.watched.filter { $0 == key }.count
    }

    func testASendThatHearsNothingBackStartsANewStream() async throws {
        try await open(at: threadKey)
        try await phone.tap("#words")
        try await phone.type("Still there?")
        try await phone.tap("#send")
        _ = try await did("send")
        try await phone.until("the page gives up on the quiet stream") { streams(of: threadKey) == 2 }
        XCTAssertEqual(phone.streamsOpen, 1, "and lets go of it")
    }

    func testASendThatsHeardKeepsTheStream() async throws {
        try await open(at: threadKey)
        try await phone.tap("#words")
        try await phone.type("Still there?")
        try await phone.tap("#send")
        _ = try await did("send")
        phone.push()
        try await Task.sleep(nanoseconds: 3_500_000_000)
        XCTAssertEqual(streams(of: threadKey), 1)
    }

    func testComingBackToAPageThatWentQuietStartsANewStream() async throws {
        try await open(at: steveKey)
        try await phone.run("heard = Date.now(); document.dispatchEvent(new Event('visibilitychange'))")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(streams(of: steveKey), 1, "a stream that's just said something stays")
        try await phone.run("heard = Date.now() - 60000; document.dispatchEvent(new Event('visibilitychange'))")
        try await phone.until("coming back to a page that went quiet starts a new stream") { streams(of: steveKey) == 2 }
        XCTAssertEqual(phone.streamsOpen, 1)
    }

    func testASendTheMacTurnsAwayForNobodyLookingGoesOnceThePageLooksAgain() async throws {
        try await open(at: threadKey)
        phone.refusing = 1
        try await phone.tap("#words")
        try await phone.type("Still there?")
        try await phone.tap("#send")
        guard case .send(let words, _, _, _, _, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertEqual(words, "Still there?")
        XCTAssertEqual(asked("send"), 1, "it went once")
        XCTAssertEqual(streams(of: threadKey), 2, "after the page started looking again")
        try await phone.until("the box empties") { try await phone.read("$('words').value") as? String == "" }
        try await expect("$('banner').textContent", "", "with nothing saying it changed")
    }

    func testAChangeSendsOnlyTheRowThatChangedAndThePageKeepsTheRest() async throws {
        try await open(at: threadKey)
        let rows = try await phone.read("view.rows.length") as? Int
        phone.book = book(reactions: ["e1:reply": [.eyes, .heart]])
        phone.push()
        try await phone.until("the page shows the new reaction") {
            try await phone.read("view.rows.find((row) => row.id === 'e1:reply').reactions.filter((mark) => mark.label === '❤️').length") as? Int == 1
        }
        XCTAssertTrue(phone.lastSent.contains(#"{"id":"e1:ask","kind":"same"}"#) || phone.lastSent.contains(#"{"kind":"same","id":"e1:ask"}"#), "your ask, which didn't change, went as its ID: \(phone.lastSent.prefix(300))")
        XCTAssertTrue(phone.lastSent.contains("❤️"), "the reply that changed went whole")
        try await expect("view.rows.length", rows, "every row is still there")
        try await expect("view.rows.every((row) => row && row.kind !== 'same')", true, "each one filled in")
        try await expect("[...$('rows').querySelectorAll('.bubble')].some((bubble) => bubble.textContent.includes(\"How's it going?\"))", true, "and drawn")
    }

    func testAChangeDrawsOnlyTheRowThatChanged() async throws {
        try await open(at: threadKey)
        try await phone.run("for (const node of $('rows').children) node.drawnBefore = true;")
        let drawn = try await phone.read("$('rows').children.length") as? Int ?? 0
        phone.book = book(reactions: ["e1:reply": [.eyes, .heart]])
        phone.push()
        try await phone.until("the new reaction shows") {
            try await phone.read("view.rows.find((row) => row.id === 'e1:reply').reactions.filter((mark) => mark.label === '❤️').length") as? Int == 1
        }
        try await expect("[...$('rows').children].filter((node) => node.dataset.id && !node.drawnBefore).map((node) => node.dataset.id).join(',')", "e1:reply", "only the reply that changed is drawn again")
        try await expect("$('rows').children.length", drawn, "and every row is still there")
    }

    func testALongMessageKeepsOneShowMoreWhenItsThreadIsShownAgain() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await expect("$('rows').querySelectorAll('.more').length", 1)
        try await phone.run("window.shownAgain = 0; const shown = show; show = (next) => { shownAgain += 1; return shown(next); };")
        phone.push()
        try await phone.until("the thread is shown again") { try await phone.read("shownAgain") as? Int == 1 }
        try await expect("$('rows').querySelectorAll('.more').length", 1, "with its Show more once, not twice")
    }

    func testAStreamQuietForLongerThanAFewPingsIsReplacedWhileYouLook() async throws {
        try await open(at: steveKey)
        try await phone.run("heard = Date.now() - 60000")
        try await phone.until("a stream that's said nothing for a while is replaced", seconds: 8) { streams(of: steveKey) == 2 }
        XCTAssertEqual(phone.streamsOpen, 1)
    }

    func testAWorkingThreadsLineNeverChangesRowHeightOrOverflowsThePhone() async throws {
        let long = String(repeating: "Check the checkout button ", count: 8)
        let steps: [RunWork?] = [
            nil,
            RunWork(id: "r", startedAt: noon.addingTimeInterval(-600), endedAt: nil, movedAt: noon, latest: RunWork.Latest(kind: .edit, inARow: 1, since: noon, endedAt: nil), checklist: []),
            RunWork(id: "r", startedAt: noon.addingTimeInterval(-600), endedAt: nil, movedAt: noon, latest: nil, checklist: [RunWork.ListedStep(long, state: .underWay, since: noon.addingTimeInterval(-720))]),
            RunWork(id: "r", startedAt: noon.addingTimeInterval(-36_000), endedAt: nil, movedAt: noon.addingTimeInterval(-36_000), latest: nil, checklist: [RunWork.ListedStep(long, state: .underWay, since: noon.addingTimeInterval(-36_000))]),
        ]
        func built(_ work: RunWork?) -> ChannelBook {
            let withReplies = AgentThread(id: "a", title: "Work", projectTitle: steve.name, status: .running, model: "m", updatedAt: noon, projectPath: steve.folder, lastRunID: "r", activeRunID: "r")
            let fresh = AgentThread(id: "b", title: "Fresh", projectTitle: steve.name, status: .running, model: "m", updatedAt: noon, projectPath: steve.folder, lastRunID: "r", activeRunID: "r")
            let fromKitten = AgentThread(id: "c", title: "From Steve", projectTitle: steve.name, status: .running, model: "m", updatedAt: noon, projectPath: steve.folder, lastRunID: "r", activeRunID: "r")
            let runs = work.map { ["a": [$0], "b": [$0], "c": [$0]] } ?? [:]
            return ChannelBook.build(
                kittens: [steve], threads: [withReplies, fresh, fromKitten],
                transcripts: [
                    "a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "Looking now.", repliedAt: noon)],
                    "b": [Exchange(id: "e2", asker: .you, askedAt: noon, ask: "Tidy the pricing page.")],
                    "c": [Exchange(id: "e3", asker: .schedule, askedAt: noon, ask: nil, reply: "Checking the numbers.", repliedAt: noon)],
                ],
                runs: runs, isReading: false, unreadable: 0, cantReachT3: false, now: noon
            )
        }

        phone = Phone(book: built(steps[0]), now: noon, paired: true)
        phone.open("activity")
        try await shows("activity")
        var issueHeights: [Double] = []
        for work in steps {
            phone.book = built(work)
            phone.push()
            let expected = CatWords.workingOn(work?.workingOn(at: noon), sayingItsWords: true, now: noon)
            try await phone.until("Activity shows \(expected)") {
                try await phone.read("document.querySelector('.issue small')?.textContent") as? String == expected
            }
            let rawMeasured = try await phone.read("(() => { const r = document.querySelector('.issue').getBoundingClientRect(); return [Math.round(r.height), document.documentElement.scrollWidth, document.documentElement.clientWidth]; })()") as? [Double]
            let measured = try XCTUnwrap(rawMeasured)
            issueHeights.append(measured[0])
            XCTAssertLessThanOrEqual(measured[1], measured[2], "Activity never overflows horizontally for \(expected)")
        }
        XCTAssertEqual(Set(issueHeights).count, 1, "Activity row heights stayed equal: \(issueHeights)")

        phone.book = built(steps[0])
        phone.open(steveKey)
        try await shows(steveKey)
        var replyHeights: [[Double]] = []
        for work in steps {
            phone.book = built(work)
            phone.push()
            let expected = CatWords.workingOn(work?.workingOn(at: noon), sayingItsWords: true, now: noon)
            try await phone.until("channel shows \(expected)") {
                try await phone.read("document.querySelector('.replybar .working')?.textContent") as? String == expected
            }
            let rawHeights = try await phone.read("[...document.querySelectorAll('.replybar')].map((b) => Math.round(b.getBoundingClientRect().height))") as? [Double]
            let heights = try XCTUnwrap(rawHeights)
            XCTAssertEqual(heights.count, 3)
            for height in heights { XCTAssertGreaterThanOrEqual(height, 44, "each replybar stays at least 44pt high") }
            replyHeights.append(heights)
            let rawWidths = try await phone.read("[document.documentElement.scrollWidth, document.documentElement.clientWidth]") as? [Double]
            let widths = try XCTUnwrap(rawWidths)
            XCTAssertLessThanOrEqual(widths[0], widths[1], "channel never overflows horizontally for \(expected)")
        }
        XCTAssertEqual(Set(replyHeights).count, 1, "replybar heights stayed equal across every working line: \(replyHeights)")
        try await phone.tap(".replybar")
        try await phone.until("tapping the replybar opens its thread") { (try await phone.read("view.key") as? String)?.hasPrefix("t:") == true }
    }

    func testP1LayoutGeometryTouchTargetsAndFloatingBannerNeverShiftsRows() async throws {
        try await open(at: PhonePlace.home)
        let homeMetrics = try await phone.read("""
            (() => {
              const tabs = $('tabs').getBoundingClientRect();
              const row = document.querySelector('#rows .row.place:not(.featured)').getBoundingClientRect();
              const featured = document.querySelector('#rows .row.place.featured').getBoundingClientRect();
              const titleStyle = getComputedStyle($('title'));
              const tabButtons = [...document.querySelectorAll('#tabs button[data-tab]')].map((b) => {
                const r = b.getBoundingClientRect();
                return [Math.round(r.width), Math.round(r.height)];
              });
              const findRect = $('find').getBoundingClientRect();
              return {
                tabsW: Math.round(tabs.width),
                tabsH: Math.round(tabs.height),
                tabsRadius: getComputedStyle($('tabs')).borderRadius,
                rowLeft: Math.round(row.left),
                rowW: Math.round(row.width),
                rowH: Math.round(row.height),
                rowRadius: getComputedStyle(document.querySelector('#rows .row.place:not(.featured)')).borderRadius,
                featuredLeft: Math.round(featured.left),
                featuredRadius: getComputedStyle(document.querySelector('#rows .row.place.featured')).borderRadius,
                titleSize: parseFloat(titleStyle.fontSize),
                titleWeight: titleStyle.fontWeight,
                findW: Math.round(findRect.width),
                findH: Math.round(findRect.height),
                tabMinW: Math.min(...tabButtons.map((b) => b[0])),
                tabMinH: Math.min(...tabButtons.map((b) => b[1])),
                rowsTopBefore: Math.round($('rows').getBoundingClientRect().top),
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(homeMetrics?["tabsW"] as? Int, 236)
        XCTAssertEqual(homeMetrics?["tabsH"] as? Int, 64)
        XCTAssertEqual(homeMetrics?["tabsRadius"] as? String, "32px")
        XCTAssertEqual(homeMetrics?["rowLeft"] as? Int, 0, "rows stretch edge to edge")
        XCTAssertEqual(homeMetrics?["rowW"] as? Int, 390, "rows span full phone width")
        XCTAssertGreaterThanOrEqual(homeMetrics?["rowH"] as? Int ?? 0, 64, "list rows are at least 64px")
        XCTAssertEqual(homeMetrics?["rowRadius"] as? String, "0px")
        XCTAssertEqual(homeMetrics?["featuredLeft"] as? Int, 16, "featured Shades card is inset on mobile Home")
        XCTAssertEqual(homeMetrics?["featuredRadius"] as? String, "20px")
        XCTAssertEqual(round(homeMetrics?["titleSize"] as? Double ?? 0), 28)
        XCTAssertEqual(homeMetrics?["titleWeight"] as? String, "700")
        XCTAssertGreaterThanOrEqual(homeMetrics?["findW"] as? Int ?? 0, 44)
        XCTAssertGreaterThanOrEqual(homeMetrics?["findH"] as? Int ?? 0, 44)
        XCTAssertGreaterThanOrEqual(homeMetrics?["tabMinW"] as? Int ?? 0, 44)
        XCTAssertGreaterThanOrEqual(homeMetrics?["tabMinH"] as? Int ?? 0, 44)

        let topBefore = homeMetrics?["rowsTopBefore"] as? Int ?? -1
        try await phone.run("banner('Checking floating banner layout')")
        let topAfter = try await phone.read("Math.round($('rows').getBoundingClientRect().top)") as? Int
        XCTAssertEqual(topAfter, topBefore, "floating banner causes zero layout shift")

        try await phone.tap("#tabs button[data-tab=\"threads\"]")
        try await shows("threads")
        let digest = try await phone.read("""
            (() => {
              const r = document.querySelector('#rows .row.chat.digest').getBoundingClientRect();
              return { left: Math.round(r.left), width: Math.round(r.width), height: Math.round(r.height) };
            })()
            """) as? [String: Int]
        XCTAssertEqual(digest?["left"], 0)
        XCTAssertEqual(digest?["width"], 390)
        XCTAssertGreaterThanOrEqual(digest?["height"] ?? 0, 108, "ConversationRow is at least 108px")

        try await phone.tap("#tabs button[data-tab=\"activity\"]")
        try await shows("activity")
        let sectionTransform = try await phone.read("getComputedStyle(document.querySelector('.section span')).textTransform") as? String
        XCTAssertEqual(sectionTransform, "none", "section labels are never small-caps or uppercase")
    }

    func testP1TextSizeScalingAndReducedMotion() async throws {
        try await open(at: PhonePlace.home)
        let baseTitle = try await phone.read("parseFloat(getComputedStyle($('title')).fontSize)") as? Double ?? 0
        let baseName = try await phone.read("parseFloat(getComputedStyle(document.querySelector('.row .name')).fontSize)") as? Double ?? 0
        try await phone.run("document.documentElement.style.setProperty('--size', '129%')")
        let largeTitle = try await phone.read("parseFloat(getComputedStyle($('title')).fontSize)") as? Double ?? 0
        let largeName = try await phone.read("parseFloat(getComputedStyle(document.querySelector('.row .name')).fontSize)") as? Double ?? 0
        XCTAssertGreaterThan(largeTitle, baseTitle * 1.2)
        XCTAssertGreaterThan(largeName, baseName * 1.2)
        let widths = try await phone.read("[document.documentElement.scrollWidth, document.documentElement.clientWidth]") as? [Int]
        XCTAssertLessThanOrEqual(widths?[0] ?? 999, widths?[1] ?? 0, "larger text size does not overflow horizontally")

        try await phone.run("window.matchMedia = () => ({ matches: true });")
        try await phone.tap(".place", "Steve Pawsniak")
        try await expect("document.documentElement.dataset.turn || ''", "", "reduced motion skips the slide transition")
        try await shows(steveKey)
    }

    func testP2ConversationLayoutBareProseQuietUserBubbleStepsAndCodeScroll() async throws {
        let wideCode = "```swift\n" + String(repeating: "let value = computeSomethingVeryWide(); ", count: 8) + "\n```"
        var running = thread("a", of: steve, .running)
        running.activeRunID = "r2"
        running.lastRunID = "r2"
        let run1 = RunWork(
            id: "e1",
            exchangeID: "e1",
            startedAt: noon.addingTimeInterval(-600),
            endedAt: noon.addingTimeInterval(-540),
            movedAt: noon.addingTimeInterval(-540),
            taken: [.read: 4, .edit: 2],
            latest: nil,
            checklist: []
        )
        let run2 = RunWork(
            id: "r2",
            exchangeID: "r2",
            startedAt: noon.addingTimeInterval(-120),
            endedAt: nil,
            movedAt: noon,
            taken: [.read: 2, .command: 1],
            latest: RunWork.Latest(kind: .command, inARow: 1, since: noon.addingTimeInterval(-30), endedAt: nil),
            checklist: []
        )
        let built = ChannelBook.build(
            kittens: [steve],
            threads: [running],
            transcripts: ["a": [
                Exchange(id: "e1", asker: .you, askedAt: noon.addingTimeInterval(-600), ask: "Check the wide code block", reply: "Here it is:\n\n\(wideCode)", repliedAt: noon.addingTimeInterval(-540)),
                Exchange(id: "r2", asker: .you, askedAt: noon.addingTimeInterval(-120), ask: "Now run the tests"),
            ]],
            runs: ["a": [run1, run2]],
            isReading: false, unreadable: 0, cantReachT3: false, now: noon
        )
        phone = Phone(book: built, now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)

        let metrics = try await phone.read("""
            (() => {
              const mainStyle = getComputedStyle($('rows'));
              const kittenBubble = document.querySelector('.msg:not(.mine) .bubble');
              const kittenRect = kittenBubble.getBoundingClientRect();
              const kittenStyle = getComputedStyle(kittenBubble);
              const userBubble = document.querySelector('.msg.mine .bubble');
              const userRect = userBubble.getBoundingClientRect();
              const userStyle = getComputedStyle(userBubble);
              const codeBox = kittenBubble.querySelector('.code');
              const pre = kittenBubble.querySelector('pre');
              const preStyle = getComputedStyle(pre);
              const steps = document.querySelectorAll('.steps');
              const workingCat = steps[1] && steps[1].querySelector('img.cat.step');
              return {
                chatGap: parseFloat(mainStyle.rowGap || mainStyle.gap),
                kittenWidth: Math.round(kittenRect.width),
                kittenRadius: kittenStyle.borderRadius,
                kittenPadding: kittenStyle.padding,
                kittenFont: parseFloat(kittenStyle.fontSize),
                kittenLine: parseFloat(kittenStyle.lineHeight),
                userRight: Math.round(userRect.right),
                userWidth: Math.round(userRect.width),
                userRadius: userStyle.borderRadius,
                userPadding: userStyle.padding,
                userAvatars: document.querySelectorAll('.msg.mine img.you').length,
                codeRadius: getComputedStyle(codeBox).borderRadius,
                prePadding: preStyle.padding,
                preScrollable: pre.scrollWidth > pre.clientWidth,
                stepsCount: steps.length,
                stepsHeight: Math.round(steps[0].getBoundingClientRect().height),
                workingCatSrc: workingCat ? workingCat.getAttribute('src') : '',
                typingDots: document.querySelectorAll('.typing').length,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(metrics?["chatGap"] as? Double, 20.0)
        XCTAssertEqual(metrics?["kittenWidth"] as? Int, 358, "bare prose spans full width minus 16px gutters")
        XCTAssertEqual(metrics?["kittenRadius"] as? String, "0px")
        XCTAssertEqual(metrics?["kittenPadding"] as? String, "0px")
        XCTAssertEqual(round(metrics?["kittenFont"] as? Double ?? 0), 16)
        XCTAssertEqual(round(metrics?["kittenLine"] as? Double ?? 0), 24)
        XCTAssertEqual(metrics?["userRight"] as? Int, 374, "user bubble aligns to right gutter")
        XCTAssertLessThanOrEqual(metrics?["userWidth"] as? Int ?? 999, 305, "user bubble caps at 85%")
        XCTAssertEqual(metrics?["userRadius"] as? String, "12px")
        XCTAssertEqual(metrics?["userPadding"] as? String, "10px 14px")
        XCTAssertEqual(metrics?["userAvatars"] as? Int, 0)
        XCTAssertEqual(metrics?["codeRadius"] as? String, "8px")
        XCTAssertEqual(metrics?["prePadding"] as? String, "16px")
        XCTAssertEqual(metrics?["preScrollable"] as? Bool, true)
        XCTAssertEqual(metrics?["stepsCount"] as? Int, 2)
        XCTAssertGreaterThanOrEqual(metrics?["stepsHeight"] as? Int ?? 0, 24)
        XCTAssertTrue((metrics?["workingCatSrc"] as? String ?? "").contains("/work/"), "live working row shows running work cat")
        XCTAssertEqual(metrics?["typingDots"] as? Int, 0, "no typing dots over the cat")

        try await phone.run("document.querySelector('.bubble pre').scrollLeft = 90")
        try await phone.tap(".steps")
        try await expect("document.querySelector('.branch').hidden", false, "tapping the steps line expands the step branch")
        try await expect("document.querySelector('.branch').textContent.includes('Read 4 files')", true)
        try await phone.run("window.__updates = 0; const origShow = show; show = (next, cached) => { window.__updates += 1; return origShow(next, cached); };")
        phone.push()
        try await phone.until("stream update applied") { try await phone.read("window.__updates") as? Int ?? 0 >= 1 }
        try await expect("Math.round(document.querySelector('.bubble pre').scrollLeft)", 90, "horizontal code scroll survives live updates")
        try await expect("document.querySelector('.branch').hidden", false, "expanded step branch stays open across live updates")
        try await phone.press(.returnKey, on: ".steps")
        try await expect("document.querySelector('.branch').hidden", true, "Return toggles the step branch closed")

        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        try await phone.until("following at foot") { try await phone.read("atFoot") as? Bool == true }
        try await phone.run("""
            $('scroll').dispatchEvent(new Event('touchstart'));
            $('scroll').scrollTop = 120;
            $('scroll').dispatchEvent(new Event('scroll'));
            window.dispatchEvent(new Event('touchend'));
            """)
        try await expect("atFoot", false, "scrolling upward pauses following")
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight - $('scroll').clientHeight - 40; $('scroll').dispatchEvent(new Event('scroll'));")
        try await expect("atFoot", true, "returning within 80px of the end resumes following")
    }

    func testP2ComposerGeometryFocusRetentionCmdReturnAndAttachments() async throws {
        try await open(at: threadKey)
        let rest = try await phone.read("""
            (() => {
              const c = document.querySelector('.composer');
              const cs = getComputedStyle(c);
              const w = $('words').getBoundingClientRect();
              return {
                radius: cs.borderRadius,
                height: Math.round(c.getBoundingClientRect().height),
                wordsH: Math.round(w.height),
                borderBefore: cs.borderTopColor,
                attachW: Math.round($('attach').getBoundingClientRect().width),
                sendW: Math.round($('send').getBoundingClientRect().width),
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(rest?["radius"] as? String, "24px")
        XCTAssertEqual(Double(rest?["height"] as? Int ?? 0), 94.0, accuracy: 2.0)
        XCTAssertEqual(rest?["wordsH"] as? Int, 40)
        XCTAssertEqual(rest?["attachW"] as? Int, 32)
        XCTAssertEqual(rest?["sendW"] as? Int, 32)

        try await phone.tap("#words")
        try await expect("document.activeElement === $('words')", true, "tapping #words focuses the textarea")
        XCTAssertTrue(PhonePage.style.contains(".composer:focus-within { border-color: var(--violet); }"), "focus turns composer border to violet")

        try await phone.type("Keep focus")
        try await phone.tap("#send")
        _ = try await did("send")
        try await expect("document.activeElement === $('words')", true, "tapping Send keeps keyboard focus in #words")

        try await phone.type("Cmd send")
        try await phone.run("""
            $('words').dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', metaKey: true, bubbles: true, cancelable: true }));
            """)
        try await phone.until("Cmd+Return submits") { asked("send") == 2 }

        try await phone.run("""
            $('words').value = Array.from({ length: 20 }, (_, i) => 'Line ' + i).join('\\n');
            $('words').dispatchEvent(new Event('input'));
            """)
        let capped = try await phone.read("Math.round($('words').getBoundingClientRect().height)") as? Int ?? 999
        XCTAssertLessThanOrEqual(capped, 144, "textarea stops growing at 144px")

        phone.picks = [try picture(named: "A very wide screenshot file name that should clip cleanly inside the chip.png")]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("attachment chip shown") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }
        let chipW = try await phone.read("Math.round(document.querySelector('.attachment').getBoundingClientRect().width)") as? Int ?? 999
        XCTAssertLessThanOrEqual(chipW, 208, "attachment chips cap at 208px")
    }

    func testP2DecisionCardActivityRowAndBacklogSettingsCard() async throws {
        try await open(at: threadKey)
        let card = try await phone.read("""
            (() => {
              const el = document.querySelector('.card.decision.approval');
              const style = getComputedStyle(el);
              const radios = [...el.querySelectorAll('input[type=radio]')];
              const confirm = el.querySelector('.capsule.go');
              return {
                radius: style.borderRadius,
                tag: el.querySelector('.tag').textContent,
                radioCount: radios.length,
                anyChecked: radios.some((r) => r.checked),
                confirmDisabled: confirm.disabled,
                confirmText: confirm.textContent,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(card?["radius"] as? String, "12px")
        XCTAssertEqual(card?["tag"] as? String, "Waiting on you")
        XCTAssertEqual(card?["radioCount"] as? Int, 4)
        XCTAssertEqual(card?["anyChecked"] as? Bool, false, "never pre-select Allow")
        XCTAssertEqual(card?["confirmDisabled"] as? Bool, true)
        XCTAssertEqual(card?["confirmText"] as? String, "Choose an answer")

        try await phone.tap(".card.decision .opt-name", "Allow")
        try await expect("document.querySelector('.card.decision .capsule.go').disabled", false)
        try await expect("document.querySelector('.card.decision .capsule.go').textContent", "Allow")
        try await phone.press(.returnKey, on: ".card.decision input[value=\"accept\"]")
        try await phone.press(.returnKey, on: ".card.decision .capsule.go")
        XCTAssertEqual(asked("approval"), 0, "Return never confirms an approval")

        try await phone.tap(".card.decision .capsule.go")
        guard case .approval(let req, .accept)? = try await did("approval") else { return XCTFail("not accepted") }
        XCTAssertEqual(req.id, "ap")

        try await open(at: "activity")
        let rowMetrics = try await phone.read("""
            (() => {
              const row = document.querySelector('.card.activity-row.approval');
              const rr = row.getBoundingClientRect();
              const deny = row.querySelector('.pair button:first-child').getBoundingClientRect();
              const allow = row.querySelector('.pair button:last-child').getBoundingClientRect();
              const session = row.querySelector('.extra button.session');
              return {
                left: Math.round(rr.left),
                width: Math.round(rr.width),
                clientW: document.documentElement.clientWidth,
                denyW: Math.round(deny.width),
                allowW: Math.round(allow.width),
                denyH: Math.round(deny.height),
                allowH: Math.round(allow.height),
                gap: Math.round(allow.left - deny.right),
                sessionBg: getComputedStyle(session).backgroundColor,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(rowMetrics?["left"] as? Int, 0)
        XCTAssertEqual(rowMetrics?["width"] as? Int, rowMetrics?["clientW"] as? Int, "Activity row spans edge to edge")
        XCTAssertEqual(Double(rowMetrics?["denyW"] as? Int ?? 0), Double(rowMetrics?["allowW"] as? Int ?? -1), accuracy: 1.0)
        XCTAssertEqual(rowMetrics?["denyH"] as? Int, 40)
        XCTAssertEqual(rowMetrics?["allowH"] as? Int, 40)
        XCTAssertEqual(rowMetrics?["gap"] as? Int, 8)
        XCTAssertEqual(rowMetrics?["sessionBg"] as? String, "rgba(0, 0, 0, 0)", "secondary session button has no fill")

        try await phone.press(.returnKey, on: ".card.activity-row.approval .pair button.go")
        XCTAssertEqual(asked("approval"), 0, "Return never confirms Allow on Activity either")

        try await open(at: PhonePlace.backlog(of: steve.id), priorities: priorities)
        let backlog = try await phone.read("""
            (() => {
              const cards = [...document.querySelectorAll('.settings-card')];
              const item = document.querySelector('.settings-card .backlog');
              return {
                cardCount: cards.length,
                radius: getComputedStyle(cards[0]).borderRadius,
                rowH: Math.round(item.getBoundingClientRect().height),
              };
            })()
            """) as? [String: Any]
        XCTAssertGreaterThanOrEqual(backlog?["cardCount"] as? Int ?? 0, 2)
        XCTAssertEqual(backlog?["radius"] as? String, "8px")
        XCTAssertGreaterThanOrEqual(backlog?["rowH"] as? Int ?? 0, 56)
    }

    func testP2SlidingSheetsDragDismissReducedMotionAndSwipeRows() async throws {
        try await open(at: threadKey)
        try await phone.tap(".bubble .link")
        try await sheetReady("linksheet")
        let sheetStyle = try await phone.read("""
            (() => {
              const s = $('linksheet');
              return {
                radius: getComputedStyle(s).borderRadius,
                hasGrab: !!s.querySelector('.grab'),
                htmlOverflow: getComputedStyle(document.documentElement).overflow,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(sheetStyle?["radius"] as? String, "24px 24px 0px 0px")
        XCTAssertEqual(sheetStyle?["hasGrab"] as? Bool, true)
        XCTAssertEqual(sheetStyle?["htmlOverflow"] as? String, "hidden", "background scroll locked while sheet is open")

        try await phone.run("""
            const grab = $('linksheet').querySelector('.grab');
            const y = grab.getBoundingClientRect().top + 12;
            const down = new PointerEvent('pointerdown', { bubbles: true, button: 0, clientY: y, pointerId: 1 });
            const move = new PointerEvent('pointermove', { bubbles: true, clientY: y + 12, pointerId: 1 });
            const up = new PointerEvent('pointerup', { bubbles: true, clientY: y + 12, pointerId: 1 });
            Object.defineProperty(move, 'timeStamp', { value: down.timeStamp + 100 });
            Object.defineProperty(up, 'timeStamp', { value: down.timeStamp + 200 });
            grab.dispatchEvent(down);
            grab.dispatchEvent(move);
            grab.dispatchEvent(up);
            """)
        try await expectOpen("linksheet", true, "short slow drag snaps back")

        try await phone.run("""
            const s = $('linksheet');
            const grab = s.querySelector('.grab');
            const y = grab.getBoundingClientRect().top + 12;
            const far = y + Math.ceil(s.getBoundingClientRect().height * 0.6);
            grab.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientY: y, pointerId: 1 }));
            grab.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientY: far, pointerId: 1 }));
            grab.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, clientY: far, pointerId: 1 }));
            """)
        try await sheetClosed("linksheet")

        try await phone.run("window.matchMedia = () => ({ matches: true });")
        try await phone.tap(".bubble .link")
        try await sheetReady("linksheet")
        try await phone.tap("#linkcancel")
        try await expectOpen("linksheet", false, "Reduce Motion closes sheet immediately")

        try await open(at: PhonePlace.home, unread: ["p"])
        try await expect("getComputedStyle(document.querySelector('.swipe .act')).visibility", "hidden", "swipe action hidden before drag")
        try await phone.run("""
            const sw = document.querySelector('.swipe');
            sw.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientX: 378, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 260, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, clientX: 260, pointerId: 1 }));
            """)
        try await expect("document.querySelector('.swipe').classList.contains('swiped')", false, "24px right-edge guard ignores edge swipes")

        try await phone.run("""
            const sw = document.querySelector('.swipe');
            sw.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientX: 280, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 180, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, clientX: 180, pointerId: 1 }));
            """)
        try await expect("document.querySelector('.swipe').classList.contains('swiped')", true, "leftward drag opens swipe row")
        try await expect("getComputedStyle(document.querySelector('.swipe .act')).visibility", "visible")
        try await phone.until("swipe row clears action button") {
            try await phone.read("document.querySelector('.swipe.swiped .front').getBoundingClientRect().right <= document.querySelector('.swipe.swiped .act').getBoundingClientRect().left") as? Bool == true
        }
        try await phone.tap(".swipe.swiped .act")
        try await did("read", .markRead(["p"]))

        try await open(at: "activity")
        try await expect("!!document.querySelector('.card.report button')", true, "visible buttons remain alongside swipe")
        try await phone.run("""
            const sw = document.querySelector('.card.report').closest('.swipe');
            sw.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, clientX: 280, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 180, pointerId: 1 }));
            sw.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, clientX: 180, pointerId: 1 }));
            """)
        try await phone.until("activity swipe clears action button") {
            try await phone.read("document.querySelector('.swipe.swiped .front').getBoundingClientRect().right <= document.querySelector('.swipe.swiped .act').getBoundingClientRect().left") as? Bool == true
        }
        try await phone.tap(".swipe.swiped .act")
        try await did("done", .inbox(.done(phone.book.card("r1"))))
    }

    func testTypingInComposerNeverCallsWindowScrollToAndStaysInFlexFlow() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        try await phone.until("following at foot") { try await phone.read("atFoot") as? Bool == true }
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 200, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 360, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            window.__scrollToCount = 0;
            window.__scrollByCount = 0;
            const origScrollTo = window.scrollTo.bind(window);
            const origScrollBy = window.scrollBy.bind(window);
            window.scrollTo = (...args) => { window.__scrollToCount += 1; return origScrollTo(...args); };
            window.scrollBy = (...args) => { window.__scrollByCount += 1; return origScrollBy(...args); };
            """)
        try await phone.tap("#words")
        try await expect("getComputedStyle($('box')).position", "relative", "composer sits in normal flex flow, never position: fixed")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 160, "composer sits on top of keyboard")
        try await expect("$('scroll').getBoundingClientRect().bottom <= $('box').getBoundingClientRect().top + 1", true, "messages never scroll behind composer")

        let heightBefore = try await phone.read("Math.round($('box').offsetHeight)") as? Int ?? 0
        try await phone.type("Hello world from mobile")
        try await expect("window.__scrollToCount", 0, "typing never triggers window.scrollTo")
        try await expect("window.__scrollByCount", 0, "single-line typing never scrolls window")
        try await expect("Math.round($('box').offsetHeight)", heightBefore, "single-line typing keeps composer height steady")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 160, "composer stays anchored above keyboard")

        let keystrokeMs = try await phone.read("""
            (() => {
              const t0 = performance.now();
              const words = $('words');
              for (let i = 0; i < 40; i += 1) {
                words.value = 'Hello ' + i;
                words.dispatchEvent(new Event('input'));
              }
              return performance.now() - t0;
            })()
            """) as? Double ?? 999
        XCTAssertLessThan(keystrokeMs, 150, "40 keystroke input events complete quickly without scroll churn: \(keystrokeMs)ms")
        try await expect("window.__scrollToCount", 0, "burst typing never triggers window.scrollTo")

        try await phone.run("""
            $('words').value = Array.from({ length: 6 }, (_, i) => 'Line ' + i).join('\\n');
            $('words').dispatchEvent(new Event('input'));
            """)
        let heightAfter = try await phone.read("Math.round($('box').offsetHeight)") as? Int ?? 0
        XCTAssertGreaterThan(heightAfter, heightBefore, "multi-line text grows composer vertically")
        try await expect("window.__scrollToCount", 0, "growing composer never calls window.scrollTo")
        try await expect("window.__scrollByCount", 0, "growing composer scrolls #scroll, never window")
        try await expect("document.documentElement.style.getPropertyValue('--box-h')", "\(heightAfter)px", "--box-h tracks composer height")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 160, "growing composer stays anchored above keyboard")
    }

    func testRubberBandOverscrollNeverDetachesHeaderOrPushesItMidScreen() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.run("$('scroll').scrollTop = $('scroll').scrollHeight; $('scroll').dispatchEvent(new Event('scroll'))")
        try await expect("Math.round($('top').getBoundingClientRect().top)", 0, "header starts pinned to top")
        try await expect("$('top').classList.contains('away')", false)

        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 260, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight, configurable: true });
            visualViewport.dispatchEvent(new Event('scroll'));
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("document.documentElement.style.getPropertyValue('--app-top')", "0px", "overscroll without keyboard never shifts #app")
        try await expect("document.documentElement.style.getPropertyValue('--app-h')", "")
        try await expect("Math.round($('top').getBoundingClientRect().top)", 0, "header never slides into middle of screen on rubber-band overscroll")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 0, "composer stays at bottom during overscroll")

        try await phone.run("""
            const scroller = $('scroll');
            const maxY = Math.max(0, scroller.scrollHeight - scroller.clientHeight);
            let fakeY = maxY + 110;
            Object.defineProperty(scroller, 'scrollTop', { get: () => fakeY, set: (v) => { fakeY = v; }, configurable: true });
            scroller.dispatchEvent(new Event('touchstart'));
            scroller.dispatchEvent(new Event('scroll'));
            fakeY = maxY + 140;
            scroller.dispatchEvent(new Event('scroll'));
            window.dispatchEvent(new Event('touchend'));
            """)
        try await expect("$('top').classList.contains('away')", false, "bottom overscroll never flips header away")

        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 450, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 400, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("Math.round($('top').getBoundingClientRect().top)", 400, "keyboard offset clamps within shift")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 0, "clamped keyboard offset keeps composer inside viewport")

        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => -120, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("Math.round($('top').getBoundingClientRect().top)", 0, "top overscroll keeps header anchored at 0")
        try await expect("$('top').classList.contains('away')", false)
    }

    func testSendingWithKeyboardOpenAndShiftedVisualViewportNeverFliesComposerToTop() async throws {
        try await open(at: PhonePlace.key(.channel(.shades)))
        try await phone.tap("#words")
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 360, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 360, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            visualViewport.dispatchEvent(new Event('scroll'));
            """)
        try await phone.type("Route this cleanly")
        try await phone.tap("#send")
        _ = try await did("send")
        try await phone.until("box clears after send") { try await phone.read("$('words').value") as? String == "" }
        let clientHeight = try await phone.read("Math.round(document.documentElement.clientHeight)") as? Int ?? 0
        try await expect("document.activeElement === $('words')", true, "keyboard focus stays in composer")
        try await expect("Math.round($('top').getBoundingClientRect().top)", 360, "header stays at visual viewport top")
        try await expect("Math.round($('box').getBoundingClientRect().bottom)", clientHeight, "composer stays flush with visual viewport bottom, never flying to the top")
        try await expect("$('box').getBoundingClientRect().top > $('top').getBoundingClientRect().bottom", true, "composer never overlaps header or status bar")
        try await expect("$('scroll').getBoundingClientRect().bottom <= $('box').getBoundingClientRect().top + 1", true, "feed stays above composer")
    }

    func testShortAccessoryBarWithFocusedComposerKeepsToolsAboveBar() async throws {
        try await open(at: threadKey)
        try await phone.tap("#words")
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 0, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 48, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("document.documentElement.classList.contains('keyboard')", true, "focused input with 48px form accessory bar activates keyboard layout")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 48, "composer tools sit cleanly above the 48px form accessory bar")
        try await phone.run("""
            $('words').blur();
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("document.documentElement.classList.contains('keyboard')", false, "closing accessory bar restores normal layout")
        try await expect("Math.round(document.documentElement.clientHeight - $('box').getBoundingClientRect().bottom)", 0)

        try await phone.tap("#words")
        try await phone.run("""
            Object.defineProperty(document.documentElement, 'clientHeight', { get: () => 793, configurable: true });
            Object.defineProperty(window, 'innerHeight', { get: () => 808, configurable: true });
            document.documentElement.getBoundingClientRect = () => ({ top: 0, left: 0, right: 393, bottom: 852, width: 393, height: 852 });
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 0, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => 808, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            """)
        try await expect("document.documentElement.classList.contains('keyboard')", true, "standalone PWA detects 44px accessory bar even when clientHeight stays short by safe-area-inset-top")
        try await expect("document.documentElement.style.getPropertyValue('--app-h')", "808px")
    }

    func testScrollingChatWhileKeyboardOpenNeverMovesComposerOrWindow() async throws {
        try await open(at: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))))
        try await phone.tap("#words")
        try await phone.run("""
            Object.defineProperty(visualViewport, 'offsetTop', { get: () => 200, configurable: true });
            Object.defineProperty(visualViewport, 'height', { get: () => document.documentElement.clientHeight - 360, configurable: true });
            visualViewport.dispatchEvent(new Event('resize'));
            window.__scrollToCount = 0;
            const origScrollTo = window.scrollTo.bind(window);
            window.scrollTo = (...args) => { window.__scrollToCount += 1; return origScrollTo(...args); };
            """)
        let beforeTop = try await phone.read("Math.round($('box').getBoundingClientRect().top)") as? Int
        let beforeBottom = try await phone.read("Math.round($('box').getBoundingClientRect().bottom)") as? Int
        try await phone.run("""
            $('scroll').dispatchEvent(new Event('touchstart'));
            for (const y of [400, 260, 120, 40, 220, 380]) {
              $('scroll').scrollTop = y;
              $('scroll').dispatchEvent(new Event('scroll'));
            }
            window.dispatchEvent(new Event('touchend'));
            """)
        try await expect("Math.round($('box').getBoundingClientRect().top)", beforeTop, "scrolling chat never shifts composer top")
        try await expect("Math.round($('box').getBoundingClientRect().bottom)", beforeBottom, "scrolling chat never shifts composer bottom")
        try await expect("Math.round(window.scrollY)", 0, "root window never scrolls while reading chat")
        try await expect("window.__scrollToCount", 0, "scrolling chat never calls window.scrollTo")
    }

    func testMobileVoiceMicRecordingCancelTranscribeErrorsAndDraftIsolation() async throws {
        try await open(at: threadKey)
        let micMetrics = try await phone.read("""
            (() => {
              const mic = $('mic').getBoundingClientRect();
              const send = $('send').getBoundingClientRect();
              const composer = document.querySelector('#box .composer').getBoundingClientRect();
              return {
                micW: Math.round(mic.width),
                micH: Math.round(mic.height),
                gap: Math.round(send.left - mic.right),
                composerH: Math.round(composer.height),
                voiceHidden: $('voicerow').hidden,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(micMetrics?["micW"] as? Int, 32)
        XCTAssertEqual(micMetrics?["micH"] as? Int, 32)
        XCTAssertEqual(micMetrics?["gap"] as? Int, 8)
        XCTAssertEqual(micMetrics?["voiceHidden"] as? Bool, true)
        let restHeight = micMetrics?["composerH"] as? Int ?? 0

        try await phone.run("""
            window.__micStopped = 0;
            window.__micError = null;
            Object.defineProperty(navigator, 'mediaDevices', {
              configurable: true,
              value: {
                getUserMedia: async () => {
                  if (window.__micError) {
                    const err = new Error('denied');
                    err.name = window.__micError;
                    throw err;
                  }
                  return { getTracks: () => [{ stop: () => { window.__micStopped += 1; } }] };
                },
              },
            });
            window.MediaRecorder = class FakeMediaRecorder {
              static isTypeSupported(type) { return type === 'audio/mp4'; }
              constructor(stream, opts) {
                this.stream = stream;
                this.mimeType = (opts && opts.mimeType) || 'audio/mp4';
                this.state = 'inactive';
              }
              start() { this.state = 'recording'; }
              stop() {
                this.state = 'inactive';
                if (this.ondataavailable) this.ondataavailable({ data: new Blob(['fake-audio-bytes'], { type: this.mimeType }) });
                if (this.onstop) this.onstop();
              }
            };
            """)

        try await phone.tap("#mic")
        try await phone.until("composer enters listening state") {
            try await phone.read("document.querySelector('#box .composer').classList.contains('listening') && !$('voicerow').hidden && $('tools').hidden") as? Bool == true
        }
        let listeningHeight = try await phone.read("Math.round(document.querySelector('#box .composer').getBoundingClientRect().height)") as? Int ?? 0
        XCTAssertEqual(Double(listeningHeight), Double(restHeight), accuracy: 2.0, "recording row swaps in place without jumping composer height")
        try await expect("$('voicedot').hidden || $('voicebars').hidden || $('voicetime').hidden", false, "recording indicators visible")

        try await phone.tap("#voicecancel")
        try await phone.until("cancel returns to idle") {
            try await phone.read("$('voicerow').hidden && !$('tools').hidden") as? Bool == true
        }
        try await expect("window.__micStopped", 1, "cancel stops the microphone track")

        try await phone.press(.returnKey, on: "#mic")
        try await phone.until("Return activates mic") {
            try await phone.read("document.querySelector('#box .composer').classList.contains('listening')") as? Bool == true
        }
        try await phone.press(.escape)
        try await phone.until("Escape cancels recording") {
            try await phone.read("$('voicerow').hidden && !$('tools').hidden") as? Bool == true
        }
        try await expect("window.__micStopped", 2)

        phone.holdingVoice = true
        phone.voiceStatus = 200
        phone.voiceJSON = ["text": "Check the build."]
        try await phone.press(.space, on: "#mic")
        try await phone.until("Space activates mic") {
            try await phone.read("document.querySelector('#box .composer').classList.contains('listening')") as? Bool == true
        }
        try await phone.tap("#voicedone")
        try await phone.until("composer enters transcribing state and posts /voice") {
            (try await phone.read("document.querySelector('#box .composer').classList.contains('transcribing') && $('voicelabel').textContent === 'Transcribing\\u2026'") as? Bool == true)
                && self.phone.voiceUploads.count == 1
        }
        XCTAssertEqual(phone.voiceUploads.first?.header, "1", "POST /voice carries X-Shades: 1")
        XCTAssertEqual(phone.voiceUploads.first?.body, Data("fake-audio-bytes".utf8))
        try await expect("window.__micStopped", 3, "stopping releases mic hardware before upload finishes")

        phone.letVoiceGo()
        try await phone.until("transcript inserted into #words") {
            try await phone.read("$('words').value") as? String == "Check the build."
        }
        XCTAssertEqual(asked("send"), 0, "voice transcript never auto-sends")
        try await expect("$('send').disabled", false, "Send becomes enabled for review")

        phone.voiceJSON = ["text": "Please double check."]
        try await phone.tap("#mic")
        try await phone.until("listening again") { try await phone.read("document.querySelector('#box .composer').classList.contains('listening')") as? Bool == true }
        try await phone.tap("#voicedone")
        try await phone.until("second transcript appends with a space") {
            try await phone.read("$('words').value") as? String == "Check the build. Please double check."
        }

        phone.holdingVoice = true
        phone.voiceJSON = ["text": "Stay on thread a."]
        try await phone.tap("#mic")
        try await phone.until("listening before navigation") { try await phone.read("document.querySelector('#box .composer').classList.contains('listening')") as? Bool == true }
        try await phone.tap("#voicedone")
        try await phone.until("third upload sent") { self.phone.voiceUploads.count == 3 }
        try await phone.tap("#back")
        try await shows(steveKey)
        phone.letVoiceGo()
        try await phone.until("voice returns to idle after remote box finishes") {
            try await phone.read("!voiceBusy()") as? Bool == true
        }
        try await expect("$('words').value", "", "transcript for thread a never leaks into another kitten/channel box")
        let savedDraft = try await phone.read("JSON.parse(localStorage.getItem('shades.drafts') || '{}')['t:a']") as? String
        XCTAssertEqual(savedDraft, "Check the build. Please double check. Stay on thread a.")

        phone.voiceStatus = 503
        phone.voiceJSON = ["error": "not_ready"]
        try await phone.tap("#mic")
        try await phone.until("listening for error check") { try await phone.read("document.querySelector('#box .composer').classList.contains('listening')") as? Bool == true }
        try await phone.tap("#voicedone")
        try await phone.until("not_ready banner shown") {
            try await phone.read("$('banner').textContent") as? String == "Voice is still getting ready on your Mac. Try again in a moment."
        }
        try await expect("$('voicerow').hidden && !$('tools').hidden", true, "returns cleanly to idle after error")

        try await phone.run("window.__micError = 'NotAllowedError';")
        try await phone.tap("#mic")
        try await phone.until("permission denied banner shown") {
            try await phone.read("$('banner').textContent") as? String == "Allow microphone access in Safari Settings to speak here."
        }
        try await expect("$('voicerow').hidden && !$('tools').hidden", true)
    }

    func testAttachSheetPicksPhotosVideosAndFilesWithLimitsAndDistinctChips() async throws {
        try await open(at: threadKey)
        try await expect("$('attach').getAttribute('aria-label')", "Attach photos, videos, or files")

        let inputs = try await phone.read("""
            (() => ({
              media: { accept: $('pickmedia').getAttribute('accept'), multiple: $('pickmedia').multiple, capture: $('pickmedia').hasAttribute('capture') },
              camera: { accept: $('pickcamera').getAttribute('accept'), multiple: $('pickcamera').multiple, capture: $('pickcamera').hasAttribute('capture') },
              files: { hasAccept: $('pickfiles').hasAttribute('accept'), multiple: $('pickfiles').multiple, capture: $('pickfiles').hasAttribute('capture') },
            }))()
            """) as? [String: [String: Any]]
        XCTAssertEqual(inputs?["media"]?["accept"] as? String, "image/*,video/*")
        XCTAssertEqual(inputs?["media"]?["multiple"] as? Bool, true)
        XCTAssertEqual(inputs?["media"]?["capture"] as? Bool, false)
        XCTAssertEqual(inputs?["camera"]?["accept"] as? String, "image/*,video/*")
        XCTAssertEqual(inputs?["camera"]?["capture"] as? Bool, true)
        XCTAssertEqual(inputs?["files"]?["hasAccept"] as? Bool, false)
        XCTAssertEqual(inputs?["files"]?["multiple"] as? Bool, true)

        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        let sheet = try await phone.read("""
            (() => {
              const s = $('attachsheet');
              const cs = getComputedStyle(s);
              const titles = [...s.querySelectorAll('.attach-title')].map((n) => n.textContent);
              const heights = [...s.querySelectorAll('.attach-row')].map((n) => Math.round(n.getBoundingClientRect().height));
              return {
                radius: cs.borderRadius,
                hasGrab: Boolean(s.querySelector('.grab')),
                htmlOverflow: getComputedStyle(document.documentElement).overflow,
                titles,
                heights,
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(sheet?["radius"] as? String, "24px 24px 0px 0px")
        XCTAssertEqual(sheet?["hasGrab"] as? Bool, true)
        XCTAssertEqual(sheet?["htmlOverflow"] as? String, "hidden")
        XCTAssertEqual(sheet?["titles"] as? [String], ["Photos & Videos", "Take Photo or Video", "Choose Files"])
        for height in (sheet?["heights"] as? [Int] ?? []) {
            XCTAssertGreaterThanOrEqual(height, 48, "each attach sheet row is at least 48px tall")
        }

        try await phone.tap("#attachsheet", at: CGPoint(x: Phone.size.width / 2, y: 40))
        try await sheetClosed("attachsheet")

        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.run("""
            const s = $('attachsheet');
            const grab = s.querySelector('.grab');
            const h = s.getBoundingClientRect().height;
            grab.dispatchEvent(new PointerEvent('pointerdown', { clientY: 200, pointerId: 1, bubbles: true }));
            grab.dispatchEvent(new PointerEvent('pointermove', { clientY: 200 + h * 0.6, pointerId: 1, bubbles: true }));
            grab.dispatchEvent(new PointerEvent('pointerup', { clientY: 200 + h * 0.6, pointerId: 1, bubbles: true }));
            """)
        try await sheetClosed("attachsheet")

        try await phone.run("""
            window.__clickedInputs = [];
            for (const id of ['pickmedia', 'pickcamera', 'pickfiles']) {
              const orig = $(id).click.bind($(id));
              $(id).click = () => {
                window.__clickedInputs.push({ id, openAtClick: $('attachsheet').open });
                return orig();
              };
            }
            """)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PressPhoneAttach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let photoURL = try picture(named: "shot.png")
        let videoURL = folder.appendingPathComponent("demo.mp4")
        try Data("fake-mp4-video-payload".utf8).write(to: videoURL)
        let pdfURL = folder.appendingPathComponent("spec.pdf")
        try Data("%PDF-1.4\nhello".utf8).write(to: pdfURL)
        let textURL = folder.appendingPathComponent("notes.txt")
        try Data("plain text note".utf8).write(to: textURL)

        phone.picks = [photoURL]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachmedia")
        try await sheetClosed("attachsheet")
        try await phone.until("photo uploaded") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 1 }

        phone.picks = [videoURL]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachcamera")
        try await sheetClosed("attachsheet")
        try await phone.until("video uploaded") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 2 }

        phone.picks = [pdfURL, textURL]
        try await phone.tap("#attach")
        try await sheetReady("attachsheet")
        try await phone.tap("#attachfiles")
        try await sheetClosed("attachsheet")
        try await phone.until("pdf and text uploaded") { try await phone.read("document.querySelectorAll('.attachment:not(.going)').length") as? Int == 4 }

        let clicked = try await phone.read("window.__clickedInputs") as? [[String: Any]]
        XCTAssertEqual(clicked?.compactMap { $0["id"] as? String }, ["pickmedia", "pickcamera", "pickfiles"])
        XCTAssertEqual(clicked?.compactMap { $0["openAtClick"] as? Bool }, [true, true, true], "input.click() fires synchronously before the sheet closes")

        let chips = try await phone.read("""
            [...document.querySelectorAll('.attachment')].map((chip) => ({
              kind: chip.dataset.kind,
              name: chip.querySelector('.name').textContent,
              meta: chip.querySelector('.attachment-meta') ? chip.querySelector('.attachment-meta').textContent : '',
              hasImg: Boolean(chip.querySelector('img')),
              hasVideoTile: Boolean(chip.querySelector('.attachment-tile.video, .attachment-play')),
              hasFileTile: Boolean(chip.querySelector('.attachment-tile:not(.video)')),
            }))
            """) as? [[String: Any]]
        XCTAssertEqual(chips?.count, 4)
        XCTAssertEqual(chips?[0]["kind"] as? String, "image")
        XCTAssertEqual(chips?[0]["name"] as? String, "shot.jpg")
        XCTAssertEqual(chips?[0]["hasImg"] as? Bool, true)
        XCTAssertEqual(chips?[1]["kind"] as? String, "video")
        XCTAssertEqual(chips?[1]["name"] as? String, "demo.mp4")
        XCTAssertEqual(chips?[1]["hasVideoTile"] as? Bool, true)
        XCTAssertTrue((chips?[1]["meta"] as? String)?.hasPrefix("MP4") == true)
        XCTAssertEqual(chips?[2]["kind"] as? String, "pdf")
        XCTAssertEqual(chips?[2]["name"] as? String, "spec.pdf")
        XCTAssertEqual(chips?[2]["hasFileTile"] as? Bool, true)
        XCTAssertEqual(chips?[3]["kind"] as? String, "doc")
        XCTAssertEqual(chips?[3]["name"] as? String, "notes.txt")
        XCTAssertEqual(chips?[3]["hasFileTile"] as? Bool, true)
        XCTAssertEqual(phone.uploads.map(\.name), ["shot.jpg", "demo.mp4", "spec.pdf", "notes.txt"])
        XCTAssertEqual(phone.uploads[1].body, Data("fake-mp4-video-payload".utf8), "videos upload without shrinking")

        try await phone.run("""
            const empty = new File([], 'empty.txt', { type: 'text/plain' });
            await attach([empty]);
            """)
        try await expect("$('banner').textContent", "That file is empty.")
        XCTAssertEqual(phone.uploads.count, 4)

        try await phone.run("""
            const huge = new File(['x'], 'huge.mp4', { type: 'video/mp4' });
            Object.defineProperty(huge, 'size', { value: 50 * 1024 * 1024 + 1 });
            await attach([huge]);
            """)
        try await expect("$('banner').textContent", "Files can be up to 50 MB.")
        XCTAssertEqual(phone.uploads.count, 4)

        try await phone.run("""
            const hugeImg = new File(['not-a-bitmap'], 'huge.custom', { type: 'image/x-custom' });
            Object.defineProperty(hugeImg, 'size', { value: 10 * 1024 * 1024 + 1 });
            await attach([hugeImg]);
            """)
        try await expect("$('banner').textContent", "Images can be up to 10 MB.")
        XCTAssertEqual(phone.uploads.count, 4)

        try await phone.run("""
            const fallbackImg = new File(['raw-image-bytes'], 'diagram.custom', { type: 'image/x-custom' });
            await attach([fallbackImg]);
            """)
        try await phone.until("uncommon image falls back to original file") { self.phone.uploads.count == 5 }
        XCTAssertEqual(phone.uploads.last?.name, "diagram.custom")

        try await phone.run("""
            const pasted = new File(['let x = 1'], 'snippet.swift', { type: 'text/plain' });
            const event = new Event('paste', { bubbles: true, cancelable: true });
            Object.defineProperty(event, 'clipboardData', { value: { files: [pasted] } });
            $('words').dispatchEvent(event);
            """)
        try await phone.until("pasted code file uploads") { self.phone.uploads.count == 6 }
        XCTAssertEqual(phone.uploads.last?.name, "snippet.swift")
        try await expect("document.querySelectorAll('.attachment[data-kind=code]').length", 1)

        try await phone.tap("#send")
        guard case .send(_, _, _, _, let sentFiles, _)? = try await did("send") else { return XCTFail("not a reply") }
        XCTAssertEqual(sentFiles.count, 6)
        try await phone.until("attachments clear on send") { try await phone.read("document.querySelectorAll('.attachment').length") as? Int == 0 }
    }

    func testShadesChannelOpensFromHomeInsertsChipMentionsRoutesAndOpensDestinationThread() async throws {
        var book = book()
        book.shadesRoutes = [
            ShadesRoute(
                id: "r-steve",
                asked: "Review the launch copy",
                at: noon.addingTimeInterval(-60),
                kind: .kitten,
                kittenID: steve.id,
                kittenName: steve.name,
                threadID: "a",
                threadTitle: "Work"
            ),
        ]
        phone = Phone(book: book, now: noon, paired: true)
        phone.open(PhonePlace.home)
        try await shows(PhonePlace.home)
        try await phone.tap(".row.place.featured")
        try await shows("shades")
        try await expect("$('box').hidden", false, "Shades composer is active on mobile")
        try await expect("$('shadeschips').hidden", false, "kitten chips appear in Shades intro")
        try await expect("document.querySelectorAll('#shadeschips .kchip').length", 2)

        try await phone.tap("#shadeschips .kchip", steve.name)
        try await expect("$('words').value", "@steve-pawsniak ")
        try await phone.tap("#shadeschips .kchip", pepper.name)
        try await expect("$('words').value", "@pepper ")

        try await phone.type("check my budget")
        try await phone.tap("#send")
        let action = try await did("send")
        guard case .startTopic(let words, let kitten, _, _)? = action else { return XCTFail("expected direct mention startTopic, got \(String(describing: action))") }
        XCTAssertEqual(words, "@pepper check my budget")
        XCTAssertEqual(kitten, pepper)
        try await phone.until("the send is answered and the page has gone where it opened") { try await phone.read("going.size === 0") as? Bool == true }

        try await phone.run("go('shades', 'cut')")
        try await phone.until("back on Shades with routed card") { try await phone.read("Boolean(document.querySelector('.routed.tappable'))") as? Bool == true }
        try await phone.tap(".routed.tappable")
        try await phone.until("tapping routed card opens destination thread") {
            try await phone.read("view && view.key") as? String == PhonePlace.key(.thread("a", in: .channel(.of(steve))))
        }
    }

    func testStopAndCarryOnInComposerActivityAndStoppedThreadNotices() async throws {
        var working = thread("w1", of: steve, .running)
        working.activeRunID = "rw1"
        working.lastRunID = "rw1"
        var failed1 = thread("f1", of: steve, .failed)
        failed1.lastRunID = "rf1"
        failed1.lastRunEndedAt = noon.addingTimeInterval(-120)
        var failed2 = thread("f2", of: pepper, .failed)
        failed2.lastRunID = "rf2"
        failed2.lastRunEndedAt = noon.addingTimeInterval(-180)
        var child = thread("c1", of: steve, .running)
        child.title = "Child work"
        child.activeRunID = "rc1"
        child.lastRunID = "rc1"
        child.startedByAgent = true

        let workingBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [working, failed1, failed2, child],
            transcripts: [
                "w1": [Exchange(id: "ew1", asker: .you, askedAt: noon, ask: "Run build")],
                "f1": [Exchange(id: "ef1", asker: .you, askedAt: noon.addingTimeInterval(-200), ask: "Deploy", failure: "Timed out")],
            ],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            now: noon
        )
        phone = Phone(book: workingBook, now: noon, paired: true)
        let workingThreadKey = PhonePlace.key(.thread("w1", in: .channel(.of(steve))))
        phone.open(workingThreadKey)
        try await shows(workingThreadKey)

        try await expect("$('send').classList.contains('stopping')", true, "empty box on a working thread shows Stop")
        try await expect("$('send').getAttribute('aria-label')", "Stop")
        try await expect("$('send').disabled", false)

        try await phone.tap("#words")
        try await phone.type("Hold on")
        try await expect("$('send').classList.contains('stopping')", false, "typing flips back to Send")
        try await expect("$('send').getAttribute('aria-label')", "Send")

        try await phone.run("$('words').value = ''; $('words').dispatchEvent(new Event('input', { bubbles: true }));")
        try await expect("$('send').classList.contains('stopping')", true, "clearing flips back to Stop")
        try await phone.tap("#send")
        try await did("stop", .stopThread("w1"))

        try await phone.tap("#back")
        try await shows(steveKey)
        try await phone.tap("#back")
        try await shows(PhonePlace.home)
        try await phone.tap("[data-tab='activity']")
        try await shows("activity")

        try await expect("document.querySelector('.section-act')?.textContent", "Carry on all (2)")
        try await phone.tap(".section-act")
        let allAction = try await did("carryOnAll")
        if case .carryOnAll(let ids)? = allAction {
            XCTAssertEqual(Set(ids), ["f1", "f2"])
        } else {
            XCTFail("expected carryOnAll from Activity header")
        }

        try await expect("[...document.querySelectorAll('.issue-act')].map((b) => b.textContent).includes('Stop')", true)
        try await expect("[...document.querySelectorAll('.issue-act')].map((b) => b.textContent).includes('Carry on')", true)
        try await phone.tap(".issue-act")
        try await phone.until("row action fired") { phone.acts.contains { $0.ask.act == "stop" || $0.ask.act == "carryOn" } }
        try await expect("view.key", "activity", "tapping Stop/Carry on on an Activity row does not navigate away")

        var stopped = working
        stopped.status = .interrupted
        stopped.activeRunID = nil
        stopped.lastRunEndedAt = noon
        let stoppedBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [stopped, failed1, failed2, child],
            transcripts: [
                "w1": [Exchange(id: "ew1", asker: .you, askedAt: noon, ask: "Run build")],
            ],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            userStoppedRuns: ["w1": "rw1"],
            stoppedChildren: ["w1": ["c1"]],
            now: noon
        )
        phone.book = stoppedBook
        phone.push()
        phone.open(workingThreadKey)
        try await shows(workingThreadKey)

        try await expect("document.querySelectorAll('.stopped.quiet').length", 2)
        try await expect("[...document.querySelectorAll('.stopped-act')].map((b) => b.textContent)", ["Carry on", "Stop it too"])
        try await phone.tap(".stopped-act")
        try await did("carryOn", .carryOn("w1"))
    }

    func testSwipeDownDismissesKeyboardLikeIMessage() async throws {
        let longHistory = (0..<24).map { i in
            Exchange(
                id: "sw-\(i)",
                asker: .you,
                askedAt: noon.addingTimeInterval(Double(i) * 60),
                ask: "Message number \(i) with enough words to overflow the mobile feed vertically.",
                reply: "Reply number \(i) from the kitten so the scroll container overflows well past one screen.",
                repliedAt: noon.addingTimeInterval(Double(i) * 60 + 10)
            )
        }
        let longBook = ChannelBook.build(
            kittens: [steve],
            threads: [thread("a", of: steve)],
            transcripts: ["a": longHistory],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            now: noon
        )
        phone = Phone(book: longBook, now: noon, paired: true)
        phone.open(threadKey)
        try await shows(threadKey)

        let longChecks = try await phone.run("""
        const swipe = (target, points) => {
          const send = (type, pt) => {
            const ev = new Event(type, { bubbles: true, cancelable: true });
            Object.defineProperty(ev, 'touches', { value: pt ? [{ clientX: pt[0], clientY: pt[1] }] : [] });
            target.dispatchEvent(ev);
          };
          send('touchstart', points[0]);
          for (let i = 1; i < points.length; i++) send('touchmove', points[i]);
          send('touchend', null);
        };

        const words = $('words');
        const box = $('box');
        const scroller = $('scroll');
        scroller.scrollTop = scroller.scrollHeight;
        const boxTop = box.getBoundingClientRect().top;

        words.focus();
        swipe(scroller, [[180, 140], [180, 260], [180, boxTop - 40]]);
        const keptWhileReading = document.activeElement === words;

        swipe(scroller, [[180, boxTop - 80], [180, boxTop - 20], [180, boxTop + 12]]);
        const dismissedAcrossEdge = document.activeElement !== words;

        words.focus();
        swipe(box, [[120, boxTop + 20], [180, boxTop + 28]]);
        const keptOnHorizontalSwipe = document.activeElement === words;

        swipe($('mic'), [[310, boxTop + 40], [310, boxTop + 80]]);
        const keptOnVoiceHold = document.activeElement === words;

        words.value = Array.from({ length: 16 }, (_, i) => 'line ' + i).join('\\n');
        words.dispatchEvent(new Event('input', { bubbles: true }));
        words.scrollTop = 40;
        const canScrollWords = words.scrollTop > 0;
        swipe(words, [[180, boxTop + 20], [180, boxTop + 60]]);
        const keptWhileScrollingDraft = !canScrollWords || document.activeElement === words;

        words.scrollTop = 0;
        swipe(box, [[180, boxTop + 16], [180, boxTop + 46]]);
        const dismissedOnBoxPull = document.activeElement !== words;

        $('find').click();
        const query = $('query');
        query.focus();
        swipe(scroller, [[180, 200], [180, 240]]);
        const dismissedSearch = document.activeElement !== query;

        return {
          keptWhileReading,
          dismissedAcrossEdge,
          keptOnHorizontalSwipe,
          keptOnVoiceHold,
          keptWhileScrollingDraft,
          dismissedOnBoxPull,
          dismissedSearch,
        };
        """) as? [String: Any]
        XCTAssertEqual(longChecks?["keptWhileReading"] as? Bool, true)
        XCTAssertEqual(longChecks?["dismissedAcrossEdge"] as? Bool, true)
        XCTAssertEqual(longChecks?["keptOnHorizontalSwipe"] as? Bool, true)
        XCTAssertEqual(longChecks?["keptOnVoiceHold"] as? Bool, true)
        XCTAssertEqual(longChecks?["keptWhileScrollingDraft"] as? Bool, true)
        XCTAssertEqual(longChecks?["dismissedOnBoxPull"] as? Bool, true)
        XCTAssertEqual(longChecks?["dismissedSearch"] as? Bool, true)

        try await open(at: threadKey)
        let dismissedAtTop = try await phone.run("""
        const words = $('words');
        const scroller = $('scroll');
        scroller.scrollTop = 0;
        words.focus();
        const send = (type, pt) => {
          const ev = new Event(type, { bubbles: true, cancelable: true });
          Object.defineProperty(ev, 'touches', { value: pt ? [{ clientX: pt[0], clientY: pt[1] }] : [] });
          scroller.dispatchEvent(ev);
        };
        send('touchstart', [180, 180]);
        send('touchmove', [180, 232]);
        send('touchend', null);
        return document.activeElement !== words;
        """) as? Bool
        XCTAssertEqual(dismissedAtTop, true)
    }

    func testMacAsleepRedRoutinesNoticeOfflineKittenAndPausedComposerLayout() async throws {
        phone = Phone(book: book(), now: noon, paired: true)
        phone.patchView = { view in
            var next = view
            next.macAsleep = true
            next.macNotice = "Mac asleep · server kittens active"
            next.usage = "Claude usage is at 85%"
            if next.key == PhonePlace.home {
                next.places = next.places.map { place in
                    var p = place
                    if p.key == self.steveKey {
                        p.state = "Mac asleep"
                        p.dot = "offline"
                    }
                    return p
                }
            } else if next.key == PhonePlace.allRoutines {
                next.rows = [
                    PhoneView.Row(kind: "section", title: "Mochi · 1 routine"),
                    PhoneView.Row(kind: "routine", id: "mac:r1", title: "Nightly check", detail: "Paused · Mac asleep · Mac", text: "offline"),
                ]
            } else if next.key == self.steveKey {
                next.box = PhoneView.Box(label: "Paused · Mac asleep", placeholder: "Paused · Mac asleep", ready: false, files: false)
            }
            return next
        }
        phone.open(PhonePlace.home)
        try await shows(PhonePlace.home)

        let homeCheck = try await phone.read("""
            (() => {
              const status = $('macstatus');
              const usage = $('usage');
              const top = $('top');
              const offline = document.querySelector('#rows .place.offline');
              const stateEl = offline && offline.querySelector('.state');
              const dotEl = offline && offline.querySelector('.dot.offline');
              const errorRgb = getComputedStyle(status).color;
              return {
                statusHidden: status.hidden,
                statusText: status.textContent,
                noTopOverlap: status.getBoundingClientRect().top >= top.getBoundingClientRect().bottom,
                noUsageOverlap: usage.getBoundingClientRect().top >= status.getBoundingClientRect().bottom,
                stateMatchesError: Boolean(stateEl && getComputedStyle(stateEl).color === errorRgb),
                dotMatchesError: Boolean(dotEl && getComputedStyle(dotEl).backgroundColor === errorRgb),
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(homeCheck?["statusHidden"] as? Bool, false)
        XCTAssertEqual(homeCheck?["statusText"] as? String, "Mac asleep · server kittens active")
        XCTAssertEqual(homeCheck?["noTopOverlap"] as? Bool, true)
        XCTAssertEqual(homeCheck?["noUsageOverlap"] as? Bool, true)
        XCTAssertEqual(homeCheck?["stateMatchesError"] as? Bool, true)
        XCTAssertEqual(homeCheck?["dotMatchesError"] as? Bool, true)

        phone.open(PhonePlace.allRoutines)
        try await shows(PhonePlace.allRoutines)
        let routineCheck = try await phone.read("""
            (() => {
              const status = $('macstatus');
              const r = document.querySelector('#rows .routine.offline');
              const detail = r && r.querySelector('small');
              const well = r && r.querySelector('.well');
              const errorRgb = getComputedStyle(status).color;
              const errorSurface = getComputedStyle(status).backgroundColor;
              return {
                found: Boolean(r),
                detailText: detail ? detail.textContent : '',
                detailIsRed: Boolean(detail && getComputedStyle(detail).color === errorRgb),
                wellIsRed: Boolean(well && getComputedStyle(well).color === errorRgb && getComputedStyle(well).backgroundColor === errorSurface),
              };
            })()
            """) as? [String: Any]
        XCTAssertEqual(routineCheck?["found"] as? Bool, true)
        XCTAssertEqual(routineCheck?["detailText"] as? String, "Paused · Mac asleep · Mac")
        XCTAssertEqual(routineCheck?["detailIsRed"] as? Bool, true)
        XCTAssertEqual(routineCheck?["wellIsRed"] as? Bool, true)

        phone.open(steveKey)
        try await shows(steveKey)
        try await expect("$('box').classList.contains('paused')", true)
        try await expect("$('words').disabled", true)
        try await expect("$('send').disabled", true)
        try await expect("$('words').placeholder", "Paused · Mac asleep")
    }

    func testThePhonePageUsesAvenirNextByDefaultKeepsCodeMonospaceAndFollowsFontSetting() async throws {
        try await open(at: threadKey)
        let defaultFonts = try await phone.read("""
            (() => {
              const bubble = document.querySelector('.bubble');
              const pre = document.querySelector('.bubble pre');
              const words = $('words');
              const send = $('send');
              return {
                body: getComputedStyle(document.body).fontFamily,
                bubble: bubble ? getComputedStyle(bubble).fontFamily : '',
                words: words ? getComputedStyle(words).fontFamily : '',
                send: send ? getComputedStyle(send).fontFamily : '',
                pre: pre ? getComputedStyle(pre).fontFamily : '',
              };
            })()
            """) as? [String: String]
        XCTAssertTrue(defaultFonts?["body"]?.contains("Avenir Next") == true, "\(String(describing: defaultFonts))")
        XCTAssertTrue(defaultFonts?["bubble"]?.contains("Avenir Next") == true, "\(String(describing: defaultFonts))")
        XCTAssertTrue(defaultFonts?["words"]?.contains("Avenir Next") == true, "\(String(describing: defaultFonts))")
        XCTAssertTrue(defaultFonts?["send"]?.contains("Avenir Next") == true, "\(String(describing: defaultFonts))")
        XCTAssertFalse(defaultFonts?["pre"]?.contains("Avenir Next") == true, "\(String(describing: defaultFonts))")
        XCTAssertTrue(
            defaultFonts?["pre"]?.contains("ui-monospace") == true || defaultFonts?["pre"]?.contains("Menlo") == true || defaultFonts?["pre"]?.contains("monospace") == true,
            "\(String(describing: defaultFonts))"
        )

        phone.close()
        phone = Phone(book: book(), now: noon, paired: true)
        phone.fontFamily = "SF Pro"
        phone.open(threadKey)
        try await shows(threadKey)
        let sfProFonts = try await phone.read("""
            (() => {
              const pre = document.querySelector('.bubble pre');
              return {
                body: getComputedStyle(document.body).fontFamily,
                pre: pre ? getComputedStyle(pre).fontFamily : '',
              };
            })()
            """) as? [String: String]
        XCTAssertFalse(sfProFonts?["body"]?.contains("Avenir Next") == true, "\(String(describing: sfProFonts))")
        XCTAssertTrue(
            sfProFonts?["pre"]?.contains("ui-monospace") == true || sfProFonts?["pre"]?.contains("Menlo") == true || sfProFonts?["pre"]?.contains("monospace") == true,
            "\(String(describing: sfProFonts))"
        )
    }

    private func usage() -> PhoneUsage? {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let queries = UsageReport.queries(weeks: weeks, local: .current, now: at, provisional: false)
        let board = UsageBoard(limits: read.providers, claude: read.claude, weeks: weeks, weekly: DemoUsage.summary(queries.weekly, home: "/home/someone"), daily: DemoUsage.summary(queries.daily, home: "/home/someone"), home: "/home/someone")
        return PhoneUsage(board, now: at)
    }

    func testUsageOpensFromTheHomeListAndItsRangeMeasureAndBarsAnswerATouch() async throws {
        let usage = try XCTUnwrap(usage())
        phone = Phone(book: book(), now: noon, paired: true)
        phone.usage = usage
        phone.open(PhonePlace.home)
        try await shows(PhonePlace.home)
        try await phone.tap(".row.place", "Usage")
        try await shows(PhonePlace.usage)
        try await expect("$('usageboard').hidden", false)
        try await expect("document.querySelectorAll('.usage-card').length", 3)
        try await expect("document.querySelectorAll('.usage-chart .bar').length", 7, "this limit week, a bar a day")

        try await phone.tap(".usage-switch button", "5 weeks")
        try await expect("document.querySelectorAll('.usage-chart .bar').length", 5)
        try await expect(#"document.querySelector('.usage-switch button[data-usage="weeks"]').getAttribute('aria-pressed')"#, "true")

        let cost = try await phone.read("document.querySelector('.usage-total').textContent") as? String
        try await phone.tap(".usage-switch button", "Tokens")
        let tokens = try await phone.read("document.querySelector('.usage-total').textContent") as? String
        XCTAssertEqual(cost, usage.spans[1].cost)
        XCTAssertEqual(tokens, usage.spans[1].tokens)

        try await phone.tap(".usage-chart .bar:first-child")
        try await expect("document.querySelector('.usage-detail').textContent", usage.spans[1].bars[0].detail, "a tap shows that bar's exact numbers")
        try await expect("document.querySelector('.usage-chart').getAttribute('aria-valuetext')", usage.spans[1].bars[0].detail)

        try await expect("[...document.querySelectorAll('.usage-switch button')].filter((button) => button.getBoundingClientRect().height < 44).length", 0, "every switch is a full finger tall")
        try await phone.tap(".usage-switch button", "Cost")
        let rows = try await phone.read("[...document.querySelectorAll('.usage-row')].map((row) => row.textContent)") as? [String] ?? []
        XCTAssertTrue(rows.contains { $0.contains("claude-opus-5-5") && $0.contains("Unpriced") }, "\(rows)")
        XCTAssertFalse(rows.contains { $0.contains("$0") }, "a model with no API price never costs $0: \(rows)")
    }

    func testWithoutUsageTheHomeListHasNoUsageRowAndThePageShowsNoBoard() async throws {
        try await open()
        try await expect("[...document.querySelectorAll('.row.place')].some((row) => row.textContent.includes('Usage'))", false)
        phone.open(PhonePlace.usage)
        try await shows(PhonePlace.usage)
        try await expect("$('usageboard').hidden", true)
    }

    private func openUsage(asleep: Bool = false) async throws -> PhoneUsage {
        let usage = try XCTUnwrap(usage())
        phone = Phone(book: book(), now: noon, paired: true)
        phone.usage = usage
        if asleep {
            phone.patchView = { view in
                var view = view
                view.macAsleep = true
                return view
            }
        }
        phone.open(PhonePlace.usage)
        try await shows(PhonePlace.usage)
        return usage
    }

    func testSearchingFromTheUsagePageHidesTheBoardWithTheRows() async throws {
        _ = try await openUsage()
        try await phone.tap("#find")
        try await expect("getComputedStyle($('usageboard')).display", "none", "the results aren't two screens down under the board")
    }

    func testAUsageSwitchPressedFromTheKeyboardKeepsTheFocus() async throws {
        _ = try await openUsage()
        try await phone.press(.space, on: ".usage-switch button", "Tokens")
        try await phone.until("Tokens is on") { try await phone.read(#"document.querySelector('.usage-switch button[data-usage="tokens"]').getAttribute('aria-pressed')"#) as? String == "true" }
        try await expect("document.activeElement.localName + ' ' + (document.activeElement.dataset.usage || '')", "button tokens")
    }

    func testAnUpdateFromTheMacKeepsTheFocusOnTheChart() async throws {
        _ = try await openUsage()
        try await phone.press(.space, on: ".usage-switch button", "This month")
        let focused = try await phone.run("const chart = document.querySelector('.usage-chart'); chart.focus(); return document.activeElement === chart;") as? Bool
        XCTAssertEqual(focused, true)
        phone.book.unreadThreads = ["a"]
        phone.push()
        try await phone.until("the page has the new places") { try await phone.read("(view.places || []).some((place) => place.unread)") as? Bool == true }
        try await expect("document.activeElement.localName + ' ' + document.activeElement.className", "div usage-chart")
    }

    func testDraggingAFingerAcrossTheChartShowsTheBarUnderIt() async throws {
        let usage = try await openUsage()
        try await phone.tap(".usage-switch button", "This month")
        _ = try await phone.run("""
            const chart = document.querySelector('.usage-chart');
            chart.scrollIntoView({ block: 'center' });
            const bars = [...chart.querySelectorAll('.bar')];
            const centre = (bar) => { const b = bar.getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]; };
            const [x1, y1] = centre(bars[2]);
            const [x2, y2] = centre(bars[4]);
            const touch = { bubbles: true, cancelable: true, composed: true, view: window, pointerId: 7, pointerType: 'touch', isPrimary: true, buttons: 1 };
            chart.dispatchEvent(new PointerEvent('pointerdown', { ...touch, clientX: x1, clientY: y1 }));
            chart.dispatchEvent(new PointerEvent('pointermove', { ...touch, clientX: x2, clientY: y2 }));
            return true;
            """)
        let month = try XCTUnwrap(usage.spans.first { $0.id == "month" })
        try await expect("document.querySelector('.usage-detail').textContent", month.bars[4].detail, "a finger dragged to the fifth bar shows the fifth bar")
        try await expect("document.querySelectorAll('.usage-chart .bar.shown').length", 1)
    }

    func testWhileTheMacSleepsTheBoardSaysWhenItWasAddedUp() async throws {
        _ = try await openUsage(asleep: true)
        let first = try await phone.read("document.querySelector('#usageboard p').textContent") as? String ?? ""
        XCTAssertTrue(first.hasPrefix("Your Mac added these up at "), first)
        XCTAssertTrue(first.contains("may be out of date"), first)
    }

    func testUnderTokensTheBiggestModelComesFirst() async throws {
        let usage = try await openUsage()
        try await phone.tap(".usage-switch button", "Tokens")
        let names = try await phone.read("[...document.querySelectorAll('.usage-row .usage-head span:first-child')].map((name) => name.textContent)") as? [String] ?? []
        let week = try XCTUnwrap(usage.spans.first { $0.id == "week" })
        let byTokens = week.models.sorted { $0.tokenCount > $1.tokenCount }.map(\.name)
        XCTAssertEqual(Array(names.prefix(byTokens.count)), byTokens)
    }

    func testAWindowThatHasResetSinceTheMacLastLookedIsLeftOutAndTheAgeKeepsGrowing() async throws {
        _ = try await openUsage()
        try await expect("document.querySelectorAll('.usage-card').length", 3, "every provider still has its card")
        try await expect("document.querySelectorAll('.usage-window').length", 0, "the board was added up a year before this page's clock, so every window has reset since")
        let checked = try await phone.read("document.querySelector('.usage-card .usage-small').textContent") as? String ?? ""
        XCTAssertTrue(checked.hasSuffix("d ago"), checked)
    }
}

@MainActor
private final class Phone: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let pass = "a-paired-phone"
    static let code = "ABCD-EFGH"
    static let size = NSSize(width: 390, height: 844)

    enum Key {
        case returnKey, space, escape

        var characters: String {
            switch self {
            case .returnKey: return "\r"
            case .space: return " "
            case .escape: return "\u{1b}"
            }
        }

        var code: UInt16 {
            switch self {
            case .returnKey: return 36
            case .space: return 49
            case .escape: return 53
            }
        }
    }

    var book: ChannelBook
    var priorities = Priorities()
    var fontFamily: String?
    var patchView: ((PhoneView) -> PhoneView)?
    var usage: PhoneUsage?
    let view: WKWebView
    private(set) var acts: [(ask: PhoneAsk, action: MessagesAction?)] = []
    private(set) var searches: [String] = []
    var refusing = 0
    private(set) var uploads: [(name: String, type: String, body: Data)] = []
    var holdingUploads = false
    var pushAnswer = 204
    private var heldUploads: [(task: WKURLSchemeTask, answer: () -> Void)] = []
    var holdingActs = false
    private var heldActs: [() -> Void] = []
    private(set) var voiceUploads: [(type: String, body: Data, header: String?)] = []
    var voiceStatus = 200
    var voiceJSON: [String: String] = ["text": ""]
    var holdingVoice = false
    private var heldVoice: [(task: WKURLSchemeTask, answer: () -> Void)] = []
    private(set) var stoppedUploads = 0
    private(set) var watched: [String] = []
    private(set) var followed: [URL] = []
    private(set) var popups: [URL] = []
    private(set) var panels = 0
    var picks: [URL] = []
    private let now: Date
    private let panel: NSPanel
    private var streams: [(task: WKURLSchemeTask, key: String)] = []
    private var shown: [ObjectIdentifier: PhoneView] = [:]
    private(set) var lastSent = ""
    private var files: [String: Drop] = [:]

    init(book: ChannelBook, now: Date, paired: Bool) {
        self.book = book
        self.now = now
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let handler = SchemeHandler()
        configuration.setURLSchemeHandler(handler, forURLScheme: "phone")
        if paired {
            configuration.userContentController.addUserScript(WKUserScript(source: "localStorage.setItem('shades.key', '\(Self.pass)')", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        view = WKWebView(frame: NSRect(origin: .zero, size: Self.size), configuration: configuration)
        panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        handler.phone = self
        view.navigationDelegate = self
        view.uiDelegate = self
        panel.sharingType = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        // Outside the repo: WKWebView lays out and runs timers only while its window is ordered in, and calls an occluded page hidden.
        panel.orderFrontRegardless()
        let seeEvenOffScreen = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if view.responds(to: seeEvenOffScreen) { view.perform(seeEvenOffScreen, with: false) }
    }

    func open(_ key: String, hash: String = "") {
        view.evaluateJavaScript("window.stale = true")
        view.load(URLRequest(url: URL(string: "phone://mac/?key=\(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")\(hash)")!))
    }

    var streamsOpen: Int { streams.count }

    func close() {
        for stream in streams { stream.task.didFinish() }
        streams = []
        view.stopLoading()
        panel.close()
    }

    func push() {
        for stream in streams { send(stream.task, key: stream.key) }
    }

    func tap(_ selector: String, _ text: String? = nil, at point: CGPoint? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
        let said = try await run(Self.finger, ["selector": selector, "text": text ?? NSNull(), "point": point.map { [$0.x, $0.y] } ?? NSNull()]) as? String
        XCTAssertEqual(said, "tapped", "tapping \(selector) \(text ?? "")", file: file, line: line)
    }

    func hold(_ selector: String, _ text: String? = nil, until condition: () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let down = try await run(Self.fingerDown, ["selector": selector, "text": text ?? NSNull()]) as? String
        XCTAssertEqual(down, "down", "pressing \(selector) \(text ?? "")", file: file, line: line)
        try await until("holding \(selector)", file: file, line: line, condition)
        try await run("window.__heldTarget && window.__heldTarget.dispatchEvent(new PointerEvent('pointerup', window.__heldTouch)); window.__heldTarget = null;")
    }

    func reach(_ selector: String) async throws -> String {
        try await run(Self.finger.replacingOccurrences(of: "const at =", with: "return 'tapped';\nconst at ="), ["selector": selector, "text": NSNull(), "point": NSNull()]) as? String ?? ""
    }

    func press(_ key: Key, on selector: String, _ text: String? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
        let focused = try await run(Self.find + "if (!node) return 'nothing is ' + selector; node.focus(); return document.activeElement === node ? 'focused' : 'focus is on ' + (document.activeElement && document.activeElement.outerHTML.slice(0, 120));", ["selector": selector, "text": text ?? NSNull()]) as? String
        XCTAssertEqual(focused, "focused", "focusing \(selector) \(text ?? "")", file: file, line: line)
        try await press(key, file: file, line: line)
    }

    func type(_ text: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        for character in text { try await stroke(String(character), file: file, line: line) }
    }

    func press(_ key: Key, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await stroke(key.characters, code: key.code, file: file, line: line)
    }

    private func stroke(_ characters: String, code: UInt16 = 0, file: StaticString, line: UInt) async throws {
        let before = try await run("if (!window.letGo) { window.letGo = 0; addEventListener('keyup', () => { letGo += 1; }, true); } return letGo;") as? Int ?? 0
        try Press.key(characters, keyCode: code, on: view, file: file, line: line)
        try await until("the page has the key", file: file, line: line) { try await run("return letGo;") as? Int ?? 0 > before }
    }

    func read(_ expression: String) async throws -> Any? {
        try await run("return \(expression);")
    }

    @discardableResult
    func run(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
    }

    func until(_ what: String, seconds: Double = 5, file: StaticString = #filePath, line: UInt = #line, _ check: () async throws -> Bool) async throws {
        if await TestSupport.until(seconds: seconds, { (try? await check()) == true }) { return }
        XCTFail("waited for \(what)", file: file, line: line)
        throw CancellationError()
    }

    private static let find = """
        const nodes = [...document.querySelectorAll(selector)].filter((node) => text == null
          || node.textContent.trim() === text || (node.getAttribute('aria-label') || '').split(', ')[0] === text);
        const node = nodes.find((node) => node.getClientRects().length) || nodes[0];

        """

    private static let finger = find + """
        if (!node) return 'nothing is ' + selector + (text == null ? '' : ' saying ' + text);
        let box = node.getBoundingClientRect();
        if (!box.width || !box.height) return 'it takes up no room';
        if (!point && (box.top < 0 || box.bottom > innerHeight)) { node.scrollIntoView({ block: 'center' }); box = node.getBoundingClientRect(); }
        const centre = () => { const b = node.getBoundingClientRect(); return point || [b.left + b.width / 2, b.top + b.height / 2]; };
        let [x, y] = centre();
        let hit = document.elementFromPoint(x, y);
        const reached = () => hit && (hit === node || node.contains(hit));
        if (!point && !reached()) { node.scrollIntoView({ block: 'center' }); [x, y] = centre(); hit = document.elementFromPoint(x, y); }
        if (!reached()) return 'covered by ' + (hit ? hit.outerHTML.slice(0, 160) : 'nothing');
        const at = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, button: 0 };
        const touch = { ...at, pointerId: 1, pointerType: 'touch', isPrimary: true };
        hit.dispatchEvent(new PointerEvent('pointerdown', touch));
        hit.dispatchEvent(new PointerEvent('pointerup', touch));
        // Outside the repo: WebKit puts the keyboard in a field for a real tap, not for a made-up event.
        if (hit.dispatchEvent(new MouseEvent('mousedown', at))) hit.closest('textarea, input:not([type=checkbox], [type=radio], [type=file])')?.focus();
        hit.dispatchEvent(new MouseEvent('mouseup', at));
        hit.dispatchEvent(new MouseEvent('click', at));
        return 'tapped';
        """

    private static let fingerDown = find + """
        if (!node) return 'nothing is ' + selector + (text == null ? '' : ' saying ' + text);
        let box = node.getBoundingClientRect();
        if (!box.width || !box.height) return 'it takes up no room';
        if (box.top < 0 || box.bottom > innerHeight) { node.scrollIntoView({ block: 'center' }); box = node.getBoundingClientRect(); }
        const centre = () => { const b = node.getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]; };
        let [x, y] = centre();
        let hit = document.elementFromPoint(x, y);
        const reached = () => hit && (hit === node || node.contains(hit));
        if (!reached()) { node.scrollIntoView({ block: 'center' }); [x, y] = centre(); hit = document.elementFromPoint(x, y); }
        if (!reached()) return 'covered by ' + (hit ? hit.outerHTML.slice(0, 160) : 'nothing');
        const touch = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, button: 0, pointerId: 1, pointerType: 'touch', isPrimary: true };
        window.__heldTarget = hit;
        window.__heldTouch = touch;
        hit.dispatchEvent(new PointerEvent('pointerdown', touch));
        return 'down';
        """

    fileprivate func start(_ task: WKURLSchemeTask) {
        let request = task.request
        guard let url = request.url else { return answer(task, 400) }
        let path = url.path.isEmpty ? "/" : url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let admitted = request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.pass)"
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/"):
            answer(task, 200, "text/html; charset=utf-8", Data(PhonePage.html.utf8))
        case ("GET", "/app.js"):
            answer(task, 200, "text/javascript; charset=utf-8", Data(PhonePage.script.utf8))
        case ("GET", "/app.css"):
            answer(task, 200, "text/css; charset=utf-8", Data((PhonePage.style + PhonePage.colors + PhonePage.font(fontFamily)).utf8))
        case ("GET", let path) where path.hasPrefix("/cat/"):
            if let drawn = PhoneCat.png(at: path) { answer(task, 200, "image/png", drawn) } else { answer(task, 404) }
        case ("GET", "/hello"):
            answer(task, admitted ? 204 : 401)
        case ("POST", "/push"):
            answer(task, pushAnswer)
        case ("POST", "/pair"):
            let code = (try? JSONSerialization.jsonObject(with: body) as? [String: String])?["code"]
            if code == Self.code { json(task, ["key": Self.pass]) } else { answer(task, 403) }
        case ("GET", "/events"):
            guard admitted else { return answer(task, 401) }
            let key = query.first { $0.name == "key" }?.value ?? PhonePlace.home
            watched.append(key)
            streams.append((task, key))
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!)
            send(task, key: key)
        case ("POST", "/act"):
            guard admitted else { return answer(task, 401) }
            guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: body) else { return answer(task, 400) }
            if ask.act == "unattach" {
                acts.append((ask, nil))
                return answer(task, 204)
            }
            if refusing > 0 {
                refusing -= 1
                return answer(task, 503)
            }
            let done = ask.action(in: book, newTopic: { "topic-1" }, file: { [files] in files[$0] }, now: { self.now })
            acts.append((ask, done?.action))
            guard let done else { return answer(task, 409) }
            let reply = { [weak self] in self?.json(task, done.opens.map { ["open": $0] } ?? [:]) }
            if holdingActs, ask.act == "send" { return heldActs.append { reply() } }
            reply()
        case ("POST", "/search"):
            guard admitted else { return answer(task, 401) }
            let words = (try? JSONSerialization.jsonObject(with: body) as? [String: String])?["words"] ?? ""
            searches.append(words)
            answer(task, 200, "application/json", (try? JSONEncoder().encode(PhoneFound(words, in: book, now: now))) ?? Data())
        case ("POST", "/file"):
            guard admitted else { return answer(task, 401) }
            let name = request.value(forHTTPHeaderField: "X-Name")?.removingPercentEncoding ?? ""
            uploads.append((name, request.value(forHTTPHeaderField: "Content-Type") ?? "", body))
            let id = "file-\(uploads.count)"
            files[id] = .bytes(body, name: name)
            if holdingUploads { return heldUploads.append((task, { [weak self] in self?.json(task, ["id": id]) })) }
            json(task, ["id": id])
        case ("POST", "/voice"):
            guard admitted else { return answer(task, 401) }
            voiceUploads.append((request.value(forHTTPHeaderField: "Content-Type") ?? "", body, request.value(forHTTPHeaderField: "X-Shades")))
            let status = voiceStatus
            let payload = (try? JSONSerialization.data(withJSONObject: voiceJSON)) ?? Data("{}".utf8)
            let reply: () -> Void = { [weak self] in self?.answer(task, status, "application/json", payload) }
            if holdingVoice { return heldVoice.append((task, reply)) }
            reply()
        default:
            answer(task, 404)
        }
    }

    func letActsGo() {
        holdingActs = false
        heldActs.forEach { $0() }
        heldActs = []
    }

    func letUploadsGo() {
        holdingUploads = false
        heldUploads.forEach { $0.answer() }
        heldUploads = []
    }

    func letVoiceGo() {
        holdingVoice = false
        heldVoice.forEach { $0.answer() }
        heldVoice = []
    }

    fileprivate func stop(_ task: WKURLSchemeTask) {
        if heldUploads.contains(where: { $0.task === task }) { stoppedUploads += 1 }
        heldUploads.removeAll { $0.task === task }
        heldVoice.removeAll { $0.task === task }
        streams.removeAll { $0.task === task }
        shown[ObjectIdentifier(task)] = nil
    }

    private func send(_ task: WKURLSchemeTask, key: String) {
        var view = PhoneView(PhonePlace(key, in: book), in: book, now: now, newFrom: book.newFrom, t3: [.mac: "env 1", .server: "srv 1"], priorities: priorities, dashboard: usage)
        if let patchView { view = patchView(view) }
        guard let json = try? JSONEncoder().encode(view.since(shown[ObjectIdentifier(task)])) else { return }
        shown[ObjectIdentifier(task)] = view
        lastSent = String(decoding: json, as: UTF8.self)
        task.didReceive(Data("data: ".utf8) + json + Data("\n\n".utf8))
    }

    private func json(_ task: WKURLSchemeTask, _ value: [String: String]) {
        answer(task, 200, "application/json", (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
    }

    private func answer(_ task: WKURLSchemeTask, _ status: Int, _ type: String = "text/plain", _ body: Data = Data()) {
        guard let url = task.request.url else { return }
        task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type, "Content-Length": "\(body.count)"])!)
        task.didReceive(body)
        task.didFinish()
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.scheme != "phone" else { return decisionHandler(.allow) }
        followed.append(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            popups.append(url)
            followed.append(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        panels += 1
        completionHandler(picks.isEmpty ? nil : picks)
    }
}

// Outside the repo: WKWebViewConfiguration holds its scheme handler strongly.
@MainActor
private final class SchemeHandler: NSObject, WKURLSchemeHandler {
    weak var phone: Phone?

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        phone?.start(task)
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        phone?.stop(task)
    }
}
