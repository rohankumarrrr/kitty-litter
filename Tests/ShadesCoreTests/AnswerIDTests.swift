import Foundation
@testable import ShadesCore
import XCTest

final class AnswerIDTests: XCTestCase {
    private struct Asked: Decodable {
        var thread: String
        var run: String
        var kind: String
        var words: [String?]
        var id: String
    }

    private let noon = Date(timeIntervalSince1970: 1_750_000_000)

    private func repoFile(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(path)
    }

    private func ask(_ id: String, _ words: String = "Merge the tidy-up", in run: String?, readFromWords: Bool = false) -> InboxEntry {
        InboxEntry(id: id, kind: .decision, text: "row", threadID: "th-1", threadTitle: "Tidy", at: noon, ask: AskRequest(ask: words, readFromWords: readFromWords), askedIn: run)
    }

    private func idea(_ id: String, in run: String) -> IdeaEntry {
        IdeaEntry(id: id, idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "th-1", threadTitle: "Tidy", kittenID: "/k/alpha", at: noon, askedIn: run)
    }

    func testYourMacAndThePhoneHubCallOneRequestTheSameThing() throws {
        let asked = try JSONDecoder().decode([Asked].self, from: Data(contentsOf: repoFile("hub/test/answer-ids.json")))
        XCTAssertGreaterThan(asked.count, 5)
        for request in asked {
            let id = AnswerID.of(run: request.run, mark: AnswerID.mark(in: request.thread, request.kind, request.words))
            XCTAssertEqual(id, request.id, "AnswerID.swift and hub/src/answers.mjs must name one request the same, or an answer on each could both be taken")
            XCTAssertEqual(AnswerID.parts(of: id)?.run, request.run)
        }
        XCTAssertEqual(ask("change-1", in: "run-1").request, asked[0].id)
        XCTAssertEqual(ask("d-1", in: "run-1", readFromWords: true).request, asked[1].id)
        XCTAssertNil(AnswerID.parts(of: "shades-relay:1"))
        XCTAssertNil(AnswerID.parts(of: "shades-answer:only"))
    }

    private struct Said: Decodable {
        var ask: String?
        var readFromWords: Bool?
        var choice: ChoiceRequest?
        var idea: IdeaRequest?
        var value: String
        var note: String
    }

    func testYourMacAndThePhoneHubTellAThreadTheSameWordsForOneButton() throws {
        let said = try JSONDecoder().decode([Said].self, from: Data(contentsOf: repoFile("hub/test/answer-notes.json")))
        XCTAssertEqual(said.map(\.value), ["accept", "decline", "accept", "decline", "0", "1", "do", "later", "no"])
        for answer in said {
            let note: String
            if let choice = answer.choice {
                note = Prompts.choiceAnswered(choice, option: try XCTUnwrap(Int(answer.value)))
            } else if let idea = answer.idea {
                note = Prompts.ideaAnswered(idea, answer.value == "do" ? .doIt : answer.value == "later" ? .later : .no)
            } else {
                let ask = AskRequest(ask: try XCTUnwrap(answer.ask), readFromWords: answer.readFromWords == true)
                note = Prompts.askAnswered(ask, answer.value == "accept" ? .allowed : .denied)
            }
            XCTAssertEqual(note, answer.note, "Prompts+Changes.swift and hub/src/requests.mjs must say one answer the same, or neither can tell which button stood")
            XCTAssertEqual(PressedButton(in: note, on: answer.choice)?.value, answer.value)
        }
        XCTAssertNil(PressedButton(in: "They pressed Allow on your ask."), "only the app's own note says which button it was")
        XCTAssertNil(PressedButton(in: nil))
    }

    private struct Fingerprinted: Decodable {
        var idea: String
        var fingerprint: String
        var sameAs: String?
    }

