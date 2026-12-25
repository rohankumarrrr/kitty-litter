@testable import Shades
import TestSupport
import XCTest

final class DictationDraftTests: XCTestCase {
    private struct Limits: Hashable {
        var typed = 0
        var heardAgain = 0
        var fixed = 0
    }

    private struct Take: Hashable {
        let script: [[String]]
        var left: Limits
        var draft = DictationDraft(typed: "start")
        var readings: [Int] = []
        var fixes: [Int: String] = [:]
        var typed: [String] = []

        var stream: String { zip(script, readings).map { $0[$1] }.joined(separator: " ") }

        func hearing(_ change: (inout Take) -> Void) -> Take {
            var next = self
            change(&next)
            next.draft.hear(next.stream)
            return next
        }

        func typing(_ change: (String, String) -> String?) -> Take? {
            let word = "typed\(typed.count + 1)"
            guard left.typed > 0, let new = change(draft.text, word) else { return nil }
            var next = self
            next.left.typed -= 1
            next.typed.append(word)
            next.draft.edited(to: new)
            return next
        }

        func fixing(_ index: Int, byLetter: Bool = false, _ change: (String) -> String) -> Take? {
            guard left.fixed > 0, index < readings.count, fixes[index] == nil, let place = places[index] else { return nil }
            let text = draft.text
            let word = change(String(text[place]))
            var rest = text[place.upperBound...]
            if word.isEmpty, rest.first == " " { rest = rest.dropFirst() }
            var next = self
            next.left.fixed -= 1
            next.fixes[index] = word
            for shown in byLetter ? word.indices.map({ String(word[...$0]) }) : [word] {
                next.draft.edited(to: "\(text[..<place.lowerBound])\(shown)\(rest)")
            }
            return next
        }

        func couldBe(_ index: Int) -> [String] { fixes[index].map { [$0] } ?? script[index] }

        var places: [Range<String.Index>?] {
            let text = draft.text
            var from = text.startIndex
            return readings.indices.map { index in
                let found = couldBe(index).filter { !$0.isEmpty }.compactMap { word in
                    Self.place(of: word, in: text, from: from)
                }.min { $0.lowerBound < $1.lowerBound }
                if let found { from = found.upperBound }
                return found
            }
        }

        private static func place(of word: String, in text: String, from start: String.Index) -> Range<String.Index>? {
            var from = start
            while let found = text.range(of: word, range: from..<text.endIndex) {
                let after = text[found.upperBound...]
                let opens = text[..<found.lowerBound].last?.isLetter != true
                if opens, after.first?.isLetter != true || after.hasPrefix("typed") { return found }
                from = found.upperBound
            }
            return nil
        }

        var problem: String? {
            var text = draft.text
            for word in ["start"] + typed {
                let times = text.components(separatedBy: word).count - 1
                if times != 1 { return "\"\(word)\" is there \(times) times in \"\(draft.text)\"" }
                text = text.replacingOccurrences(of: word, with: " ")
            }
            let said = readings.indices.map { couldBe($0).map(Self.words) }
            guard Self.words(text)[...].isOneOfEach(of: said[...]) else {
                return "\"\(draft.text)\" should have one of each of \(said)"
            }
            return nil
        }

        static func words(_ text: String) -> [String] {
            text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
        }
    }

    private static let talkingAndTyping: [Step<Take>] = [
        Step("say the next word") { take in
            guard take.readings.count < take.script.count else { return nil }
            return take.hearing { $0.readings.append(0) }
        },
        Step("type at the end") { $0.typing { "\($0) \($1)" } },
        Step("type right against the last word") { $0.typing { "\($0)\($1)" } },
        Step("type at the start") { $0.typing { "\($1) \($0)" } },
        Step("type between two words it heard") { take in
            guard let second = take.places.compactMap({ $0 }).dropFirst().first else { return nil }
            return take.typing { "\($0[..<second.lowerBound])\($1) \($0[second.lowerBound...])" }
        },
    ]

    private static func changing(_ index: Int) -> [Step<Take>] {
        [
            Step("it hears word \(index + 1) differently") { take in
                guard take.left.heardAgain > 0, index < take.readings.count else { return nil }
                return take.hearing {
                    $0.left.heardAgain -= 1
                    $0.readings[index] = 1 - $0.readings[index]
                }
            },
            Step("fix word \(index + 1) to something it never says") { $0.fixing(index) { _ in "mended" } },
            Step("fix word \(index + 1) to what it says another time") { take in
                take.fixing(index) { shown in take.script[index].first { $0 != shown } ?? shown }
            },
            Step("fix word \(index + 1) to something it never says, a letter at a time") { $0.fixing(index, byLetter: true) { _ in "mended" } },
            Step("fix word \(index + 1) to what it says another time, a letter at a time") { take in
                take.fixing(index, byLetter: true) { shown in take.script[index].first { $0 != shown } ?? shown }
            },
            Step("take word \(index + 1) out") { $0.fixing(index) { _ in "" } },
        ]
    }

