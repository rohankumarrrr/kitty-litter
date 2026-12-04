import Foundation

public struct ClaudeUsageLimit: Codable, Sendable, Hashable {
    public struct Detection: Equatable, Sendable {
        public let resetAt: Date?

        public init(resetAt: Date?) {
            self.resetAt = resetAt
        }
    }

    public static let defaultCooldown: TimeInterval = 15 * 60
    // Outside the repo: Claude's longest limit is the weekly one, so a reset further off than that was read wrong.
    public static let longestLimit: TimeInterval = 8 * 24 * 60 * 60

    public struct Move: Codable, Sendable, Hashable {
        public let to: ModelChoice
        public let after: String?
        let insteadOf: ModelChoice?
        let before: String?
        let startedAt: Date?
        let lastMessageAt: Date?
        var carriedOnBy: String?
        var notedAt: Date?
        var lastRunThere: String?
        public internal(set) var isBack = false
        public internal(set) var awaitingFallback = false
        var returning = false

        private enum CodingKeys: String, CodingKey {
            case to, after, insteadOf, before, startedAt, lastMessageAt, carriedOnBy, notedAt, lastRunThere, isBack, awaitingFallback, returning
        }

        public var usual: UsualModel { insteadOf.map(UsualModel.model) ?? .theOneOf(run: after ?? "") }

        func holds(_ thread: AgentThread) -> Bool { thread.provider == to.provider && thread.model == to.model }

        init(
            to: ModelChoice,
            after: String?,
            insteadOf: ModelChoice?,
            before: String? = nil,
            startedAt: Date?,
            lastMessageAt: Date?,
            carriedOnBy: String? = nil,
            notedAt: Date? = nil,
            lastRunThere: String? = nil,
            isBack: Bool = false,
            awaitingFallback: Bool = false,
            returning: Bool = false
        ) {
            self.to = to
            self.after = after
            self.insteadOf = insteadOf
            self.before = before
            self.startedAt = startedAt
            self.lastMessageAt = lastMessageAt
            self.carriedOnBy = carriedOnBy
            self.notedAt = notedAt
            self.lastRunThere = lastRunThere
            self.isBack = isBack
            self.awaitingFallback = awaitingFallback
            self.returning = returning
        }

        public init(from decoder: Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            to = try saved.decode(ModelChoice.self, forKey: .to)
            after = try saved.decodeIfPresent(String.self, forKey: .after)
            insteadOf = try saved.decodeIfPresent(ModelChoice.self, forKey: .insteadOf)
            before = try saved.decodeIfPresent(String.self, forKey: .before)
            startedAt = try saved.decodeIfPresent(Date.self, forKey: .startedAt)
            lastMessageAt = try saved.decodeIfPresent(Date.self, forKey: .lastMessageAt)
            carriedOnBy = try saved.decodeIfPresent(String.self, forKey: .carriedOnBy)
            notedAt = try saved.decodeIfPresent(Date.self, forKey: .notedAt)
            lastRunThere = try saved.decodeIfPresent(String.self, forKey: .lastRunThere)
            isBack = try saved.decodeIfPresent(Bool.self, forKey: .isBack) ?? false
            awaitingFallback = try saved.decodeIfPresent(Bool.self, forKey: .awaitingFallback) ?? false
            returning = try saved.decodeIfPresent(Bool.self, forKey: .returning) ?? false
        }
    }

    public struct HeldMode: Codable, Sendable, Hashable {
        public let original: RuntimeMode
        public let held: RuntimeMode
        public let replacing: RuntimeMode?

        public init(original: RuntimeMode, held: RuntimeMode, replacing: RuntimeMode? = nil) {
            self.original = original
            self.held = held
            self.replacing = replacing
        }

        public func matches(_ mode: RuntimeMode?) -> Bool {
            guard let mode else { return false }
            return mode == held || mode == original || mode == replacing
        }
    }

    public struct ModeRestore: Sendable, Hashable {
        public let target: RuntimeMode
        public let from: RuntimeMode

        public init(target: RuntimeMode, from: RuntimeMode) {
            self.target = target
            self.from = from
        }
    }

    public struct Resumed: Codable, Sendable, Hashable {
        let after: String
        let startedAt: Date?
        let lastMessageAt: Date?
        var by: String?
        var notedAt: Date?
    }

    // Outside the repo: T3's own auto-resume gives up on a limit that reset longer ago than this too.
    public static let longestWaitToResume: TimeInterval = 24 * 60 * 60

