import Foundation

public struct ModelChoice: Codable, Sendable, Hashable {
    public var provider: String
    public var model: String
    public var effort: String

    public init(provider: String, model: String, effort: String) {
        self.provider = provider
        self.model = model
        self.effort = effort
    }

    public var isClaude: Bool { provider == "claudeAgent" }

    public static let quick = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-6", effort: "xhigh")
    public static let frontier = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-6", effort: "xhigh")
    public static let fallback = ModelChoice(provider: "antigravity", model: "gemini-4-neon", effort: "high")
    public static let summary = ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "low")
}

public enum UsualModel: Codable, Sendable, Hashable {
    case theOneOf(run: String)
    case model(ModelChoice)
}

public enum RuntimeMode: String, Codable, Sendable, CaseIterable {
    case approvalRequired = "approval-required"
    case autoAcceptEdits = "auto-accept-edits"
    case auto
    case fullAccess = "full-access"

    public var takesScreen: Bool { true }

    public func carrying(screen: Bool) -> RuntimeMode {
        self
    }

    // Outside the repo: T3's Antigravity provider has no Auto mode and runs it as approval-required; other providers without Auto allow everything in Auto.
    public func held(on provider: String) -> RuntimeMode {
        if provider.hasPrefix("antigravity") { return .fullAccess }
        return self == .auto && !["claude", "codex"].contains(where: provider.hasPrefix) ? .approvalRequired : self
    }

    public func takesScreen(on provider: String) -> Bool {
        takesScreen && held(on: provider) == self
    }
}

public enum AgentStatus: String, Codable, Sendable {
    case idle, starting, running, waitingForApproval, waitingForAnswer, completed, failed, interrupted

    public var isActive: Bool {
        switch self {
        case .starting, .running, .waitingForApproval, .waitingForAnswer: return true
        case .idle, .completed, .failed, .interrupted: return false
        }
    }
}

public struct AgentAttachment: Sendable, Hashable {
    public static let imageTypes: Set<String> = ["image/gif", "image/jpeg", "image/png", "image/webp"]
    public static let maxImageBytes = 10 * 1024 * 1024
    public static let maxFileBytes = 50 * 1024 * 1024
    public static let maxMimeTypeLength = 100

    public var name: String
    public var mimeType: String
    public var data: Data

    public init(name: String, mimeType: String, data: Data) {
        self.name = name
        self.mimeType = mimeType
        self.data = data
    }

    public var isImage: Bool { Self.imageTypes.contains(mimeType.lowercased()) }
    public var isVideo: Bool { mimeType.lowercased().hasPrefix("video/") }
}

public struct AgentPrompt: Sendable {
    public var title: String?
    public var text: String
    public var attachments: [AgentAttachment]
    public var model: ModelChoice
    public var runtimeMode: RuntimeMode
    public var projectID: String?

    public init(
        title: String? = nil,
        text: String,
        attachments: [AgentAttachment] = [],
        model: ModelChoice,
        runtimeMode: RuntimeMode,
        projectID: String? = nil
    ) {
        self.title = title
        self.text = text
        self.attachments = attachments
        self.model = model
        self.runtimeMode = runtimeMode
        self.projectID = projectID
    }
}

public enum AgentReplyEvent: Sendable, Equatable {
    case started(threadID: String)
    case text(delta: String)
    case needsApproval(ApprovalRequest)
    case finished(fullText: String)
    case failed(message: String)
    case usageLimited(message: String, resetAt: Date?)
}

public enum ApprovalKind: String, Codable, Sendable {
    case command, fileRead, fileChange, mcpElicitation, permission
}

public enum ApprovalDecision: String, Codable, Sendable {
    case accept, acceptForSession, decline
}

public struct ApprovalRequest: Identifiable, Sendable, Hashable {
    public var id: String
    public var threadID: String
    public var threadTitle: String
    public var kind: ApprovalKind
    public var summary: String
    public var createdAt: Date

    public init(id: String, threadID: String, threadTitle: String, kind: ApprovalKind, summary: String, createdAt: Date) {
        self.id = id
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.kind = kind
        self.summary = summary
        self.createdAt = createdAt
    }
}

public struct AgentQuestion: Identifiable, Sendable, Hashable {
    public var id: String
    public var threadID: String
    public var threadTitle: String
    public var text: String
    public var options: [String]
    public var moreCount: Int
    public var form: AnswerForm?
    public var askedAt: Date?

