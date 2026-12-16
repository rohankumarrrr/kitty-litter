import Foundation

public struct ScheduledTask: Sendable, Equatable {
    public enum Schedule: Sendable, Equatable {
        case interval(everyMs: Int)
        case fixedTime(timeOfDay: String, weekdays: [Int]?)
        case once(runAt: Date?)
        case webhook
        case other(String)
    }

    public enum RunStatus: String, Sendable, Equatable {
        case never
        case running
        case succeeded
        case failed
    }

    public var id: String
    public var title: String
    public var projectID: String
    public var projectPath: String?
    public var enabled: Bool
    public var schedule: Schedule
    public var threadID: String?
    public var nextRunAt: Date?
    public var lastRunAt: Date?
    public var lastRunStatus: RunStatus
    public var lastRunError: String?
    public var blockedByPolicy: String?
    public var machine: Machine

    public init(
        id: String = "",
        title: String,
        projectID: String,
        projectPath: String? = nil,
        enabled: Bool = true,
        schedule: Schedule,
        threadID: String?,
        nextRunAt: Date? = nil,
        lastRunAt: Date? = nil,
        lastRunStatus: RunStatus = .never,
        lastRunError: String? = nil,
        blockedByPolicy: String? = nil,
        machine: Machine = .mac
    ) {
        self.id = id
        self.title = title
        self.projectID = projectID
        self.projectPath = projectPath
        self.enabled = enabled
        self.schedule = schedule
        self.threadID = threadID
        self.nextRunAt = nextRunAt
        self.lastRunAt = lastRunAt
        self.lastRunStatus = lastRunStatus
        self.lastRunError = lastRunError
        self.blockedByPolicy = blockedByPolicy
        self.machine = machine
    }

    public init(
        id: String = "",
        title: String,
        projectID: String,
        projectPath: String? = nil,
        enabled: Bool = true,
        runsAtSetTime: Bool,
        threadID: String?,
        nextRunAt: Date? = nil,
        lastRunAt: Date? = nil,
        lastRunStatus: RunStatus = .never,
        lastRunError: String? = nil,
        blockedByPolicy: String? = nil,
        machine: Machine = .mac
    ) {
        self.init(
            id: id,
            title: title,
            projectID: projectID,
            projectPath: projectPath,
            enabled: enabled,
            schedule: runsAtSetTime ? .fixedTime(timeOfDay: "", weekdays: nil) : .other("interval"),
            threadID: threadID,
            nextRunAt: nextRunAt,
            lastRunAt: lastRunAt,
            lastRunStatus: lastRunStatus,
            lastRunError: lastRunError,
            blockedByPolicy: blockedByPolicy,
            machine: machine
        )
    }

    public var runsAtSetTime: Bool {
        if case .fixedTime = schedule { true } else { false }
    }

    public var isInterval: Bool {
        if case .interval = schedule { true } else { false }
    }

    public var canBeLost: Bool { enabled && (runsAtSetTime || threadID == nil) }
}

public enum ThreadWake: Sendable, Equatable {
    case unknown
    case nothing
    case schedule(Date?)
}
