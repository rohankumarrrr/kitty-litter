import Foundation

public struct UsageTokens: Codable, Sendable, Hashable {
    public var uncachedInput: Int
    public var cachedInput: Int
    public var cacheCreation: Int
    public var output: Int

    public init(uncachedInput: Int = 0, cachedInput: Int = 0, cacheCreation: Int = 0, output: Int = 0) {
        self.uncachedInput = uncachedInput
        self.cachedInput = cachedInput
        self.cacheCreation = cacheCreation
        self.output = output
    }

    public var total: Int { uncachedInput + cachedInput + cacheCreation + output }

    public static func + (left: UsageTokens, right: UsageTokens) -> UsageTokens {
        UsageTokens(
            uncachedInput: left.uncachedInput + right.uncachedInput,
            cachedInput: left.cachedInput + right.cachedInput,
            cacheCreation: left.cacheCreation + right.cacheCreation,
            output: left.output + right.output
        )
    }
}

public struct UsageBucket: Codable, Sendable, Hashable {
    public var day: String
    public var provider: String
    public var model: String
    public var source: String?
    public var tokens: UsageTokens
    public var pricedUSD: Double
    public var cacheSavingsUSD: Double
    public var unpricedTokens: Int
    public var sessions: Int

    public init(
        day: String,
        provider: String,
        model: String,
        source: String? = nil,
        tokens: UsageTokens,
        pricedUSD: Double,
        cacheSavingsUSD: Double = 0,
        unpricedTokens: Int = 0,
        sessions: Int = 0
    ) {
        self.day = day
        self.provider = provider
        self.model = model
        self.source = source
        self.tokens = tokens
        self.pricedUSD = pricedUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.unpricedTokens = min(unpricedTokens, tokens.total)
        self.sessions = sessions
    }
}

public struct UsageSummary: Codable, Sendable, Hashable {
    public struct Pricing: Codable, Sendable, Hashable {
        public enum Status: String, Codable, Sendable, Hashable {
            case fresh
            case cached
            case unavailable
        }

        public var status: Status
        public var source: String
        public var fetchedAt: Date?

        public init(status: Status, source: String, fetchedAt: Date? = nil) {
            self.status = status
            self.source = source
            self.fetchedAt = fetchedAt
        }
    }

    public var readAt: Date
    public var timeZone: String
    public var sinceDay: String
    public var untilDay: String
    public var buckets: [UsageBucket]
    public var pricing: Pricing
    public var isRefreshing: Bool
    public var incompleteSources: Int
    public var scanMilliseconds: Int

    public init(
        readAt: Date,
        timeZone: String,
        sinceDay: String,
        untilDay: String,
        buckets: [UsageBucket],
        pricing: Pricing,
        isRefreshing: Bool = false,
        incompleteSources: Int = 0,
        scanMilliseconds: Int = 0
    ) {
        self.readAt = readAt
        self.timeZone = timeZone
        self.sinceDay = sinceDay
        self.untilDay = untilDay
        self.buckets = buckets
        self.pricing = pricing
        self.isRefreshing = isRefreshing
        self.incompleteSources = incompleteSources
        self.scanMilliseconds = scanMilliseconds
    }
}

public struct UsageQuery: Sendable, Hashable {
    public var sinceDay: String
    public var untilDay: String
    public var timeZone: String
    public var provisional: Bool

    public init(sinceDay: String, untilDay: String, timeZone: String, provisional: Bool) {
        self.sinceDay = sinceDay
        self.untilDay = untilDay
        self.timeZone = timeZone
        self.provisional = provisional
    }
}