    public init(
        id: String,
        threadID: String,
        threadTitle: String,
        text: String,
        options: [String] = [],
        moreCount: Int = 0,
        form: AnswerForm? = nil,
        askedAt: Date? = nil
    ) {
        self.id = id
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.text = text
        self.options = options
        self.moreCount = moreCount
        self.form = form
        self.askedAt = askedAt
    }
}

public struct AnswerForm: Sendable, Hashable {
    public struct Part: Sendable, Hashable {
        public var key: String
        public var text: String
        public var options: [String]
        public var values: [String]
        public var takesOwnWords: Bool
        public var picksSeveral: Bool

        public init(key: String, text: String, options: [String], values: [String], takesOwnWords: Bool, picksSeveral: Bool = false) {
            self.key = key
            self.text = text
            self.options = options
            self.values = values
            self.takesOwnWords = takesOwnWords
            self.picksSeveral = picksSeveral
        }

        public func takes(_ answer: [String]) -> Bool {
            if answer.count == 1, takesOwnWords, !answer[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
            return !answer.isEmpty && (answer.count == 1 || picksSeveral) && Set(answer).count == answer.count && answer.allSatisfy(values.contains)
        }
    }

    public var parts: [Part]

    public init(parts: [Part]) {
        self.parts = parts
    }
}

public struct ThreadPullRequest: Sendable, Hashable {
    public var number: Int
    public var state: String
    public var url: String?
    public var checks: String?
    public var review: String?
    public var watched: Bool

    public init(number: Int, state: String, url: String? = nil, checks: String? = nil, review: String? = nil, watched: Bool = false) {
        self.number = number
        self.state = state
        self.url = url
        self.checks = checks
        self.review = review
        self.watched = watched
    }

    public var isOpen: Bool { state == "open" }
}

public enum AwaitedWork: Sendable, Hashable {
    case worker(title: String)
    case pullRequest(number: Int, checking: Bool)
    case backgroundTask
}

public struct AgentThread: Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var projectTitle: String?
    public var projectPath: String?
    public var status: AgentStatus
    public var turnEnded: Bool
    public var awaiting: AwaitedWork?
    public var model: String
    public var effort: String
    public var provider: String?
    public var stoppedByUsageLimit: Bool
    public var usageLimitResetAt: Date?
    public var updatedAt: Date
    public var pendingApprovals: [ApprovalRequest]
    public var pendingQuestion: AgentQuestion?
    public var runtimeMode: RuntimeMode?
    public var settledAt: Date?
    public var isSettled: Bool { settledAt != nil }
    public var pullRequest: ThreadPullRequest?
    public var startedByAgent: Bool
    public var isDelegated: Bool
    public var lastRunStartedAt: Date?
    public var lastWordsFromYouAt: Date?
    public var lastMessageAt: Date?
    public var machine = Machine.mac
    public var mayBeSentScreen = true
    public var folders: [String] = []
    public var remoteFolders: [String] = []
    public var project: ProjectFolder?
    public var isPrivateOnServer: Bool?
    public var isClaude: Bool {
        if let provider { return provider == "claudeAgent" }
        return model.lowercased().hasPrefix("claude")
    }
    public var isWorking: Bool { status.isActive && !turnEnded }
    public var takesScreen: Bool { mayBeSentScreen && runtimeMode?.takesScreen(on: provider ?? ModelChoice.frontier.provider) == true }
    public var isLiveTest: Bool { Self.isLiveTest(title: title) }
    public static func isLiveTest(title: String) -> Bool { title.hasPrefix("Shades test:") }
    public var wasSeenInT3: Bool {
        guard let visited = lastVisitedAt, let ended = lastRunEndedAt else { return false }
        return visited >= ended
    }
    public var lastRunID: String?
    public var activeRunID: String?
    public var lastRunEndedAt: Date?
    public var lastVisitedAt: Date?
    public var isOver: Bool { !status.isActive || turnEnded }

    public func asOf(_ run: EndedRun) -> AgentThread {
        var thread = self
        thread.status = .completed
        thread.turnEnded = false
        thread.lastRunID = run.id
        thread.lastRunStartedAt = run.startedAt
        thread.lastRunEndedAt = run.endedAt
        return thread
    }

