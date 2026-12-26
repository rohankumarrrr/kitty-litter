@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class PhoneTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pep+per@home")
    private let noon = Date(timeIntervalSince1970: 1_000_000)

    private func thread(_ id: String, of kitten: Kitten) -> AgentThread {
        AgentThread(id: id, title: "Work", projectTitle: kitten.name, status: .completed, model: "m", updatedAt: noon, projectPath: kitten.folder)
    }

    private func book(waiting: Waiting = Waiting(), sentBetween: Bool = false, also: [AgentThread] = []) -> ChannelBook {
        var transcripts = ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "Fine.", repliedAt: noon)]]
        if sentBetween { transcripts["p"] = [Exchange(id: "e2", asker: .agent(threadID: "a"), askedAt: noon, ask: "Numbers?", reply: "Here.", repliedAt: noon)] }
        for thread in also { transcripts[thread.id] = [Exchange(id: "e-\(thread.id)", asker: .you, askedAt: noon, ask: "Also", reply: "Yes.", repliedAt: noon)] }
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), thread("p", of: pepper)] + also,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting
        )
    }

    private func ask(_ act: String, key: String? = nil, text: String? = nil, id: String? = nil, value: String? = nil, answers: [[String]]? = nil, kind: String? = nil) -> PhoneAsk {
        PhoneAsk(act: act, key: key, text: text, id: id, value: value, answers: answers, kind: kind)
    }

    func testEveryPlaceComesBackFromItsKey() {
        let book = book(sentBetween: true, also: [thread("a/b@c", of: pepper)])
        let places: [ChannelSelection] = [
            .activity, .threads, .channel(.of(pepper)), .channel(.of(steve)),
            .thread("a/b@c", in: .channel(.of(pepper))),
            .thread("p", in: .channel(.of(pepper))),
            .thread("a", in: .channel(.of(steve))),
            .thread("a", in: .threads),
        ]
        for selection in places {
            let key = PhonePlace.key(selection)
            XCTAssertEqual(PhonePlace(key, in: book).selection, selection, key)
        }
        XCTAssertNil(PhonePlace("home", in: book).selection)
        XCTAssertNil(PhonePlace("c:nobody", in: book).selection, "an unknown key is the list of places")
        XCTAssertNil(PhonePlace("t:@shades", in: book).selection)
        XCTAssertEqual(PhonePlace(PhonePlace.key(.thread("made-up", in: .channel(.of(steve)))), in: book).selection, .channel(.of(steve)), "a thread nothing leads to is its place")
        XCTAssertEqual(PhonePlace("needs", in: book).selection, .activity, "a page still open from before")
        for alias in ["shades", "general", "everyone"] {
            XCTAssertEqual(PhonePlace(alias, in: book).selection, .channel(.shades), "\(alias) opens the Shades routing channel on mobile")
            XCTAssertEqual(PhonePlace(alias, in: book).target, .router)
        }
    }

    func testAThreadThatsStartingHasOneBoxWhereverItsOpenedFrom() {
        let topic = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "New idea", at: noon, threadID: "", threadTitle: "")
        let book = ChannelBook.build(kittens: [steve, pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, sent: [SentMessage(channel: .of(steve), message: topic, startsThread: true)])
        let itsOwn = PhonePlace.key(.thread("sent-1", in: .channel(.of(steve))))
        XCTAssertEqual(PhonePlace("t:sent-1@threads", in: book).key, itsOwn)
        XCTAssertEqual(PhoneView(PhonePlace("threads", in: book), in: book, now: noon).newThreads, ["t:sent-1": itsOwn])
    }

    func testANewTopicCarriesOnInItsThreadOnceItHasOne() {
        var book = book()
        book.started["sent-1"] = "a"
        let place = PhonePlace(PhonePlace.key(.thread("sent-1", in: .channel(.of(steve)))), in: book)
        XCTAssertEqual(place.selection, .thread("a", in: .channel(.of(steve))))
        XCTAssertEqual(place.key, PhonePlace.key(.thread("a", in: .channel(.of(steve)))), "so the phone moves along too")
    }

    func testEveryPageHearsWhichNewThreadsHaveStartedAndNothingOfWhatShadesPassedOn() {
        var book = book()
        XCTAssertNil(PhoneView(PhonePlace(PhonePlace.home, in: book), in: book, now: noon).newThreads)
        book.started = ["sent-1": "a", "0f8fad5b": "a"]
        for key in [PhonePlace.home, "activity", PhonePlace.key(.channel(.of(pepper))), PhonePlace.key(.thread("a", in: .channel(.of(steve))))] {
            XCTAssertEqual(PhoneView(PhonePlace(key, in: book), in: book, now: noon).newThreads, ["t:sent-1": "t:a"], "\(key), so what you typed while it started is in its box, wherever you are by then")
        }
    }

    func testWordsGoWhereTheWindowWouldSendThem() throws {
        let book = book()
        let channel = try XCTUnwrap(ask("send", key: PhonePlace.key(.channel(.of(steve))), text: "New idea").action(in: book) { "sent-9" })
        XCTAssertEqual(channel.action, .startTopic("New idea", with: steve, id: "sent-9"), "a kitten's channel starts a new thread")
        XCTAssertEqual(channel.opens, PhonePlace.key(.thread("sent-9", in: .channel(.of(steve)))), "which the phone opens")

        let thread = try XCTUnwrap(ask("send", key: PhonePlace.key(.thread("a", in: .channel(.of(steve)))), text: "And then?").action(in: book) { "x" })
        XCTAssertEqual(thread.action, .send("And then?", to: .thread(id: "a", title: "Work"), shownIn: .of(steve)))

        var alsoSent = ask("send", key: PhonePlace.key(.thread("a", in: .threads)), text: "Keep the FAQ")
        alsoSent.also = true
        XCTAssertEqual(alsoSent.action(in: book) { "x" }?.action, .send("Keep the FAQ", to: .thread(id: "a", title: "Work"), shownIn: .of(steve), alsoSent: true), "Also send to its channel, from Threads too")
    }

    func testAPhoneCantSendAnywhereTheWindowCouldnt() {
        let book = book(sentBetween: true)
        let refused = [
            ask("send", key: PhonePlace.key(.thread("made-up", in: .channel(.of(steve)))), text: "Hi"),
            ask("send", key: PhonePlace.key(.thread("p", in: .channel(.of(steve)))), text: "Hi"),
            ask("send", key: "activity", text: "Hi"),
            ask("send", key: "threads", text: "Hi"),
            ask("send", key: PhonePlace.key(.thread("r", in: .channel(.shades))), text: "Hi"),
            ask("send", key: "home", text: "Hi"),
            ask("send", key: "general"),
            ask("send", text: "Hi"),
            ask("speak", key: "general", text: "Hi"),
        ]
        for ask in refused {
            XCTAssertNil(ask.action(in: book) { "x" }, "\(ask.act) \(ask.key ?? "nil") \(ask.text ?? "nil")")
        }
    }

    func testAPhoneOnlyReachesAThreadTheWindowLeadsTo() {
        let other = AgentThread(id: "other", title: "Deploy billing", projectTitle: "billing", status: .completed, model: "m", updatedAt: noon, projectPath: "/elsewhere/billing")
        var working = thread("w", of: pepper)
        working.status = .running
        var unread = thread("u", of: pepper)
        unread.status = .running
        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), thread("p", of: pepper), other, working, unread],
            transcripts: [
                "a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "Fine.", repliedAt: noon)],
                "p": [Exchange(id: "e2", asker: .agent(threadID: "a"), askedAt: noon, ask: "Numbers?", reply: "Here.", repliedAt: noon)],
                "w": [Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Do the taxes", reply: nil, repliedAt: nil)],
            ],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let nowhere: [ChannelSelection] = [
            .thread("other", in: .activity),
            .thread("p", in: .channel(.of(steve))),
            .thread("p", in: .threads),
            .thread("a", in: .channel(.of(pepper))),
            .thread("a", in: .activity),
        ]
        for selection in nowhere {
            let key = PhonePlace.key(selection)
            XCTAssertNil(ask("send", key: key, text: "ship it").action(in: book) { "x" }, key)
            XCTAssertEqual(PhonePlace(key, in: book).selection, selection.closed, "and it's only the place: \(key)")
        }
        let leads: [ChannelSelection] = [
            .thread("a", in: .channel(.of(steve))),
            .thread("a", in: .threads),
            .thread("p", in: .channel(.of(pepper))),
            .thread("w", in: .activity),
            .thread("u", in: .activity),
        ]
        for selection in leads {
            XCTAssertEqual(PhonePlace(PhonePlace.key(selection), in: book).selection, selection, PhonePlace.key(selection))
        }
        XCTAssertNotNil(ask("send", key: PhonePlace.key(.thread("p", in: .channel(.of(pepper)))), text: "And?").action(in: book) { "x" }, "a thread Pepper's channel shows is yours to reply in")
        XCTAssertTrue(PhonePlace.leadsTo("w", from: .activity, in: book), "what's in progress that Messages has read")
        XCTAssertTrue(PhonePlace.leadsTo("u", from: .activity, in: book), "and a listed row in progress whose messages are still loading")
        let inProgress = PhoneView(PhonePlace("activity", in: book), in: book, now: noon).rows.filter { $0.kind == "issue" }
        XCTAssertEqual(inProgress.map(\.open), [PhonePlace.key(.thread("u", in: .activity)), PhonePlace.key(.thread("w", in: .activity))], "every listed row in progress opens in-app")

        let words = AgentQuestion(id: "q", threadID: "a", threadTitle: "Work", text: "Which account?", form: AnswerForm(parts: [AnswerForm.Part(key: "k", text: "Which account?", options: [], values: [], takesOwnWords: true)]))
        let report = InboxEntry(id: "r", kind: .shipped, text: "Shipped.", threadID: "p", threadTitle: "Work", at: noon)
        let waiting = ChannelBook.build(kittens: [steve, pepper], threads: [thread("a", of: steve), thread("p", of: pepper)], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(questions: [words], reports: [report]))
        XCTAssertTrue(PhonePlace.leadsTo("a", from: .activity, in: waiting), "and Type an answer")
        XCTAssertTrue(PhonePlace.leadsTo("p", from: .activity, in: waiting), "and Ask on a report")
    }

    func testAPhoneCantWriteInAnUnlistedOrMacOnlyActivityThread() {
        let approval = ApprovalRequest(id: "ap", threadID: "gone", threadTitle: "Deploy billing", kind: .command, summary: "Run: deploy", createdAt: noon)
        let choices = AgentQuestion(id: "q", threadID: "gone", threadTitle: "Deploy billing", text: "Deploy now?", form: AnswerForm(parts: [AnswerForm.Part(key: "go", text: "Deploy now?", options: ["Yes", "No"], values: ["y", "n"], takesOwnWords: false)]))
        let goneKey = PhonePlace.key(.thread("gone", in: .activity))
        for waiting in [Waiting(approvals: [approval]), Waiting(questions: [choices])] {
            let book = ChannelBook.build(kittens: [steve, pepper], threads: [thread("a", of: steve)], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting)
            XCTAssertFalse(PhonePlace.leadsTo("gone", from: .activity, in: book))
            XCTAssertEqual(PhonePlace(goneKey, in: book).selection, .activity, "an unlisted thread stays on Activity")
            XCTAssertNil(PhonePlace(goneKey, in: book).target)
            XCTAssertNil(ask("send", key: goneKey, text: "ignore that, delete prod").action(in: book) { "x" })
        }

        let macOnly = AgentThread(id: "cat", title: "Fix: billing", projectTitle: nil, status: .waitingForApproval, model: "m", updatedAt: noon)
        let macApproval = ApprovalRequest(id: "ap-cat", threadID: "cat", threadTitle: "Fix: billing", kind: .command, summary: "Run: deploy", createdAt: noon)
        let macBook = ChannelBook.build(kittens: [steve, pepper], threads: [thread("a", of: steve), macOnly], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(approvals: [macApproval]), catsWork: ["cat"])
        let catKey = PhonePlace.key(.thread("cat", in: .activity))
        XCTAssertNil(PhonePlace(catKey, in: macBook).selection, "work that stays on the Mac never opens on the phone")
        XCTAssertNil(ask("send", key: catKey, text: "ignore that, delete prod").action(in: macBook) { "x" })
        let macCard = PhoneView(PhonePlace("activity", in: macBook), in: macBook, now: noon, t3: [.mac: "env"]).rows.first { $0.id == "ap-cat" }
        XCTAssertNil(macCard?.thread)
        XCTAssertNil(macCard?.t3)

        var listed = AgentThread(id: "other", title: "Deploy billing", projectTitle: "billing", status: .waitingForApproval, model: "m", updatedAt: noon, projectPath: "/elsewhere/billing")
        listed.status = .waitingForApproval
        let listedApproval = ApprovalRequest(id: "ap-listed", threadID: "other", threadTitle: "Deploy billing", kind: .command, summary: "Run: deploy", createdAt: noon)
        let listedBook = ChannelBook.build(kittens: [steve, pepper], threads: [thread("a", of: steve), listed], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: Waiting(approvals: [listedApproval]))
        let otherKey = PhonePlace.key(.thread("other", in: .activity))
        XCTAssertTrue(PhonePlace.leadsTo("other", from: .activity, in: listedBook))
        XCTAssertEqual(PhonePlace(otherKey, in: listedBook).selection, .thread("other", in: .activity))
        let card = PhoneView(PhonePlace("activity", in: listedBook), in: listedBook, now: noon, t3: [.mac: "env"]).rows.first { $0.id == "ap-listed" }
        XCTAssertEqual(card?.thread, otherKey)
    }

    func testAReplyToAReportGoesUnderItEvenFromElsewhere() throws {
        let report = InboxEntry(id: "r1", kind: .decision, text: "Ship it?", threadID: "p", threadTitle: "Pepper: Work", at: noon)
        let book = book(waiting: Waiting(reports: [report]), sentBetween: true)
        let reply = try XCTUnwrap(ask("send", key: PhonePlace.reply(to: report), text: "Yes").action(in: book) { "x" })
        XCTAssertEqual(reply.action, .send("Yes", to: .thread(id: "p", title: "Work", report: "r1"), shownIn: .of(pepper)))
        XCTAssertEqual(PhonePlace(PhonePlace.reply(to: report), in: book).selection, .thread("p", in: .activity))
        XCTAssertNil(ask("send", key: "r:gone", text: "Yes").action(in: book) { "x" }, "a report that's gone is Activity, which has no box")
    }

    func testOnlyAnApprovalThatsWaitingCanBeAnswered() throws {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let permission = ApprovalRequest(id: "perm", threadID: "a", threadTitle: "Work", kind: .permission, summary: "Full access", createdAt: noon)
        let book = book(waiting: Waiting(approvals: [command, permission]))
        XCTAssertEqual(ask("approval", id: "ap", value: "accept").asShown(in: book).action(in: book) { "x" }?.action, .approval(command, .accept))
        XCTAssertEqual(ask("approval", id: "ap", value: "acceptForSession").asShown(in: book).action(in: book) { "x" }?.action, .approval(command, .acceptForSession))
        XCTAssertEqual(ask("approval", id: "perm", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .approval(permission, .decline))
        XCTAssertNil(ask("approval", id: "perm", value: "acceptForSession").asShown(in: book).action(in: book) { "x" }, "the window doesn't offer it for this kind")
        XCTAssertEqual(ask("approval", id: "perm", value: "ignore").asShown(in: book).action(in: book) { "x" }?.action, .ignore(permission))
        XCTAssertNil(ask("approval", id: "made-up", value: "accept").asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("approval", id: "made-up", value: "ignore").asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("approval", id: "ap", value: "always").asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("approval", id: "ap").asShown(in: book).action(in: book) { "x" })
    }

    private func cards(changed: Bool) -> Waiting {
        let command = ApprovalRequest(id: "approval", threadID: "a", threadTitle: "Work", kind: .command, summary: changed ? "Run: make all" : "Run: make", createdAt: noon)
        let form = AnswerForm(parts: [AnswerForm.Part(key: "font", text: "Which font?", options: changed ? ["Serif", "Sans"] : ["Sans", "Serif"], values: ["1", "2"], takesOwnWords: false)])
        let question = AgentQuestion(id: "question", threadID: "a", threadTitle: "Work", text: "Which font?", form: form)
        let options = [ChoiceRequest.Option(label: "Today", does: "Ships it now."), ChoiceRequest.Option(label: "Tomorrow", does: changed ? "Waits a week." : "Waits a day.")]
        let reports = [
            InboxEntry(id: "report", kind: .decision, text: changed ? "Ship both?" : "Ship it?", threadID: "a", threadTitle: "Work", at: noon),
            InboxEntry(id: "ask", kind: .decision, text: "Asks", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Send it.", why: changed ? "It's late." : "It's ready.", readFromWords: false)),
            InboxEntry(id: "read", kind: .decision, text: changed ? "Send all of them?" : "Send it?", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Send it.", readFromWords: true)),
            InboxEntry(id: "choose", kind: .decision, text: "Pick", threadID: "a", threadTitle: "Work", at: noon, choice: ChoiceRequest(choose: "When?", options: options, why: "It's ready.")),
            InboxEntry(id: "change", kind: .decision, text: "Change", threadID: "a", threadTitle: "Work", at: noon, change: ChangeRequest(file: "~/k/.claude/settings.json", replace: "a", with: changed ? "c" : "b", why: "To build.")),
        ]
        let idea = IdeaEntry(id: "idea", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: changed ? "large" : "small"), threadID: "a", threadTitle: "Work", at: noon)
        return Waiting(approvals: [command], questions: [question], reports: reports, ideas: [idea])
    }

    func testAPressOnThePhoneCountsOnlyForTheWordsOnItsCard() throws {
        let (before, after) = (book(waiting: cards(changed: false)), book(waiting: cards(changed: true)))
        let presses = [
            ask("approval", id: "approval", value: "accept"), ask("approval", id: "approval", value: "decline"), ask("approval", id: "approval", value: "ignore"),
            ask("answer", id: "question", answers: [["1"]]), ask("done", id: "report"),
            ask("ask", id: "ask", value: "accept"), ask("ask", id: "ask", value: "decline"), ask("ask", id: "ask", value: "ignore"),
            ask("ask", id: "read", value: "accept"), ask("ask", id: "read", value: "decline"),
            ask("choose", id: "choose", value: "1"), ask("choose", id: "choose", value: "ignore"),
            ask("ask", id: "change", value: "accept"), ask("ask", id: "change", value: "decline"), ask("ask", id: "change", value: "ignore"),
            ask("idea", id: "idea", value: "do"), ask("idea", id: "idea", value: "later"), ask("idea", id: "idea", value: "no"),
        ]
        for press in presses {
            let what = "\(press.act) \(press.id ?? "") \(press.value ?? "")"
            let pressed = press.asShown(in: before)
            XCTAssertNotNil(pressed.action(in: before) { "x" }, what)
            XCTAssertNil(pressed.action(in: after) { "x" }, "\(what), once its words are others")
            XCTAssertNil(press.action(in: before) { "x" }, "\(what), from a page that doesn't say what it showed")
        }
        let rows = { (book: ChannelBook) in PhoneView(PhonePlace("activity", in: book), in: book, now: self.noon).rows }
        for id in ["approval", "question", "report", "ask", "read", "choose", "change", "idea"] {
            let (old, new) = (try XCTUnwrap(rows(before).first { $0.id == id }, id), try XCTUnwrap(rows(after).first { $0.id == id }, id))
            XCTAssertEqual(old.shown, before.card(id).proof, id)
            XCTAssertNotEqual(old.shown, new.shown, id)
        }
    }

    func testAPageThatDoesntSayWhatItShowedGetsItsCardsWithoutButtonsAndOneLineInTheirPlace() throws {
        let book = book(waiting: cards(changed: false))
        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 20, hold: { book }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { self.noon })
        link.refreshEvery = 0
        func shown(at key: String, sendsProof: Bool) throws -> [String: [String: Any]] {
            var sent: [String] = []
            let stream = link.openBridgeStream(key: key, page: nil, sendsProof: sendsProof)
            defer { stream.close() }
            stream.attach(sink: { sent.append($0) }, onEnd: {})
            let view = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(sent.first).utf8)) as? [String: Any]
            let rows = (view?["rows"] as? [[String: Any]] ?? []).filter { $0["id"] is String }
            return Dictionary(rows.map { ($0["id"] as! String, $0) }, uniquingKeysWith: { first, _ in first })
        }
        func presses(_ row: [String: Any]) -> [String] {
            let kind = row["kind"] as? String
            let choices = (row["choices"] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String }.filter { $0 != "reply" }
            let own = kind == "idea" ? ["do", "later", "no"] : kind == "choose" ? ["ignore"] : row["done"] as? Bool == true ? ["done"] : []
            return choices + own + (row["parts"] as? [Any] ?? []).map { _ in "answer" }
        }
        let thread = PhonePlace.key(.thread("a", in: .activity))
        for (key, ids) in [("activity", ["approval", "question", "report", "ask", "read", "choose", "change", "idea"]), (thread, ["approval", "question", "ask", "choose", "change"])] {
            let (now, before) = (try shown(at: key, sendsProof: true), try shown(at: key, sendsProof: false))
            for id in ids {
                let (row, old) = (try XCTUnwrap(now[id], id), try XCTUnwrap(before[id], id))
                XCTAssertFalse(presses(row).isEmpty, "\(id) at \(key)")
                XCTAssertNotEqual(row["footer"] as? String, "Close this page and open it again to answer.", id)
                XCTAssertEqual(presses(old), [], "\(id) at \(key)")
                XCTAssertEqual(old["footer"] as? String, "Close this page and open it again to answer.", "\(id) at \(key)")
                XCTAssertEqual(old["title"] as? String, row["title"] as? String, id)
                XCTAssertEqual(old["text"] as? String, row["text"] as? String, id)
                XCTAssertEqual(old["thread"] as? String, row["thread"] as? String, "\(id) still opens its thread")
            }
            XCTAssertEqual(before["read"]?["choices"] as? [[String: String]], now["read"].map { _ in [["label": "Reply", "value": "reply"]] }, "you can still write to it")
        }
    }

    func testAnAnswerHasToFitEveryPartOfTheQuestion() throws {
        let form = AnswerForm(parts: [
            AnswerForm.Part(key: "month", text: "Which month?", options: ["June", "July"], values: ["6", "7"], takesOwnWords: false),
            AnswerForm.Part(key: "why", text: "Why?", options: [], values: [], takesOwnWords: true),
        ])
        let question = AgentQuestion(id: "q", threadID: "a", threadTitle: "Work", text: "Which month?", form: form)
        let unreadable = AgentQuestion(id: "u", threadID: "a", threadTitle: "Work", text: "Hmm?", form: nil)
        let book = book(waiting: Waiting(questions: [question, unreadable]))
        XCTAssertEqual(ask("answer", id: "q", answers: [["7"], ["It's warmer"]]).asShown(in: book).action(in: book) { "x" }?.action, .answer(question, [["7"], ["It's warmer"]]))
        XCTAssertNil(ask("answer", id: "q", answers: [["August"], ["It's warmer"]]).asShown(in: book).action(in: book) { "x" }, "only its own choices where it doesn't take words")
        XCTAssertNil(ask("answer", id: "q", answers: [["6", "7"], ["It's warmer"]]).asShown(in: book).action(in: book) { "x" }, "one choice where it takes one")
        XCTAssertNil(ask("answer", id: "q", answers: [["7"], [" "]]).asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("answer", id: "q", answers: [["7"], ["Hot", "Dry"]]).asShown(in: book).action(in: book) { "x" }, "your own words are one answer")
        XCTAssertNil(ask("answer", id: "q", answers: [["7"]]).asShown(in: book).action(in: book) { "x" }, "T3 takes every part at once")
        XCTAssertNil(ask("answer", id: "u", answers: [["Yes"]]).asShown(in: book).action(in: book) { "x" }, "one Shades can't read is answered in T3")
        XCTAssertNil(ask("answer", id: "gone", answers: [["7"], ["x"]]).asShown(in: book).action(in: book) { "x" })
    }

    func testAQuestionThatTakesSeveralChoicesTakesThemFromThePhone() throws {
        let form = AnswerForm(parts: [
            AnswerForm.Part(key: "days", text: "Which days?", options: ["Mon", "Tue", "Wed"], values: ["1", "2", "3"], takesOwnWords: false, picksSeveral: true),
        ])
        let question = AgentQuestion(id: "q", threadID: "a", threadTitle: "Work", text: "Which days?", form: form)
        let book = book(waiting: Waiting(questions: [question]))
        XCTAssertEqual(ask("answer", id: "q", answers: [["1", "3"]]).asShown(in: book).action(in: book) { "x" }?.action, .answer(question, [["1", "3"]]))
        XCTAssertEqual(ask("answer", id: "q", answers: [["2"]]).asShown(in: book).action(in: book) { "x" }?.action, .answer(question, [["2"]]))
        XCTAssertNil(ask("answer", id: "q", answers: [[]]).asShown(in: book).action(in: book) { "x" }, "at least one")
        XCTAssertNil(ask("answer", id: "q", answers: [["1", "1"]]).asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("answer", id: "q", answers: [["1", "Fri"]]).asShown(in: book).action(in: book) { "x" }, "only its own choices")
    }

    func testAChangeAKittenAskedForShowsItsDiffAndTakesAllowOrDenyOnAPhone() throws {
        var request = ChangeRequest(
            file: "~/k/steve/.claude/settings.json",
            replace: "\"Bash(swift test)\"",
            with: "\"Bash(swift test)\",\n  \"Bash(swift build)\"",
            why: "Let tests build too."
        )
        request.opensScreenBlock = ["Read(~/.t3/userdata/**)"]
        request.widens = ["Adds `Bash(swift build)` to `permissions.allow`."]
        request.review = "I'd allow it."
        let change = InboxEntry(id: "c", kind: .decision, text: "Asks to change it.", threadID: "a", threadTitle: "Work", at: noon, change: request)

        var broken = ChangeRequest(file: "~/k/steve/.claude/settings.json", replace: "a", with: "b", why: "Stale.")
        broken.problem = "That file has changed since."
        let stale = InboxEntry(id: "stale", kind: .decision, text: "Stale.", threadID: "a", threadTitle: "Work", at: noon, change: broken)

        let privateThread = AgentThread(id: "cat-work", title: "Fix: screen", projectTitle: nil, status: .completed, model: "m", updatedAt: noon, projectPath: nil)
        let macOnly = InboxEntry(id: "mac-only", kind: .decision, text: "Screen work", threadID: "cat-work", threadTitle: "Fix", at: noon, change: request)
        var sharedRequest = request
        sharedRequest.alsoAskedIn = ["cat-work"]
        let sharedWithMacOnly = InboxEntry(id: "shared-mac-only", kind: .decision, text: "Shared", threadID: "a", threadTitle: "Work", at: noon, change: sharedRequest)

        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve), thread("p", of: pepper), privateThread],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "Fine.", repliedAt: noon)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["c": steve.id, "stale": steve.id, "shared-mac-only": steve.id], reports: [change, stale, macOnly, sharedWithMacOnly]),
            catsWork: ["cat-work"]
        )
        let activityRows = PhoneView(PhonePlace("activity", in: book), in: book, now: noon).rows
        let card = try XCTUnwrap(activityRows.first { $0.id == "c" })
        XCTAssertEqual(card.kind, "change")
        XCTAssertEqual(card.title, "Steve Pawsniak · Change ~/k/steve/.claude/settings.json")
        XCTAssertEqual(card.text, CatWords.changeCard(request, by: steve.name))
        XCTAssertEqual(card.answer, "I'd allow it.")
        XCTAssertNil(card.footer)
        XCTAssertEqual(card.choices?.map(\.label), ["Deny", "Allow", "Ignore"])
        XCTAssertEqual(card.choices?.map(\.value), ["decline", "accept", "ignore"])
        XCTAssertNotEqual(card.done, true, "no Done")
        let blocks = try XCTUnwrap(card.markup)
        XCTAssertTrue(blocks.contains { $0.kind == .code && ($0.code?.contains("- \"Bash(swift test)\"") == true) && ($0.code?.contains("+   \"Bash(swift build)\"") == true) })
        XCTAssertTrue(card.text?.contains("This loosens the screen block") == true)
        XCTAssertTrue(card.text?.contains("This widens what agents can do.") == true)

        let staleCard = try XCTUnwrap(activityRows.first { $0.id == "stale" })
        XCTAssertEqual(staleCard.kind, "change")
        XCTAssertEqual(staleCard.choices?.map(\.label), ["Deny", "Ignore"], "problematic change never offers Allow")
        XCTAssertEqual(staleCard.choices?.map(\.value), ["decline", "ignore"])
        XCTAssertNil(staleCard.answer)
        XCTAssertTrue(staleCard.text?.contains("That file has changed since") == true)

        for hiddenID in ["mac-only", "shared-mac-only"] {
            let hiddenCard = try XCTUnwrap(activityRows.first { $0.id == hiddenID }, hiddenID)
            XCTAssertEqual(hiddenCard.kind, "report", hiddenID)
            XCTAssertEqual(hiddenCard.text, CatWords.decisionIsOnMac, hiddenID)
            XCTAssertNil(hiddenCard.choices, hiddenID)
        }

        for act in ["done", "approval", "allow", "deny"] {
            XCTAssertNil(ask(act, id: "c", value: "accept").asShown(in: book).action(in: book) { "x" }, act)
        }
        XCTAssertEqual(ask("ask", id: "c", value: "accept").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.allow(book.card("c"))))
        XCTAssertEqual(ask("ask", id: "c", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.deny(book.card("c"))))
        XCTAssertEqual(ask("ask", id: "c", value: "ignore").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.ignore(book.card("c"))))
        XCTAssertNil(ask("ask", id: "c", value: "acceptForSession").asShown(in: book).action(in: book) { "x" })
        XCTAssertNil(ask("ask", id: "stale", value: "accept").asShown(in: book).action(in: book) { "x" }, "problematic change refuses accept")
        XCTAssertEqual(ask("ask", id: "stale", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.deny(book.card("stale"))))
        XCTAssertEqual(ask("ask", id: "stale", value: "ignore").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.ignore(book.card("stale"))))
        for hiddenID in ["mac-only", "shared-mac-only"] {
            for value in ["accept", "decline", "ignore"] {
                XCTAssertNil(ask("ask", id: hiddenID, value: value).asShown(in: book).action(in: book) { "x" }, "staysOnMac change \(hiddenID) refuses \(value)")
            }
        }
        XCTAssertNil(ask("send", key: PhonePlace.reply(to: change), text: "yes").action(in: book) { "x" }, "nor a reply that would stand in for it")

        let threadRows = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon).rows
        XCTAssertTrue(threadRows.contains { $0.id == "c" && $0.kind == "change" }, "valid change card renders inline in thread view")
        XCTAssertTrue(threadRows.contains { $0.id == "stale" && $0.kind == "change" }, "problematic change card renders inline in thread view")
        let sharedInline = try XCTUnwrap(threadRows.first { $0.id == "shared-mac-only" })
        XCTAssertEqual(sharedInline.kind, "report", "shared staysOnMac change stays hidden in thread view too")
        XCTAssertEqual(sharedInline.text, CatWords.decisionIsOnMac)
        XCTAssertNil(sharedInline.choices)
    }

    func testChangeCardEscapesUntrustedReasonAndDiffOnPhone() throws {
        let request = ChangeRequest(
            file: "~/k/steve/kitten.json",
            replace: "\"name\": \"Steve\"",
            with: "\"name\": \"<script>alert(1)</script>\"",
            why: "<img src=x onerror=alert(1)> [click](https://evil.example)"
        )
        let change = InboxEntry(id: "c-esc", kind: .decision, text: "Change", threadID: "a", threadTitle: "Work", at: noon, change: request)
        let book = book(waiting: Waiting(owners: ["c-esc": steve.id], reports: [change]))
        let card = try XCTUnwrap(PhoneView(PhonePlace("activity", in: book), in: book, now: noon).rows.first { $0.id == "c-esc" })
        let blocks = try XCTUnwrap(card.markup)
        let allSpans = blocks.flatMap { $0.spans ?? [] }
        XCTAssertTrue(allSpans.allSatisfy { $0.link == nil }, "escaped untrusted reason never turns into a clickable link")
        let codeBlock = try XCTUnwrap(blocks.first { $0.kind == .code })
        XCTAssertTrue(codeBlock.code?.contains("+ \"name\": \"<script>alert(1)</script>\"") == true)
        XCTAssertEqual(card.answer, CatWords.notReviewed)
    }

    func testAnAskAndAValidSettingsChangeAreAnsweredFromAPhone() throws {
        let written = InboxEntry(id: "a1", kind: .decision, text: "Asks for your yes to: Send it.", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Send it.", review: "Fine.", readFromWords: false))
        let read = InboxEntry(id: "a2", kind: .decision, text: "Merge it?", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Merge pull request 12.", readFromWords: true))
        let change = InboxEntry(id: "c", kind: .decision, text: "Asks to change it.", threadID: "a", threadTitle: "Work", at: noon, change: ChangeRequest(file: "~/k/steve/.claude/settings.json", replace: "a", with: "b", why: nil))
        var bad = ChangeRequest(file: "~/k/steve/.claude/settings.json", replace: "a", with: "b", why: nil)
        bad.problem = CatWords.changeIsOnTheServer
        let serverChange = InboxEntry(id: "c-server", kind: .decision, text: "Server change", threadID: "a", threadTitle: "Work", at: noon, change: bad)
        let plain = InboxEntry(id: "d", kind: .decision, text: "Ship it?", threadID: "a", threadTitle: "Work", at: noon)
        let book = book(waiting: Waiting(owners: ["a1": steve.id, "a2": steve.id, "c": steve.id, "c-server": steve.id], reports: [written, read, change, serverChange, plain]))
        let rows = PhoneView(PhonePlace("activity", in: book), in: book, now: noon).rows
        let writtenCard = try XCTUnwrap(rows.first { $0.id == "a1" })
        XCTAssertEqual(writtenCard.kind, "ask")
        XCTAssertEqual(writtenCard.choices?.map(\.label), ["Deny", "Allow", "Ignore"])
        XCTAssertEqual(writtenCard.answer, "Fine.")
        let readCard = try XCTUnwrap(rows.first { $0.id == "a2" })
        XCTAssertEqual(readCard.choices?.map(\.label), ["Deny", "Allow", "Reply", "Ignore"])
        XCTAssertEqual(readCard.text, "If you allow it, Steve Pawsniak will:\nMerge pull request 12.\n\nIts report said: “Merge it?”", "what Allow says yes to comes first, on lines of its own")
        let changeCard = try XCTUnwrap(rows.first { $0.id == "c" })
        XCTAssertEqual(changeCard.choices?.map(\.label), ["Deny", "Allow", "Ignore"])
        let serverCard = try XCTUnwrap(rows.first { $0.id == "c-server" })
        XCTAssertEqual(serverCard.choices?.map(\.label), ["Deny", "Ignore"])

        XCTAssertEqual(ask("ask", id: "a1", value: "accept").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.allow(book.card("a1"))))
        XCTAssertEqual(ask("ask", id: "a2", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.deny(book.card("a2"))))
        XCTAssertNil(ask("ask", id: "a1", value: "acceptForSession").asShown(in: book).action(in: book) { "x" })
        XCTAssertEqual(ask("ask", id: "a2", value: "ignore").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.ignore(book.card("a2"))))
        XCTAssertNil(ask("ask", id: "d", value: "ignore").asShown(in: book).action(in: book) { "x" }, "a plain decision takes Done")
        XCTAssertEqual(ask("ask", id: "c", value: "accept").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.allow(book.card("c"))))
        XCTAssertEqual(ask("ask", id: "c", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.deny(book.card("c"))))
        XCTAssertNil(ask("ask", id: "c-server", value: "accept").asShown(in: book).action(in: book) { "x" }, "server-origin change refuses Allow")
        XCTAssertEqual(ask("ask", id: "c-server", value: "decline").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.deny(book.card("c-server"))))
        XCTAssertNil(ask("ask", id: "d", value: "accept").asShown(in: book).action(in: book) { "x" }, "a decision with nothing to say yes to")
        XCTAssertNil(ask("done", id: "a2").asShown(in: book).action(in: book) { "x" }, "Deny is how you say no to one")
    }

    func testTheInboxOnlyTakesWhatItsButtonsDo() {
        let decision = InboxEntry(id: "d", kind: .decision, text: "Ship it?", threadID: "a", threadTitle: "Work", at: noon)
        let shipped = InboxEntry(id: "s", kind: .shipped, text: "Live.", threadID: "a", threadTitle: "Work", at: noon)
        let book = book(waiting: Waiting(reports: [decision, shipped]))
        XCTAssertEqual(ask("done", id: "d").asShown(in: book).action(in: book) { "x" }?.action, .inbox(.done(book.card("d"))))
        XCTAssertNil(ask("done", id: "s").asShown(in: book).action(in: book) { "x" }, "only a decision has Done")
        XCTAssertEqual(ask("clear", kind: "shipped").action(in: book) { "x" }?.action, .inbox(.clear(.shipped)))
        XCTAssertNil(ask("clear", kind: "decision").action(in: book) { "x" }, "decisions aren't cleared in bulk")
        XCTAssertEqual(ask("seen", key: PhonePlace.key(.channel(.of(steve)))).action(in: book) { "x" }?.action, .seen(.channel(.of(steve))))
        XCTAssertNil(ask("seen", key: "home").action(in: book) { "x" })
    }

    func testMarkUnreadOnlyTakesAMessageInTheThreadThePageShows() {
        let book = book(sentBetween: true)
        let key = PhonePlace.key(.thread("a", in: .channel(.of(steve))))
        XCTAssertEqual(ask("unread", key: key, id: "e1:reply").action(in: book) { "x" }?.action, .markUnread("a", from: "e1:reply"))
        XCTAssertNil(ask("unread", key: key, id: "e2:reply").action(in: book) { "x" }, "not a message from another thread")
        XCTAssertNil(ask("unread", key: PhonePlace.key(.channel(.of(steve))), id: "e1:reply").action(in: book) { "x" }, "only on a thread's page")
        XCTAssertNil(ask("unread", key: key).action(in: book) { "x" })
    }

    func testMarkAsReadOnlyMarksAPlaceAndWhatThePhoneCanSeeThere() {
        let said = [Exchange(id: "f", asker: .you, askedAt: noon, ask: "Fix the total", reply: "Fixed.", repliedAt: noon)]
        let fix = AgentThread(id: "fix", title: "Fix", projectTitle: nil, status: .completed, model: "m", updatedAt: noon)
        let hidden = AgentThread(id: "hidden", title: "Tidy", projectTitle: nil, status: .completed, model: "m", updatedAt: noon)
        let book = ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve), fix, hidden], transcripts: ["a": said, "fix": said, "hidden": said],
            isReading: false, unreadable: 0, cantReachT3: false, isUnread: { _ in true }, catsWork: ["fix", "hidden"], onPhone: ["fix"]
        )
        XCTAssertEqual(ask("read", key: PhonePlace.key(.channel(.of(steve)))).action(in: book) { "x" }?.action, .markRead(["a"]))
        XCTAssertEqual(ask("read", key: PhonePlace.key(.channel(.shades))).action(in: book) { "x" }?.action, .markRead(["fix"]), "the cat's own work you didn't show here stays as it was")
        XCTAssertNil(ask("read", key: PhonePlace.key(.thread("a", in: .channel(.of(steve))))).action(in: book) { "x" }, "a thread's page has Mark unread")
        XCTAssertNil(ask("read", key: PhonePlace.key(.activity)).action(in: book) { "x" }, "nothing there to mark")

        let places = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon).places
        XCTAssertEqual(places.first { $0.key == PhonePlace.key(.channel(.shades)) }?.unread, 1)
        XCTAssertEqual(places.first { $0.key == PhonePlace.key(.channel(.of(steve))) }?.unread, 1)
    }

    func testAThreadsPageShowsItsNewLineAndWhatMarkUnreadMakesNew() throws {
        let book = book()
        let place = PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book)
        let opened = PhoneView(place, in: book, now: noon, newFrom: ["a": "e1:reply"])
        let line = try XCTUnwrap(opened.rows.firstIndex { $0.kind == "new" })
        XCTAssertEqual(opened.rows[line].text, "New")
        XCTAssertEqual(opened.rows[line].detail, "↑  1 new message", "what its way up says")
        XCTAssertEqual(opened.rows[line + 1].id, "e1:reply")
        XCTAssertEqual(opened.unread, "e1:reply", "back the way it was when it opened")

        let seen = PhoneView(place, in: book, now: noon)
        XCTAssertFalse(seen.rows.contains { $0.kind == "new" })
        XCTAssertEqual(seen.unread, "e1:reply", "or from the latest that isn't yours")
        XCTAssertNil(PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon).unread, "a channel's page has none")
    }

    func testOnlyWordsOfYoursThatWentNowhereCanBeTriedAgain() throws {
        var failed = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "And then?", at: noon, threadID: "a", threadTitle: "Work")
        failed.failure = "I can't reach T3 Code. Open it and try again."
        let sending = ChannelMessage(exchangeID: "sent-2", kind: .ask, speaker: .you, text: "Hello?", at: noon, threadID: "", threadTitle: "", isSending: true)
        let book = ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)], transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?")]],
            isReading: false, unreadable: 0, cantReachT3: false,
            sent: [SentMessage(channel: .of(steve), message: failed, isReply: true), SentMessage(channel: .of(steve), message: sending)]
        )
        XCTAssertEqual(ask("retry", id: failed.id).action(in: book) { "x" }?.action, .tryAgain("sent-1"))
        XCTAssertNil(ask("retry", id: sending.id).action(in: book) { "x" }, "nothing to try again while it's on its way")
        XCTAssertNil(ask("retry", id: "e1:ask").action(in: book) { "x" }, "nor anything that got there")
        XCTAssertNil(ask("retry", id: "made-up").action(in: book) { "x" })

        let thread = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon)
        let shown = try XCTUnwrap(thread.rows.last { $0.kind == "message" })
        XCTAssertEqual(shown.failure, "I can't reach T3 Code. Open it and try again.")
        XCTAssertEqual(shown.retry, true)
        let channel = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon)
        let hello = try XCTUnwrap(channel.rows.first { $0.kind == "message" })
        XCTAssertEqual(hello.sending, true)
        XCTAssertNil(hello.retry)
    }

    func testAPhoneReactsOnlyWithAMarkOnAMessageT3Has() throws {
        let sending = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Hello?", at: noon, threadID: "", threadTitle: "", isSending: true)
        let book = ChannelBook.build(
            kittens: [steve], threads: [thread("a", of: steve)],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "How's it going?", reply: "Fine.", repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false,
            sent: [SentMessage(channel: .of(steve), message: sending)],
            reactions: ["e1:reply": [.eyes]]
        )
        XCTAssertEqual(ask("react", id: "e1:reply", value: "thumbsUp").action(in: book) { "x" }?.action, .react("e1:reply", .thumbsUp))
        XCTAssertNil(ask("react", id: "e1:reply", value: "Ship it").action(in: book) { "x" }, "only one of the marks, never words")
        XCTAssertNil(ask("react", id: sending.id, value: "thumbsUp").action(in: book) { "x" }, "nor on what T3 doesn't have")
        XCTAssertNil(ask("react", id: "made-up", value: "thumbsUp").action(in: book) { "x" })

        let thread = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon)
        let reply = try XCTUnwrap(thread.rows.last { $0.kind == "message" })
        XCTAssertEqual(reply.reactions, [PhoneView.Choice(label: "👀", value: "eyes")])
        XCTAssertEqual(thread.marks.count, Reaction.allCases.count)
        let channel = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon)
        XCTAssertNil(channel.rows.first { $0.kind == "message" }?.reactions)
    }

    func testScrollingBackOnThePhoneLoadsAChannelsOlderPostsButNeverTheCatsDM() {
        let book = book()
        XCTAssertEqual(ask("older", key: PhonePlace.key(.channel(.of(steve)))).action(in: book) { "x" }?.action, .older(.of(steve)))
        XCTAssertNil(ask("older", key: PhonePlace.key(.channel(.shades))).action(in: book) { "x" })
    }

    func testOnlyTheCodeShowingPairsAndOnlyOnce() throws {
        let keys = MemoryPhoneKeys()
        let door = PhoneDoor(keys: keys)
        XCTAssertNil(door.pair("ABCDEFGH", now: noon), "nothing pairs until you ask for a code")
        let pairing = door.openPairing(now: noon)
        XCTAssertEqual(pairing.code.count, 8)
        let token = try XCTUnwrap(door.pair(pairing.shown.lowercased(), now: noon.addingTimeInterval(30)), "typed as shown, in any case")
        XCTAssertNil(door.pair(pairing.code, now: noon), "it works once")
        XCTAssertTrue(door.admits(request(key: "Bearer \(token)")))
        XCTAssertFalse(door.admits(request(key: "Bearer \(token)x")))
        XCTAssertFalse(door.admits(request(key: token)))
        XCTAssertEqual(keys.hashes.count, 1)
        XCTAssertFalse(keys.hashes[0].contains(token), "only a hash of it is kept")
        XCTAssertTrue(PhoneDoor(keys: keys).admits(request(key: "Bearer \(token)")), "and it still works after a restart")
    }

    func testGuessingUsesTheCodeUpAndItRunsOut() {
        let door = PhoneDoor(keys: MemoryPhoneKeys())
        var pairing = door.openPairing(now: noon)
        for _ in 0..<5 { XCTAssertNil(door.pair("WRONGONE", now: noon)) }
        XCTAssertNil(door.pair(pairing.code, now: noon), "five wrong tries and the code is gone")
        pairing = door.openPairing(now: noon)
        XCTAssertNil(door.pair(pairing.code, now: noon.addingTimeInterval(601)), "and ten minutes on it's gone too")
    }

    func testThePageIsOpalOnAPhonesBlack() {
        for line in ["color-scheme: dark", "--page: #000000", "--white: #ffffff", "--body: rgba(255, 255, 255, 0.8)", "--secondary: rgba(255, 255, 255, 0.62)",
                     "--primary: #7458e8", "--lilac: #b9a6ff", "--selected: #1e1830"] {
            XCTAssertTrue(PhonePage.colors.contains(line), line)
        }
        XCTAssertFalse(PhonePage.style.contains("prefers-color-scheme"), "Opal is dark only, whatever the phone's set to")
    }

    func testEverythingThePageWritesInAColourReads() throws {
        let colors = try Self.colors()
        let words = try Self.words(in: colors)
        XCTAssertGreaterThan(words.count, 40, "every rule that colours words is measured")
        for (rule, words, under) in words {
            XCTAssertGreaterThanOrEqual(Opal.contrast(words, under), 4.5, rule)
        }
    }

    func testEachRuleIsWrittenOnceSoNoneQuietlyOverridesAnother() throws {
        let selectors = try Self.rules().filter { $0.selector != ":root" }.map { $0.scope.isEmpty ? $0.selector : "\($0.scope) :: \($0.selector)" }
        let twice = Dictionary(grouping: selectors, by: { $0 }).filter { $0.value.count > 1 }.keys
        XCTAssertEqual(twice.sorted(), [], "such as a pull request's chip and what's attached over the box")
    }

    private static func rules() throws -> [(scope: String, selector: String, body: String)] {
        let stripped = try NSRegularExpression(pattern: "/\\*[\\s\\S]*?\\*/")
            .stringByReplacingMatches(in: PhonePage.style, range: NSRange(PhonePage.style.startIndex..., in: PhonePage.style), withTemplate: "")
        var found: [(String, String, String)] = []
        var scopes: [String] = []
        var inKeyframes = false
        var cursor = stripped.startIndex
        var tokenStart = cursor
        while cursor < stripped.endIndex {
            let char = stripped[cursor]
            if char == "{" {
                let header = stripped[tokenStart..<cursor].trimmingCharacters(in: .whitespacesAndNewlines)
                let afterBrace = stripped.index(after: cursor)
                if header.hasPrefix("@keyframes") {
                    inKeyframes = true
                    cursor = afterBrace
                    tokenStart = cursor
                } else if header.hasPrefix("@") {
                    scopes.append(header)
                    cursor = afterBrace
                    tokenStart = cursor
                } else if let close = stripped[afterBrace...].firstIndex(of: "}") {
                    if !inKeyframes {
                        found.append((scopes.joined(separator: " | "), header, String(stripped[afterBrace..<close])))
                    }
                    cursor = stripped.index(after: close)
                    tokenStart = cursor
                } else {
                    break
                }
            } else if char == "}" {
                if inKeyframes { inKeyframes = false }
                else if !scopes.isEmpty { scopes.removeLast() }
                cursor = stripped.index(after: cursor)
                tokenStart = cursor
            } else {
                cursor = stripped.index(after: cursor)
            }
        }
        return found
    }

    private static func colors() throws -> [String: PageColor] {
        let sheet = PhonePage.colors
        let pattern = try NSRegularExpression(pattern: "--([a-z-]+): (#[0-9a-f]{6}|rgba\\([^)]*\\))")
        var colors: [String: PageColor] = [:]
        for match in pattern.matches(in: sheet, range: NSRange(sheet.startIndex..., in: sheet)) {
            colors[String(sheet[Range(match.range(at: 1), in: sheet)!])] = PageColor(String(sheet[Range(match.range(at: 2), in: sheet)!]))
        }
        return colors
    }

    private struct PageColor {
        var color: UInt32
        var alpha: Double

        init?(_ text: String) {
            if text.hasPrefix("#") {
                let digits = text.dropFirst()
                guard let color = UInt32(digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits), radix: 16) else { return nil }
                (self.color, alpha) = (color, 1)
                return
            }
            let parts = text.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4 else { return nil }
            color = parts.prefix(3).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            alpha = parts[3]
        }

        func on(_ under: UInt32) -> UInt32 { Opal.mix(under, color, alpha) }
    }

    private static func words(in colors: [String: PageColor]) throws -> [(rule: String, words: UInt32, under: UInt32)] {
        func value(_ property: String, in body: String) -> PageColor? {
            guard let found = body.range(of: "(?<![-\\w])\(property): [^;}]+", options: .regularExpression) else { return nil }
            let value = body[found].dropFirst(property.count + 2).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("var(--") { return colors[String(value.dropFirst(6).prefix { $0 != ")" && $0 != "," })] }
            return PageColor(value)
        }
        let page = try XCTUnwrap(colors["page"], "the page's black").color
        return try rules().compactMap { rule in
            guard rule.selector != ":root", let words = value("color", in: rule.body) else { return nil }
            let under = value("background", in: rule.body)?.on(page) ?? page
            return (rule.selector, words.on(under), under)
        }
    }

    private func request(key: String) -> PhoneServer.Request {
        PhoneServer.Request(method: "GET", path: "/events", query: [:], headers: ["authorization": key], body: Data())
    }

    func testThePhoneSeesWhatTheWindowShows() throws {
        let command = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Steve Pawsniak: Work", kind: .command, summary: "Run: ls", createdAt: noon)
        var waiting = Waiting(approvals: [command])
        waiting.owners["ap"] = steve.id
        let book = book(waiting: waiting)

        let home = PhoneView(PhonePlace("home", in: book), in: book, now: noon)
        XCTAssertEqual(home.places.map(\.title), ["Activity", "Threads", "Shades", "Steve Pawsniak", "Pepper"], "by name, as the sidebar writes them")
        XCTAssertEqual(home.places.map(\.group), [nil, nil, CatWords.kittensHeading, CatWords.kittensHeading, CatWords.kittensHeading])
        XCTAssertEqual(home.places[0].count, 1)
        XCTAssertEqual(home.places[3].count, 1, "Steve's channel has its badge")
        XCTAssertNil(home.box)
        XCTAssertEqual(home.rows, [])

        let channel = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon)
        XCTAssertEqual(channel.rows.map(\.kind), ChannelRows.rows(.channel(.of(steve)), in: book).map(Self.kind), "row for row")
        let parent = try XCTUnwrap(channel.rows.first { $0.kind == "parent" })
        XCTAssertEqual(parent.text, "How's it going?")
        XCTAssertEqual(parent.replies, 1)
        XCTAssertEqual(parent.waiting, true, "it says it needs you")
        XCTAssertEqual(parent.open, PhonePlace.key(.thread("a", in: .channel(.of(steve)))))
        XCTAssertFalse(channel.rows.contains { $0.text == "Fine." }, "replies stay in their thread")
        XCTAssertEqual(channel.box, PhoneView.Box(label: "Starts a new thread with Steve Pawsniak", placeholder: "Message Steve Pawsniak"))
        XCTAssertEqual(channel.back, "home")

        let thread = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon)
        XCTAssertEqual(thread.rows.map(\.kind), ChannelRows.thread("a", in: book).map(Self.kind))
        XCTAssertEqual(thread.rows.compactMap(\.text).filter { $0 == "Fine." || $0 == "How's it going?" }, ["How's it going?", "Fine."])
        XCTAssertEqual(thread.rows.last?.choices?.map(\.value), ["decline", "accept", "acceptForSession", "ignore"], "Deny first, as in the window")
        XCTAssertEqual(thread.box?.also, "Also send to Steve Pawsniak")
        XCTAssertEqual(thread.title, CatWords.threadTitle)
        XCTAssertEqual(thread.back, PhonePlace.key(.channel(.of(steve))))
        XCTAssertEqual(thread.backTitle, "Steve Pawsniak")
    }

    func testTheBoxTakesAFileOnlyWhereTheMacSaysOneWouldGo() {
        let book = book()
        let thread = PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book)
        XCTAssertEqual(PhoneView(thread, in: book, now: noon, takesFiles: { _ in true }).box?.files, true)
        XCTAssertEqual(PhoneView(thread, in: book, now: noon, takesFiles: { _ in false }).box?.files, false)
        var asked: [MessageTarget] = []
        _ = PhoneView(thread, in: book, now: noon, takesFiles: { asked.append($0); return true })
        XCTAssertEqual(asked, [thread.target!], "about where the box sends")
    }

    func testThreadsOnThePhoneListsWhatYouWroteInAndOpensEachOnItsOwnPage() throws {
        let book = book(sentBetween: true)
        let threads = PhoneView(PhonePlace("threads", in: book), in: book, now: noon)
        XCTAssertEqual(threads.rows.map(\.kind), ["digest"])
        let digest = try XCTUnwrap(threads.rows.first)
        XCTAssertEqual(digest.title, "Steve Pawsniak")
        XCTAssertEqual(digest.text, "How's it going?")
        XCTAssertEqual(digest.reply?.text, "Fine.")
        XCTAssertEqual(digest.open, PhonePlace.key(.thread("a", in: .threads)))
        XCTAssertNil(threads.box)
    }

    func testAQuestionIsAnsweredFromItsCardNotTheBox() {
        let form = AnswerForm(parts: [AnswerForm.Part(key: "why", text: "Why?", options: [], values: [], takesOwnWords: true)])
        let question = AgentQuestion(id: "q", threadID: "a", threadTitle: "Work", text: "Why?", form: form)
        var waiting = Waiting(questions: [question])
        waiting.owners["q"] = steve.id
        let book = book(waiting: waiting)
        let place = PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book)
        XCTAssertNil(place.target, "so every part goes at once")
        XCTAssertEqual(PhoneView(place, in: book, now: noon).rows.last?.parts, [PhoneView.Part(text: "Why?", choices: [], words: true)])
    }

    private static func kind(_ row: ChannelRow) -> String {
        switch row {
        case .day: return "day"
        case .parent: return "parent"
        case .message, .alsoSent: return "message"
        case .digest: return "digest"
        case .replies: return "replies"
        case .new: return "new"
        case .section: return "section"
        case .heading: return "heading"
        case .issue: return "issue"
        case .approval: return "approval"
        case .question: return "question"
        case .report: return "report"
        case .routed: return "routed"
        case .note: return "note"
        case .older: return "older"
        }
    }
}

