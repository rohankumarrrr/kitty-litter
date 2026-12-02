import Foundation
@testable import ShadesCore
import XCTest

final class ClaudeUsageLimitTests: XCTestCase {
    private func utc(_ iso: String) throws -> Date {
        try Date(iso, strategy: Date.ISO8601FormatStyle())
    }

    func testFallbackDefaultIsGemini4NeonOnHigh() throws {
        XCTAssertEqual(ModelChoice.fallback, ModelChoice(provider: "antigravity", model: "gemini-4-neon", effort: "high"))
        let saved = Data(#"{"quickModel":{"provider":"claudeAgent","model":"claude-opus-5-5","effort":"xhigh"}}"#.utf8)
        let decoded = try JSONDecoder().decode(Settings.self, from: saved)
        XCTAssertEqual(decoded.fallbackModel, .fallback)
    }

    func testParsesWeeklyLimitResetWithMonthDayAndTimeZone() throws {
        let now = try utc("2026-11-26T20:00:00Z")
        let parsed = ClaudeUsageLimit.parseReset(
            in: "You've hit your weekly limit · resets Dec 1 at 9pm (America/New_York)",
            relativeTo: now
        )
        XCTAssertEqual(parsed, try utc("2026-12-02T02:00:00Z"))
    }

    func testParsesTimeOnlyResetSameDayAndNextDay() throws {
        let afternoon = try utc("2026-11-26T20:00:00Z")
        let sameDay = ClaudeUsageLimit.parseReset(
            in: "You've hit your Fable limit · resets 9pm (America/New_York)",
            relativeTo: afternoon
        )
        XCTAssertEqual(sameDay, try utc("2026-11-27T02:00:00Z"))

        let lateNight = try utc("2026-11-27T03:00:00Z")
        let nextDay = ClaudeUsageLimit.parseReset(
            in: "You've hit your limit · resets 9pm (America/New_York)",
            relativeTo: lateNight
        )
        XCTAssertEqual(nextDay, try utc("2026-11-28T02:00:00Z"))
    }

    func testParsesYearRolloverMinutesAndISO() throws {
        let lateDecember = try utc("2026-12-28T12:00:00Z")
        XCTAssertEqual(
            ClaudeUsageLimit.parseReset(in: "resets Jan 2 at 9:30am (UTC)", relativeTo: lateDecember),
            try utc("2027-01-02T09:30:00Z")
        )
        XCTAssertEqual(
            ClaudeUsageLimit.parseReset(in: "resets 21:15 (UTC)", relativeTo: lateDecember),
            try utc("2026-12-28T21:15:00Z")
        )
        XCTAssertEqual(
            ClaudeUsageLimit.parseReset(in: "resets 2026-12-02T02:00:00.000Z", relativeTo: lateDecember),
            try utc("2026-12-02T02:00:00Z")
        )
    }

    func testEffectiveModelSwitchesOnlyClaudeModelsAndRevertsAtReset() throws {
        let before = try utc("2026-11-26T20:00:00Z")
        let reset = try utc("2026-12-02T02:00:00Z")
        var limit = ClaudeUsageLimit()
        XCTAssertTrue(limit.noteLimit(resetAt: reset, now: before))

        XCTAssertEqual(limit.effectiveModel(for: .quick, fallback: .fallback, at: before), .fallback)
        XCTAssertEqual(limit.effectiveModel(for: .frontier, fallback: .fallback, at: before), .fallback)
        XCTAssertEqual(limit.effectiveModel(for: .summary, fallback: .fallback, at: before), .summary)

        XCTAssertEqual(limit.effectiveModel(for: .quick, fallback: .fallback, at: reset), .quick)
        XCTAssertEqual(limit.effectiveModel(for: .frontier, fallback: .fallback, at: reset), .frontier)
        XCTAssertTrue(limit.clearIfReset(at: reset))
        XCTAssertNil(limit.resetAt)
    }

    func testALimitWithNoResetTimeCountsFifteenMinutesFromWhenItStoppedTheTurnHoweverOftenTheListIsRead() throws {
        let stoppedAt = try utc("2026-12-02T02:00:00Z")
        let thread = AgentThread(
            id: "t", title: "Check", projectTitle: nil, status: .failed, model: "claude-opus-5-5", updatedAt: stoppedAt,
            lastRunID: "run-1", lastRunEndedAt: stoppedAt, provider: "claudeAgent", stoppedByUsageLimit: true
        )
        var limit = ClaudeUsageLimit()
        for minutes in [0, 5, 14] { limit.noteThreads([thread], now: stoppedAt.addingTimeInterval(Double(minutes) * 60)) }
        XCTAssertEqual(limit.resetAt, stoppedAt.addingTimeInterval(15 * 60))
        let after = stoppedAt.addingTimeInterval(16 * 60)
        limit.clearIfReset(at: after)
        XCTAssertFalse(limit.noteThreads([thread], now: after), "the old failure started the limit again")
    }

    func testThreadsMovedOffClaudeAreRememberedThroughARestartAndAfterTheLimitIsOver() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-fallback-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let now = try utc("2026-12-02T02:00:00Z")
        var thread = AgentThread(
            id: "t", title: "Check", projectTitle: nil, status: .failed, model: "claude-sonnet-5-5", updatedAt: now,
            lastRunID: "run-1", lastRunStartedAt: now.addingTimeInterval(-60), provider: "claudeAgent", stoppedByUsageLimit: true, usageLimitResetAt: now.addingTimeInterval(60)
        )
        var limit = ClaudeUsageLimit()
        limit.noteThreads([thread], now: now)
        limit.willCarryOn(thread, on: .fallback)
        thread.lastRunID = "run-2"
        (thread.provider, thread.model) = (ModelChoice.fallback.provider, ModelChoice.fallback.model)
        _ = limit.followMoves(in: [thread])
        limit.clearIfReset(at: now.addingTimeInterval(61))
        try limit.save(to: file)

        XCTAssertEqual(ClaudeUsageLimit.load(from: file), limit, "the thread would stay on the fallback for good, or its limit count as Claude's")
        XCTAssertEqual(limit.moves["t"]?.after, "run-1")
        XCTAssertEqual(limit.moves["t"]?.lastRunThere, "run-2")
    }

