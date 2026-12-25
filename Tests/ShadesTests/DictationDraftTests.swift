@testable import Shades
import TestSupport
import XCTest

final class DictationDraftTests: XCTestCase {
    private struct Take: Hashable {
        var draft = DictationDraft(typed: "start")
        var stream: [String] = []
        var kept: Set<String> = ["start"]
        var typed = 0
        var fixed = false

        func typing(_ change: (String, String) -> String) -> Take? {
            guard typed < 2 else { return nil }
            var next = self
            next.typed += 1
            let word = "typed\(next.typed)"
            next.draft.edited(to: change(draft.text, word))
            next.kept.insert(word)
            return next
        }
    }

    func testEveryOrderOfTalkingTypingAndFixingAWordKeepsEachWordOnce() throws {
        let explored = try explore(from: Take(), steps: [
            Step("say a word") { take in
                guard take.stream.count < 3 else { return nil }
                var next = take
                let word = "said\(take.stream.count + 1)"
                next.stream.append(word)
                next.kept.insert(word)
                next.draft.hear(next.stream.joined(separator: " "))
                return next
            },
            Step("type at the end") { $0.typing { "\($0) \($1)" } },
            Step("type right against the last word") { $0.typing { "\($0)\($1)" } },
            Step("type at the start") { $0.typing { "\($1) \($0)" } },
            Step("fix a word it heard") { take in
                guard !take.fixed, take.kept.contains("said1") else { return nil }
                var next = take
                next.fixed = true
                next.kept.remove("said1")
                next.kept.insert("mended")
                next.draft.edited(to: take.draft.text.replacingOccurrences(of: "said1", with: "mended"))
                return next
            },
        ], upTo: 8) { take in
            for word in take.kept.sorted() {
                let times = take.draft.text.components(separatedBy: word).count - 1
                if times != 1 { return "\"\(word)\" is there \(times) times in \"\(take.draft.text)\"" }
            }
            return take.fixed && take.draft.text.contains("said1") ? "the word you fixed came back in \"\(take.draft.text)\"" : nil
        }
        XCTAssertNil(explored.counterexample, explored.counterexample?.description ?? "")
        XCTAssertTrue(explored.reachedEveryState)
        XCTAssertGreaterThan(explored.statesSeen, 100)
    }

    func testTheCleanedUpWordsReplaceWhatWasHeardAndLeaveWhatYouTyped() {
        var draft = DictationDraft(typed: "Please")
        draft.hear("um check the build")
        draft.edited(to: "Please um check the build, today")
        draft.hear("Check the build")
        XCTAssertEqual(draft.text, "Please Check the build, today")
        XCTAssertEqual(draft.typed, "Please, today")
    }

    func testAWordYouFixedStaysFixedWhenTheRestIsCleanedUp() {
        var draft = DictationDraft(typed: "")
        draft.hear("tell steve the bild is")
        draft.edited(to: "tell steve the build is")
        draft.hear("Tell Steve, the bild is broken.")
        XCTAssertEqual(draft.text, "tell steve the build is broken.")
    }

    func testClearingTheBoxMidTakeKeepsOnlyWhatYouSayNext() {
        var draft = DictationDraft(typed: "")
        draft.hear("never mind that")
        draft.edited(to: "")
        draft.hear("never mind that ship it")
        XCTAssertEqual(draft.text, "ship it")
    }

    func testANewLineYouTypedBeforeTalkingIsKept() {
        var draft = DictationDraft(typed: "First\n")
        draft.hear("second")
        XCTAssertEqual(draft.text, "First\nsecond")
        XCTAssertEqual(draft.typed, "First\n")
    }
}