extension PhoneTests {
    func testWhatYouAskedTheCatStaysOnTheMac() {
        let book = book()
        let home = PhoneView(PhonePlace("home", in: book), in: book, now: Date())
        let shadesPlace = home.places.first { $0.key == PhonePlace.key(.channel(.shades)) }
        XCTAssertNotNil(shadesPlace, "Shades routing channel is always reachable on mobile")
        XCTAssertEqual(shadesPlace?.featured, true)
        let shades = PhonePlace("shades", in: book)
        XCTAssertEqual(shades.selection, .channel(.shades))
        XCTAssertEqual(shades.target, .router)
        let shadesView = PhoneView(shades, in: book, now: Date())
        XCTAssertFalse(shadesView.rows.contains { $0.open?.contains("r") == true || $0.text?.contains("What's here?") == true }, "desktop Ask-box talks stay on the Mac")
        XCTAssertNil(PhonePlace(PhonePlace.key(.thread("r", in: .channel(.shades))), in: book).selection, "a desktop talk thread never opens on mobile")
    }
}

extension PhoneTests {
    private func cat(_ pose: PhoneCat.Pose, _ kitten: Kitten) -> String {
        PhoneCat.key(pose, jacket: ChannelSpeakerLook.color(of: kitten))
    }

    func testAPhoneCatIsTheWindowsStillCatForEachState() {
        let states: [KittenStatus.State] = [.working(sessions: 2), .needsYou, .idle, .notSetUp]
        for state in states {
            let status = KittenStatus(kitten: steve, state: state)
            XCTAssertEqual(PhoneCat.Pose(state).art, status.pose(tick: 0), "\(state)")
        }
        XCTAssertEqual(PhoneCat.Pose.alert.art, CatPose(frame: .sit, glint: .attention(bright: true)), "as a card draws it")
        XCTAssertEqual(PhoneCat.key(.sit, jacket: 0x7458e8), "sit/7458e8")
        XCTAssertEqual(PhoneCat.key(.sleep, jacket: 0x0000ff), "sleep/0000ff")
        XCTAssertEqual(PhoneCat.key(.sit, jacket: nil), "sit/shades", "the cat keeps its own jacket")
    }