    func testYourMacAndThePhoneHubTellIdeasApartTheSameWay() throws {
        let ideas = try JSONDecoder().decode([Fingerprinted].self, from: Data(contentsOf: repoFile("hub/test/idea-fingerprints.json")))
        XCTAssertGreaterThan(ideas.count, 20)
        for one in ideas {
            let filed = ChangeRequests.clipped(one.idea, to: ChangeRequests.ideaLimit)
            XCTAssertEqual(IdeaRequest.fingerprint(of: filed), one.fingerprint, "IdeaRequest.swift and hub/src/requests.mjs must tell ideas apart the same way, or one taken back could still be answered: \(one.idea)")
            if let sameAs = one.sameAs {
                XCTAssertTrue(IdeaRequest.isSame(one.idea, sameAs), "clipped boundary should match: \(one.idea)")
                XCTAssertTrue(IdeaRequest.isSame(sameAs, one.idea), "clipped boundary should match in reverse: \(sameAs)")
            }
        }
        XCTAssertFalse(IdeaRequest.isSame("Sort by date", "Sort by size"))
        XCTAssertFalse(IdeaRequest.isSame(String(repeating: "w", count: 199), String(repeating: "w", count: 301)))
        XCTAssertFalse(IdeaRequest.isSame("Sort" + String(repeating: "\u{2014}", count: 296) + "date", "Sorting date"))
    }