    private static let steps = talkingAndTyping + (0..<3).flatMap(changing)

    private static let changed = ["for", "four"]
    private static let numbered = ["twenty five", "25"]
    private static let split = ["into", "in to"]
    private static let joined = ["all right", "alright"]
    private static let punctuated = ["meat", "Meet,"]

    private func checkEveryOrder(of scripts: [[[String]]], _ limits: Limits, file: StaticString = #filePath, line: UInt = #line) throws {
        for script in scripts {
            let explored = try explore(from: Take(script: script, left: limits), steps: Self.steps, upTo: 12) { $0.problem }
            XCTAssertNil(explored.counterexample, "\(script)\n\(explored.counterexample?.description ?? "")", file: file, line: line)
            XCTAssertTrue(explored.reachedEveryState, "\(script)", file: file, line: line)
            XCTAssertGreaterThan(explored.statesSeen, 100, "\(script)", file: file, line: line)
        }
    }

    func testEveryOrderOfTalkingTypingAndFixingAWordKeepsEachWordOnce() throws {
        try checkEveryOrder(
            of: [[Self.changed, Self.numbered], [Self.joined, Self.changed]],
            Limits(typed: 2, heardAgain: 0, fixed: 1)
        )
    }

    func testEveryOrderOfTheRecognizerChangingItsMindKeepsEachWordOnce() throws {
        try checkEveryOrder(
            of: [
                [Self.changed, Self.numbered], [Self.numbered, Self.changed], [Self.split, Self.punctuated],
                [Self.joined, Self.split], [Self.punctuated, Self.joined], [Self.changed, Self.changed],
            ],
            Limits(typed: 1, heardAgain: 2, fixed: 1)
        )
    }

    func testEveryOrderOfFixingTwoWordsItKeepsHearingDifferentlyKeepsEachWordOnce() throws {
        try checkEveryOrder(
            of: [
                [Self.changed, Self.numbered, Self.changed], [Self.punctuated, Self.numbered, Self.joined],
                [Self.split, Self.changed, Self.numbered],
            ],
            Limits(typed: 0, heardAgain: 2, fixed: 2)
        )
    }

    private func assertBox(
        _ steps: [(heard: String, box: String?)], endsAs expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        var draft = DictationDraft(typed: "")
        for step in steps {
            draft.hear(step.heard)
            if let box = step.box { draft.edited(to: box) }
        }
        XCTAssertEqual(draft.text, expected, file: file, line: line)
    }

    private func typeOver(_ old: String, with new: String, in draft: inout DictationDraft) throws {
        let place = try XCTUnwrap(draft.text.range(of: old))
        let start = draft.text[..<place.lowerBound], rest = draft.text[place.upperBound...]
        for end in new.indices { draft.edited(to: "\(start)\(new[...end])\(rest)") }
    }

    func testAFixYouTypeALetterAtATimeIsThereOnceWhenTheRecognizerAgreesWithIt() throws {
        for (heard, wrong, right, final) in [
            ("tell clod", "clod", "Claude", "Tell Claude."),
            ("use sequel", "sequel", "SQL", "Use SQL."),
            ("meet at to", "to", "two", "Meet at two."),
            ("open clod code", "clod code", "Claude Code", "Open Claude Code."),
            ("tell clod to ship", "clod", "Claude", "Tell Claude to ship"),
            ("use clod", "clod", "Cloud Kit", "Use Cloud Kit."),
            ("order 25", "25", "twenty five", "Order twenty five."),
            ("log into it", "into", "in to", "Log in to it"),
        ] {
            var draft = DictationDraft(typed: "")
            draft.hear(heard)
            try typeOver(wrong, with: right, in: &draft)
            let fixed = heard.replacingOccurrences(of: wrong, with: right)
            XCTAssertEqual(draft.text, fixed)
            draft.hear(final)
            XCTAssertEqual(draft.text, fixed)
            draft.hear("\(final.trimmingCharacters(in: .punctuationCharacters)) today")
            XCTAssertEqual(draft.text, "\(fixed) today")
        }
    }