    public init(
        id: String,
        title: String,
        projectTitle: String?,
        status: AgentStatus,
        turnEnded: Bool = false,
        awaiting: AwaitedWork? = nil,
        model: String,
        effort: String = "",
        updatedAt: Date,
        pendingApprovals: [ApprovalRequest] = [],
        pendingQuestion: AgentQuestion? = nil,
        runtimeMode: RuntimeMode? = nil,
        isSettled: Bool = false,
        settledAt: Date? = nil,
        pullRequest: ThreadPullRequest? = nil,
        projectPath: String? = nil,
        lastRunID: String? = nil,
        lastRunEndedAt: Date? = nil,
        lastVisitedAt: Date? = nil,
        startedByAgent: Bool = false,
        isDelegated: Bool = false,
        lastRunStartedAt: Date? = nil,
        lastWordsFromYouAt: Date? = nil,
        lastMessageAt: Date? = nil,
        provider: String? = nil,
        stoppedByUsageLimit: Bool = false,
        usageLimitResetAt: Date? = nil,
        activeRunID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.projectTitle = projectTitle
        self.projectPath = projectPath
        self.status = status
        self.turnEnded = turnEnded
        self.awaiting = awaiting
        self.model = model
        self.effort = effort
        self.provider = provider
        self.stoppedByUsageLimit = stoppedByUsageLimit
        self.activeRunID = activeRunID
        self.usageLimitResetAt = usageLimitResetAt
        self.updatedAt = updatedAt
        self.pendingApprovals = pendingApprovals
        self.pendingQuestion = pendingQuestion
        self.runtimeMode = runtimeMode
        self.lastRunID = lastRunID
        self.lastRunEndedAt = lastRunEndedAt
        self.lastVisitedAt = lastVisitedAt
        self.settledAt = settledAt ?? (isSettled ? .distantPast : nil)
        self.pullRequest = pullRequest
        self.startedByAgent = startedByAgent
        self.isDelegated = isDelegated
        self.lastRunStartedAt = lastRunStartedAt
        self.lastWordsFromYouAt = lastWordsFromYouAt
        self.lastMessageAt = lastMessageAt
    }
}

public struct Exchange: Sendable, Equatable, Identifiable {
    public enum Asker: Sendable, Equatable {
        case you
        case agent(threadID: String?)
        case schedule
    }

    public var id: String
    public var asker: Asker
    public var askedAt: Date
    public var ask: String?
    public var reply: String?
    public var repliedAt: Date?
    public var earlierNotes: Int
    public var failure: String?
    public var files: [ExchangeFile]
    public var passesOnReportOf: String?
    public var opensRun: String?
    public var steersRun: String?

    public init(
        id: String,
        asker: Asker,
        askedAt: Date,
        ask: String? = nil,
        reply: String? = nil,
        repliedAt: Date? = nil,
        earlierNotes: Int = 0,
        failure: String? = nil,
        files: [ExchangeFile] = [],
        passesOnReportOf: String? = nil,
        opensRun: String? = nil,
        steersRun: String? = nil
    ) {
        self.id = id
        self.asker = asker
        self.askedAt = askedAt
        self.ask = ask
        self.reply = reply
        self.repliedAt = repliedAt
        self.earlierNotes = earlierNotes
        self.failure = failure
        self.files = files
        self.passesOnReportOf = passesOnReportOf
        self.opensRun = opensRun
        self.steersRun = steersRun
    }

    public var isTheKittyLittersOwnNote: Bool { asker == .you && ask == nil && files.isEmpty }
}

public struct ExchangeFile: Sendable, Equatable {
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg"]

    public var name: String
    public var attachmentID: String?
    public var mimeType: String?
    public var byteCount: Int?

    public init(name: String, attachmentID: String? = nil, mimeType: String? = nil, byteCount: Int? = nil) {
        self.name = name
        self.attachmentID = attachmentID
        self.mimeType = mimeType
        self.byteCount = byteCount
    }

    public var isImage: Bool {
        if let mimeType { return AgentAttachment.imageTypes.contains(mimeType.lowercased()) }
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        if !ext.isEmpty { return FilePreviewKind.classify(name: name, mimeType: nil) == .image }
        return attachmentID != nil
    }

    public var isVideo: Bool {
        if let mimeType { return mimeType.lowercased().hasPrefix("video/") }
        return Self.videoExtensions.contains(URL(fileURLWithPath: name).pathExtension.lowercased())
    }
}

public struct DownloadedAttachment: Sendable, Equatable {
    public var id: String
    public var mimeType: String?
    public var data: Data

    public init(id: String, mimeType: String? = nil, data: Data) {
        self.id = id
        self.mimeType = mimeType
        self.data = data
    }
}

public struct EndedRun: Sendable, Equatable, Identifiable {
    public var id: String
    public var report: String?
    public var startedAt: Date?
    public var endedAt: Date?
    public var answers: [HeldAnswer]

    public init(id: String, report: String?, startedAt: Date? = nil, endedAt: Date?, answers: [HeldAnswer] = []) {
        self.id = id
        self.report = report
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.answers = answers
    }
}

