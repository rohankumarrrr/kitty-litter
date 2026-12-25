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
}
