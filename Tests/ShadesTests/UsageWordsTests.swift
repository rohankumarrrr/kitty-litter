@testable import Shades
import ShadesCore
import XCTest

final class UsageWordsTests: XCTestCase {
    private func totals(priced: Double, tokens: Int, unpriced: Int) -> UsageReport.Totals {
        var totals = UsageReport.Totals()
        totals.pricedUSD = priced
        totals.tokens = tokens
        totals.unpricedTokens = unpriced
        return totals
    }

    func testUseWithNoAPIPriceIsNeverCalledZeroDollars() throws {
        let none = totals(priced: 0, tokens: 22_000_000, unpriced: 22_000_000)
        XCTAssertEqual(UsageWords.value(none, .cost), "Unpriced")
        XCTAssertEqual(UsageWords.value(totals(priced: 0, tokens: 0, unpriced: 0), .cost), "$0", "nothing used costs nothing")
        XCTAssertEqual(UsageWords.value(totals(priced: 3.5, tokens: 10, unpriced: 4), .cost), "$3.50")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_765_332_000)
        let day = UsageDay.string(now, in: calendar)
        let bucket = UsageBucket(day: day, provider: "claude", model: "claude-opus-5-5", tokens: UsageTokens(uncachedInput: 22_000_000), pricedUSD: 0, unpricedTokens: 22_000_000)
        let daily = UsageSummary(readAt: now, timeZone: "UTC", sinceDay: day, untilDay: day, buckets: [bucket], pricing: .init(status: .unavailable, source: "LiteLLM"))
        let report = UsageReport(limits: [], weeks: LimitWeeks(calendarWeeksIn: calendar.timeZone, now: now), weekly: nil, daily: daily, local: calendar, now: now, home: "/home/someone")
        let bar = try XCTUnwrap(report.slice(.month).bars.first { $0.isCurrent })
        let detail = UsageWords.barDetail(bar, span: .month, calendar: calendar)
        XCTAssertFalse(detail.contains("$"), detail)
        XCTAssertTrue(detail.hasSuffix("22M tokens · 22M unpriced"), detail)
        XCTAssertEqual(UsageWords.value(report.slice(.month).totals, .cost), "Unpriced")
    }
}
