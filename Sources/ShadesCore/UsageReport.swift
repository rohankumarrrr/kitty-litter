import Foundation

public struct LimitWeeks: Sendable, Hashable {
    public static let days = 7

    public var calendar: Calendar
    public var thisWeekStarts: Date
    public var followsClaude: Bool
    public var offTheReset: TimeInterval = 0

    public init?(claudeResetsAt reset: Date?, now: Date) {
        guard let reset, let zone = TimeZone(identifier: Self.zoneIdentifier(midnightAt: reset)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        self.calendar = calendar
        followsClaude = true
        let boundary = calendar.startOfDay(for: reset.addingTimeInterval(1800))
        let week = TimeInterval(Self.days * 86_400)
        let weeksBack = (reset.timeIntervalSince(now) / week).rounded(.up)
        offTheReset = abs(reset.timeIntervalSince(boundary).truncatingRemainder(dividingBy: 3600))
        thisWeekStarts = boundary.addingTimeInterval(-weeksBack * week)
    }

    public init(calendarWeeksIn zone: TimeZone, now: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = Calendar.current.firstWeekday
        self.calendar = calendar
        followsClaude = false
        thisWeekStarts = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
    }

    public var zone: TimeZone { calendar.timeZone }

    public func start(ofWeek back: Int) -> Date {
        calendar.date(byAdding: .day, value: -Self.days * back, to: thisWeekStarts) ?? thisWeekStarts
    }

    public func day(_ date: Date) -> String {
        UsageDay.string(date, in: calendar)
    }

    public static func zoneIdentifier(midnightAt reset: Date) -> String {
        let secondsIntoDay = reset.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400)
        let hour = Int((secondsIntoDay / 3600).rounded()) % 24
        var offset = -hour
        if offset < -12 { offset += 24 }
        if offset == 0 { return "Etc/GMT" }
        return offset < 0 ? "Etc/GMT+\(-offset)" : "Etc/GMT-\(offset)"
    }
}

