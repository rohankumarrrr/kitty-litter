import Foundation

public struct ClaudeUsageWindow: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case session
        case weekly
        case monthly
        case other
    }

    public var id: String
    public var kind: Kind
    public var label: String
    public var usedPercent: Double
    public var resetsAt: Date?
    public var modelIDs: [String]?

    public init(
        id: String,
        kind: Kind,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        modelIDs: [String]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.modelIDs = modelIDs
    }

    public var roundedPercent: Int {
        Int(max(0, min(100, usedPercent)).rounded())
    }

    public var isModelScoped: Bool {
        if let modelIDs, !modelIDs.isEmpty { return true }
        return kind == .weekly && id.hasPrefix("seven_day_")
    }

    public func isActive(at now: Date) -> Bool {
        guard let resetsAt else { return true }
        return resetsAt > now
    }
}

public struct ClaudeUsage: Codable, Sendable, Hashable {
    public static let warningThreshold: Double = 80

    public var checkedAt: Date
    public var windows: [ClaudeUsageWindow]

    public init(checkedAt: Date, windows: [ClaudeUsageWindow]) {
        self.checkedAt = checkedAt
        self.windows = windows
    }

    public func weeklyWindow(at now: Date) -> ClaudeUsageWindow? {
        let active = windows.filter { $0.kind == .weekly && $0.isActive(at: now) }
        return active.first { $0.id == "seven_day" } ?? active.first { !$0.isModelScoped }
    }

    public func sessionWindow(at now: Date) -> ClaudeUsageWindow? {
        let active = windows.filter { $0.kind == .session && $0.isActive(at: now) }
        return active.first { $0.id == "five_hour" } ?? active.first { !$0.isModelScoped }
    }

    public func warningWindow(at now: Date) -> ClaudeUsageWindow? {
        if let weekly = weeklyWindow(at: now), weekly.usedPercent >= Self.warningThreshold {
            return weekly
        }
        if let session = sessionWindow(at: now), session.usedPercent >= Self.warningThreshold {
            return session
        }
        return nil
    }

    public func weeklyWarningWindow(at now: Date) -> ClaudeUsageWindow? {
        guard let weekly = weeklyWindow(at: now), weekly.usedPercent >= Self.warningThreshold else { return nil }
        return weekly
    }

    public func warningLine(
        at now: Date,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String? {
        guard let window = warningWindow(at: now) else { return nil }
        return Self.formatLine(window: window, checkedAt: checkedAt, now: now, timeZone: timeZone, locale: locale)
    }

    public static func formatLine(
        window: ClaudeUsageWindow,
        checkedAt: Date,
        now: Date,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let scope = window.kind == .weekly ? "this week" : "this session"
        let resets = window.resetsAt.map { ", resets \(formatReset($0, relativeTo: now, timeZone: timeZone, locale: locale))" } ?? ""
        let freshness = formatFreshness(checkedAt: checkedAt, now: now)
        return "Claude: \(window.roundedPercent)% of \(scope) used\(resets) · \(freshness)"
    }

    public static func notificationBody(
        for window: ClaudeUsageWindow,
        now: Date,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let resets = window.resetsAt.map { ", resets \(formatReset($0, relativeTo: now, timeZone: timeZone, locale: locale))" } ?? ""
        return "\(window.roundedPercent)% of this week used\(resets)"
    }

    public static func formatReset(
        _ date: Date,
        relativeTo now: Date,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let minute = calendar.component(.minute, from: date)
        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = timeZone
        timeFormatter.locale = locale
        timeFormatter.dateFormat = minute == 0 ? "h a" : "h:mm a"
        let time = timeFormatter.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) {
            return time
        }
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = timeZone
        dayFormatter.locale = locale
        let daysAhead = date.timeIntervalSince(now) / (24 * 60 * 60)
        dayFormatter.dateFormat = daysAhead < 6 ? "EEE" : "MMM d"
        return "\(dayFormatter.string(from: date)) \(time)"
    }

    public static func formatFreshness(checkedAt: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(checkedAt)))
        if seconds < 60 { return "checked just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "checked \(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "checked \(hours)h ago" }
        let days = hours / 24
        return "checked \(days)d ago"
    }
}

public struct ClaudeUsageNotice: Codable, Sendable, Hashable {
    public static let resetMatchTolerance: TimeInterval = 60 * 60

    public var notifiedWeeklyResetAt: Date?

    public init(notifiedWeeklyResetAt: Date? = nil) {
        self.notifiedWeeklyResetAt = notifiedWeeklyResetAt
    }

    public mutating func takeWeeklyAlert(for usage: ClaudeUsage?, at now: Date) -> ClaudeUsageWindow? {
        guard let weekly = usage?.weeklyWarningWindow(at: now),
              let resetsAt = weekly.resetsAt,
              resetsAt > now
        else { return nil }
        if let previous = notifiedWeeklyResetAt,
           abs(previous.timeIntervalSince(resetsAt)) < Self.resetMatchTolerance {
            return nil
        }
        notifiedWeeklyResetAt = resetsAt
        return weekly
    }

    public static var fileURL: URL {
        Settings.directory.appendingPathComponent("claude-usage.json")
    }

    public static func load(from file: URL = fileURL) -> ClaudeUsageNotice {
        guard let data = try? Data(contentsOf: file) else { return ClaudeUsageNotice() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ClaudeUsageNotice.self, from: data)) ?? ClaudeUsageNotice()
    }

    public func save(to file: URL = fileURL) throws {
        if notifiedWeeklyResetAt == nil {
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