    func testAnIdeaTakenBackOrRaisedAgainLaterIsNoLongerTheOneOnItsCard() throws {
        let long = String(repeating: "Sort the list by date and then by name. ", count: 9)
        let filed = ChangeRequests.clipped(long, to: ChangeRequests.ideaLimit)
        XCTAssertNotEqual(filed, long)
        let phrase = "Sort the letters by date then group them by sender and mark unread items first for quick review every morning".split(separator: " ").map(String.init)
        let repeated = phrase + phrase + Array(phrase.prefix(12))
        let dashed = repeated.joined(separator: " \u{2014} ")
        let undashed = repeated.joined(separator: " ")
        let dashedFiled = ChangeRequests.clipped(dashed, to: ChangeRequests.ideaLimit)
        let singleWord = String(repeating: "w", count: 305)
        let singleWordFiled = ChangeRequests.clipped(singleWord, to: ChangeRequests.ideaLimit)
        let punctWord = String(repeating: "\u{2014}", count: 101) + String(repeating: "w", count: 250)
        let punctWordFiled = ChangeRequests.clipped(punctWord, to: ChangeRequests.ideaLimit)
        let padded = "Tidy" + String(repeating: "\u{2014}", count: 296) + "files"
        let paddedFiled = ChangeRequests.clipped(padded, to: ChangeRequests.ideaLimit)
        func block(_ fields: [String: String]) throws -> String {
            "```shades-request\n\(String(decoding: try JSONEncoder().encode(fields), as: UTF8.self))\n```"
        }
        for (written, shown, extras) in [
            ("Sort by date", "Sort by date", [String]()),
            (long, filed, [String]()),
            (dashed, dashedFiled, [undashed]),
            (singleWord, singleWordFiled, ["\"\(singleWord)\""]),
            (punctWord, punctWordFiled, [String(repeating: "w", count: 250)]),
            (padded, paddedFiled, ["Tidy files"]),
        ] {
            let entry = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: shown, why: "Faster", size: "small"), threadID: "th-1", threadTitle: "Tidy", at: noon, askedIn: "run-1")
            let answer = try XCTUnwrap(CardAnswer("Do it", pressed: entry.shown, on: entry))
            let asked = try block(["idea": written, "why": "Faster", "size": "small"])
            func standing(_ later: String?) -> ThreadRequests.Standing {
                ThreadRequests([ThreadTurn(run: "run-1", report: asked, answers: []), ThreadTurn(run: "run-2", report: later, answers: [])]).standing(of: answer)
            }
            XCTAssertEqual(standing(nil), .asks)
            XCTAssertEqual(standing(try block(["withdraw": "Sort by size"])), .asks, "that's another idea")
            for later in [written, shown, written.uppercased() + "!"] + extras {
                XCTAssertEqual(standing(try block(["withdraw": later])), .changed, later)
            }
            XCTAssertEqual(standing(asked), .changed)
            XCTAssertEqual(standing(try block(["idea": written.uppercased(), "why": "Tidier", "size": "large"])), .changed)
        }
    }

    func testWithdrawingMatchesAcrossCanonicallyEquivalentFormsAndSpaces() throws {
        let nfc = "Caf\u{00e9} menu"
        let nfd = "Cafe\u{0301}  menu"
        let askEntry = ask("a-1", nfc, in: "run-1")
        let askAnswer = try XCTUnwrap(CardAnswer("Allow", pressed: askEntry.shown, on: askEntry))
        let asked = "```shades-request\n{\"ask\":\"\(nfc)\"}\n```"
        let withdrawn = "```shades-request\n{\"withdraw\":\"\(nfd)\"}\n```"
        XCTAssertEqual(
            ThreadRequests([ThreadTurn(run: "run-1", report: asked, answers: []), ThreadTurn(run: "run-2", report: withdrawn, answers: [])]).standing(of: askAnswer),
            .changed
        )

        let options = [ChoiceRequest.Option(label: "A", does: "First"), ChoiceRequest.Option(label: "B", does: "Second")]
        let chooseEntry = InboxEntry(id: "c-1", kind: .decision, text: "Choose", threadID: "th-1", threadTitle: "Tidy", at: noon, choice: ChoiceRequest(choose: nfc, options: options, why: "Both work."), askedIn: "run-1")
        var inbox = Inbox(since: .distantPast)
        inbox.ask(askEntry, startedBy: .you, held: false)
        inbox.ask(chooseEntry, startedBy: .you, held: false)
        inbox.withdraw(nfd, file: nil, by: "th-1", at: noon)
        XCTAssertEqual(inbox.entries, [])
    }

    func testALaterActiveRunOrStoppedRunThatSpokeOfTheCardStopsAnswering() throws {
        let entry = ask("a-1", "Merge the tidy-up", in: "run-1")
        let answer = try XCTUnwrap(CardAnswer("Allow", pressed: entry.shown, on: entry))
        let asked = "```shades-request\n{\"ask\":\"Merge the tidy-up\"}\n```"
        let withdrawn = "```shades-request\n{\"withdraw\":\"Merge the tidy-up\"}\n```"
        XCTAssertEqual(
            ThreadRequests([
                ThreadTurn(run: "run-1", report: asked, answers: []),
                ThreadTurn(run: "run-2", report: nil, answers: [], spoken: [], isActive: true, isCompleted: false),
            ]).standing(of: answer),
            .changed
        )
        XCTAssertEqual(
            ThreadRequests([
                ThreadTurn(run: "run-1", report: asked, answers: []),
                ThreadTurn(run: "run-2", report: nil, answers: [], spoken: [withdrawn, "All done."], isActive: false, isCompleted: false),
            ]).standing(of: answer),
            .changed
        )
        XCTAssertEqual(
            ThreadRequests([
                ThreadTurn(run: "run-1", report: asked, answers: []),
                ThreadTurn(run: "run-2", report: "All done.", answers: [], spoken: [withdrawn, "All done."], isActive: false, isCompleted: true),
            ]).standing(of: answer),
            .changed
        )
        XCTAssertEqual(
            ThreadRequests([
                ThreadTurn(run: "run-1", report: asked, answers: []),
                ThreadTurn(run: "run-2", report: nil, answers: [], spoken: ["Looking."], isActive: false, isCompleted: false),
            ]).standing(of: answer),
            .asks
        )

        let plain = ask("a-2", "Merge the tidy-up", in: "run-1", readFromWords: true)
        let plainAnswer = try XCTUnwrap(CardAnswer("Allow", pressed: plain.shown, on: plain))
        XCTAssertEqual(
            ThreadRequests([
                ThreadTurn(run: "run-1", report: "Can I merge?", answers: []),
                ThreadTurn(run: "run-2", report: nil, answers: [], spoken: ["Stopped partway."], isActive: false, isCompleted: false),
            ]).standing(of: plainAnswer),
            .changed
        )
    }

    private struct Written: Decodable {
        var what: String
        var reply: String
        var requests: [[String?]]
    }

    private func words(of request: ChangeRequests.Request) -> [String?] {
        if let withdrawn = request.withdrawn { return ["withdraw", withdrawn] }
        return request.words ?? ["needs", "mac"]
    }

    func testYourMacAndThePhoneHubReadTheSameRequestsInOneReply() throws {
        let written = try JSONDecoder().decode([Written].self, from: Data(contentsOf: repoFile("hub/test/request-blocks.json")))
        XCTAssertGreaterThan(written.count, 90)
        for one in written {
            let read = ChangeRequests.all(in: one.reply).compactMap { try? $0.get() }.map(words)
            XCTAssertEqual(read, one.requests, "\(one.what): ChangeRequest.swift and hub/src/requests.mjs must read one reply the same, or one request could be two cards")
        }
    }

    func testARequestWithAKeyTwiceSaysSo() {
        let twice = ChangeRequests.all(in: "```shades-request\n{\"ask\": \"Merge it\", \"\\u0061sk\": \"Send it\"}\n```")
        XCTAssertEqual(twice, [.failure(ChangeRequests.Problem("It has the same key twice, so it could be read two ways.", kind: .ask))])
    }

    func testYourMacAndThePhoneHubKnowTheSameHiddenLetters() throws {
        let ranges = try JSONDecoder().decode([String].self, from: Data(contentsOf: repoFile("hub/test/hidden-letters.json"))).map { range in
            let ends = try range.split(separator: "-").map { try XCTUnwrap(UInt32($0, radix: 16)) }
            return ends[0]...(ends.last ?? ends[0])
        }
        var listed = Set<UInt32>()
        for range in ranges { listed.formUnion(range) }
        var wrong: [String] = []
        for code in UInt32(0)...0x10FFFF {
            guard let letter = Unicode.Scalar(code), letter.properties.generalCategory != .unassigned || listed.contains(code) else { continue }
            if ChangeRequests.hides(text: String(letter)) != listed.contains(code) { wrong.append(String(code, radix: 16)) }
        }
        XCTAssertEqual(wrong, [], "ChangeRequests.hides and hub/test/hidden-letters.json differ, and hub/src/hidden.mjs must say the same")
        XCTAssertTrue(ChangeRequests.hides(text: "\u{378}"), "a letter that isn't one yet can't be shown")
    }

    private struct Proven: Decodable {
        struct Change: Decodable {
            var file: String
            var replace: String?
            var with: String
            var why: String?
            var before: String?
            var opensScreenBlock: [String]?
            var widens: [String]?
            var review: String?
            var problem: String?
        }

        var id: String
        var threadID: String
        var kind: String?
        var text: String?
        var answer: String?
        var change: Change?
        var ask: AskRequest?
        var choice: ChoiceRequest?
        var idea: IdeaRequest?
        var run: String?
        var request: String?
        var proof: String
    }

    func testYourMacAndThePhoneHubProveOneCardTheSame() throws {
        struct Cards: Decodable { var cards: [Proven] }
        let cards = try JSONDecoder().decode(Cards.self, from: Data(contentsOf: repoFile("hub/test/shown-cards.json"))).cards
        XCTAssertGreaterThan(cards.count, 20)
        for card in cards {
            let shown: ShownCard
            let request: String?
            if let idea = card.idea {
                let entry = IdeaEntry(id: card.id, idea: idea, threadID: card.threadID, threadTitle: "Tidy", at: noon, askedIn: card.run)
                (shown, request) = (entry.shown, entry.request)
            } else {
                let change = card.change.map { written in
                    var change = ChangeRequest(file: written.file, replace: written.replace, with: written.with, why: written.why)
                    change.before = written.before
                    change.opensScreenBlock = written.opensScreenBlock ?? []
                    change.widens = written.widens ?? []
                    change.review = written.review
                    change.problem = written.problem
                    return change
                }
                let entry = InboxEntry(
                    id: card.id, kind: try XCTUnwrap(InboxEntry.Kind(rawValue: card.kind ?? "")), text: card.text ?? "", threadID: card.threadID,
                    threadTitle: "Tidy", at: noon, answer: card.answer, change: change, ask: card.ask, choice: card.choice, askedIn: card.run
                )
                (shown, request) = (entry.shown, entry.request)
            }
            XCTAssertEqual(request, card.request)
            XCTAssertEqual(shown, ShownCard(id: card.id, proof: card.proof), "ShownCard.swift and hub/src/cards.mjs must prove one card the same: \(card)")
        }
    }

    func testAnAnswerWhoseRunIsntKnownIsNeitherOlderNorNewerThanTheAsking() throws {
        let entry = ask("change-1", in: "run-2")
        let mark = try XCTUnwrap(entry.request.flatMap(AnswerID.parts)).mark
        let answer = try XCTUnwrap(CardAnswer("They pressed it.", pressed: entry.shown, on: entry))
        func standing(_ sent: [(asked: String, run: String?)]) -> ThreadRequests.Standing {
            let turns = ["run-1", "run-2", "run-3", nil].map { run in
                ThreadTurn(
                    run: run, report: run == "run-2" ? "```shades-request\n{\"ask\": \"Merge the tidy-up\"}\n```" : nil,
                    answers: sent.filter { $0.run == run }.map { HeldAnswer(id: AnswerID.of(run: $0.asked, mark: mark), text: "They pressed it.") }
                )
            }
            return ThreadRequests(turns).standing(of: answer)
        }
        XCTAssertEqual(standing([]), .asks)
        XCTAssertEqual(standing([("run-1", "run-1")]), .asks, "it came before")
        XCTAssertEqual(standing([("run-1", "run-3")]), .answered("They pressed it."), "it came after")
        XCTAssertEqual(standing([("run-1", nil)]), .cantTell)
        XCTAssertEqual(standing([("run-2", nil)]), .answered("They pressed it."), "it has the ID of this very asking")
        XCTAssertEqual(standing([("run-1", nil), ("run-2", "run-3")]), .answered("They pressed it."))
    }

    func testAStaleReadMissingAReaskRunNeverMatchesAnEarlierAskingsAnswer() throws {
        let first = ask("change-1", in: "run-1")
        let reask = ask("change-2", in: "run-3")
        let answer = try XCTUnwrap(CardAnswer("They pressed it.", pressed: reask.shown, on: reask))
        let report = "```shades-request\n{\"ask\": \"Merge the tidy-up\"}\n```"
        let staleTurns = [
            ThreadTurn(run: "run-1", report: report, answers: []),
            ThreadTurn(run: "run-2", report: nil, answers: [HeldAnswer(id: try XCTUnwrap(first.request), text: "They pressed it.")]),
        ]
        XCTAssertEqual(ThreadRequests(staleTurns).standing(of: answer), .cantTell)
    }

    func testEarlierActiveRunOrEmptyReadAskingNeverStillAsks() throws {
        let entry = ask("change-1", in: "run-2")
        let answer = try XCTUnwrap(CardAnswer("They pressed it.", pressed: entry.shown, on: entry))
        let report = "```shades-request\n{\"ask\": \"Merge the tidy-up\"}\n```"
        let earlierActive = [
            ThreadTurn(run: "run-1", report: nil, answers: [], isActive: true, isCompleted: false),
            ThreadTurn(run: "run-2", report: report, answers: []),
            ThreadTurn(run: "run-3", report: "Still here.", answers: []),
        ]
        XCTAssertEqual(ThreadRequests(earlierActive).standing(of: answer), .changed)

        let plain = InboxEntry(
            id: "read-1", kind: .decision, text: "Asks", threadID: "th-1", threadTitle: "Tidy", at: noon,
            ask: AskRequest(ask: "Merge the tidy-up", readFromWords: true), askedIn: "run-2"
        )
        let plainAnswer = try XCTUnwrap(CardAnswer("Allow", pressed: plain.shown, on: plain))
        let emptyAsking = [
            ThreadTurn(run: "run-1", report: "Hi.", answers: []),
            ThreadTurn(run: "run-2", report: nil, answers: [], spoken: []),
        ]
        XCTAssertEqual(ThreadRequests(emptyAsking).standing(of: plainAnswer), .changed)
        let spokenAsking = [
            ThreadTurn(run: "run-1", report: "Hi.", answers: []),
            ThreadTurn(run: "run-2", report: "Can I merge?", answers: []),
        ]
        XCTAssertEqual(ThreadRequests(spokenAsking).standing(of: plainAnswer), .asks)
    }

    func testHowManyTriesT3RefusedIsKeptOnlyWhileTheRequestIsOpen() throws {
        var inbox = Inbox(since: .distantPast)
        let first = ask("change-1", in: "run-1")
        let second = ask("change-2", "Send the note", in: "run-1")
        for card in [first, second] { inbox.ask(card, startedBy: .you, held: false) }
        inbox.refusedTry(2, of: try XCTUnwrap(first.request))
        inbox = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox))
        XCTAssertEqual(inbox.triesRefused(of: try XCTUnwrap(first.request)), 2, "a restart never forgets it")
        inbox.remove(first.id, because: .denied, at: noon)
        inbox.refusedTry(1, of: try XCTUnwrap(second.request))
        XCTAssertEqual(inbox.triesRefused(of: try XCTUnwrap(first.request)), 0)
        XCTAssertEqual(inbox.triesRefused(of: try XCTUnwrap(second.request)), 1)
    }

    func testACardFromBeforeThisStillHasAnIDOfItsOwn() {
        let first = ask("change-1", in: nil).request
        XCTAssertEqual(first, ask("change-1", in: nil).request)
        XCTAssertNotEqual(first, ask("change-2", in: nil).request)
    }

    func testARequestYouAnsweredOnYourPhoneIsNeverFiledAsACardAfterwards() throws {
        var inbox = Inbox(since: .distantPast)
        let card = ask("change-1", in: "run-1")
        XCTAssertTrue(inbox.settle(try XCTUnwrap(card.request), in: "th-1", at: noon))
        inbox = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox))
        inbox.ask(card, startedBy: .you, held: false)
        XCTAssertEqual(inbox.entries, [], "the run it answered is read after your Mac wakes")

        inbox.ask(ask("change-2", in: "run-2"), startedBy: .you, held: false)
        XCTAssertEqual(inbox.entries.map(\.id), ["change-2"], "asking again later is a new request")
    }

    func testAnsweringTheNewerAskingAlsoTakesTheOlderCardOfTheSameAsk() throws {
        var inbox = Inbox(since: .distantPast)
        inbox.ask(ask("change-1", in: "run-1"), startedBy: .you, held: false)
        let newer = ask("change-2", in: "run-2")
        inbox.settle(try XCTUnwrap(newer.request), in: "th-1", at: noon)
        XCTAssertEqual(inbox.entries.map(\.id), ["change-1"])
        inbox.ask(newer, startedBy: .you, held: false)
        XCTAssertEqual(inbox.entries, [])
    }

    func testANoToAnIdeaOnYourPhoneHoldsForAMonthEvenIfYourMacHadntReadItYet() {
        var inbox = Inbox(since: .distantPast)
        inbox.settle(idea("idea-1", in: "run-1").request, in: "th-1", saidNo: true, at: noon)
        XCTAssertFalse(inbox.fileIdea(idea("idea-1", in: "run-1"), at: noon))
        XCTAssertFalse(inbox.fileIdea(idea("idea-2", in: "run-2"), at: noon.addingTimeInterval(24 * 3600)), "it isn't raised again within 30 days")
        XCTAssertTrue(inbox.isIdeaSuppressed("Sort by date", by: "/k/alpha", at: noon))
    }

    func testANoHoldsForAMonthWhetherYourMacHearsItFromTheThreadOrThePhoneHubFirst() {
        for isFiledFirst in [true, false] {
            for saidNoFirst in [true, false] {
                var inbox = Inbox(since: .distantPast)
                let first = idea("idea-1", in: "run-1")
                if isFiledFirst { inbox.fileIdea(first, at: noon) }
                inbox.settle(first.request, in: "th-1", saidNo: saidNoFirst, at: noon)
                inbox.settle(first.request, in: "th-1", saidNo: !saidNoFirst, at: noon)
                if !isFiledFirst { inbox.fileIdea(first, at: noon) }
                XCTAssertEqual(inbox.ideas, [])
                XCTAssertFalse(inbox.fileIdea(idea("idea-2", in: "run-5"), at: noon.addingTimeInterval(24 * 3600)), "filed first \(isFiledFirst), said No first \(saidNoFirst)")
            }
        }
    }

    func testARequestIsTheSameHoweverItsWordsAreSpacedButNeverWhenTheyreOtherWords() {
        XCTAssertEqual(ask("a", "Merge  PR 12\n", in: "run-1").request, ask("b", "Merge PR 12", in: "run-1").request)
        XCTAssertNotEqual(ask("a", "Merge PR 1 2", in: "run-1").request, ask("b", "Merge PR 12", in: "run-1").request)
    }

    func testAnythingACardShowsIsPartOfWhatAPressOnItAnswers() {
        func row(_ change: ChangeRequest? = nil, _ ask: AskRequest? = nil, _ choice: ChoiceRequest? = nil, text: String = "row", run: String = "run-1") -> ShownCard {
            InboxEntry(id: "card", kind: .decision, text: text, threadID: "th-1", threadTitle: "Tidy", at: noon, change: change, ask: ask, choice: choice, askedIn: run).shown
        }
        func change(_ edit: (inout ChangeRequest) -> Void = { _ in }) -> ShownCard {
            var change = ChangeRequest(file: "~/k/.claude/settings.json", replace: "a", with: "b", why: "To build.")
            edit(&change)
            return row(change)
        }
        let changes = [
            change(), change { $0.file = "~/s/.claude/settings.json" }, change { $0.replace = "c" }, change { $0.with = "c" }, change { $0.why = nil },
            change { $0.before = "{}" }, change { $0.problem = "It's gone." }, change { $0.review = "I'd allow it." },
            change { $0.widens = ["Lets it write anywhere."] }, change { $0.opensScreenBlock = ["Lets it write anywhere."] },
        ]
        func choice(_ choose: String = "When?", _ options: [String] = ["Today", "Ships it.", "Friday", "Waits."], why: String = "It's ready.", review: String? = nil) -> ShownCard {
            let pairs = stride(from: 0, to: options.count, by: 2).map { ChoiceRequest.Option(label: options[$0], does: options[$0 + 1]) }
            return row(nil, nil, ChoiceRequest(choose: choose, options: pairs, why: why, review: review))
        }
        let choices = [
            choice(), choice("Where?"), choice(why: "It's late."), choice(review: "I'd wait."), choice(why: "It's late.", review: "I'd wait."),
            choice("When?", ["Friday", "Waits.", "Today", "Ships it."]), choice("When?", ["Today", "Ships half.", "Friday", "Waits."]), choice("When?", ["Now", "Ships it.", "Friday", "Waits."]),
        ]
        let asks = [
            row(nil, AskRequest(ask: "Send it", readFromWords: false)), row(nil, AskRequest(ask: "Send them", readFromWords: false)),
            row(nil, AskRequest(ask: "Send it", why: "It's ready.", readFromWords: false)), row(nil, AskRequest(ask: "Send it", review: "I'd allow it.", readFromWords: false)),
            row(nil, AskRequest(ask: "Send it", readFromWords: false), run: "run-2"),
            row(nil, AskRequest(ask: "Send it", readFromWords: true)), row(nil, AskRequest(ask: "Send it", readFromWords: true), text: "Send it?"),
        ]
        let ideas = [IdeaRequest(idea: "Sort", why: "Faster", size: "small"), IdeaRequest(idea: "Filter", why: "Faster", size: "small"),
                     IdeaRequest(idea: "Sort", why: "Tidier", size: "small"), IdeaRequest(idea: "Sort", why: "Faster", size: "large"),
                     IdeaRequest(idea: "Sort", why: "Faster", size: "small", review: "I'd do it.")]
            .map { IdeaEntry(id: "card", idea: $0, threadID: "th-1", threadTitle: "Tidy", at: noon, askedIn: "run-1").shown }
        let approvals = [(ApprovalKind.command, "Run: ls"), (.command, "Run: ls -a"), (.fileRead, "Run: ls")]
            .map { ApprovalRequest(id: "card", threadID: "th-1", threadTitle: "Tidy", kind: $0.0, summary: $0.1, createdAt: noon).shown }
        func question(_ text: String = "Which?", _ options: [String] = ["A", "B"], values: [String] = ["1", "2"], own: Bool = false, several: Bool = false) -> ShownCard {
            let form = AnswerForm(parts: [AnswerForm.Part(key: "k", text: text, options: options, values: values, takesOwnWords: own, picksSeveral: several)])
            return AgentQuestion(id: "card", threadID: "th-1", threadTitle: "Tidy", text: text, options: options, form: form).shown
        }
        let questions = [question(), question("What?"), question("Which?", ["B", "A"]), question(values: ["2", "1"]), question(own: true), question(several: true)]
        let all = changes + choices + asks + ideas + approvals + questions + [row(), row(text: "another")]
        XCTAssertEqual(Set(all.map(\.id)), ["card"])
        XCTAssertEqual(Set(all.map(\.proof)).count, all.count, "two cards that show different things can't be told apart")
        XCTAssertEqual(change(), changes[0])
        XCTAssertEqual(choice(), choices[0])
        XCTAssertEqual(question(), questions[0])
    }

    func testARequestYouAnsweredIsForgottenInTime() throws {
        var inbox = Inbox(since: .distantPast)
        let card = ask("change-1", in: "run-1")
        inbox.ask(card, startedBy: .you, held: false)
        inbox.answerDidntGo(card.id, at: noon)
        XCTAssertFalse(inbox.isSettled(card.request), "it may not have got there")
        inbox.remove(card.id, because: .denied, at: noon)
        XCTAssertTrue(inbox.isSettled(card.request))
        inbox.settle("shades-answer:run-9:0", in: "th-9", at: noon.addingTimeInterval(40 * 24 * 3600))
        XCTAssertEqual(Set(inbox.settledRequests.keys), ["shades-answer:run-9:0"])
    }

    func testLegacyCardDistinguishesPermanentUnknownLegacyFromTransientUnassociatedAlikeAnswer() throws {
        let entry = ask("change-1", in: "run-1")
        let mark = try XCTUnwrap(entry.request.flatMap(AnswerID.parts)).mark
        let legacy = CardAnswer(carriedOut: UnsentAnswer(id: AnswerID.of(run: "card-legacy", mark: mark), threadID: "th-1", text: "Allow", at: noon, isOnServer: false))
        let report = "```shades-request\n{\"ask\": \"Merge the tidy-up\"}\n```"
        let alikeKnown = HeldAnswer(id: AnswerID.of(run: "run-1", mark: mark), text: "Deny")

        let permanentMissing = [
            ThreadTurn(run: "run-1", report: nil, answers: []),
            ThreadTurn(run: "run-2", report: nil, answers: [alikeKnown]),
        ]
        XCTAssertEqual(ThreadRequests(permanentMissing).standing(of: legacy), .unknownLegacy)

        let transientMissing = [
            ThreadTurn(run: "run-1", report: nil, answers: []),
            ThreadTurn(run: nil, report: nil, answers: [alikeKnown]),
        ]
        XCTAssertEqual(ThreadRequests(transientMissing).standing(of: legacy), .cantTell)

        let transientWithTurn = [
            ThreadTurn(run: "run-1", report: report, answers: []),
            ThreadTurn(run: nil, report: nil, answers: [alikeKnown]),
        ]
        XCTAssertEqual(ThreadRequests(transientWithTurn).standing(of: legacy), .cantTell)
    }
}
