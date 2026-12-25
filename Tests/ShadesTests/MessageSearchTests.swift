import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class MessageSearchTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    private func thread(_ id: String, title: String = "Work", project: String = "/k/steve") -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: project)
    }

    private func book(_ said: [String: [Exchange]], talks: [String] = [], sent: [SentMessage] = []) -> ChannelBook {
        ChannelBook.build(
            kittens: [steve],
            threads: said.keys.sorted().map { talks.contains($0) ? thread($0, title: "Question", project: "/shades/router") : thread($0) },
            transcripts: said,
            isReading: false, unreadable: 0, cantReachT3: false,
            sent: sent,
            withShades: Set(talks)
        )
    }

    private func exchange(_ id: String, ask: String, reply: String, minutes: TimeInterval) -> Exchange {
        Exchange(id: id, asker: .you, askedAt: at.addingTimeInterval(minutes * 60), ask: ask, reply: reply, repliedAt: at.addingTimeInterval(minutes * 60 + 1))
    }

    func testItFindsTheWordsAMessageShowsNotTheMarkdownTheyWereWrittenIn() throws {
        let reply = "I'd use **Silkscreen**. See [the billing page](https://example.com/billing), and https://github.com/example/kittens/pull/31 is merged."
        let book = book(["a": [exchange("e1", ask: "Which font?", reply: reply, minutes: 0)]])

        let found = try XCTUnwrap(MessageSearch.find("silkscreen", in: book, limit: 8).found.first)
        XCTAssertEqual(found.message.id, "e1:reply")
        XCTAssertFalse(found.snippet.contains("*"), "it shows the words as Messages draws them")
        let marked = (found.snippet as NSString).substring(with: try XCTUnwrap(found.marks.first))
        XCTAssertEqual(marked, "Silkscreen")
        XCTAssertEqual(MessageSearch.find("billing page", in: book, limit: 8).found.count, 1)
        XCTAssertEqual(MessageSearch.find("kittens #31", in: book, limit: 8).found.count, 1, "a pull request's chip is found by what it says")

        XCTAssertTrue(MessageSearch.find("**Silkscreen**", in: book, limit: 8).found.isEmpty, "not the markdown")
        XCTAssertTrue(MessageSearch.find("example.com", in: book, limit: 8).found.isEmpty, "nor where a link with words of its own goes")
        XCTAssertTrue(MessageSearch.find("pull/31", in: book, limit: 8).found.isEmpty)
    }

    func testItReadsStarsUnderscoresAndTildesTheWayMessagesDrawsThem() {
        let said = [
            "It's 5 * 3 * 2, or about ~30.",
            "Look in ~/kittens and ~/notes for it.",
            "Match *.swift, *.md and `**/*.mjs` too.",
            "Call _private, snake_case_name and __init__ here.",
            "It's **bold**, *slanted*, ***both***, _this_, __that__ and ~~gone~~.",
            "**Bold with *more* inside** and *one **two** three*",
            "A star* and a dagger**, *unclosed",
            "**It runs over\na line** and goes on.",
            "* one *starred* item\n* two 2 * 2",
            "> Quoted **words** and 4 * 4",
            "Between ~5 and ~10 minutes, not ~~~that",
            "See **https://example.com/spec** and _https://example.com/a_b_.",
            "[a **bold** link](https://example.com) and **[another](https://example.com)**",
            #"An escaped \*star\* and a \_line\_ stay."#,
            "Is*it*so and a_b_c, **\"quoted\"** and (*aside*)",
            "First *open\n\nand* next",
        ]
        for text in said {
            let drawn = Markup(text).blocks.map { ($0.spans ?? []).map(\.text).joined() }.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            XCTAssertEqual(MessageSearch.plain(text), drawn, text)
        }
        XCTAssertEqual(MessageSearch.plain("Look in ~/kittens, 5 * 3"), "Look in ~/kittens, 5 * 3")
    }

    func testAMessageFullOfMarksThatNeverPairTakesNoLongerThanItsLengthSays() {
        func quickest(_ marks: Int) -> UInt64 {
            let text = String(repeating: "*a b_ ", count: marks)
            return (0..<5).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                XCTAssertEqual(MessageSearch.plain(text).count, text.count - 1)
                return DispatchTime.now().uptimeNanoseconds - start
            }.min() ?? 0
        }
        let short = quickest(1000), long = quickest(6000)
        XCTAssertLessThan(long, short * 15, "six times the length took \(long / max(short, 1)) times as long")
    }

    func testEveryWordHasToBeThereInAnyCaseAndTheNewestComeFirst() {
        let book = book([
            "a": [exchange("old", ask: "Is the café open?", reply: "Yes, till six.", minutes: 0)],
            "b": [exchange("new", ask: "Did the cafe menu change?", reply: "Only the prices.", minutes: 10)],
        ])
        XCTAssertEqual(MessageSearch.find("CAFE", in: book, limit: 8).found.map(\.message.id), ["new:ask", "old:ask"], "accents and case don't matter")
        XCTAssertEqual(MessageSearch.find("cafe menu", in: book, limit: 8).found.map(\.message.id), ["new:ask"], "every word")
        XCTAssertEqual(MessageSearch.find("menu cafe", in: book, limit: 8).found.map(\.message.id), ["new:ask"], "in any order")

        let one = MessageSearch.find("cafe", in: book, limit: 1)
        XCTAssertEqual(one.found.map(\.message.id), ["new:ask"])
        XCTAssertTrue(one.more, "it says when there are more than it shows")
        XCTAssertFalse(MessageSearch.find("cafe", in: book, limit: 2).more)
        XCTAssertTrue(MessageSearch.find("c", in: book, limit: 8).found.isEmpty, "one letter isn't a search yet")
    }

    func testAThreadsMessageOpensInItsThreadAndALooseOneInItsChannel() throws {
        let loose = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Remind me about the invoice", at: at, threadID: "", threadTitle: "")
        let book = book(["a": [exchange("e1", ask: "Tidy the invoice template", reply: "Done.", minutes: 0)]], sent: [SentMessage(channel: .shades, message: loose)])
        let found = MessageSearch.find("invoice", in: book, limit: 8).found
        XCTAssertEqual(found.map(\.message.id), ["sent-1:ask", "e1:ask"])
        XCTAssertEqual(found.map(\.selection), [.channel(.shades), .thread("a", in: .channel(.of(steve)))])
    }

    func testALongSnippetStartsNearTheWordsAndSaysWhereItsCut() throws {
        let filler = Array(repeating: "Nothing else on the page changed.", count: 8).joined(separator: " ")
        let book = book(["a": [exchange("e1", ask: "How did it go?", reply: "\(filler) The coupon box moved. \(filler)", minutes: 0)]])
        let found = try XCTUnwrap(MessageSearch.find("coupon", in: book, limit: 8).found.first)
        XCTAssertTrue(found.snippet.hasPrefix("…") && found.snippet.hasSuffix("…"))
        XCTAssertLessThan(found.snippet.count, 150)
        XCTAssertTrue(found.snippet.contains("The coupon box moved."))
    }

    func testWordsThatOverlapAreBoldTogetherWhicheverWayTheyreTyped() throws {
        let book = book(["a": [exchange("e1", ask: "Which font?", reply: "Silkscreen is fine.", minutes: 0)]])
        for query in ["silk silkscreen", "silkscreen silk"] {
            let found = try XCTUnwrap(MessageSearch.find(query, in: book, limit: 8).found.first)
            XCTAssertEqual(found.marks, [NSRange(location: 0, length: 10)], query)
            XCTAssertEqual(PhoneFound(query, in: book, now: at).found.first?.marks, [[0, 10]], "the phone's page skips a mark inside another")
        }
    }

    func testEachMessagesMarkdownIsReadOnceHoweverOftenItsSearched() {
        let reply = "I opened https://github.com/example/shop/pull/412 for it. See [the notes](https://example.com/notes).\n\n```swift\nlet total = 1\n```"
        let said = (0..<40).map { index in exchange("e\(index)", ask: "Step \(index)", reply: reply, minutes: Double(index)) }
        let book = book(["a": said])
        let plainWords = PlainWords()
        XCTAssertTrue(MessageSearch.find("swift", in: book, limit: 8, reading: plainWords).found.isEmpty, "a code block's language isn't something it says")
        XCTAssertEqual(plainWords.reads, 40)
        XCTAssertTrue(MessageSearch.find("swift", in: book, limit: 8, reading: plainWords).found.isEmpty)
        XCTAssertTrue(MessageSearch.find("github", in: book, limit: 8, reading: plainWords).found.isEmpty)
        XCTAssertEqual(MessageSearch.find("total", in: book, limit: 8, reading: plainWords).found.count, 8)
        XCTAssertEqual(plainWords.reads, 40, "typing on, and searching again as threads come in, reads nothing twice")

        let more = self.book(["a": said + [exchange("e40", ask: "Step 40", reply: reply, minutes: 40)]])
        _ = MessageSearch.find("swift", in: more, limit: 8, reading: plainWords)
        XCTAssertEqual(plainWords.reads, 41, "only what's new")
    }

    func testItReadsAheadOffTheMainThreadSoTheFirstSearchDoesntWait() async {
        let said = (0..<40).map { index in exchange("e\(index)", ask: "Step \(index)", reply: "Use **Silkscreen** in `h1`.", minutes: Double(index)) }
        let book = book(["a": said])
        let plainWords = PlainWords()
        plainWords.readAhead(book)
        await until { plainWords.reads >= 80 }
        XCTAssertEqual(plainWords.reads, 80, "every message with words, asks and replies alike")
        XCTAssertEqual(MessageSearch.find("silkscreen h1", in: book, limit: 8, reading: plainWords).found.count, 8)
        XCTAssertEqual(plainWords.reads, 80, "the search itself read nothing")
    }

    func testReadingAheadLeavesTheMainThreadAtOnceOnALoadLikeARealOne() {
        let talks = Set(DemoBusy.threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        let build = { ChannelBook.build(kittens: Demo.kittens, threads: DemoBusy.threads, transcripts: DemoBusy.transcripts, isReading: false, unreadable: 0, cantReachT3: false, withShades: talks, said: { $0 }) }
        var book = build()
        let plainWords = PlainWords()
        var aheads: [Double] = []
        var builds: [Double] = []
        for _ in 0..<8 {
            aheads.append(Self.seconds { plainWords.readAhead(book) })
            builds.append(Self.seconds { book = build() })
        }
        XCTAssertLessThan(aheads.min()!, builds.min()! / 10, "\(aheads.min()!)s to read ahead against \(builds.min()!)s to build what it reads")
    }

    private static func seconds(_ work: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    }

    func testAPhoneFindsOnlyTheCatsOwnWorkYouShowedThereAndCallsItByYourWords() throws {
        let fix = AgentThread(id: "w", title: "Fix: Safari pricing page", projectTitle: nil, status: .completed, model: "m", updatedAt: at)
        let toCat = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Is the coupon box on this page?", at: at.addingTimeInterval(120), threadID: "", threadTitle: "")
        func book(onPhone: Set<String>) -> ChannelBook {
            ChannelBook.build(
                kittens: [steve], threads: [fix],
                transcripts: ["w": [exchange("e1", ask: "Move the coupon box", reply: "The coupon box sits under the summary.", minutes: 0)]],
                isReading: false, unreadable: 0, cantReachT3: false,
                sent: [SentMessage(channel: .shades, message: toCat)],
                catsWork: ["w"], onPhone: onPhone
            )
        }
        XCTAssertEqual(MessageSearch.find("coupon", in: book(onPhone: ["w"]), limit: 8).found.map(\.message.id), ["sent-1:ask", "e1:reply", "e1:ask"], "the window has the whole DM")

        let phone = PhoneFound("coupon", in: book(onPhone: ["w"]), now: at)
        XCTAssertEqual(phone.found.map(\.id), ["e1:reply", "e1:ask"], "a phone has only the work you showed there, never what you said to the cat")
        XCTAssertFalse(phone.found.contains { $0.detail.contains("Safari") }, "its title came from your screen")
        XCTAssertTrue(phone.found.allSatisfy { $0.detail.hasPrefix("Move the coupon box") }, "so it's called by your words, as the page calls it")
        XCTAssertTrue(PhoneFound("coupon", in: book(onPhone: []), now: at).found.isEmpty, "and none of it until you show it")
    }

    func testAPhoneOnlyFindsWhatItCanOpenAndNeverTheCatsDM() throws {
        let book = book([
            "a": [exchange("e1", ask: "Which plan is cheapest?", reply: "Starter.", minutes: 0)],
            "r": [exchange("e2", ask: "Which plan is cheapest here?", reply: "Pro, on this page.", minutes: 5)],
        ], talks: ["r"])
        XCTAssertEqual(MessageSearch.find("cheapest", in: book, limit: 8).found.map(\.message.id), ["e2:ask", "e1:ask"], "the window shows the DM")

        let phone = PhoneFound("cheapest", in: book, now: at)
        XCTAssertEqual(phone.found.map(\.id), ["e1:ask"], "what you asked the cat can be about your screen, so it stays on the Mac")
        let hit = try XCTUnwrap(phone.found.first)
        XCTAssertEqual(hit.open, PhonePlace.key(.thread("a", in: .channel(.of(steve)))))
        XCTAssertEqual(PhonePlace(hit.open, in: book).selection, .thread("a", in: .channel(.of(steve))), "it opens where the phone can go")
        XCTAssertEqual(hit.marks, [[14, 8]], "where \"cheapest\" is, as a page counts")
        XCTAssertEqual(hit.name, CatWords.you)
    }
}