    func testALimitSavedBeforeThreadsWereMovedStillLoads() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-fallback-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"resetAt":"2026-12-02T02:00:00Z"}"#.utf8).write(to: file)
        XCTAssertEqual(ClaudeUsageLimit.load(from: file).resetAt, try utc("2026-12-02T02:00:00Z"))
    }

    func testOnlyAClaudeThreadsOwnResetTimeFromT3CountsAndOnlyUntilItPasses() throws {
        let failedAt = try utc("2026-11-26T20:00:00Z")
        let resetAt = try utc("2026-12-02T02:00:00Z")
        let afterReset = try utc("2026-12-02T02:05:00Z")

        let limited = AgentThread(
            id: "t1",
            title: "Daily check",
            projectTitle: "Site",
            status: .failed,
            model: "claude-opus-5-5",
            updatedAt: failedAt,
            provider: "claudeAgent",
            stoppedByUsageLimit: true,
            usageLimitResetAt: resetAt
        )
        let failedForAnotherReason = AgentThread(
            id: "t2",
            title: "Weekly",
            projectTitle: "Site",
            status: .failed,
            model: "claude-opus-5-5",
            updatedAt: failedAt,
            provider: "claudeAgent"
        )
        let codex = AgentThread(
            id: "t3",
            title: "Other",
            projectTitle: "Other",
            status: .failed,
            model: "gpt-6.1-sol",
            updatedAt: failedAt,
            provider: "codex",
            stoppedByUsageLimit: true,
            usageLimitResetAt: resetAt
        )

        var fromClaude = ClaudeUsageLimit()
        XCTAssertTrue(fromClaude.noteThreads([codex, failedForAnotherReason, limited], now: failedAt))
        XCTAssertEqual(fromClaude.resetAt, resetAt)

        var fromOthers = ClaudeUsageLimit()
        XCTAssertFalse(fromOthers.noteThreads([codex, failedForAnotherReason], now: failedAt))
        XCTAssertNil(fromOthers.resetAt)

        var after = ClaudeUsageLimit()
        XCTAssertFalse(after.noteThreads([limited], now: afterReset))
        XCTAssertNil(after.resetAt)
    }

    func testAProvidersOwnClassDecidesWhatsALimitAndItsWordsOnlyWhenItGivesNone() throws {
        let now = try utc("2026-11-26T20:00:00Z")
        XCTAssertNil(ClaudeUsageLimit.detect(errorClass: "provider_error", message: "The tool hit a rate limit. It resets 9pm (UTC).", reference: now))
        XCTAssertEqual(ClaudeUsageLimit.detect(errorClass: "usage_limit", message: "Claude API rate limit reached.", reference: now), .init(resetAt: nil))
        XCTAssertEqual(
            ClaudeUsageLimit.detect(message: "You've hit your weekly limit · resets Dec 1 at 9pm (America/New_York)", reference: now),
            .init(resetAt: try utc("2026-12-02T02:00:00Z"))
        )
        XCTAssertNil(ClaudeUsageLimit.detect(message: "The agent ran into a problem.", reference: now))
    }

    func testAResetTimeFurtherOffThanAnyClaudeLimitRunsIsntBelieved() throws {
        let now = try utc("2026-11-26T20:00:00Z")
        var limit = ClaudeUsageLimit()
        XCTAssertTrue(limit.noteLimit(resetAt: try utc("2027-11-01T14:00:00Z"), now: now))
        XCTAssertEqual(limit.resetAt, now.addingTimeInterval(ClaudeUsageLimit.defaultCooldown), "a reset eleven months off would keep the fallback on through every restart")

        var weekly = ClaudeUsageLimit()
        XCTAssertTrue(weekly.noteLimit(resetAt: try utc("2026-12-03T20:00:00Z"), now: now))
        XCTAssertEqual(weekly.resetAt, try utc("2026-12-03T20:00:00Z"))
    }

    func testPersistsAndRemovesWhenCleared() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("claude-limit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("claude-fallback.json")
        let reset = try utc("2026-12-02T02:00:00Z")

        let active = ClaudeUsageLimit(resetAt: reset)
        try active.save(to: file)
        XCTAssertEqual(ClaudeUsageLimit.load(from: file), active)

        try ClaudeUsageLimit(resetAt: nil).save(to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(ClaudeUsageLimit.load(from: file), ClaudeUsageLimit())
    }
}