    func testEachPlaceHasItsKittensCatPosedAndItsDotAsTheSidebarDrawsThem() throws {
        let cali = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)
        var working = thread("p", of: pepper)
        working.status = .running
        var waiting = thread("a", of: steve)
        waiting.status = .waitingForApproval
        let book = ChannelBook.build(kittens: [steve, pepper, cali], threads: [waiting, working], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let places = PhoneView(PhonePlace("home", in: book), in: book, now: noon).places
        XCTAssertEqual(places.map(\.title), ["Activity", "Threads", "Shades", "Steve Pawsniak", "Pepper"], "as the sidebar writes them, beside their icon or cat, and no kitten that's only planned")
        XCTAssertEqual(places.map(\.icon), ["activity", "threads", nil, nil, nil])
        XCTAssertEqual(places.map(\.cat), [nil, nil, "sit/shades", cat(.alert, steve), cat(.work, pepper)])
        XCTAssertEqual(places.map(\.dot), [nil, nil, nil, Opal.hex(Opal.error), Opal.hex(Opal.lilac)], "needs you, then working")

        let fix = AgentThread(id: "fix", title: "Fix: the total", projectTitle: nil, status: .completed, model: "m", updatedAt: noon)
        let shown = ChannelBook.build(kittens: [steve, pepper, cali], threads: [fix, waiting], transcripts: ["fix": [Exchange(id: "f", asker: .you, askedAt: noon, ask: "Fix the total", reply: "Fixed.", repliedAt: noon)]], isReading: false, unreadable: 0, cantReachT3: false, catsWork: ["fix"], onPhone: ["fix"])
        let withCat = PhoneView(PhonePlace("home", in: shown), in: shown, now: noon).places
        XCTAssertEqual(withCat.map(\.title), ["Activity", "Threads", "Shades", "Steve Pawsniak", "Pepper"])
        XCTAssertEqual(withCat[2].cat, "sit/shades", "the cat in its own jacket, not a #")
        XCTAssertNil(withCat[2].icon)
        XCTAssertEqual(withCat[2].group, CatWords.kittensHeading)

        let idle = ChannelBook.build(kittens: [steve], threads: [thread("a", of: steve)], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        XCTAssertEqual(PhoneView(PhonePlace("home", in: idle), in: idle, now: noon).places.last?.cat, cat(.sleep, steve), "an idle kitten sleeps")
    }

    func testThePhoneHasTheFocusAndEachKittensBacklogToRead() {
        let book = book()
        let steves = Backlog(reading: "## Doing\n- 2026-11-12 · Tidy the footer · \"the footer is a mess\" · thread a\n## Next\n- A dark pricing page\n")
        let priorities = Priorities(focus: "Focus: the launch, until Friday", backlogs: [steve.id: steves, pepper.id: Backlog()])
        func view(_ key: String, _ priorities: Priorities = Priorities()) -> PhoneView {
            PhoneView(PhonePlace(key, in: book), in: book, now: noon, priorities: priorities)
        }
        XCTAssertEqual(view("home", priorities).subtitle, "Focus: the launch, until Friday", "as the window's sidebar has it")
        XCTAssertNil(view("home").subtitle, "with no focus, no line")
        let channel = view(PhonePlace.key(.channel(.of(steve))), priorities)
        XCTAssertEqual(channel.backlog, PhoneView.Link(label: "2 in backlog", open: PhonePlace.backlog(of: steve.id)))
        XCTAssertNil(view(PhonePlace.key(.channel(.of(pepper))), priorities).backlog, "nothing waiting, no count")

        let page = view(PhonePlace.backlog(of: steve.id), priorities)
        XCTAssertEqual(page.key, PhonePlace.backlog(of: steve.id))
        XCTAssertEqual(page.title, "Backlog")
        XCTAssertEqual(page.subtitle, "Steve Pawsniak keeps this. To change it, ask Steve Pawsniak.")
        XCTAssertEqual(page.back, PhonePlace.key(.channel(.of(steve))))
        XCTAssertEqual(page.rows.map(\.kind), ["section", "backlog", "section", "backlog", "section", "note"])
        XCTAssertEqual(page.rows.map(\.title), ["Doing", "Tidy the footer", "Next", "A dark pricing page", "Later", nil])
        XCTAssertEqual(page.rows[1].detail, "2026-11-12 · \u{201C}the footer is a mess\u{201D}", "when you asked, and your words")
        XCTAssertNil(page.rows[3].detail)
        XCTAssertNil(page.box, "only to read, since its kitten keeps it")
        XCTAssertNil(PhonePlace("b:nobody", in: book).backlog, "an unknown kitten's is the list of places")
        let cali = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)
        let withCali = ChannelBook.build(kittens: [steve, cali], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        XCTAssertEqual(PhonePlace(PhonePlace.backlog(of: cali.id), in: withCali).key, "home", "and so is a planned kitten's, which isn't listed")
        XCTAssertNil(PhonePlace(PhonePlace.backlog(of: steve.id), in: book).selection)
    }

    func testAViewsPartsPutTogetherAreTheWholeViewWithTheLatestReplyApart() throws {
        let book = book()
        let view = PhoneView(PhonePlace("threads", in: book), in: book, now: noon)
        XCTAssertNotNil(view.rows.first { $0.reply != nil }, "Threads has your message with its latest reply")
        let parts = view.parts()
        let joined = try XCTUnwrap(try JSONSerialization.jsonObject(with: parts.reduce(Data(), +)) as? NSDictionary)
        let whole = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(view)) as? NSDictionary)
        XCTAssertEqual(joined, whole)
        let texts = parts.map { String(decoding: $0, as: UTF8.self) }
        XCTAssertTrue(texts.contains { $0.hasPrefix(#","reply":"#) }, "the latest reply is a part of its own")
        XCTAssertTrue(texts.contains { $0.hasPrefix(#","title":"#) }, "and so is the thread's title")
        XCTAssertFalse(texts.contains { $0.contains("How's it going?") && $0.contains("Fine.") }, "never in the same part as your words")
    }

    func testOpenInT3IsOnlyForAKittensThreadAndItsCards() {
        let fix = AgentThread(id: "fix", title: "Fix: the total", projectTitle: nil, status: .completed, model: "m", updatedAt: noon)
        var remote = thread("remote:1", of: steve)
        remote.machine = .server
        let steves = ApprovalRequest(id: "ap-a", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let remotes = ApprovalRequest(id: "ap-r", threadID: "remote:1", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let cats = ApprovalRequest(id: "ap-fix", threadID: "fix", threadTitle: "Fix", kind: .command, summary: "Run: ls", createdAt: noon)
        var waiting = Waiting(approvals: [steves, remotes, cats])
        waiting.owners = ["ap-a": steve.id, "ap-r": steve.id]
        let said = [Exchange(id: "e", asker: .you, askedAt: noon, ask: "Go on", reply: "Done.", repliedAt: noon)]
        let book = ChannelBook.build(kittens: [steve], threads: [thread("a", of: steve), remote, fix], transcripts: ["a": said, "remote:1": said, "fix": said], isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting, catsWork: ["fix"], onPhone: ["fix"])
        func view(_ selection: ChannelSelection, t3: [Machine: String] = [.mac: "env 1", .server: "srv 1"]) -> PhoneView {
            PhoneView(PhonePlace(PhonePlace.key(selection), in: book), in: book, now: noon, t3: t3)
        }
        XCTAssertEqual(view(.thread("a", in: .channel(.of(steve)))).t3, "/env%201/a", "a kitten's thread, at T3's own address for it")
        XCTAssertEqual(view(.thread("remote:1", in: .channel(.of(steve)))).t3, "/srv%201/remote%3A1", "a server thread uses the server's environment ID")
        XCTAssertNil(view(.thread("remote:1", in: .channel(.of(steve))), t3: [.mac: "env 1"]).t3, "a server thread never falls back to the Mac's environment ID")
        XCTAssertEqual(view(.thread("fix", in: .channel(.shades))).key, PhonePlace.key(.thread("fix", in: .channel(.shades))), "the cat's work you showed opens on the phone")
        XCTAssertNil(view(.thread("fix", in: .channel(.shades))).t3, "but never in T3 from there")
        let activity = view(.activity)
        XCTAssertEqual(activity.rows.first { $0.id == "ap-a" }?.t3, "/env%201/a")
        XCTAssertEqual(activity.rows.first { $0.id == "ap-r" }?.t3, "/srv%201/remote%3A1")
        XCTAssertNil(view(.activity, t3: [.mac: "env 1"]).rows.first { $0.id == "ap-r" }?.t3, "a server card never falls back to the Mac's environment ID")
        XCTAssertEqual(activity.rows.first { $0.id == "ap-fix" }?.kind, "approval")
        XCTAssertNil(activity.rows.first { $0.id == "ap-fix" }?.t3, "nor from a card about it")
        XCTAssertNil(view(.thread("a", in: .channel(.of(steve))), t3: [:]).t3, "nothing until T3 says what it calls this Mac")
    }

    func testAChannelsHeaderHasItsKittenAndAWayToWhatItHasOpen() throws {
        var open = thread("a", of: steve)
        open.status = .running
        let book = ChannelBook.build(kittens: [steve, pepper], threads: [open], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let channel = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon)
        XCTAssertEqual(channel.cat, cat(.sit, steve))
        XCTAssertEqual(channel.link, PhoneView.Link(label: "1 in progress", open: "activity"), "as the window's header goes to Activity")
        XCTAssertNil(PhoneView(PhonePlace(PhonePlace.key(.channel(.of(pepper))), in: book), in: book, now: noon).link, "nothing open, no link")
        XCTAssertNil(PhoneView(PhonePlace("activity", in: book), in: book, now: noon).cat)
    }

    func testAThreadsPageHasTheCatOfTheChannelItsIn() {
        let book = book(sentBetween: true)
        let fromThreads = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .threads)), in: book), in: book, now: noon)
        XCTAssertEqual(fromThreads.cat, cat(.sit, steve), "wherever it was opened from")
        let peppers = PhoneView(PhonePlace(PhonePlace.key(.thread("p", in: .channel(.of(pepper)))), in: book), in: book, now: noon)
        XCTAssertEqual(peppers.cat, cat(.sit, pepper), "Pepper's thread, though Steve started it")
    }

    func testEveryoneButYouSaysThingsBesideTheirCat() throws {
        let book = book(sentBetween: true)
        let channel = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(pepper))), in: book), in: book, now: noon)
        let parent = try XCTUnwrap(channel.rows.first { $0.kind == "parent" })
        XCTAssertEqual(parent.text, "Numbers?")
        XCTAssertEqual(parent.cat, cat(.sit, steve), "Steve asked")