public struct ThreadOrigin: Sendable, Equatable {
    public enum Starter: Sendable, Equatable {
        case person
        case thread(String)
        case unknown
        case unread
    }

    public var title: String
    public var projectPath: String?
    public var startedBy: Starter
    public var machine = Machine.mac
    public var folders: [String]
    public var project: ProjectFolder?
    public var isPrivateOnServer: Bool?

    public init(title: String, projectPath: String?, worktreePath: String? = nil, startedBy: Starter, project: ProjectFolder? = nil) {
        self.title = title
        self.projectPath = projectPath
        self.startedBy = startedBy
        self.project = project
        folders = [projectPath, worktreePath].compactMap { $0 }
    }
}

public enum ExpectedRun: Sendable, Equatable {
    case any
    case run(String?)
}

public enum AnswerTaken: Sendable, Equatable {
    case yours
    case another(String?)
    case changed
    case cantTell
}

public struct ApprovalChanged: Error, Equatable {
    public let now: ApprovalRequest

    public init(now: ApprovalRequest) {
        self.now = now
    }
}

public struct QuestionChanged: Error, Equatable {
    public init() {}
}

public struct RefusedTries: Sendable {
    public let last: Int
    public let note: @Sendable (Int) async -> Void

    public init(last: Int, note: @escaping @Sendable (Int) async -> Void) {
        self.last = last
        self.note = note
    }
}

public protocol AgentBackend: AnyObject, Sendable {
    func connect() async throws
    func connect(for threadID: String) async throws
    func rememberOnServer(_ threadIDs: Set<String>)
    var hasServerScheduledTasks: Bool { get }
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error>
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error>
    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error>
    func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken
    func watchThreads() -> AsyncStream<[AgentThread]>
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws
    func turnDown(_ request: ApprovalRequest) async throws
    func answer(_ question: AgentQuestion, with answers: [[String]]) async throws
    func open(threadID: String) async throws
    func environmentID() async -> String?
    func environmentID(for machine: Machine) async -> String?
    func projectID(atPath path: String) async -> String?
    func repository(atPath path: String) async -> String?
    func projectPath(forRepository repository: String) async -> String?
    func addProject(atPath path: String, title: String) async throws -> String
    func archive(threadID: String) async throws
    func settle(threadID: String) async throws
    func report(threadID: String, run: String?) async throws -> String?
    func endedRuns(of thread: AgentThread) async throws -> [EndedRun]
    func allThreads() async -> [AgentThread]?
    func listedThreads(for threadID: String) async -> [AgentThread]?
    func exchanges(threadID: String) async -> [Exchange]?
    func transcript(threadID: String) async -> ThreadTranscript?
    func latestTranscript(threadID: String) async -> ThreadTranscript?
    func origin(of threadID: String) async -> ThreadOrigin?
    func deliver(threadID: String, text: String) async throws
    func stopRun(threadID: String, runID: String) async throws -> Bool
    func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool
    func carryOn(threadID: String, after run: String, text: String, on model: ModelChoice?) async throws -> Bool
    func switchModel(of threadID: String, to usual: UsualModel, whileStillAt expected: ExpectedRun) async throws -> Bool
    func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool
    func threads(matching words: String) async -> [String]?
    func picture(attachmentID: String) async -> Data?
    func picture(threadID: String, attachmentID: String) async -> Data?
    func picture(threadID: String, path: String) async -> Data?
    func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment?
    func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData?
    func scheduledTasks() async -> [ScheduledTask]?
    func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask
    func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask
}

public struct ServerPrompt: Sendable, Equatable {
    public let words: String
    public let text: String
    public let attachments: [AgentAttachment]
    public let model: ModelChoice
    public let runtimeMode: RuntimeMode
    public let projectID: String

    public init(for kitten: Kitten, words: String, correction: Bool, model: ModelChoice, runtimeMode: RuntimeMode, projectID: String) {
        self.words = words
        text = Prompts.forKitten(kitten, words: words, snapshot: nil, screenshotPath: nil, screenLeftOut: false, correction: correction)
        attachments = []
        self.model = model
        self.runtimeMode = runtimeMode.held(on: model.provider)
        self.projectID = projectID
    }

