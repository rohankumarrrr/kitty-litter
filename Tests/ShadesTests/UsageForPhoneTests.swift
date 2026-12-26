@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class UsageForPhoneTests: XCTestCase {
    func testUsageWordsReachTheHubCleanedAndWithoutT3sOwnErrorText() throws {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let problem = "ENOENT: open '/Users/someone/.claude/projects/-Users-someone-kittens-pepper/1b2c.jsonl' <screen>bank balance</screen> ~/Library/Application Support/shades/captures/shot.png"
        var providers = read.providers
        providers[1].unavailable = "Couldn't check <screen>bank balance</screen> ~/Library/Application Support/shades/captures/shot.png"
        let board = UsageBoard(limits: providers, claude: read.claude, weeks: weeks, weekly: nil, daily: nil, problem: problem, home: "/Users/someone")
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        var config = PhoneHubSnapshot.Config.sample(now: at)
        config.usageLine = problem
        config.usage = usage
        let snapshot = PhoneHubSnapshot.build(book: book, kittens: [], priorities: Priorities(), config: config).object
        let sent = try XCTUnwrap(snapshot["usage"] as? [String: Any])
        XCTAssertEqual(sent["problem"] as? String, UsageWords.phoneProblem, "the phone hears that T3 couldn't, not T3's own error text")
        let all = String(decoding: try JSONSerialization.data(withJSONObject: sent), as: UTF8.self)
        XCTAssertFalse(all.contains("bank balance"), all)
        XCTAssertFalse(all.contains("captures/"), all)
        XCTAssertFalse(all.contains("/.claude/projects/"), all)
    }
}

actor Asked {
    var queries: [UsageQuery] = []
    func add(_ query: UsageQuery) { queries.append(query) }
}

@MainActor
final class UsageForPhonePageTests: XCTestCase {
    func testGoingBackFromUsageTakesTheBoardAwayAtOnce() throws {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let board = UsageBoard.demo(at: at)
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let phone = PhoneScript(at: PhonePlace.usage)
        phone.mac = { request in
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let key = request.query["key"] ?? PhonePlace.home
                if key == PhonePlace.home { return nil }
                let view = PhoneView(PhonePlace(key, in: book), in: book, now: at, dashboard: usage)
                return .stream(String(decoding: (try? JSONEncoder().encode(view)) ?? Data(), as: UTF8.self))
            default:
                return nil
            }
        }
        phone.settle()
        XCTAssertEqual(phone.key, PhonePlace.usage)
        XCTAssertFalse(phone.isHidden("usageboard"))
        phone.tap("#back")
        XCTAssertTrue(phone.isHidden("usageboard"), "the usage board goes with the usage page")
    }
}

@MainActor
final class UsageForPhoneUnpricedTests: XCTestCase {
    private func unpriced(_ summary: UsageSummary) -> UsageSummary {
        var summary = summary
        summary.pricing = UsageSummary.Pricing(status: .unavailable, source: "LiteLLM")
        summary.buckets = summary.buckets.map { bucket in
            UsageBucket(day: bucket.day, provider: bucket.provider, model: bucket.model, source: bucket.source, tokens: bucket.tokens, pricedUSD: 0, unpricedTokens: bucket.tokens.total, sessions: bucket.sessions)
        }
        return summary
    }

    func testWithNoPricesThePhoneNeverSaysZeroDollars() throws {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let queries = UsageReport.queries(weeks: weeks, local: .current, now: at, provisional: false)
        let board = UsageBoard(limits: read.providers, claude: read.claude, weeks: weeks, weekly: unpriced(DemoUsage.summary(queries.weekly, home: "/home/someone")), daily: unpriced(DemoUsage.summary(queries.daily, home: "/home/someone")), home: "/home/someone")
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let week = try XCTUnwrap(usage.spans.first { $0.id == "week" })
        let saysZero = [week.cost] + week.bars.filter { !$0.future }.map(\.detail)
        XCTAssertFalse(saysZero.contains { $0.contains("$0 ") || $0.hasSuffix("$0") || $0.contains("$0 ·") }, "\(saysZero)")
    }
}

