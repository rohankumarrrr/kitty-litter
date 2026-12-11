import Foundation
import ShadesCore

enum DemoUsage {
    static func read(now: Date = Date()) -> UsageLimitsRead {
        let providers = limits(now: now)
        return UsageLimitsRead(providers: providers, claude: providers.first.map { ClaudeUsage(checkedAt: $0.checkedAt, windows: $0.windows) })
    }

    static func limits(now: Date = Date()) -> [ProviderLimits] {
        let weekly = nextReset(after: now)
        return [
            ProviderLimits(id: "claudeAgent", driver: "claudeAgent", name: "Claude", checkedAt: now.addingTimeInterval(-3 * 60), windows: [
                UsageWindow(id: "five_hour", kind: .session, label: "Session", usedPercent: 38, resetsAt: now.addingTimeInterval(2 * 3600), duration: 5 * 3600),
                UsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 71, resetsAt: weekly, duration: 7 * 86_400),
                UsageWindow(id: "seven_day_fable", kind: .weekly, label: "Weekly · Fable", usedPercent: 22, resetsAt: weekly, modelIDs: ["claude-fable-5-2"], duration: 7 * 86_400),
            ], banked: [BankedReset(label: "weekly reset", count: 1, expiresAt: weekly.addingTimeInterval(9 * 86_400))]),
            ProviderLimits(id: "antigravity", driver: "antigravity", name: "Antigravity", checkedAt: now.addingTimeInterval(-6 * 60), windows: [
                UsageWindow(id: "weekly", kind: .weekly, label: "Weekly", usedPercent: 12, resetsAt: now.addingTimeInterval(4 * 86_400), duration: 7 * 86_400),
            ]),
            ProviderLimits(id: "codex", driver: "codex", name: "Codex", checkedAt: now.addingTimeInterval(-6 * 60), windows: [
                UsageWindow(id: "primary", kind: .session, label: "5-hour", usedPercent: 4, resetsAt: now.addingTimeInterval(3 * 3600), duration: 5 * 3600),
                UsageWindow(id: "secondary", kind: .weekly, label: "Weekly", usedPercent: 9, resetsAt: now.addingTimeInterval(5 * 86_400), duration: 7 * 86_400),
            ]),
        ]
    }

    static func summary(_ query: UsageQuery, home: String) -> UsageSummary {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: query.timeZone) ?? .current
        var buckets: [UsageBucket] = []
        var day = date(query.sinceDay, in: calendar)
        let last = date(query.untilDay, in: calendar)
        while day <= last {
            let name = UsageDay.string(day, in: calendar)
            let seed = Double(abs(name.hashValue % 1000)) / 1000
            let ordinal = Double(calendar.ordinality(of: .day, in: .era, for: day) ?? 0)
            let swing = 0.6 + 0.4 * sin(ordinal * 1.3) + seed * 0.3
            buckets.append(bucket(name, "claude", "claude-sonnet-5-5", home + "/.claude/projects", tokens: 9_000_000 * swing, usdPerMillion: 1.1))
            buckets.append(bucket(name, "claude", "claude-opus-5-5", home + "/.claude/projects", tokens: 14_000_000 * swing, usdPerMillion: nil))
            buckets.append(bucket(name, "antigravity", "gemini-4-neon", home + "/.gemini/antigravity", tokens: 3_000_000 * (1.2 - swing / 2), usdPerMillion: nil))
            buckets.append(bucket(name, "codex", "gpt-6.1-sol", home + "/.codex/sessions", tokens: 1_500_000 * swing, usdPerMillion: 0.9))
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(1)
        }
        return UsageSummary(
            readAt: Date(),
            timeZone: query.timeZone,
            sinceDay: query.sinceDay,
            untilDay: query.untilDay,
            buckets: buckets,
            pricing: .init(status: .fresh, source: "LiteLLM", fetchedAt: Date().addingTimeInterval(-2 * 3600)),
            isRefreshing: query.provisional,
            scanMilliseconds: query.provisional ? 40 : 860
        )
    }

    private static func bucket(_ day: String, _ provider: String, _ model: String, _ source: String, tokens: Double, usdPerMillion: Double?) -> UsageBucket {
        let total = Int(tokens)
        let cached = total * 7 / 10
        return UsageBucket(
            day: day,
            provider: provider,
            model: model,
            source: source,
            tokens: UsageTokens(uncachedInput: total / 10, cachedInput: cached, cacheCreation: total / 20, output: total - total / 10 - cached - total / 20),
            pricedUSD: usdPerMillion.map { tokens / 1_000_000 * $0 } ?? 0,
            cacheSavingsUSD: usdPerMillion.map { tokens / 1_000_000 * $0 * 2.4 } ?? 0,
            unpricedTokens: usdPerMillion == nil ? total : 0,
            sessions: 3
        )
    }

    private static func nextReset(after now: Date) -> Date {
        var reset = Date(timeIntervalSince1970: 1_765_245_600)
        while reset <= now { reset = reset.addingTimeInterval(7 * 86_400) }
        return reset
    }

    private static func date(_ day: String, in calendar: Calendar) -> Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? Date()
    }
}
