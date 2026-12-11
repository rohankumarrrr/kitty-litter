import Foundation
import ShadesCore

enum UsageWords {
    static let title = "Usage"
    static let subtitle = "What's left on each plan, and what your use would cost at API prices."
    static let limitsTitle = "Limits"
    static let costTitle = "At API prices"
    static let spans: [(UsageReport.Span, String)] = [(.week, "This week"), (.weeks, "5 weeks"), (.month, "This month")]
    static let measures: [(UsageReport.Measure, String)] = [(.cost, "Cost"), (.tokens, "Tokens")]
    static let loading = "Adding up your usage…"
    static let noLimits = "T3 Code hasn't shared any limits yet."
    static let notCounted = "claude.ai chats leave no record on this Mac, so they aren't counted."
    static let clearFilter = "Show all"
    static let phoneState = "What's left, and what it would cost"
    static let phoneProblem = "T3 Code couldn't add up your usage just now. Your Mac will try again."

    static func meter(_ window: UsageWindow) -> String {
        "\(window.leftPercent)% left"
    }

    static func money(_ dollars: Double) -> String {
        if dollars <= 0 { return "$0" }
        if dollars < 0.01 { return "<$0.01" }
        let style = FloatingPointFormatStyle<Double>.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        return dollars >= 1000 ? dollars.formatted(style.precision(.fractionLength(0))) : dollars.formatted(style.precision(.fractionLength(2)))
    }

    static func tokens(_ count: Int) -> String {
        let value = Double(count)
        switch count {
        case ..<1000: return "\(count)"
        case ..<1_000_000: return trimmed(value / 1000) + "K"
        case ..<1_000_000_000: return trimmed(value / 1_000_000) + "M"
        default: return trimmed(value / 1_000_000_000) + "B"
        }
    }

    static let unpriced = "Unpriced"

    static func value(_ totals: UsageReport.Totals, _ measure: UsageReport.Measure) -> String {
        switch measure {
        case .cost: totals.pricedUSD <= 0 && totals.unpricedTokens > 0 ? unpriced : money(totals.pricedUSD)
        case .tokens: tokens(totals.tokens)
        }
    }

    static func lineValue(_ totals: UsageReport.Totals, _ measure: UsageReport.Measure) -> String {
        switch measure {
        case .tokens:
            return tokens(totals.tokens) + (totals.unpricedTokens > 0 && totals.unpricedTokens < totals.tokens ? " (\(tokens(totals.unpricedTokens)) unpriced)" : "")
        case .cost:
            if totals.pricedUSD <= 0, totals.unpricedTokens > 0 { return "Unpriced · \(tokens(totals.unpricedTokens)) tokens" }
            return money(totals.pricedUSD) + (totals.unpricedTokens > 0 ? " + \(tokens(totals.unpricedTokens)) unpriced" : "")
        }
    }

    static func spanName(_ span: UsageReport.Span, weeks: LimitWeeks) -> String {
        switch span {
        case .week: weeks.followsClaude ? "this limit week" : "this week"
        case .weeks: weeks.followsClaude ? "the last 5 limit weeks" : "the last 5 weeks"
        case .month: "this month"
        }
    }

    static func previousName(_ span: UsageReport.Span) -> String {
        span == .month ? "last month" : "last week"
    }

    static func totalLine(_ slice: UsageReport.Slice, measure: UsageReport.Measure, weeks: LimitWeeks) -> String {
        var parts = ["\(measure == .cost ? "at API prices" : "tokens") \(spanName(slice.span, weeks: weeks))"]
        if measure == .cost, slice.totals.savingsUSD > 0 { parts.append("caching saved \(money(slice.totals.savingsUSD))") }
        if let previous = slice.previous { parts.append("\(value(previous, measure)) \(previousName(slice.span))") }
        return parts.joined(separator: " · ")
    }

    static func unpricedLine(_ slice: UsageReport.Slice, models: [String]) -> String? {
        guard slice.totals.unpricedTokens > 0 else { return nil }
        let names = models.prefix(3).joined(separator: ", ") + (models.count > 3 ? " and \(models.count - 3) more" : "")
        return "\(tokens(slice.totals.unpricedTokens)) tokens aren't in the cost, since T3 has no API price for \(names.isEmpty ? "them" : names) yet."
    }

