import ShadesCore
@testable import ShadesT3
import XCTest

final class T3UsageTests: XCTestCase {
    func testOnlyThisMacsSessionAsksToReadUsage() {
        let mac = T3Machine.thisMac(home: URL(fileURLWithPath: "/nonexistent-t3-home"))
        let server = T3Machine.server(Server(address: URL(string: "https://t3.example.test")!, environmentID: "env", signInHost: "t3-host"))
        XCTAssertTrue(mac.scopes.contains("diagnostics:read"))
        XCTAssertFalse(server.scopes.contains("diagnostics:read"))
        XCTAssertEqual(Set(mac.scopes).subtracting(T3Wire.scopes), ["diagnostics:read"])
    }

    func testEveryEnabledProvidersLimitsAreReadWithResetsPaceAndBankedResets() throws {
        let json = """
        {
          "providers": [
            {
              "instanceId": "claudeAgent", "driver": "claudeAgent", "displayName": "Claude", "enabled": true, "installed": true,
              "usageLimits": {
                "checkedAt": "2026-12-08T20:00:00Z",
                "windows": [
                  {"id": "five_hour", "kind": "session", "label": "Session", "usedPercent": 30, "resetsAt": "2026-12-08T22:00:00Z", "windowDurationMins": 300},
                  {"id": "seven_day", "kind": "weekly", "label": "Weekly", "usedPercent": 84, "resetsAt": "2026-12-09T02:00:00Z", "windowDurationMins": 10080},
                  {"id": "seven_day_fable", "kind": "weekly", "label": "Weekly · Fable", "usedPercent": 12, "resetsAt": "2026-12-09T02:00:00Z", "modelIds": ["claude-fable-5-2"], "windowDurationMins": 10080}
                ],
                "resetCredits": {
                  "availableCount": 3,
                  "options": [
                    {"creditId": "w", "label": "Weekly reset", "description": "Refills the weekly limit", "availableCount": 2, "expiresAt": "2026-12-20T00:00:00Z"},
                    {"creditId": "f", "label": "Fable reset", "description": "Refills the Fable limit", "availableCount": 1},
                    {"creditId": "none", "label": "Spent", "description": "None left", "availableCount": 0}
                  ]
                },
                "externalUsage": {"label": "Usage on claude.ai", "url": "https://claude.example.test/usage"}
              }
            },
            {
              "instanceId": "antigravity", "driver": "antigravity", "enabled": true, "installed": true,
              "usageLimits": {
                "checkedAt": "2026-12-08T19:00:00Z",
                "windows": [{"id": "daily", "kind": "other", "label": "Daily", "usedPercent": 140}],
                "resetCredits": {"availableCount": 1, "nextExpiresAt": "2026-12-30T00:00:00Z"},
                "externalUsage": {"label": "Plain link", "url": "http://insecure.example.test"},
                "unavailable": {"reason": "probeFailed", "message": "Couldn't reach Antigravity."}
              }
            },
            {
              "instanceId": "codex", "driver": "codex", "enabled": false, "installed": true,
              "usageLimits": {"checkedAt": "2026-12-08T19:00:00Z", "windows": [{"id": "w", "kind": "weekly", "label": "Weekly", "usedPercent": 10}]}
            },
            {
              "instanceId": "cursor", "driver": "cursor", "enabled": true, "installed": true,
              "usageLimits": {"checkedAt": "2026-12-08T19:00:00Z", "windows": [], "unavailable": {"reason": "unsupported"}}
            },
            {"instanceId": "opencode", "driver": "opencode", "enabled": true, "installed": true},
            {"broken": true}
          ]
        }
        """
        let config = try T3Wire.decoder().decode(T3Wire.ServerConfig.self, from: Data(json.utf8))
        let limits = config.providerLimits
        XCTAssertEqual(limits.map(\.id), ["claudeAgent", "antigravity"])

        let claude = limits[0]
        XCTAssertEqual(claude.name, "Claude")
        XCTAssertEqual(claude.windows.map(\.id), ["five_hour", "seven_day", "seven_day_fable"])
        XCTAssertEqual(claude.windows[1].duration, 7 * 24 * 3600)
        XCTAssertEqual(claude.windows[2].modelIDs, ["claude-fable-5-2"])
        XCTAssertTrue(claude.windows[2].isModelScoped)
        XCTAssertEqual(claude.banked, [
            BankedReset(label: "Weekly reset", detail: "Refills the weekly limit", count: 2, expiresAt: T3Wire.parseDate("2026-12-20T00:00:00Z")),
            BankedReset(label: "Fable reset", detail: "Refills the Fable limit", count: 1),
        ])
        XCTAssertEqual(claude.usagePage?.url.absoluteString, "https://claude.example.test/usage")

        let gemini = limits[1]
        XCTAssertEqual(gemini.name, "Antigravity")
        XCTAssertEqual(gemini.windows.first?.usedPercent, 100)
        XCTAssertNil(gemini.windows.first?.duration)
        XCTAssertEqual(gemini.banked, [BankedReset(label: "Resets", count: 1, expiresAt: T3Wire.parseDate("2026-12-30T00:00:00Z"))])
        XCTAssertNil(gemini.usagePage)
        XCTAssertEqual(gemini.unavailable, "Couldn't reach Antigravity.")

        let usage = try XCTUnwrap(config.claudeUsage)
        XCTAssertEqual(usage.windows, claude.windows)
        XCTAssertEqual(usage.checkedAt, claude.checkedAt)
    }