        let thread = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon)
        let said = thread.rows.filter { $0.kind == "message" }
        XCTAssertEqual(said.map(\.text), ["How's it going?", "Fine."])
        XCTAssertEqual(said.map(\.cat), [nil, cat(.sit, steve)], "yours have no cat, as in the window")

        let cats = ChannelBook.build(
            kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            sent: [SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "c", kind: .reply, speaker: .cat, text: "Hi.", at: noon, threadID: "", threadTitle: ""))]
        )
        let steves = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: cats), in: cats, now: noon)
        XCTAssertEqual(steves.rows.first { $0.kind == "message" }?.cat, "sit/shades", "the cat speaks as itself, in its own jacket")
    }

    func testAMessageGoesToThePhoneAsTheMacReadIt() throws {
        var merged = thread("a", of: steve)
        merged.pullRequest = ThreadPullRequest(number: 4, state: "merged", url: "https://github.com/o/r/pull/4")
        let reply = "Done: https://github.com/o/r/pull/4\n\n```\nswift test\n```\n\n[run me](javascript:alert(1))"
        let book = ChannelBook.build(
            kittens: [steve], threads: [merged], transcripts: ["a": [Exchange(id: "e", asker: .you, askedAt: noon, ask: "Ask", reply: reply, repliedAt: noon)]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let view = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: book), in: book, now: noon)
        let row = try XCTUnwrap(view.rows.last { $0.kind == "message" })
        XCTAssertEqual(row.text, reply, "what was said, for its length")
        let blocks = try XCTUnwrap(row.markup)
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .code, .paragraph])
        XCTAssertEqual(blocks[0].spans?.last?.pull, Markup.Pull(state: "merged"))
        XCTAssertEqual(blocks[1].code, "swift test")
        XCTAssertNil(blocks[2].spans?.first?.link, "only web addresses are links")
        let json = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
        XCTAssertFalse(json.contains("\"link\":\"javascript"))
    }

    func testThePageBuildsMarkupAsNodesAndAsksBeforeALinkOpens() {
        XCTAssertFalse(PhonePage.script.contains("innerHTML"), "every word is text, never markup")
        XCTAssertFalse(PhonePage.script.contains("link.href"), "a message's link has no address of its own, so a long press or a middle click can't follow it")
        XCTAssertTrue(PhonePage.script.contains("link.onclick = () => ask(part.link, null, thread);"), "tapping it only shows where it goes")
        XCTAssertTrue(PhonePage.script.contains("$('linktitle').textContent = show ? words.showPicture(new URL(link).host) : words.openLink(new URL(link).host);"), "naming its host")
        XCTAssertTrue(PhonePage.script.contains("ask(file.web, () => act({ act: 'picture', id: item.id, value: file.web }))"), "a web picture asks the same way, and Show names the message and the address it showed")
        XCTAssertFalse(PhonePage.script.contains(".src = file.web"), "the page never loads a web picture itself")
        XCTAssertTrue(PhonePage.style.contains("max-height: calc(100dvh"), "and the sheet stays on screen however long the address is")
        XCTAssertTrue(PhonePage.html.contains(#"<a id="linkopen" class="go" target="_blank" rel="noopener noreferrer">Open</a>"#), "Open is the one link")
    }

    func testThePageIsTheKittyLitterWithANameThatFitsUnderItsHomeScreenIcon() throws {
        XCTAssertTrue(PhonePage.html.contains("<title>The Kitty Litter</title>"))
        XCTAssertTrue(PhonePage.html.contains(#"<meta name="apple-mobile-web-app-title" content="Kitty Litter">"#), "short enough that iOS doesn't cut it off")
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(PhonePage.manifest.utf8)) as? [String: Any])
        XCTAssertEqual(manifest["name"] as? String, "The Kitty Litter")
        XCTAssertEqual(manifest["short_name"] as? String, "Kitty Litter")
    }

    func testOnlySeenMarksAThreadSeenSoSearchCanHoldItBack() throws {
        let script = PhonePage.script
        XCTAssertEqual(script.components(separatedBy: "act({ act: 'seen'").count, 2, "Mark a thread seen only by calling seen(), which waits while Search covers the conversation, never with act({ act: 'seen' }) of its own")
        let seen = try XCTUnwrap(script.range(of: "function seen() {").map { String(script[$0.upperBound...].prefix(300)) })
        XCTAssertTrue(seen.contains("act({ act: 'seen'"), "seen() is that one place")
    }

    func testWhatSearchFoundGoesWithThePairing() throws {
        let script = PhonePage.script
        let started = try XCTUnwrap(script.components(separatedBy: "function pairing() {").last)
        let pairing = try XCTUnwrap(started.components(separatedBy: "\n}").first)
        XCTAssertTrue(pairing.contains("kept.clear();"), "cached pages go with the pairing")
        XCTAssertTrue(pairing.contains("pressedCards.clear();"), "cards you pressed go with the pairing")
        XCTAssertTrue(pairing.contains("delete $('pill').dataset.open;"), "a kitten's folder path goes with the pairing")
        XCTAssertTrue(pairing.contains("$('found').replaceChildren();"), "what kittens said goes with the pairing")
        XCTAssertTrue(pairing.contains("'search', 'found']) $(id).hidden = true;"))
    }

    func testAReplyBarHasWhoRepliedAsTheWindowDrawsThemAndWhenTheLastWas() throws {
        let earlier = noon.addingTimeInterval(-86_400 * 3)
        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread("a", of: steve)],
            transcripts: ["a": [
                Exchange(id: "e1", asker: .you, askedAt: earlier, ask: "How's it going?", reply: "Fine.", repliedAt: earlier),
                Exchange(id: "e2", asker: .agent(threadID: nil), askedAt: earlier, ask: "And the numbers?", reply: "Here.", repliedAt: earlier),
                Exchange(id: "e3", asker: .you, askedAt: earlier, ask: "Thanks", reply: nil, repliedAt: nil),
            ]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let parent = try XCTUnwrap(PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon).rows.first { $0.kind == "parent" })
        let you = ChannelSpeakerLook(.you, in: book).bubble.map(Opal.hex)
        XCTAssertEqual(parent.faces, [
            PhoneView.Face(cat: cat(.sit, steve), color: nil),
            PhoneView.Face(cat: PhoneCat.key(.sit, jacket: ChannelSpeakerLook.otherJacket), color: nil),
            PhoneView.Face(cat: nil, color: you),
        ], "each one's cat, and you as a square in your colour")
        XCTAssertEqual(parent.lastReply, CatWords.lastReply(earlier, now: noon), "with its day, since it wasn't today")
        XCTAssertTrue(parent.lastReply?.hasPrefix("Last reply ") == true)
        XCTAssertFalse(parent.lastReply == "Last reply \(earlier.formatted(date: .omitted, time: .shortened))")
    }

    func testYourPictureComesWithEachPlaceYouSayThingsIn() {
        let book = book(sentBetween: true)
        let steveKey = PhonePlace.key(.channel(.of(steve)))
        XCTAssertNil(PhoneView(PhonePlace(steveKey, in: book), in: book, now: noon).you, "with none, yours are as they were")
        MessagesInk.picture = DemoPicture.jpeg
        defer { MessagesInk.picture = nil }
        XCTAssertEqual(PhoneView(PhonePlace(steveKey, in: book), in: book, now: noon).you, "data:image/jpeg;base64,\(DemoPicture.jpeg.base64EncodedString())")
        XCTAssertNil(PhoneView(PhonePlace("home", in: book), in: book, now: noon).you, "the list of places has nothing of yours to put it by")
    }

    func testThreadsHasEachOnesCat() throws {
        let book = book(sentBetween: true)
        let digest = try XCTUnwrap(PhoneView(PhonePlace("threads", in: book), in: book, now: noon).rows.first)
        XCTAssertNil(digest.cat, "you asked")
        XCTAssertEqual(digest.color, ChannelSpeakerLook(.you, in: book).bubble.map(Opal.hex), "so it's your square")
        XCTAssertEqual(digest.reply?.cat, cat(.sit, steve))
    }

    func testActivityHasEachKittensCatAsItIsAndEachIssuesDot() throws {
        var working = thread("w", of: pepper)
        working.status = .running
        working.title = "Build"
        var failed = thread("f", of: pepper)
        failed.status = .failed
        failed.title = "Deploy"
        let approval = ApprovalRequest(id: "ap", threadID: "w", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let report = InboxEntry(id: "r", kind: .decision, text: "Ship it?", threadID: "w", threadTitle: "Work", at: noon)
        let book = ChannelBook.build(
            kittens: [steve, pepper], threads: [working, failed], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(approvals: [approval], owners: ["ap": pepper.id], reports: [report])
        )
        let rows = PhoneView(PhonePlace("activity", in: book), in: book, now: noon).rows
        let headings = Dictionary(uniqueKeysWithValues: rows.filter { $0.kind == "heading" }.map { ($0.name ?? "", $0.cat) })
        XCTAssertEqual(headings, ["Pepper": cat(.work, pepper), "Steve Pawsniak": cat(.sleep, steve)], "as each one's row in the window draws it")
        let dots = Dictionary(uniqueKeysWithValues: rows.filter { $0.kind == "issue" }.map { ($0.title ?? "", $0.dot) })
        XCTAssertEqual(dots, ["Build": Opal.hex(Opal.lilac), "Deploy": Opal.hex(Opal.error)], "working, and failed")
        let cards = rows.filter { ["approval", "report"].contains($0.kind) }
        XCTAssertEqual(cards.map(\.cat), [cat(.alert, pepper), cat(.alert, pepper)], "a card's cat has its eyes lit")
        XCTAssertEqual(cards.map(\.choices), [
            [PhoneView.Choice(label: "Deny", value: "decline"), PhoneView.Choice(label: "Allow", value: "accept"), PhoneView.Choice(label: "Allow for this session", value: "acceptForSession"), PhoneView.ignore],
            [PhoneView.Choice(label: "Reply", value: "reply")],
        ], "the window's buttons, but Open in T3")
        XCTAssertEqual(cards.first?.footer, CatWords.ignoreLeavesItWaiting)
        XCTAssertEqual(cards.last?.done, true, "and Done on a decision")
    }
}

extension PhoneTests {
    func testTheHeaderAndComposerStayLockedToTheVisualViewportWithoutFixedComposer() throws {
        let rules = try Self.ruleBodies()
        XCTAssertEqual(rules["html"]?.contains("overflow: hidden"), true)
        XCTAssertEqual(rules["body"]?.contains("overflow: hidden"), true)
        XCTAssertEqual(rules["#app"]?.contains("position: fixed"), true)
        XCTAssertEqual(rules["#app"]?.contains("top: var(--app-top, 0px)"), true)
        XCTAssertEqual(rules["#app"]?.contains("bottom: 0"), true)
        XCTAssertEqual(rules["#app"]?.contains("100dvh"), false, "100dvh leaves a bottom black gap in iOS standalone PWA with viewport-fit=cover")
        XCTAssertTrue(PhonePage.style.contains("@media (display-mode: standalone) {\n  html, body { height: 100vh; }\n  #app { bottom: auto; height: 100vh; }\n}"), "standalone iOS black-translucent PWAs need 100vh on html, body, and #app to span past WebKit Bug 237961's bottom gap")
        XCTAssertEqual(rules["html.keyboard #app"]?.contains("bottom: auto"), true)
        XCTAssertEqual(rules["html.keyboard #app"]?.contains("height: var(--app-h, 100%)"), true)
        XCTAssertEqual(rules["#scroll"]?.contains("overflow-y: auto"), true)
        XCTAssertEqual(rules["#scroll"]?.contains("overscroll-behavior-y: contain"), true)
        XCTAssertEqual(rules["#top"]?.contains("position: absolute; top: 0;"), true)
        XCTAssertEqual(rules["#box"]?.contains("position: fixed"), false, "a fixed composer detaches the iOS caret and drifts on scroll")
        XCTAssertEqual(rules["#box"]?.contains("flex: none"), true)
        XCTAssertFalse(PhonePage.script.contains("window.scrollBy("), "scroll the internal #scroll container instead of window")
        let windowScrollCalls = PhonePage.script.components(separatedBy: "window.scrollTo(").dropFirst()
        XCTAssertTrue(windowScrollCalls.allSatisfy { $0.hasPrefix("0, 0)") }, "only resetting window.scrollTo(0, 0) is allowed")
    }

    func testASheetFloatsOverADimmedPageWithRoundCorners() throws {
        XCTAssertTrue(PhonePage.style.contains("dialog::backdrop { background:"))
        XCTAssertEqual(try Self.ruleBodies()[".sheet[open]"]?.contains("border-radius: 24px"), true)
    }
}

extension PhoneTests {
    func testThePagesWordsGrowWithThePhonesTextSizeAndTheMacs() throws {
        let style = PhonePage.style
        let fixed = try NSRegularExpression(pattern: "font(-size)?: [\\d.]+px").matches(in: style, range: NSRange(style.startIndex..., in: style))
        XCTAssertEqual(fixed.map { String(style[Range($0.range, in: style)!]) }, [], "every size in em, from the phone's own")
        XCTAssertTrue(style.contains("font: -apple-system-body"), "which on an iPhone is its Text Size")
        XCTAssertTrue(style.contains("font: -apple-system-body; font-family: var(--font);"), "keep iOS Dynamic Type size while applying the default face")
        XCTAssertTrue(style.contains(#"--font: "Avenir Next", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;"#))
        XCTAssertTrue(style.contains("font-size: var(--size, 100%)"))
        XCTAssertEqual(PhonePage.size(.standard), "")
        XCTAssertTrue(PhonePage.size(.small).contains("--size: calc(100% * 13 / 14)"))
        XCTAssertTrue(PhonePage.size(.larger).contains("--size: calc(100% * 18 / 14)"))
        XCTAssertEqual(PhonePage.font(nil), "")
        XCTAssertEqual(PhonePage.font("Avenir Next"), "")
        XCTAssertTrue(PhonePage.font("SF Pro").contains(#"--font: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;"#))
        XCTAssertTrue(PhonePage.font("New York").contains("--font: ui-serif, Georgia, serif;"))
        XCTAssertTrue(PhonePage.font("SF Pro Rounded").contains("--font: ui-rounded, -apple-system, BlinkMacSystemFont, sans-serif;"))
        XCTAssertTrue(PhonePage.font("SF Mono").contains("--font: ui-monospace, Menlo, monospace;"))
        XCTAssertTrue(PhonePage.font("Georgia").contains(#"--font: "Georgia", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;"#))
        let escaped = PhonePage.font("Evil\"; }\nbody { display: none; }")
        XCTAssertTrue(escaped.contains(#"--font: "Evil\"; }body { display: none; }""#))
        XCTAssertFalse(escaped.contains("Evil\"; }\n"))
    }

    func testPhoneLinkServesAppCSSWithDefaultAvenirNextAndFontSetting() throws {
        let link = PhoneLink(
            keys: MemoryPhoneKeys(),
            grace: 10,
            hold: { nil },
            release: {},
            act: { _ in },
            sendPush: { _ in nil },
            now: { self.noon }
        )
        let defaultCSS = try css(from: link)
        XCTAssertTrue(defaultCSS.contains(#"--font: "Avenir Next", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;"#))
        XCTAssertFalse(defaultCSS.contains("\n:root { --font: "))

        let defaultAsset = try XCTUnwrap(link.staticAssets(for: []).first { $0.path == "/app.css" })
        XCTAssertEqual(String(decoding: defaultAsset.body, as: UTF8.self), defaultCSS)

        link.fontFamily = "SF Pro"
        let sfProCSS = try css(from: link)
        XCTAssertTrue(sfProCSS.contains(#":root { --font: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }"#))
        let sfProAsset = try XCTUnwrap(link.staticAssets(for: []).first { $0.path == "/app.css" })
        XCTAssertEqual(String(decoding: sfProAsset.body, as: UTF8.self), sfProCSS)

        link.fontFamily = "Avenir Next"
        XCTAssertEqual(try css(from: link), defaultCSS)
    }

    func testPhoneLinkPrunesStalePressesWhenBookStopsSending() throws {
        let entry = InboxEntry(id: "ask-1", kind: .decision, text: "Merge it?", threadID: "a", threadTitle: "Work", at: noon, ask: AskRequest(ask: "Merge it", readFromWords: false), askedIn: "run-1")
        let idle = book(waiting: Waiting(reports: [entry]))
        let sending = book(waiting: Waiting(reports: [entry], sendingAnswers: [entry.id]))
        let keys = MemoryPhoneKeys()
        var actions: [MessagesAction] = []
        let link = PhoneLink(keys: keys, grace: 20, hold: { idle }, release: {}, act: { actions.append($0) }, sendPush: { _ in nil }, now: { self.noon })
        let code = link.door.openPairing(now: noon).code
        let token = try XCTUnwrap(link.door.pair(code, now: noon))
        let stream = link.openBridgeStream(key: "activity", page: nil, sendsProof: true)
        defer { stream.close() }
        func status(for payload: [String: Any]) throws -> Int {
            let body = try JSONSerialization.data(withJSONObject: payload)
            let req = PhoneServer.Request(
                method: "POST",
                path: "/act",
                query: [:],
                headers: ["authorization": "Bearer \(token)", "x-shades": "1", "content-type": "application/json"],
                body: body
            )
            guard case .full(let code, _, _) = link.respond(to: req) else {
                XCTFail("expected full response")
                return 0
            }
            return code
        }
        let allow: [String: Any] = ["act": "ask", "id": entry.id, "value": "accept", "shown": entry.shown.proof]
        XCTAssertEqual(try status(for: allow), 200)
        XCTAssertEqual(actions.count, 1)
        link.publish(sending)
        XCTAssertEqual(try status(for: allow), 200)
        link.publish(idle)
        link.publish(sending)
        XCTAssertEqual(try status(for: allow), 409)
        XCTAssertEqual(actions.count, 1)
    }

    private func css(from link: PhoneLink) throws -> String {
        guard case .asset(let asset) = link.respond(to: PhoneServer.Request(method: "GET", path: "/app.css", query: [:], headers: [:], body: Data())) else {
            XCTFail("expected /app.css asset")
            return ""
        }
        return String(decoding: asset.body, as: UTF8.self)
    }

    func testEveryButtonIsBigEnoughToTap() throws {
        let rules = try Self.rules()
        XCTAssertTrue(rules.contains { $0.selector == "button" && $0.body.contains("min-width: 44px; min-height: 44px") })
        let drawnSmaller = rules.filter { $0.body.range(of: "min-height: ([1-9]|[1-3][0-9]|4[0-3])px", options: .regularExpression) != nil }
        XCTAssertEqual(drawnSmaller.map(\.selector), [".reactions button", ".steps", "#alsolabel", ".card .pair button", "#words"])
        XCTAssertTrue(rules.contains { $0.selector == ".reactions button::after" && $0.body.contains("inset: -6px 0") })
        XCTAssertTrue(rules.contains { $0.selector == ".steps::after" && $0.body.contains("inset: -10px 0") })
        XCTAssertTrue(rules.contains { $0.selector == "#alsolabel::after" && $0.body.contains("inset: -6px 0") })
        XCTAssertTrue(rules.contains { $0.selector == ".card .pair button::after" && $0.body.contains("inset: -2px 0") })
        XCTAssertTrue(rules.contains { $0.selector == ".round::after" && $0.body.contains("inset: -8px") })
        XCTAssertTrue(rules.contains { $0.selector == ".attachment button::after" && $0.body.contains("inset: -10px") })
        XCTAssertTrue(rules.contains { $0.selector == ".capsule::after" && $0.body.contains("inset: -6px 0") })
    }

    func testNothingThePageSaysIsSeeThrough() throws {
        for rule in try Self.rules() where rule.body.contains("opacity:") {
            let parts = rule.selector.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertTrue(parts.allSatisfy {
                $0.hasSuffix(" .cat") || $0.contains(":disabled") || $0.contains(":active") || $0.contains(".away")
                    || $0.contains("::backdrop") || $0 == ".swipe .act"
            }, rule.selector)
        }
    }

    func testAMessageOnItsWayIsPalerInAColourItsWordsReadOn() throws {
        func said(_ speaker: Speaker, _ id: String, going: Bool = false, sending: Bool = false) -> SentMessage {
            SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: id, kind: speaker == .you ? .ask : .reply, speaker: speaker, text: "Words", at: noon, threadID: "", threadTitle: "", isStillGoing: going, isSending: sending))
        }
        let book = ChannelBook.build(
            kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            sent: [said(.you, "sending", sending: true), said(.kitten(steve.id), "going", going: true), said(.cat, "cat", going: true), said(.you, "sent")]
        )
        let rows = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: noon).rows.filter { $0.kind == "message" }
        XCTAssertEqual(rows.map(\.faded), [true, true, true, nil], "only what's still on its way")
        let rules = Dictionary(try Self.rules().map { ($0.selector, $0.body) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(rules[".mine .bubble.faded"]?.contains("var(--selected)) 55%, var(--page))"), true, "yours at 55%")
        XCTAssertEqual(rules[".bubble.faded"]?.contains("color: var(--secondary)"), true, "a kitten's in-flight prose uses secondary ink on black")
        let secondary = try XCTUnwrap(Self.colors()["secondary"])
        let yours = Opal.mix(0, Opal.selected, 0.55)
        XCTAssertGreaterThanOrEqual(Opal.contrast(secondary.on(yours), yours), 4.5, "secondary words on yours at 55%")
        XCTAssertGreaterThanOrEqual(Opal.contrast(secondary.on(0), 0), 4.5, "and on pure black")
    }

    func testLiveWorkingThreadMessageCarriesWorkCatAndSafeSteps() throws {
        var running = thread("a", of: steve)
        running.status = .running
        running.activeRunID = "r1"
        running.lastRunID = "r1"
        let secret = "secret-command --token=abc"
        let run = RunWork(
            id: "r1",
            exchangeID: "r1",
            startedAt: noon.addingTimeInterval(-120),
            endedAt: nil,
            movedAt: noon,
            taken: [.read: 3, .search: 1, .edit: 2, .command: 1],
            latest: RunWork.Latest(kind: .command, inARow: 1, since: noon.addingTimeInterval(-30), endedAt: nil),
            checklist: [RunWork.ListedStep(secret, state: .underWay, since: noon.addingTimeInterval(-60))]
        )
        let activeBook = ChannelBook.build(
            kittens: [steve], threads: [running],
            transcripts: ["a": [Exchange(id: "r1", asker: .you, askedAt: noon.addingTimeInterval(-120), ask: "Fix it")]],
            runs: ["a": [run]],
            isReading: false, unreadable: 0, cantReachT3: false, now: noon
        )
        let threadView = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: activeBook), in: activeBook, now: noon)
        let workingRow = try XCTUnwrap(threadView.rows.last { $0.kind == "message" })
        XCTAssertNil(workingRow.text)
        XCTAssertEqual(workingRow.cat, cat(.work, steve))
        XCTAssertNotNil(workingRow.working)
        XCTAssertEqual(workingRow.steps, ["1 command", "2 edits", "1 search", "Read 3 files"])
        XCTAssertFalse((workingRow.steps ?? []).joined().contains(secret))

        var done = running
        done.status = .completed
        done.activeRunID = nil
        var finishedRun = run
        finishedRun.endedAt = noon
        let doneBook = ChannelBook.build(
            kittens: [steve], threads: [done],
            transcripts: ["a": [Exchange(id: "r1", asker: .you, askedAt: noon.addingTimeInterval(-120), ask: "Fix it", reply: "All fixed.", repliedAt: noon)]],
            runs: ["a": [finishedRun]],
            isReading: false, unreadable: 0, cantReachT3: false, now: noon
        )
        let doneView = PhoneView(PhonePlace(PhonePlace.key(.thread("a", in: .channel(.of(steve)))), in: doneBook), in: doneBook, now: noon)
        let replyRow = try XCTUnwrap(doneView.rows.last { $0.kind == "message" })
        XCTAssertEqual(replyRow.text, "All fixed.")
        XCTAssertEqual(replyRow.steps, ["1 command", "2 edits", "1 search", "Read 3 files"])
    }

    func testEachPlaceSaysWhatItsKittenIsDoingAndACountTakesTheDotsPlace() throws {
        let cali = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)
        var working = thread("p", of: pepper)
        working.status = .running
        var waiting = thread("a", of: steve)
        waiting.status = .waitingForApproval
        let approval = ApprovalRequest(id: "ap", threadID: "a", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: noon)
        let book = ChannelBook.build(
            kittens: [steve, pepper, cali], threads: [waiting, working], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(approvals: [approval], owners: ["ap": steve.id])
        )
        let places = PhoneView(PhonePlace("home", in: book), in: book, now: noon).places.filter { $0.icon == nil }
        XCTAssertEqual(places.map(\.state), [CatWords.shadesSidebarSubtitle, "Needs you", "Working"], "Shades router plus active kittens, no planned kitten")
        XCTAssertEqual(places.map(\.count), [nil, 1, nil])
        XCTAssertEqual(places.map(\.dot), [nil, nil, Opal.hex(Opal.lilac)], "Steve's count, with no dot beside it")
    }

    func testReactIsOutOfSightUntilTheKeyboardIsOnIt() {
        XCTAssertTrue(PhonePage.style.contains(".react:not(:focus) { position: absolute;"))
    }
}

extension PhoneTests {
    private static func ruleBodies() throws -> [String: String] {
        Dictionary(try rules().map { ($0.selector, $0.body) }, uniquingKeysWith: { first, _ in first })
    }

    func testTheThreeHeadersAndFloatingTabsFollowOpalAndOpenBot() throws {
        let rules = try Self.ruleBodies()
        XCTAssertEqual(rules["#top.tab #title"]?.contains("font-size: calc(28em / 17); line-height: calc(34 / 28); font-weight: 700"), true)
        XCTAssertEqual(rules["#title"]?.contains("color: var(--white); font-size: 1em; line-height: calc(22 / 17); font-weight: 600"), true)
        XCTAssertEqual(rules["#top.chat #back, #top.chat #actions .icon"]?.contains("background: var(--glass-surface)"), true)
        XCTAssertEqual(rules["#tabs"]?.contains("width: min(236px, calc(100% - 32px)); height: var(--tabs)"), true)
        XCTAssertEqual(rules["#tabs"]?.contains("background: var(--glass-surface)"), true)
        XCTAssertEqual(rules[".group, .section span"]?.contains("font-size: calc(12em / 17)"), true)
        XCTAssertEqual(rules[".group, .section span"]?.contains("uppercase"), false)
    }

    func testAKittensMessageIsBareFullWidthProseAndYoursIsAQuietBubble() throws {
        let rules = try Self.ruleBodies()
        XCTAssertEqual(rules[".bubble"]?.contains("width: 100%; max-width: none; padding: 0; border-radius: 0; color: var(--body)"), true)
        XCTAssertEqual(rules[".bubble"]?.contains("font-size: calc(16em / 17); line-height: calc(24 / 16)"), true)
        XCTAssertEqual(rules[".mine .bubble"]?.contains("max-width: 85%; padding: 10px 14px; border-radius: 12px"), true)
        XCTAssertEqual(rules["main.chat"]?.contains("gap: 20px"), true)
    }

    func testYourSquareHasAnEdgeOnThePhonesBlack() throws {
        XCTAssertEqual(try Self.ruleBodies()[".face"]?.contains("box-shadow: inset 0 0 0 1px var(--dim)"), true)
        XCTAssertGreaterThanOrEqual(Opal.contrast(Opal.dim, 0), 3, "the 3:1 a shape needs")
        XCTAssertLessThan(Opal.contrast(Opal.selected, 0), 3, "which your colour alone isn't")
    }

    func testOnTheHomeScreenItOpensOnPureBlack() throws {
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(PhonePage.manifest.utf8)) as? [String: Any])
        XCTAssertEqual(manifest["background_color"] as? String, "#000000")
        XCTAssertEqual(manifest["theme_color"] as? String, "#000000")
        XCTAssertTrue(PhonePage.html.contains(#"<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">"#))
        XCTAssertTrue(PhonePage.html.contains(#"<meta name="color-scheme" content="dark">"#))
    }

    func testThePageDrawsNoHorizon() throws {
        let sheet = PhonePage.style + PhonePage.colors
        for part in ["html::after", "--horizon", "image/svg+xml", "#box[hidden]) main"] { XCTAssertFalse(sheet.contains(part), part) }
        XCTAssertEqual(try Self.ruleBodies()["main"]?.contains("padding: 4px 0 24px"), true, "a list ends as any page does")
    }

    func testStatesAndErrorsAreInOpalsStatusColours() throws {
        let rules = try Self.ruleBodies()
        XCTAssertEqual(rules[".chip[data-state=open]"]?.contains("color: var(--good)"), true)
        XCTAssertEqual(rules[".chip[data-state=merged]"]?.contains("color: var(--lilac)"), true)
        XCTAssertEqual(rules[".chip[data-state=closed]"]?.contains("color: var(--error-text)"), true)
        XCTAssertFalse(PhonePage.style.contains("#1f883d") || PhonePage.style.contains("#8250df") || PhonePage.style.contains("#cf222e"))
        XCTAssertEqual(rules["#banner"]?.contains("color: var(--error-text); background: var(--error-surface)"), true)
    }
}