public enum UsageDay {
    public static func string(_ date: Date, in calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

public struct UsageReport: Sendable {
    public static let weeksShown = 5

    public enum Span: String, CaseIterable, Sendable {
        case week
        case weeks
        case month
    }

    public enum Measure: String, CaseIterable, Sendable {
        case cost
        case tokens
    }

    public struct Filter: Hashable, Sendable {
        public var provider: String?
        public var model: String?

        public init(provider: String? = nil, model: String? = nil) {
            self.provider = provider
            self.model = model
        }

        public var isEmpty: Bool { provider == nil && model == nil }

        func keeps(_ bucket: UsageBucket) -> Bool {
            (provider == nil || bucket.provider == provider) && (model == nil || bucket.model == model)
        }
    }

    public struct Totals: Hashable, Sendable {
        public var pricedUSD: Double = 0
        public var savingsUSD: Double = 0
        public var tokens = 0
        public var unpricedTokens = 0

        public init() {}

        public var isEmpty: Bool { tokens == 0 }

        public func value(_ measure: Measure) -> Double {
            switch measure {
            case .cost: pricedUSD
            case .tokens: Double(tokens)
            }
        }

        mutating func add(_ bucket: UsageBucket) {
            pricedUSD += bucket.pricedUSD
            savingsUSD += bucket.cacheSavingsUSD
            tokens += bucket.tokens.total
            unpricedTokens += bucket.unpricedTokens
        }
    }

    public struct Bar: Hashable, Sendable {
        public var label: String
        public var starts: Date
        public var ends: Date
        public var totals: Totals
        public var isFuture: Bool
        public var isCurrent: Bool
    }

    public struct Line: Hashable, Sendable {
        public var key: String
        public var name: String
        public var totals: Totals
    }

    public struct Slice: Sendable {
        public var span: Span
        public var bars: [Bar]
        public var totals: Totals
        public var previous: Totals?
        public var providers: [Line]
        public var models: [Line]
        public var sources: [Line]

        public var unpricedModels: [String] {
            models.filter { $0.totals.unpricedTokens > 0 && (picked == nil || $0.key == picked) }.map(\.name)
        }

        var picked: String?
    }

    public var limits: [ProviderLimits]
    public var weeks: LimitWeeks
    public var weekly: UsageSummary?
    public var daily: UsageSummary?
    public var local: Calendar
    public var now: Date
    public var home: String

    public init(limits: [ProviderLimits], weeks: LimitWeeks, weekly: UsageSummary?, daily: UsageSummary?, local: Calendar, now: Date, home: String) {
        self.limits = limits
        self.weeks = weeks
        self.weekly = weekly
        self.daily = daily
        self.local = local
        self.now = now
        self.home = home
    }

    public static func weeks(for claude: ClaudeUsage?, now: Date, local: TimeZone) -> LimitWeeks {
        let reset = claude?.weeklyWindow(at: now)?.resetsAt
        return LimitWeeks(claudeResetsAt: reset, now: now) ?? LimitWeeks(calendarWeeksIn: local, now: now)
    }

    public static func queries(weeks: LimitWeeks, local: Calendar, now: Date, provisional: Bool) -> (weekly: UsageQuery, daily: UsageQuery) {
        let monthStart = local.dateInterval(of: .month, for: now)?.start ?? now
        let lastMonth = local.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let weekly = UsageQuery(
            sinceDay: weeks.day(weeks.start(ofWeek: weeksShown - 1)),
            untilDay: weeks.day(now),
            timeZone: weeks.zone.identifier,
            provisional: provisional
        )
        let daily = UsageQuery(
            sinceDay: UsageDay.string(lastMonth, in: local),
            untilDay: UsageDay.string(now, in: local),
            timeZone: local.timeZone.identifier,
            provisional: provisional
        )
        return (weekly, daily)
    }

    public var pricing: UsageSummary.Pricing? { weekly?.pricing ?? daily?.pricing }

    public var isRefreshing: Bool { weekly?.isRefreshing == true || daily?.isRefreshing == true }

    public var scanMilliseconds: Int { max(weekly?.scanMilliseconds ?? 0, daily?.scanMilliseconds ?? 0) }

    public func slice(_ span: Span, filter: Filter = Filter(), by measure: Measure = .cost) -> Slice {
        let (buckets, bars, previous) = switch span {
        case .week: weekSlice(filter)
        case .weeks: weeksSlice(filter)
        case .month: monthSlice(filter)
        }
        var totals = Totals()
        for bucket in buckets where filter.keeps(bucket) { totals.add(bucket) }
        return Slice(
            span: span,
            bars: bars,
            totals: totals,
            previous: previous,
            providers: lines(buckets, keyed: \.provider, keeping: Filter(model: filter.model), by: measure) { ProviderLimits.name(ofDriver: $0) },
            models: lines(buckets, keyed: \.model, keeping: Filter(provider: filter.provider), by: measure) { $0 },
            sources: lines(buckets, keyed: { $0.source ?? "" }, keeping: filter, by: measure) { sourceName($0) },
            picked: filter.model
        )
    }

    public func sourceName(_ path: String) -> String {
        guard !path.isEmpty else { return "Elsewhere" }
        var name = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : Substring(path)
        while name.hasSuffix("/") { name = name.dropLast() }
        for tail in ["/projects", "/sessions"] where name.hasSuffix(tail) {
            name = name.dropLast(tail.count)
        }
        return String(name)
    }

    private func weekSlice(_ filter: Filter) -> ([UsageBucket], [Bar], Totals?) {
        let calendar = weeks.calendar
        let starts = weeks.start(ofWeek: 0)
        let days = (0..<LimitWeeks.days).map { calendar.date(byAdding: .day, value: $0, to: starts) ?? starts }
        let inWeek = Set(days.map(weeks.day))
        let buckets = weekly?.buckets.filter { inWeek.contains($0.day) } ?? []
        let byDay = totalsByDay(buckets, filter)
        let bars = days.map { day in
            let ends = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            return bar(weekdayName(day.addingTimeInterval(ends.timeIntervalSince(day) / 2)), day, ends, byDay[weeks.day(day)])
        }
        return (buckets, bars, weekTotals(back: 1, filter))
    }

    private func weeksSlice(_ filter: Filter) -> ([UsageBucket], [Bar], Totals?) {
        let firstDay = weeks.day(weeks.start(ofWeek: Self.weeksShown - 1))
        let buckets = weekly?.buckets.filter { $0.day >= firstDay } ?? []
        let bars = (0..<Self.weeksShown).reversed().map { back in
            let starts = weeks.start(ofWeek: back)
            let ends = weeks.start(ofWeek: back - 1)
            return bar(shortDate(starts.addingTimeInterval(12 * 3600)), starts, ends, weekTotals(back: back, filter))
        }
        return (buckets, bars, nil)
    }

    private func monthSlice(_ filter: Filter) -> ([UsageBucket], [Bar], Totals?) {
        guard let month = local.dateInterval(of: .month, for: now) else { return ([], [], nil) }
        let prefix = String(UsageDay.string(month.start, in: local).prefix(7))
        let buckets = daily?.buckets.filter { $0.day.hasPrefix(prefix) } ?? []
        let byDay = totalsByDay(buckets, filter)
        var bars: [Bar] = []
        var day = month.start
        while day < month.end {
            let next = local.date(byAdding: .day, value: 1, to: day) ?? month.end
            bars.append(bar(String(local.component(.day, from: day)), day, next, byDay[UsageDay.string(day, in: local)]))
            day = next
        }
        let lastMonth = local.date(byAdding: .month, value: -1, to: month.start) ?? month.start
        let lastPrefix = String(UsageDay.string(lastMonth, in: local).prefix(7))
        var previous = Totals()
        for bucket in daily?.buckets ?? [] where bucket.day.hasPrefix(lastPrefix) && filter.keeps(bucket) { previous.add(bucket) }
        return (buckets, bars, daily == nil ? nil : previous)
    }

    private func weekTotals(back: Int, _ filter: Filter) -> Totals {
        let first = weeks.day(weeks.start(ofWeek: back))
        let after = weeks.day(weeks.start(ofWeek: back - 1))
        var totals = Totals()
        for bucket in weekly?.buckets ?? [] where bucket.day >= first && bucket.day < after && filter.keeps(bucket) {
            totals.add(bucket)
        }
        return totals
    }

    private func totalsByDay(_ buckets: [UsageBucket], _ filter: Filter) -> [String: Totals] {
        var byDay: [String: Totals] = [:]
        for bucket in buckets where filter.keeps(bucket) { byDay[bucket.day, default: Totals()].add(bucket) }
        return byDay
    }

    private func bar(_ label: String, _ starts: Date, _ ends: Date, _ totals: Totals?) -> Bar {
        Bar(label: label, starts: starts, ends: ends, totals: totals ?? Totals(), isFuture: starts > now, isCurrent: starts <= now && now < ends)
    }

    private func lines(_ buckets: [UsageBucket], keyed key: (UsageBucket) -> String, keeping filter: Filter, by measure: Measure, name: (String) -> String) -> [Line] {
        var totals: [String: Totals] = [:]
        for bucket in buckets where filter.keeps(bucket) { totals[key(bucket), default: Totals()].add(bucket) }
        return totals
            .map { Line(key: $0.key, name: name($0.key), totals: $0.value) }
            .sorted { ($0.totals.value(measure), $0.totals.tokens, $1.name) > ($1.totals.value(measure), $1.totals.tokens, $0.name) }
    }

    private func weekdayName(_ date: Date) -> String {
        local.shortWeekdaySymbols[local.component(.weekday, from: date) - 1]
    }

    private func shortDate(_ date: Date) -> String {
        "\(local.shortMonthSymbols[local.component(.month, from: date) - 1]) \(local.component(.day, from: date))"
    }
}