    static func barDetail(_ bar: UsageReport.Bar, span: UsageReport.Span, calendar: Calendar) -> String {
        let when = barSpan(bar, span: span, calendar: calendar)
        guard !bar.isFuture else { return "\(when): still to come" }
        let priced = bar.totals.pricedUSD > 0 || bar.totals.unpricedTokens == 0
        var parts = priced ? ["\(when): \(money(bar.totals.pricedUSD))", "\(tokens(bar.totals.tokens)) tokens"] : ["\(when): \(tokens(bar.totals.tokens)) tokens"]
        if bar.totals.unpricedTokens > 0 { parts.append("\(tokens(bar.totals.unpricedTokens)) unpriced") }
        return parts.joined(separator: " · ")
    }

    static func barSpan(_ bar: UsageReport.Bar, span: UsageReport.Span, calendar: Calendar) -> String {
        let day = Date.FormatStyle(date: .omitted, time: .omitted, locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).month(.abbreviated).day()
        let time = Date.FormatStyle(date: .omitted, time: .omitted, locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).hour(.defaultDigits(amPM: .abbreviated))
        let lastMoment = bar.ends.addingTimeInterval(-1)
        if span == .month { return bar.starts.formatted(day) }
        if calendar.component(.hour, from: bar.starts) == 0 && calendar.component(.minute, from: bar.starts) == 0 {
            return span == .week ? bar.starts.formatted(day) : "\(bar.starts.formatted(day)) – \(lastMoment.formatted(day))"
        }
        return "\(bar.starts.formatted(day)) \(bar.starts.formatted(time)) – \(bar.ends.formatted(day)) \(bar.ends.formatted(time))"
    }

    static func windowLine(_ window: UsageWindow, now: Date) -> String {
        let resets = window.resetsAt.map { ", resets \(ClaudeUsage.formatReset($0, relativeTo: now))" } ?? ""
        return "\(window.roundedPercent)% used\(resets)"
    }

    static func pace(_ window: UsageWindow, now: Date) -> String? {
        switch window.pace(at: now) {
        case .lasts(let projected)?:
            return "Projection: about \(Int(projected.rounded()))% by the reset at this pace"
        case .runsOut(let at)?:
            let ahead = window.resetsAt.map { early(between: at, and: $0) } ?? ""
            return "Projection: runs out \(ClaudeUsage.formatReset(at, relativeTo: now)) at this pace\(ahead)"
        case .out?:
            return "Used up until it resets"
        case nil:
            return nil
        }
    }

    static func banked(_ reset: BankedReset, now: Date) -> String {
        let expires = reset.expiresAt.map { ", the next expires \(ClaudeUsage.formatReset($0, relativeTo: now))" } ?? ""
        return "\(reset.label.prefix(1).uppercased() + reset.label.dropFirst()): \(reset.count) banked\(expires)"
    }

    static func pricing(_ pricing: UsageSummary.Pricing?, now: Date) -> String? {
        guard let pricing else { return nil }
        switch pricing.status {
        case .fresh, .cached:
            let when = pricing.fetchedAt.map { ", \(ClaudeUsage.formatFreshness(checkedAt: $0, now: now).replacingOccurrences(of: "checked", with: "updated"))" } ?? ""
            return "API prices from \(pricing.source)\(when)."
        case .unavailable:
            return "T3 couldn't get API prices just now, so every token shows as unpriced."
        }
    }

    static func sharedFolder(_ sources: [UsageReport.Line]) -> String? {
        guard sources.count == 1, let only = sources.first, only.key.hasSuffix("/.claude/projects") else { return nil }
        return "Claude Code sessions are counted by the folder they're kept in, \(only.name), together, whichever app ran them."
    }

    static func weekStart(_ weeks: LimitWeeks) -> String? {
        guard weeks.followsClaude, weeks.offTheReset >= 60 else { return nil }
        return "Limit weeks start on the hour nearest Claude's weekly reset, \(Int((weeks.offTheReset / 60).rounded())) minutes from it, since T3 adds use up a day at a time."
    }

    static func scanned(_ milliseconds: Int, refreshing: Bool) -> String {
        refreshing ? "Updating from T3…" : "T3 added this up in \(milliseconds < 1000 ? "\(milliseconds) ms" : "\(trimmed(Double(milliseconds) / 1000)) s")."
    }

    private static func early(between end: Date, and reset: Date) -> String {
        let hours = Int((reset.timeIntervalSince(end) / 3600).rounded())
        guard hours > 0 else { return "" }
        return hours < 48 ? ", \(hours)h before the reset" : ", \(hours / 24) days before the reset"
    }

    private static func trimmed(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value).replacingOccurrences(of: ".0", with: "") : String(Int(value.rounded()))
    }
}
