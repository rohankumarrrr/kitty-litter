import Foundation
import ShadesCore

struct PhoneUsage: Encodable, Equatable {
    struct Window: Encodable, Equatable {
        var label: String
        var line: String
        var pace: String?
        var used: Double
        var tick: Double?
        var over: Bool
        var resetsAt: Double?
    }

    struct Provider: Encodable, Equatable {
        var name: String
        var checkedAt: Double
        var windows: [Window]
        var notes: [String]
    }

    struct Bar: Encodable, Equatable {
        var label: String
        var detail: String
        var cost: Double
        var tokens: Int
        var future: Bool
        var current: Bool
    }

    struct Line: Encodable, Equatable {
        var name: String
        var cost: String
        var tokens: String
        var costShare: Double
        var tokenShare: Double
        var unpriced: Bool
        var costUSD: Double
        var tokenCount: Int
    }

    struct Span: Encodable, Equatable {
        var id: String
        var title: String
        var cost: String
        var tokens: String
        var costLine: String
        var tokensLine: String
        var unpriced: String?
        var bars: [Bar]
        var models: [Line]
        var providers: [Line]
    }

    var limits: [Provider]
    var spans: [Span]
    var note: String
    var problem: String?
    var meter: String?
    var at: Double

    init?(_ board: UsageBoard, now exactly: Date, local: Calendar = .current) {
        let now = Date(timeIntervalSince1970: (exactly.timeIntervalSince1970 / 60).rounded(.down) * 60)
        guard !board.limits.isEmpty || board.weekly != nil || board.daily != nil || board.problem != nil else { return nil }
        let report = board.report(now: now, local: local)
        limits = board.limits.map { Self.provider($0, now: now) }
        let hasNumbers = board.weekly != nil || board.daily != nil
        spans = hasNumbers ? UsageWords.spans.map { span, title in Self.span(report.slice(span), title: title, report: report, calendar: local) } : []
        var notes: [String] = []
        if let pricing = UsageWords.pricing(report.pricing, now: now) { notes.append(pricing) }
        notes.append(UsageWords.notCounted)
        if let start = UsageWords.weekStart(report.weeks) { notes.append(start) }
        note = notes.joined(separator: " ")
        problem = board.problem.map { _ in UsageWords.phoneProblem }
        meter = board.claude?.weeklyWindow(at: now).map(UsageWords.meter)
        at = Self.millis(now)
    }

    private static func millis(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    private static func provider(_ limits: ProviderLimits, now: Date) -> Provider {
        Provider(
            name: limits.name,
            checkedAt: millis(limits.checkedAt),
            windows: limits.activeWindows(at: now).map { window in
                let tick = elapsed(window, now: now)
                let used = max(0, min(window.usedPercent, 100)) / 100
                return Window(
                    label: window.label,
                    line: UsageWords.windowLine(window, now: now),
                    pace: UsageWords.pace(window, now: now),
                    used: used,
                    tick: tick,
                    over: tick.map { used > $0 } ?? (used >= 1),
                    resetsAt: window.resetsAt.map(millis)
                )
            },
            notes: limits.banked.map { UsageWords.banked($0, now: now) } + [limits.unavailable].compactMap { $0 }
        )
    }

    private static func span(_ slice: UsageReport.Slice, title: String, report: UsageReport, calendar: Calendar) -> Span {
        Span(
            id: slice.span.rawValue,
            title: title,
            cost: UsageWords.value(slice.totals, .cost),
            tokens: UsageWords.value(slice.totals, .tokens),
            costLine: UsageWords.totalLine(slice, measure: .cost, weeks: report.weeks),
            tokensLine: UsageWords.totalLine(slice, measure: .tokens, weeks: report.weeks),
            unpriced: UsageWords.unpricedLine(slice, models: slice.unpricedModels),
            bars: slice.bars.map { bar in
                Bar(label: bar.label, detail: UsageWords.barDetail(bar, span: slice.span, calendar: calendar), cost: bar.totals.pricedUSD, tokens: bar.totals.tokens, future: bar.isFuture, current: bar.isCurrent)
            },
            models: lines(slice.models),
            providers: lines(slice.providers)
        )
    }

    private static func lines(_ lines: [UsageReport.Line]) -> [Line] {
        let costs = lines.map(\.totals.pricedUSD).max() ?? 0
        let tokens = Double(lines.map(\.totals.tokens).max() ?? 0)
        return lines.map { line in
            let priced = line.totals.pricedUSD > 0
            return Line(
                name: line.name,
                cost: UsageWords.lineValue(line.totals, .cost),
                tokens: UsageWords.lineValue(line.totals, .tokens),
                costShare: costs > 0 ? line.totals.pricedUSD / costs : 0,
                tokenShare: tokens > 0 ? Double(line.totals.tokens) / tokens : 0,
                unpriced: !priced && line.totals.unpricedTokens > 0,
                costUSD: line.totals.pricedUSD,
                tokenCount: line.totals.tokens
            )
        }
    }

    private static func elapsed(_ window: UsageWindow, now: Date) -> Double? {
        guard let resetsAt = window.resetsAt, let duration = window.duration, duration > 0 else { return nil }
        return min(max(1 - resetsAt.timeIntervalSince(now) / duration, 0), 1)
    }
}