    public var resetAt: Date?
    public internal(set) var moves: [String: Move] = [:]
    public internal(set) var heldModes: [String: HeldMode] = [:]
    public internal(set) var resumed: [String: Resumed] = [:]
    public internal(set) var waiting: [String: String] = [:]
    public internal(set) var serverThreads: Set<String> = []
    var asked: Set<String> = []
    var checkedForSwitch: Set<String> = []
    var checkedForModeUpgrade: [String: String] = [:]
    var switchingToFallback: Set<String> = []
    var awaitingSwitch: Set<String> = []
    var upgradingModes: [String: Int] = [:]
    var comingBack: Set<String> = []
    var restoringModes: Set<String> = []
    var resuming: Set<String> = []

    private enum CodingKeys: String, CodingKey {
        case resetAt, moves, heldModes, heldFromAuto, resumed, waiting, serverThreads
    }

    public init(resetAt: Date? = nil) {
        self.resetAt = resetAt
    }

    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        resetAt = try saved.decodeIfPresent(Date.self, forKey: .resetAt)
        moves = try saved.decodeIfPresent([String: Move].self, forKey: .moves) ?? [:]
        var modes = try saved.decodeIfPresent([String: HeldMode].self, forKey: .heldModes) ?? [:]
        for id in try saved.decodeIfPresent(Set<String>.self, forKey: .heldFromAuto) ?? [] where modes[id] == nil {
            modes[id] = HeldMode(original: .auto, held: .approvalRequired)
        }
        heldModes = modes
        resumed = try saved.decodeIfPresent([String: Resumed].self, forKey: .resumed) ?? [:]
        waiting = try saved.decodeIfPresent([String: String].self, forKey: .waiting) ?? [:]
        serverThreads = try saved.decodeIfPresent(Set<String>.self, forKey: .serverThreads) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var saved = encoder.container(keyedBy: CodingKeys.self)
        try saved.encodeIfPresent(resetAt, forKey: .resetAt)
        try saved.encode(moves, forKey: .moves)
        try saved.encode(heldModes, forKey: .heldModes)
        try saved.encode(resumed, forKey: .resumed)
        try saved.encode(waiting, forKey: .waiting)
        try saved.encode(serverThreads, forKey: .serverThreads)
    }

    public var kept: ClaudeUsageLimit {
        var kept = self
        kept.asked = []
        kept.checkedForSwitch = []
        kept.checkedForModeUpgrade = [:]
        kept.switchingToFallback = []
        kept.awaitingSwitch = []
        kept.upgradingModes = [:]
        kept.comingBack = []
        kept.restoringModes = []
        kept.resuming = []
        kept.serverThreads = serverThreads.filter {
            moves[$0] != nil || heldModes[$0] != nil || waiting[$0] != nil || resumed[$0] != nil
        }
        return kept
    }

    public func isActive(at now: Date) -> Bool {
        guard let resetAt else { return false }
        return resetAt > now
    }

    public func effectiveModel(for configured: ModelChoice, fallback: ModelChoice, at now: Date) -> ModelChoice {
        guard usesFallback(for: configured, at: now) else { return configured }
        return fallback
    }

    public func usesFallback(for configured: ModelChoice, at now: Date) -> Bool {
        configured.isClaude && isActive(at: now)
    }

    @discardableResult
    public mutating func noteLimit(resetAt candidate: Date?, now: Date) -> Bool {
        let believed = candidate.flatMap { $0 <= now.addingTimeInterval(Self.longestLimit) ? $0 : nil }
        let target = believed ?? now.addingTimeInterval(Self.defaultCooldown)
        guard target > now else { return false }
        if let current = resetAt, current >= target { return false }
        if !isActive(at: now) {
            checkedForSwitch = []
            checkedForModeUpgrade = [:]
        }
        resetAt = target
        return true
    }

    @discardableResult
    public mutating func noteThreads(_ threads: [AgentThread], now: Date) -> Bool {
        var changed = false
        for thread in threads {
            if let end = end(for: thread), noteLimit(resetAt: end, now: now) { changed = true }
        }
        return changed
    }

    @discardableResult
    public mutating func clearIfReset(at now: Date) -> Bool {
        guard let resetAt, resetAt <= now else { return false }
        self.resetAt = nil
        checkedForSwitch = []
        checkedForModeUpgrade = [:]
        return true
    }

    public static func detect(
        errorClass: String? = nil,
        message: String? = nil,
        resetAt: Date? = nil,
        reference: Date = Date(),
        defaultTimeZone: TimeZone = .current
    ) -> Detection? {
        let matched = errorClass == "usage_limit" || resetAt != nil || (errorClass == nil && isLimitText(message))
        guard matched else { return nil }
        return Detection(resetAt: resetAt ?? parseReset(in: message, relativeTo: reference, defaultTimeZone: defaultTimeZone))
    }

    public static func isLimitText(_ text: String?) -> Bool {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return false }
        let lowered = raw.lowercased()
        if lowered.contains("usage_limit") || lowered.contains("usage limit") { return true }
        if lowered.contains("rate_limit") || lowered.contains("rate limit") { return true }
        if lowered.contains("api_error_429") { return true }
        if lowered.contains("hit your") && lowered.contains("limit") { return true }
        if lowered.contains("weekly limit") || lowered.contains("5-hour limit") || lowered.contains("session limit") { return true }
        return false
    }

    public static func parseReset(
        in text: String?,
        relativeTo reference: Date,
        defaultTimeZone: TimeZone = .current
    ) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        guard let resetsRange = text.range(of: #"\bresets\b"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let after = String(text[resetsRange.upperBound...])
        let line = after.split(whereSeparator: \.isNewline).first.map(String.init) ?? after

        if let iso = firstMatch(#"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})"#, in: line) {
            if let date = parseISO8601(iso) { return date }
        }

        var zone = defaultTimeZone
        var body = line
        if let tzRange = body.range(of: #"\(([^)]+)\)"#, options: .regularExpression) {
            let inner = String(body[tzRange]).dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            if let resolved = TimeZone(identifier: inner) ?? TimeZone(abbreviation: inner) {
                zone = resolved
            }
            body.removeSubrange(tzRange)
        }

        body = body.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·.,:-")))
        if let atPrefix = body.range(of: #"^at\s+"#, options: [.regularExpression, .caseInsensitive]) {
            body.removeSubrange(atPrefix)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone

        if let dated = parseMonthDayTime(body, calendar: calendar, reference: reference) {
            return dated
        }
        return parseTimeOnly(body, calendar: calendar, reference: reference)
    }

    private static func parseMonthDayTime(_ body: String, calendar: Calendar, reference: Date) -> Date? {
        let pattern = #"^([A-Za-z]+)\s+(\d{1,2})(?:,?\s*(\d{4}))?(?:,?\s*(?:at\s+)?)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let monthText = capture(match, 1, in: body),
              let month = monthNumber(monthText),
              let day = capture(match, 2, in: body).flatMap(Int.init),
              let rawHour = capture(match, 4, in: body).flatMap(Int.init)
        else { return nil }

        let explicitYear = capture(match, 3, in: body).flatMap(Int.init)
        let minute = capture(match, 5, in: body).flatMap(Int.init) ?? 0
        let meridiem = capture(match, 6, in: body)?.lowercased()
        guard let hour = resolvedHour(rawHour, meridiem: meridiem), (0..<60).contains(minute) else { return nil }

        let baseYear = explicitYear ?? calendar.component(.year, from: reference)
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = baseYear
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0

        guard let date = calendar.date(from: components) else { return nil }
        if explicitYear == nil, date <= reference {
            components.year = baseYear + 1
            return calendar.date(from: components)
        }
        return date
    }

    private static func parseTimeOnly(_ body: String, calendar: Calendar, reference: Date) -> Date? {
        let pattern = #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let rawHour = capture(match, 1, in: body).flatMap(Int.init)
        else { return nil }

        let minuteText = capture(match, 2, in: body)
        let meridiem = capture(match, 3, in: body)?.lowercased()
        guard minuteText != nil || meridiem != nil else { return nil }
        let minute = minuteText.flatMap(Int.init) ?? 0
        guard let hour = resolvedHour(rawHour, meridiem: meridiem), (0..<60).contains(minute) else { return nil }

        var components = calendar.dateComponents([.year, .month, .day], from: reference)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.hour = hour
        components.minute = minute
        components.second = 0

        guard let today = calendar.date(from: components) else { return nil }
        if today <= reference {
            return calendar.date(byAdding: .day, value: 1, to: today)
        }
        return today
    }

    private static func resolvedHour(_ hour: Int, meridiem: String?) -> Int? {
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "am" { return hour == 12 ? 0 : hour }
            return hour == 12 ? 12 : hour + 12
        }
        guard (0...23).contains(hour) else { return nil }
        return hour
    }

    private static func monthNumber(_ text: String) -> Int? {
        switch text.lowercased() {
        case "jan", "january": return 1
        case "feb", "february": return 2
        case "mar", "march": return 3
        case "apr", "april": return 4
        case "may": return 5
        case "jun", "june": return 6
        case "jul", "july": return 7
        case "aug", "august": return 8
        case "sep", "sept", "september": return 9
        case "oct", "october": return 10
        case "nov", "november": return 11
        case "dec", "december": return 12
        default: return nil
        }
    }

    private static func capture(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return String(text[swiftRange])
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    private static func parseISO8601(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
    }

    public static var fileURL: URL { Settings.directory.appendingPathComponent("claude-fallback.json") }

    public static func load(from file: URL = fileURL) -> ClaudeUsageLimit {
        guard let data = try? Data(contentsOf: file) else { return ClaudeUsageLimit() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ClaudeUsageLimit.self, from: data)) ?? ClaudeUsageLimit()
    }

    public func save(to file: URL = fileURL) throws {
        if kept == ClaudeUsageLimit() {
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}
