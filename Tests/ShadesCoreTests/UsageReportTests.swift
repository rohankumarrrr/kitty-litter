import ShadesCore
import XCTest

final class UsageReportTests: XCTestCase {
    private let home = "/home/someone"
    private let chicago = TimeZone(identifier: "America/Chicago")!
    private var local: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = chicago
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601)
    }

    private func claude(weeklyResetsAt reset: Date, at now: Date) -> [ProviderLimits] {
        [ProviderLimits(id: "claudeAgent", driver: "claudeAgent", name: "Claude", checkedAt: now, windows: [
            UsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 40, resetsAt: reset, duration: 7 * 86_400),
        ])]
    }

    private func usage(_ limits: [ProviderLimits]) -> ClaudeUsage? {
        limits.first.map { ClaudeUsage(checkedAt: $0.checkedAt, windows: $0.windows) }
    }

    private func bucket(_ day: String, _ provider: String = "claude", _ model: String = "claude-sonnet-5-5", usd: Double, tokens: Int = 1000, unpriced: Int = 0, source: String? = nil) -> UsageBucket {
        UsageBucket(day: day, provider: provider, model: model, source: source, tokens: UsageTokens(uncachedInput: tokens), pricedUSD: usd, cacheSavingsUSD: usd / 2, unpricedTokens: unpriced)
    }

    private func summary(_ zone: String, _ buckets: [UsageBucket]) -> UsageSummary {
        UsageSummary(readAt: date("2026-12-10T02:00:00Z"), timeZone: zone, sinceDay: "2026-11-01", untilDay: "2026-12-10", buckets: buckets, pricing: .init(status: .fresh, source: "LiteLLM"))
    }

    func testALimitWeekStartsAtClaudesWeeklyResetWhateverHourItFallsOn() {
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T02:00:00Z")), "Etc/GMT+2")
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T01:59:59Z")), "Etc/GMT+2")
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T20:00:00Z")), "Etc/GMT-4")
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T13:00:00Z")), "Etc/GMT-11")
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T12:00:00Z")), "Etc/GMT+12")
        XCTAssertEqual(LimitWeeks.zoneIdentifier(midnightAt: date("2026-12-09T00:00:00Z")), "Etc/GMT")

        let now = date("2026-12-10T02:00:00Z")
        let weeks = UsageReport.weeks(for: usage(claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)), now: now, local: chicago)
        XCTAssertTrue(weeks.followsClaude)
        XCTAssertEqual(weeks.thisWeekStarts, date("2026-12-09T02:00:00Z"))
        XCTAssertEqual(weeks.start(ofWeek: 1), date("2026-12-02T02:00:00Z"))
        XCTAssertEqual(weeks.day(weeks.thisWeekStarts), "2026-12-09")

        XCTAssertEqual(weeks.offTheReset, 0)

        let offTheHour = UsageReport.weeks(for: usage(claude(weeklyResetsAt: date("2026-12-16T14:37:00Z"), at: now)), now: now, local: chicago)
        XCTAssertEqual(offTheHour.thisWeekStarts, date("2026-12-09T15:00:00Z"), "T3 adds up whole days in whole-hour zones, so a week starts on the nearest hour")
        XCTAssertEqual(offTheHour.offTheReset, 23 * 60, "and says how far that is from the reset")

        let soon = UsageReport.weeks(for: usage(claude(weeklyResetsAt: date("2026-12-16T02:20:00Z"), at: now)), now: date("2026-12-16T02:10:00Z"), local: chicago)
        XCTAssertEqual(soon.thisWeekStarts, date("2026-12-09T02:00:00Z"), "ten minutes before a 02:20 reset it's still last week, though its days are counted from 02:00")

        let stale = UsageReport.weeks(for: usage(claude(weeklyResetsAt: date("2026-11-25T02:00:00Z"), at: now)), now: now, local: chicago)
        XCTAssertFalse(stale.followsClaude)
    }

    func testWithoutClaudesResetTheWeeksAreCalendarWeeksHere() {
        let now = date("2026-12-10T02:00:00Z")
        let weeks = UsageReport.weeks(for: nil, now: now, local: chicago)
        XCTAssertFalse(weeks.followsClaude)
        XCTAssertEqual(weeks.zone, chicago)
        XCTAssertLessThanOrEqual(weeks.thisWeekStarts, now)
        XCTAssertGreaterThan(weeks.start(ofWeek: -1), now)
    }

    func testTheQueriesAskForFiveLimitWeeksInTheirOwnZoneAndTwoMonthsHere() {
        let now = date("2026-12-10T02:00:00Z")
        let weeks = UsageReport.weeks(for: usage(claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)), now: now, local: chicago)
        let (weekly, daily) = UsageReport.queries(weeks: weeks, local: local, now: now, provisional: true)
        XCTAssertEqual(weekly, UsageQuery(sinceDay: "2026-11-11", untilDay: "2026-12-10", timeZone: "Etc/GMT+2", provisional: true))
        XCTAssertEqual(daily, UsageQuery(sinceDay: "2026-11-01", untilDay: "2026-12-09", timeZone: "America/Chicago", provisional: true))
    }

    func testThisWeeksBarsAreItsSevenDaysFromTheResetAndLastWeekStaysOut() {
        let now = date("2026-12-10T02:00:00Z")
        let limits = claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)
        let weekly = summary("Etc/GMT+2", [
            bucket("2026-12-08", usd: 100),
            bucket("2026-12-09", usd: 2),
            bucket("2026-12-10", usd: 3),
            bucket("2026-12-10", "antigravity", "gemini-4-neon", usd: 0, tokens: 500, unpriced: 500),
        ])
        let report = UsageReport(limits: limits, weeks: UsageReport.weeks(for: usage(limits), now: now, local: chicago), weekly: weekly, daily: nil, local: local, now: now, home: home)
        let week = report.slice(.week)
        XCTAssertEqual(week.bars.map(\.label), ["Wed", "Thu", "Fri", "Sat", "Sun", "Mon", "Tue"])
        XCTAssertEqual(week.bars.map(\.totals.pricedUSD), [2, 3, 0, 0, 0, 0, 0])
        XCTAssertEqual(week.bars.map(\.isCurrent), [false, true, false, false, false, false, false])
        XCTAssertEqual(week.bars.map(\.isFuture), [false, false, true, true, true, true, true])
        XCTAssertEqual(week.totals.pricedUSD, 5)
        XCTAssertEqual(week.totals.savingsUSD, 2.5)
        XCTAssertEqual(week.totals.tokens, 2500)
        XCTAssertEqual(week.totals.unpricedTokens, 500)
        XCTAssertEqual(week.previous?.pricedUSD, 100)
        XCTAssertEqual(week.unpricedModels, ["gemini-4-neon"])
        XCTAssertEqual(report.slice(.week, filter: .init(model: "claude-sonnet-5-5")).unpricedModels, [], "a priced model picked names no unpriced one")
        XCTAssertEqual(report.slice(.week, filter: .init(model: "gemini-4-neon")).unpricedModels, ["gemini-4-neon"])
    }

    func testUnpricedTokensNeverCountAsCostAndRankLastByCost() {
        let now = date("2026-12-10T02:00:00Z")
        let limits = claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)
        let weekly = summary("Etc/GMT+2", [
            bucket("2026-12-09", "claude", "claude-opus-5-5", usd: 0, tokens: 9000, unpriced: 9000),
            bucket("2026-12-09", "claude", "claude-sonnet-5-5", usd: 4, tokens: 100),
        ])
        let report = UsageReport(limits: limits, weeks: UsageReport.weeks(for: usage(limits), now: now, local: chicago), weekly: weekly, daily: nil, local: local, now: now, home: home)
        let byCost = report.slice(.week, by: .cost)
        XCTAssertEqual(byCost.totals.pricedUSD, 4)
        XCTAssertEqual(byCost.models.map(\.key), ["claude-sonnet-5-5", "claude-opus-5-5"])
        XCTAssertEqual(byCost.models.last?.totals.pricedUSD, 0)
        XCTAssertEqual(byCost.models.last?.totals.unpricedTokens, 9000)
        XCTAssertEqual(report.slice(.week, by: .tokens).models.map(\.key), ["claude-opus-5-5", "claude-sonnet-5-5"])
    }

    func testPickingAProviderOrModelNarrowsTheBarsButKeepsTheOtherChoicesListed() {
        let now = date("2026-12-10T02:00:00Z")
        let limits = claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)
        let weekly = summary("Etc/GMT+2", [
            bucket("2026-12-09", "claude", "claude-sonnet-5-5", usd: 4, source: home + "/.claude/projects"),
            bucket("2026-12-09", "codex", "gpt-6-1-sol", usd: 6, source: home + "/.codex/sessions/"),
        ])
        let report = UsageReport(limits: limits, weeks: UsageReport.weeks(for: usage(limits), now: now, local: chicago), weekly: weekly, daily: nil, local: local, now: now, home: home)
        let codex = report.slice(.week, filter: .init(provider: "codex"))
        XCTAssertEqual(codex.totals.pricedUSD, 6)
        XCTAssertEqual(codex.bars.first?.totals.pricedUSD, 6)
        XCTAssertEqual(codex.providers.map(\.name), ["Codex", "Claude"])
        XCTAssertEqual(codex.models.map(\.key), ["gpt-6-1-sol"])
        XCTAssertEqual(codex.sources.map(\.name), ["~/.codex"])
        XCTAssertEqual(report.slice(.week).sources.map(\.name), ["~/.codex", "~/.claude"])

        let sonnet = report.slice(.week, filter: .init(model: "claude-sonnet-5-5"))
        XCTAssertEqual(sonnet.providers.map(\.key), ["claude"])
        XCTAssertEqual(sonnet.models.map(\.key), ["gpt-6-1-sol", "claude-sonnet-5-5"])
        XCTAssertEqual(report.sourceName(""), "Elsewhere")
        XCTAssertEqual(report.sourceName("/opt/agents/projects"), "/opt/agents")
    }

    func testRecentWeeksAndTheMonthAddUpTheirOwnDays() {
        let now = date("2026-12-10T02:00:00Z")
        let limits = claude(weeklyResetsAt: date("2026-12-16T02:00:00Z"), at: now)
        let weekly = summary("Etc/GMT+2", [
            bucket("2026-11-10", usd: 1000),
            bucket("2026-11-11", usd: 1),
            bucket("2026-11-25", usd: 2),
            bucket("2026-12-08", usd: 3),
            bucket("2026-12-09", usd: 4),
        ])
        let daily = summary("America/Chicago", [
            bucket("2026-11-03", usd: 10),
            bucket("2026-11-30", usd: 20),
            bucket("2026-12-01", usd: 5),
            bucket("2026-12-09", usd: 7),
        ])
        let report = UsageReport(limits: limits, weeks: UsageReport.weeks(for: usage(limits), now: now, local: chicago), weekly: weekly, daily: daily, local: local, now: now, home: home)

        let weeks = report.slice(.weeks)
        XCTAssertEqual(weeks.bars.map(\.label), ["Nov 11", "Nov 18", "Nov 25", "Dec 2", "Dec 9"])
        XCTAssertEqual(weeks.bars.map(\.totals.pricedUSD), [1, 0, 2, 3, 4])
        XCTAssertEqual(weeks.bars.map(\.isCurrent), [false, false, false, false, true])
        XCTAssertEqual(weeks.totals.pricedUSD, 10)
        XCTAssertNil(weeks.previous)

        let month = report.slice(.month)
        XCTAssertEqual(month.bars.count, 31)
        XCTAssertEqual(month.bars.first?.label, "1")
        XCTAssertEqual(month.bars[0].totals.pricedUSD, 5)
        XCTAssertEqual(month.bars[8].totals.pricedUSD, 7)
        XCTAssertTrue(month.bars[8].isCurrent)
        XCTAssertTrue(month.bars[9].isFuture)
        XCTAssertEqual(month.totals.pricedUSD, 12)
        XCTAssertEqual(month.previous?.pricedUSD, 30)
    }

    func testPaceProjectsFromHowMuchOfTheWindowHasGone() {
        let start = date("2026-12-09T02:00:00Z")
        let week: TimeInterval = 7 * 86_400
        let halfway = start.addingTimeInterval(week / 2)
        func window(_ used: Double, duration: TimeInterval? = week) -> UsageWindow {
            UsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: used, resetsAt: start.addingTimeInterval(week), duration: duration)
        }
        XCTAssertEqual(window(40).pace(at: halfway), .lasts(projectedPercent: 80))
        XCTAssertEqual(window(60).pace(at: halfway), .runsOut(at: start.addingTimeInterval(week / 2 * 100 / 60)))
        XCTAssertEqual(window(100).pace(at: halfway), .out)
        XCTAssertNil(window(40, duration: nil).pace(at: halfway))
        XCTAssertNil(window(3).pace(at: start.addingTimeInterval(week * 0.04)))
        XCTAssertNil(window(40).pace(at: start.addingTimeInterval(week + 1)))
        XCTAssertEqual(window(84).leftPercent, 16)
    }
}