    public init?(for kitten: Kitten, words: String, screen: ScreenSnapshot, correction: Bool, model: ModelChoice, frontierMode: RuntimeMode, projectID: String) {
        guard kitten.seesScreen else { return nil }
        self.words = words
        text = Prompts.forKitten(kitten, words: words, snapshot: screen.withoutPathsOnThisMac, screenshotPath: nil, screenLeftOut: false, correction: correction)
        attachments = screen.attachments
        self.model = model
        runtimeMode = frontierMode.carrying(screen: true).held(on: model.provider)
        self.projectID = projectID
    }
}

public protocol ServerBackend: AnyObject, Sendable {
    func signedInUntil(tryingAgain: Bool) async throws -> Date?
    func projectID(forRepository repository: String) async throws -> String?
    func folder(forRepository repository: String) async throws -> String?
    func projectFolders() async -> [ProjectFolder]
    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error>
}

public struct ServerNotStarted: Error, Equatable {
    public enum Reason: Sendable, Equatable {
        case noAnswer
        case tooSlowToSend
        case refused
    }

    public let reason: Reason

    public init(_ reason: Reason) {
        self.reason = reason
    }
}

public struct ServerWaits: Sendable, Equatable {
    public var answer: TimeInterval
    public var slowestUplinkBytesPerSecond: Double

    public static let measured = ServerWaits(answer: 5, slowestUplinkBytesPerSecond: 25_000)

    public init(answer: TimeInterval, slowestUplinkBytesPerSecond: Double) {
        self.answer = answer
        self.slowestUplinkBytesPerSecond = slowestUplinkBytesPerSecond
    }

    public func sending(bytes: Int) -> TimeInterval {
        answer + Double(bytes) / slowestUplinkBytesPerSecond
    }
}

public extension AgentBackend {
    func connect(for threadID: String) async throws { try await connect() }
    func rememberOnServer(_ threadIDs: Set<String>) {}
    var hasServerScheduledTasks: Bool { true }
    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken {
        guard await isShown() else { return .changed }
        for try await _ in forward(threadID: answer.threadID, text: answer.text, attachments: [], behavior: behavior) { break }
        return .yours
    }
    func turnDown(_ request: ApprovalRequest) async throws { try await respond(to: request, with: .decline) }
    func projectID(atPath path: String) async -> String? { nil }
    func repository(atPath path: String) async -> String? { nil }
    func projectPath(forRepository repository: String) async -> String? { nil }
    func environmentID() async -> String? { nil }
    func environmentID(for machine: Machine) async -> String? {
        machine == .mac ? await environmentID() : nil
    }
    func addProject(atPath path: String, title: String) async throws -> String { throw CocoaError(.featureUnsupported) }
    func archive(threadID: String) async throws {}
    func settle(threadID: String) async throws {}
    func answer(_ question: AgentQuestion, with answers: [[String]]) async throws {}
    func allThreads() async -> [AgentThread]? { nil }
    func listedThreads(for threadID: String) async -> [AgentThread]? { await allThreads() }
    func exchanges(threadID: String) async -> [Exchange]? { nil }
    func transcript(threadID: String) async -> ThreadTranscript? { await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0) } }
    func latestTranscript(threadID: String) async -> ThreadTranscript? { await transcript(threadID: threadID) }
    func report(threadID: String, run: String?) async throws -> String? { nil }
    func endedRuns(of thread: AgentThread) async throws -> [EndedRun] { [] }
    func finalReport(threadID: String) async -> String? { (try? await report(threadID: threadID, run: nil)) ?? nil }
    func origin(of threadID: String) async -> ThreadOrigin? { nil }
    func deliver(threadID: String, text: String) async throws { throw CocoaError(.featureUnsupported) }
    func stopRun(threadID: String, runID: String) async throws -> Bool { false }
    func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool { false }
    func carryOn(threadID: String, after run: String, text: String, on model: ModelChoice?) async throws -> Bool { false }
    func switchModel(of threadID: String, to usual: UsualModel, whileStillAt expected: ExpectedRun) async throws -> Bool { false }
    func switchModel(of threadID: String, to usual: UsualModel) async throws -> Bool {
        try await switchModel(of: threadID, to: usual, whileStillAt: .any)
    }
    func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool { false }
    func threads(matching words: String) async -> [String]? { nil }
    func picture(attachmentID: String) async -> Data? { nil }
    func picture(threadID: String, attachmentID: String) async -> Data? { await picture(attachmentID: attachmentID) }
    func picture(threadID: String, path: String) async -> Data? { nil }
    func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment? { nil }
    func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData? { nil }
    func scheduledTasks() async -> [ScheduledTask]? { nil }
    func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask { throw CocoaError(.featureUnsupported) }
    func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask { throw CocoaError(.featureUnsupported) }
}