    func testAWordYouTakeBackALetterAtATimeAndTypeAgainIsThereOnce() {
        var draft = DictationDraft(typed: "Hi, ")
        draft.hear("tell clod")
        for shown in ["Hi, tell clo", "Hi, tell cl", "Hi, tell c", "Hi, tell ", "Hi, tell C", "Hi, tell Cl", "Hi, tell Claude"] {
            draft.edited(to: shown)
        }
        draft.hear("Tell Claude to ship it.")
        XCTAssertEqual(draft.text, "Hi, tell Claude to ship it.")
    }

    func testGoingBackToAnEarlierFixStillCountsAsThatWord() throws {
        var draft = DictationDraft(typed: "")
        draft.hear("tell clod about sequel")
        try typeOver("clod", with: "Cloud", in: &draft)
        try typeOver("sequel", with: "SQL", in: &draft)
        try typeOver("Cloud", with: "Claude", in: &draft)
        draft.hear("Tell Claude about SQL.")
        XCTAssertEqual(draft.text, "tell Claude about SQL")
    }

    func testWhatYouTypeAfterAFixNeverSwallowsWhatYouSayNext() throws {
        var draft = DictationDraft(typed: "")
        draft.hear("tell clod")
        try typeOver("clod", with: "Claude", in: &draft)
        for shown in ["tell Claude,", "tell Claude, on", "tell Claude, on the", "tell Claude, on the list,"] { draft.edited(to: shown) }
        draft.hear("Tell Claude fix the bug.")
        XCTAssertEqual(draft.text, "tell Claude, on the list, fix the bug.")
    }

    func testALongTakeTakesNoMoreTimeForEachWordThanAShortOne() {
        let letters = Array("bcdfghjklm")
        func quickest(_ count: Int) -> Duration {
            let words = (0..<count).map { number in String(String(number).compactMap(\.wholeNumberValue).map { letters[$0] }) + "ord" }
            var draft = DictationDraft(typed: "")
            draft.hear(words.joined(separator: " "))
            draft.edited(to: "\(words.dropLast().joined(separator: " ")) mended")
            let again = (["um"] + words + ["then"]).joined(separator: " ")
            return (0..<3).map { _ in
                var take = draft
                let time = ContinuousClock().measure { take.hear(again) }
                XCTAssertEqual(take.text, "\(draft.text) then")
                return time
            }.min() ?? .zero
        }
        let short = quickest(150), long = quickest(750)
        XCTAssertLessThan(long / short, 12, "five times the words took \(long) against \(short)")
    }

    func testAFixTheRecognizerThenAgreesWithIsThereOnceAndLosesNothingAfterIt() {
        assertBox([("meet at for", "meet at four"), ("Meet at four for lunch", nil)], endsAs: "meet at four for lunch")
        assertBox(
            [("check the bill", "check the build"), ("Check the build and pay the bill", nil)],
            endsAs: "check the build and pay the bill"
        )
        assertBox(
            [
                ("tell steve twenty five for the bild", "tell steve twenty five for the build"),
                ("Tell Steve 25 for the build and ship it.", nil),
            ],
            endsAs: "tell steve twenty five for the build and ship it."
        )
    }

    func testWhatYouSayAfterAFixIsStillCleanedUp() {
        assertBox(
            [
                (
                    "um so i think we need twenty five boxes by the friday and uh tell sam",
                    "um so i think we need twenty five crates by the friday and uh tell sam"
                ),
                ("So I think we need 25 boxes by Friday and tell Sam.", nil),
            ],
            endsAs: "um so i think we need twenty five crates by Friday and tell Sam."
        )
        assertBox([("meet at to", "meat at to"), ("Meet at tomorrow's place.", nil)], endsAs: "meat at tomorrow's place.")
        assertBox(
            [("send it to example dot com", "mail it to example dot com"), ("Send it to example.com today.", nil)],
            endsAs: "mail it to example.com today."
        )
    }

    func testWhenItCantTellAWordIsKept() {
        assertBox([("the bill", "the build"), ("The lunch is here", nil)], endsAs: "the build lunch is here")
        assertBox([("check the bill", "check the build"), ("check the", nil)], endsAs: "check the build")
        assertBox([("check the bill", "check the build"), ("", nil)], endsAs: "check the build")
    }

    func testALineBreakAfterAFixedWordStays() {
        assertBox([("hi teem", "hi team"), ("Hi teem,\nThe build is green.", nil)], endsAs: "hi team\nThe build is green.")
        assertBox([("hi teem new line", "hi team new line"), ("Hi teem,\nThanks", nil)], endsAs: "hi team\nThanks")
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

private extension ArraySlice where Element == String {
    func isOneOfEach(of said: ArraySlice<[[String]]>) -> Bool {
        guard let first = said.first else { return isEmpty }
        return first.contains { starts(with: $0) && dropFirst($0.count).isOneOfEach(of: said.dropFirst()) }
    }
}
