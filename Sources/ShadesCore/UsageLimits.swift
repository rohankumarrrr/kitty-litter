import Foundation

public struct UsageWindow: Codable, Sendable, Hashable {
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
    public var duration: TimeInterval?

    public init(
        id: String,
        kind: Kind,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        modelIDs: [String]? = nil,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.modelIDs = modelIDs
        self.duration = duration
    }

    public var roundedPercent: Int {
        Int(max(0, min(100, usedPercent)).rounded())
    }

    public var leftPercent: Int { 100 - roundedPercent }

    public var isModelScoped: Bool {
        if let modelIDs, !modelIDs.isEmpty { return true }
        return kind == .weekly && id.hasPrefix("seven_day_")
    }

    public func isActive(at now: Date) -> Bool {
        guard let resetsAt else { return true }
        return resetsAt > now
    }

    public func elapsed(at now: Date) -> Double? {
        guard let resetsAt, let duration, duration > 0 else { return nil }
        return min(max(1 - resetsAt.timeIntervalSince(now) / duration, 0), 1)
    }

    public static let earliestPace = 0.05

    public func pace(at now: Date) -> UsagePace? {
        guard let resetsAt, let duration, duration > 0, resetsAt > now else { return nil }
        if usedPercent >= 100 { return .out }
        let start = resetsAt.addingTimeInterval(-duration)
        let elapsed = now.timeIntervalSince(start)
        guard elapsed >= duration * Self.earliestPace else { return nil }
        let projected = usedPercent * duration / elapsed
        guard projected >= 100 else { return .lasts(projectedPercent: projected) }
        return .runsOut(at: start.addingTimeInterval(elapsed * 100 / usedPercent))
    }
}

public enum UsagePace: Equatable, Sendable {
    case lasts(projectedPercent: Double)
    case runsOut(at: Date)
    case out
}

public struct BankedReset: Codable, Sendable, Hashable {
    public var label: String
    public var detail: String?
    public var count: Int
    public var expiresAt: Date?

    public init(label: String, detail: String? = nil, count: Int, expiresAt: Date? = nil) {
        self.label = label
        self.detail = detail
        self.count = count
        self.expiresAt = expiresAt
    }
}

public struct ProviderLimits: Codable, Sendable, Hashable, Identifiable {
    public struct UsagePage: Codable, Sendable, Hashable {
        public var label: String
        public var url: URL

        public init(label: String, url: URL) {
            self.label = label
            self.url = url
        }
    }

    public var id: String
    public var driver: String
    public var name: String
    public var checkedAt: Date
    public var windows: [UsageWindow]
    public var banked: [BankedReset]
    public var unavailable: String?
    public var usagePage: UsagePage?

    public init(
        id: String,
        driver: String,
        name: String,
        checkedAt: Date,
        windows: [UsageWindow],
        banked: [BankedReset] = [],
        unavailable: String? = nil,
        usagePage: UsagePage? = nil
    ) {
        self.id = id
        self.driver = driver
        self.name = name
        self.checkedAt = checkedAt
        self.windows = windows
        self.banked = banked
        self.unavailable = unavailable
        self.usagePage = usagePage
    }

    public func activeWindows(at now: Date) -> [UsageWindow] {
        windows.filter { $0.isActive(at: now) }
    }

    public static func name(ofDriver driver: String) -> String {
        switch driver {
        case "claudeAgent", "claude": "Claude"
        case "codex": "Codex"
        case "antigravity": "Antigravity"
        case "cursor": "Cursor"
        case "opencode": "OpenCode"
        case "grok": "Grok"
        default: driver.prefix(1).uppercased() + driver.dropFirst()
        }
    }
}

public struct UsageLimitsRead: Sendable, Hashable {
    public var providers: [ProviderLimits]
    public var claude: ClaudeUsage?

    public init(providers: [ProviderLimits], claude: ClaudeUsage?) {
        self.providers = providers
        self.claude = claude
    }
}