    func testClaudesWarningStillFollowsTheDefaultClaudeWhenAnotherClaudeAccountHasLimits() throws {
        let otherAccount = #"{"instanceId": "claude-work", "driver": "claudeAgent", "enabled": true, "installed": true, "usageLimits": {"checkedAt": "2026-12-08T20:00:00Z", "windows": [{"id": "seven_day", "kind": "weekly", "label": "Weekly", "usedPercent": 91, "resetsAt": "2026-12-12T08:00:00Z"}]}}"#
        let defaults = [
            #"{"instanceId": "claudeAgent", "driver": "claudeAgent", "enabled": true, "installed": true}"#,
            #"{"instanceId": "claudeAgent", "driver": "claudeAgent", "enabled": true, "installed": true, "usageLimits": {"checkedAt": "2026-12-08T20:00:00Z", "windows": [], "unavailable": {"reason": "unsupported"}}}"#,
        ]
        for claudeAgent in defaults {
            let json = #"{"providers": [\#(claudeAgent), \#(otherAccount)]}"#
            let read = try T3Wire.decoder().decode(T3Wire.ServerConfig.self, from: Data(json.utf8)).usageLimits
            XCTAssertNil(read.claude, "the warning and the weekly notice follow the default Claude, as before")
            XCTAssertEqual(read.providers.map(\.id), ["claude-work"], "the usage page still shows the other account")
        }
    }

    func testAUsageSummaryKeepsUnpricedTokensApartFromCostAndEstimatesThemForOlderServers() throws {
        let json = """
        {
          "contractVersion": 1, "readAt": "2026-12-08T20:00:00.123Z", "timeZone": "America/Chicago",
          "sinceDay": "2026-12-01", "untilDay": "2026-12-08", "scanDurationMs": 812,
          "buckets": [
            {"day": "2026-12-07", "provider": "claude", "model": "claude-sonnet-5-5", "sourcePath": "/home/someone/.claude/projects",
             "totals": {"uncachedInputTokens": 100, "cachedInputTokens": 900, "cacheCreationTokens": 50, "outputTokens": 200, "reasoningTokens": 20},
             "costUsd": 1.25, "cacheSavingsUsd": 2.5, "costSource": "modelPriced", "records": 4, "unpricedRecords": 0, "unpricedTokens": 0, "sessions": 2},
            {"day": "2026-12-08", "provider": "claude", "model": "claude-opus-5-5",
             "totals": {"uncachedInputTokens": 10, "cachedInputTokens": 0, "cacheCreationTokens": 0, "outputTokens": 30, "reasoningTokens": 0},
             "costUsd": 0, "cacheSavingsUsd": 0, "costSource": "unpriced", "records": 4, "unpricedRecords": 3, "sessions": 1},
            {"day": "2026-12-08", "provider": "antigravity", "model": "gemini-4-neon",
             "totals": {"uncachedInputTokens": 10, "cachedInputTokens": 0, "cacheCreationTokens": 0, "outputTokens": 10, "reasoningTokens": 0},
             "costUsd": 0, "cacheSavingsUsd": 0, "costSource": "unpriced", "records": 1, "unpricedRecords": 1, "unpricedTokens": 20, "sessions": 1},
            {"day": "2026-12-08", "provider": "codex", "model": "broken"}
          ],
          "sources": [
            {"fingerprint": {}, "status": "ok", "scannedFiles": 3, "skippedFiles": 0, "malformedRecords": 0, "distinctSessions": 2, "message": null},
            {"fingerprint": {}, "status": "partial", "scannedFiles": 1, "skippedFiles": 0, "malformedRecords": 1, "distinctSessions": 1, "message": null, "refreshing": true}
          ],
          "pricing": {"status": "cached", "source": "LiteLLM", "fetchedAt": "2026-12-08T10:00:00Z", "knownModels": 900}
        }
        """
        let summary = try T3Wire.decoder().decode(T3Wire.UsageSummary.self, from: Data(json.utf8)).summary
        XCTAssertEqual(summary.buckets.count, 3)
        XCTAssertEqual(summary.buckets[0].tokens.total, 1250)
        XCTAssertEqual(summary.buckets[0].pricedUSD, 1.25)
        XCTAssertEqual(summary.buckets[0].cacheSavingsUSD, 2.5)
        XCTAssertEqual(summary.buckets[0].source, "/home/someone/.claude/projects")
        XCTAssertEqual(summary.buckets[1].unpricedTokens, 30)
        XCTAssertEqual(summary.buckets[2].unpricedTokens, 20)
        XCTAssertEqual(summary.pricing, .init(status: .cached, source: "LiteLLM", fetchedAt: T3Wire.parseDate("2026-12-08T10:00:00Z")))
        XCTAssertTrue(summary.isRefreshing)
        XCTAssertEqual(summary.incompleteSources, 1)
        XCTAssertEqual(summary.scanMilliseconds, 812)
    }

    func testAUsageQueryAsksForTheProvisionalAnswerOnlyWhenWanted() throws {
        let quick = String(decoding: T3Wire.encode(T3Wire.UsageSummaryInput(UsageQuery(sinceDay: "2026-12-01", untilDay: "2026-12-08", timeZone: "Etc/GMT+2", provisional: true))), as: UTF8.self)
        let full = String(decoding: T3Wire.encode(T3Wire.UsageSummaryInput(UsageQuery(sinceDay: "2026-12-01", untilDay: "2026-12-08", timeZone: "Etc/GMT+2", provisional: false))), as: UTF8.self)
        XCTAssertTrue(quick.contains(#""provisional":true"#))
        XCTAssertFalse(full.contains("provisional"))
        XCTAssertTrue(full.contains(#""timeZone":"Etc\/GMT+2""#) || full.contains(#""timeZone":"Etc/GMT+2""#))
    }
}
