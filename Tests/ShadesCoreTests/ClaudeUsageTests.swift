import Foundation
@testable import ShadesCore
import XCTest

final class ClaudeUsageTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let locale = Locale(identifier: "en_US_POSIX")

    private func date(_ iso: String) -> Date {
        try! Date(iso, strategy: Date.ISO8601FormatStyle())
    }

    func testBelowThresholdHidesWarningLine() {
        let now = date("2026-12-04T20:00:00Z")
        let usage = ClaudeUsage(checkedAt: now.addingTimeInterval(-120), windows: [
            ClaudeUsageWindow(id: "five_hour", kind: .session, label: "Session", usedPercent: 79.9, resetsAt: now.addingTimeInterval(3600)),
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 79.4, resetsAt: now.addingTimeInterval(86_400)),
        ])
        XCTAssertNil(usage.warningWindow(at: now))
        XCTAssertNil(usage.warningLine(at: now, timeZone: utc, locale: locale))
    }

    func testWeeklyIsPrioritizedOverSessionWhenBothAtOrAboveThreshold() {
        let now = date("2026-12-04T20:00:00Z")
        let weeklyReset = date("2026-12-07T20:00:00Z")
        let sessionReset = date("2026-12-04T23:00:00Z")
        let usage = ClaudeUsage(checkedAt: now.addingTimeInterval(-4 * 60), windows: [
            ClaudeUsageWindow(id: "five_hour", kind: .session, label: "Session", usedPercent: 95, resetsAt: sessionReset),
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 84, resetsAt: weeklyReset),
        ])
        XCTAssertEqual(usage.warningWindow(at: now)?.id, "seven_day")
        XCTAssertEqual(
            usage.warningLine(at: now, timeZone: utc, locale: locale),
            "Claude: 84% of this week used, resets Mon 8 PM · checked 4m ago"
        )
    }

    func testSessionShowsWhenWeeklyIsBelowThresholdOrMissing() {
        let now = date("2026-12-04T15:00:00Z")
        let sessionReset = date("2026-12-04T18:30:00Z")
        let usage = ClaudeUsage(checkedAt: now.addingTimeInterval(-30), windows: [
            ClaudeUsageWindow(id: "five_hour", kind: .session, label: "Session", usedPercent: 82, resetsAt: sessionReset),
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 45, resetsAt: date("2026-12-09T02:00:00Z")),
        ])
        XCTAssertEqual(usage.warningWindow(at: now)?.id, "five_hour")
        XCTAssertEqual(
            usage.warningLine(at: now, timeZone: utc, locale: locale),
            "Claude: 82% of this session used, resets 6:30 PM · checked just now"
        )
    }

    func testModelScopedAndExpiredWindowsAreIgnored() {
        let now = date("2026-12-04T20:00:00Z")
        let usage = ClaudeUsage(checkedAt: now.addingTimeInterval(-60), windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 90, resetsAt: now.addingTimeInterval(-60)),
            ClaudeUsageWindow(id: "seven_day_fable", kind: .weekly, label: "Weekly · Fable", usedPercent: 98, resetsAt: now.addingTimeInterval(86_400)),
            ClaudeUsageWindow(id: "monthly_spend", kind: .monthly, label: "Monthly spend", usedPercent: 99, resetsAt: now.addingTimeInterval(86_400)),
        ])
        XCTAssertNil(usage.warningWindow(at: now))
        XCTAssertNil(usage.warningLine(at: now, timeZone: utc, locale: locale))
    }

    func testFreshnessAndResetFormattingCoverAllRanges() {
        let now = date("2026-12-04T20:00:00Z")
        XCTAssertEqual(ClaudeUsage.formatFreshness(checkedAt: now.addingTimeInterval(-10), now: now), "checked just now")
        XCTAssertEqual(ClaudeUsage.formatFreshness(checkedAt: now.addingTimeInterval(-4 * 60), now: now), "checked 4m ago")
        XCTAssertEqual(ClaudeUsage.formatFreshness(checkedAt: now.addingTimeInterval(-2 * 3600), now: now), "checked 2h ago")
        XCTAssertEqual(ClaudeUsage.formatFreshness(checkedAt: now.addingTimeInterval(-26 * 3600), now: now), "checked 1d ago")
        XCTAssertEqual(
            ClaudeUsage.formatReset(date("2026-12-12T20:00:00Z"), relativeTo: now, timeZone: utc, locale: locale),
            "Dec 12 8 PM"
        )
        let noReset = ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 80, resetsAt: nil)
        XCTAssertEqual(
            ClaudeUsage.formatLine(window: noReset, checkedAt: now.addingTimeInterval(-180), now: now, timeZone: utc, locale: locale),
            "Claude: 80% of this week used · checked 3m ago"
        )
    }

    func testWeeklyNoticeFiresOncePerResetWindowSurvivesReloadAndRefiresNextWeek() throws {
        let now = date("2026-12-04T20:00:00Z")
        let weekOneReset = date("2026-12-09T02:00:00Z")
        let weekTwoReset = date("2026-12-16T02:00:00Z")

        var notice = ClaudeUsageNotice()
        let sessionOnly = ClaudeUsage(checkedAt: now, windows: [
            ClaudeUsageWindow(id: "five_hour", kind: .session, label: "Session", usedPercent: 90, resetsAt: now.addingTimeInterval(3600)),
        ])
        XCTAssertNil(notice.takeWeeklyAlert(for: sessionOnly, at: now))

        let weekOne = ClaudeUsage(checkedAt: now, windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 81, resetsAt: weekOneReset),
        ])
        XCTAssertEqual(notice.takeWeeklyAlert(for: weekOne, at: now)?.roundedPercent, 81)
        XCTAssertNil(notice.takeWeeklyAlert(for: weekOne, at: now.addingTimeInterval(600)))

        let jittered = ClaudeUsage(checkedAt: now.addingTimeInterval(900), windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 86, resetsAt: weekOneReset.addingTimeInterval(45)),
        ])
        XCTAssertNil(notice.takeWeeklyAlert(for: jittered, at: now.addingTimeInterval(900)))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try notice.save(to: file)
        var reloaded = ClaudeUsageNotice.load(from: file)
        XCTAssertNil(reloaded.takeWeeklyAlert(for: weekOne, at: now.addingTimeInterval(1200)))

        let weekTwoNow = date("2026-12-12T20:00:00Z")
        let weekTwo = ClaudeUsage(checkedAt: weekTwoNow, windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 83, resetsAt: weekTwoReset),
        ])
        XCTAssertEqual(reloaded.takeWeeklyAlert(for: weekTwo, at: weekTwoNow)?.roundedPercent, 83)
        XCTAssertNil(reloaded.takeWeeklyAlert(for: weekTwo, at: weekTwoNow.addingTimeInterval(600)))
    }
}
