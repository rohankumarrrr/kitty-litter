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
