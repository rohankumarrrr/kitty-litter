import Foundation
import ShadesCore

public struct T3Project: Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var path: String
    public var repository: String?

    public init(id: String, title: String, path: String, repository: String? = nil) {
        self.id = id
        self.title = title
        self.path = path
        self.repository = repository
    }

    public static func onlyProject(in projects: [T3Project], forRepository repository: String) -> T3Project? {
        let sharing = projects.filter { $0.repository == repository }
        return sharing.count == 1 ? sharing[0] : nil
    }
}

struct T3ThreadList {
    // Outside the repo: T3 names a delegate_task child thread this way, and tells its parent itself when it's done.
    static let delegatedThreadPrefix = "thread:delegated-task:"

    struct PendingApproval: Equatable {
        let requestID: String
        let threadID: String
        let kind: ApprovalKind
        let provider: String
    }

    struct PendingQuestion: Equatable {
        let requestID: String
        let threadID: String
    }

    struct QuestionWords: Equatable {
        var text: String
        var options: [String]
        var moreCount: Int
        var form: AnswerForm? = nil
    }

    let scratchRoot: String?
    private(set) var isLoaded = false
    private(set) var isCurrencyFresh = false
    private var threads: [String: T3Wire.ThreadShell] = [:]
    private var projectsByID: [String: T3Wire.ProjectShell] = [:]
    private var scratchProjectIDs: Set<String> = []

    init(scratchRoot: String? = nil) {
        self.scratchRoot = scratchRoot
    }

    enum Currency: Equatable {
        case unloaded
        case missingThread
        case missingRun
        case upToDate
    }

    private static let idleStatuses: Set<String> = ["idle", "completed", "failed", "interrupted", "cancelled", "rolled_back"]

    mutating func markCurrencyStale() {
        isCurrencyFresh = false
    }

    func currency(of read: T3Wire.Projection, for threadID: String) -> Currency {
        let decodedRuns = read.runs.compactMap(\.value)
        let runs = Set(decodedRuns.map(\.id))
        if let latest = read.thread.latestRunId, !runs.contains(latest) { return .missingRun }
        guard isLoaded, isCurrencyFresh else { return .unloaded }
        guard let listed = threads[threadID] else { return .missingThread }
        guard let latest = listed.latestRunId, runs.contains(latest) else { return .missingRun }
        if listed.pendingRuntimeRequest != nil { return .missingRun }
        if let active = listed.activeRunId {
            guard let run = decodedRuns.first(where: { $0.id == active }),
                  run.outcome == nil else { return .missingRun }
        }
        if !Self.idleStatuses.contains(listed.status), !decodedRuns.contains(where: { $0.outcome == nil }) {
            return .missingRun
        }
        return .upToDate
    }

    mutating func apply(_ item: T3Wire.ShellItem) {
        switch item {
        case let .snapshot(threads, projects):
            self.threads = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            projectsByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            rebuildScratchProjectIDs()
            isLoaded = true
            isCurrencyFresh = true
        case let .projectsOnly(projects):
            for project in projects {
                projectsByID[project.id] = project
                updateScratchProjectID(project)
            }
        case let .threadUpdated(thread, isActive):
            threads[thread.id] = isActive ? thread : nil
        case let .threadRemoved(id):
            threads[id] = nil
        case let .projectUpdated(project):
            projectsByID[project.id] = project
            updateScratchProjectID(project)
        case let .projectRemoved(id):
            projectsByID[id] = nil
            scratchProjectIDs.remove(id)
        case .other:
            break
        }
    }

    mutating func mergeLive(_ item: T3Wire.ShellItem) {
        switch item {
        case let .snapshot(threads, projects):
            for thread in threads { self.threads[thread.id] = thread }
            for project in projects {
                projectsByID[project.id] = project
                updateScratchProjectID(project)
            }
            isCurrencyFresh = true
        case let .projectsOnly(projects):
            for project in projects {
                projectsByID[project.id] = project
                updateScratchProjectID(project)
            }
        case let .threadUpdated(thread, isActive):
            threads[thread.id] = isActive ? thread : nil
        case let .threadRemoved(id):
            threads[id] = nil
        case let .projectUpdated(project):
            projectsByID[project.id] = project
            updateScratchProjectID(project)
        case let .projectRemoved(id):
            projectsByID[id] = nil
            scratchProjectIDs.remove(id)
        case .other:
            break
        }
    }

    func runtimeMode(of threadID: String) -> String? {
        threads[threadID]?.runtimeMode
    }

    func provider(of threadID: String) -> String? {
        guard let thread = threads[threadID] else { return nil }
        let name = thread.providerInstanceId ?? thread.modelSelection.instanceId ?? ""
        return name.isEmpty ? nil : name
    }

    func workspaceRoot(of threadID: String) -> String? {
        guard let thread = threads[threadID] else { return nil }
        if let worktree = thread.worktreePath, !worktree.isEmpty { return worktree }
        return projectsByID[thread.projectId]?.workspaceRoot
    }

    func projectPath(forID id: String) -> String? {
        projectsByID[id]?.workspaceRoot
    }

    func effortOptionID(for provider: String) -> String? {
        threads.values
            .filter { ($0.providerInstanceId ?? $0.modelSelection.instanceId) == provider && $0.modelSelection.effortOption != nil }
            .max { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }?
            .modelSelection.effortOption?.id
    }

    func folder(ofProject id: String) -> ProjectFolder? {
        projectsByID[id]?.folder
    }

    var projectFolders: [ProjectFolder] {
        projectsByID.values.map(\.folder)
    }

    var projects: [T3Project] {
        projectsByID.values
            .filter { !scratchProjectIDs.contains($0.id) }
            .map { T3Project(id: $0.id, title: $0.title, path: $0.workspaceRoot, repository: $0.repositoryIdentity?.value?.canonicalKey) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var pendingApprovals: [PendingApproval] {
        threads.values.compactMap { thread in
            guard let pending = thread.pendingRuntimeRequest, let kind = T3Wire.approvalKind(pending.kind) else { return nil }
            return PendingApproval(requestID: pending.id, threadID: thread.id, kind: kind, provider: thread.providerInstanceId ?? thread.modelSelection.instanceId ?? "")
        }
    }

    var pendingQuestions: [PendingQuestion] {
        threads.values.compactMap { thread in
            guard let pending = thread.pendingRuntimeRequest, pending.kind == "user_input" else { return nil }
            return PendingQuestion(requestID: pending.id, threadID: thread.id)
        }
    }

    func agentThreads(summaries: [String: String], questions: [String: QuestionWords] = [:]) -> [AgentThread] {
        var approvalsByListedThread: [String: [ApprovalRequest]] = [:]
        var questionsByListedThread: [String: AgentQuestion] = [:]
        var activeWorkerByParent: [String: (id: String, title: String)] = [:]
        var listedCount = 0

        for thread in threads.values {
            if thread.isListed { listedCount += 1 }
            if let parentID = thread.lineage.parentThreadId, thread.agentStatus.isActive {
                if let existing = activeWorkerByParent[parentID] {
                    if thread.id < existing.id { activeWorkerByParent[parentID] = (thread.id, thread.title) }
                } else {
                    activeWorkerByParent[parentID] = (thread.id, thread.title)
                }
            }
            guard let pending = thread.pendingRuntimeRequest else { continue }
            if pending.kind == "user_input" {
                guard let words = questions[pending.id], let owner = listedOwner(of: thread) else { continue }
                questionsByListedThread[owner.id] = AgentQuestion(
                    id: pending.id,
                    threadID: thread.id,
                    threadTitle: owner.title,
                    text: words.text,
                    options: words.options,
                    moreCount: words.moreCount,
                    form: words.form,
                    askedAt: pending.createdAt
                )
            } else if let kind = T3Wire.approvalKind(pending.kind),
                      let summary = summaries[pending.id],
                      let owner = listedOwner(of: thread)
            {
                approvalsByListedThread[owner.id, default: []].append(ApprovalRequest(
                    id: pending.id,
                    threadID: thread.id,
                    threadTitle: owner.title,
                    kind: kind,
                    summary: summary,
                    createdAt: pending.createdAt
                ))
            }
        }

        let folders = projectsByID.mapValues(\.folder)
        var result: [AgentThread] = []
        result.reserveCapacity(listedCount)
        for thread in threads.values where thread.isListed {
            var approvals = approvalsByListedThread[thread.id] ?? []
            if approvals.count > 1 { approvals.sort { $0.createdAt < $1.createdAt } }
            let awaiting = awaitedWork(of: thread, activeWorker: activeWorkerByParent[thread.id]?.title)
            let project = projectsByID[thread.projectId]
            let isNonScratch = project != nil && !scratchProjectIDs.contains(thread.projectId)
            var listed = AgentThread(
                id: thread.id,
                title: thread.title,
                projectTitle: isNonScratch ? project?.title : nil,
                status: !approvals.isEmpty ? .waitingForApproval : awaiting != nil ? .running : thread.agentStatus,
                turnEnded: awaiting != nil,
                awaiting: awaiting,
                model: thread.modelSelection.model,
                effort: thread.modelSelection.effort,
                updatedAt: thread.updatedAt,
                pendingApprovals: approvals,
                pendingQuestion: questionsByListedThread[thread.id],
                runtimeMode: thread.runtimeMode.flatMap(RuntimeMode.init(rawValue:)),
                settledAt: thread.settledAt,
                pullRequest: thread.latestPullRequest,
                projectPath: isNonScratch ? project?.workspaceRoot : nil,
                lastRunID: thread.latestRunId,
                lastRunEndedAt: thread.latestRunCompletedAt,
                lastVisitedAt: thread.lastVisitedAt,
                startedByAgent: thread.createdBy == "agent",
                isDelegated: thread.id.hasPrefix(Self.delegatedThreadPrefix),
                lastRunStartedAt: thread.latestRunStartedAt,
                lastWordsFromYouAt: thread.latestUserAuthoredMessageAt,
                lastMessageAt: thread.latestUserMessageAt,
                provider: thread.providerInstanceId ?? thread.modelSelection.instanceId,
                stoppedByUsageLimit: thread.status == "failed" && thread.lastErrorClass == "usage_limit",
                usageLimitResetAt: thread.usageLimitResetAt,
                activeRunID: thread.activeRunId
            )
            if let project {
                listed.project = folders[project.id]
                if let worktree = thread.worktreePath {
                    listed.folders = [project.workspaceRoot, worktree]
                } else {
                    listed.folders = [project.workspaceRoot]
                }
            }
            result.append(listed)
        }
        result.sort { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
        return result
    }

    var threadsWithoutWords: [AgentThread] {
        let summaries = Dictionary(pendingApprovals.map { ($0.requestID, "") }, uniquingKeysWith: { first, _ in first })
        let questions = Dictionary(
            pendingQuestions.map { ($0.requestID, QuestionWords(text: "", options: [], moreCount: 0)) },
            uniquingKeysWith: { first, _ in first }
        )
        return agentThreads(summaries: summaries, questions: questions)
    }

    func listedThreadID(of id: String) -> String? {
        threads[id].flatMap(listedOwner)?.id
    }

    private func awaitedWork(of thread: T3Wire.ThreadShell, activeWorker: String?) -> AwaitedWork? {
        guard thread.agentStatus == .completed else { return nil }
        if let title = activeWorker { return .worker(title: title) }
        guard thread.pendingBackgroundTasks?.contains(where: { $0.value?.awaited == true }) == true else { return nil }
        guard let watched = thread.watchedPullRequest else { return .backgroundTask }
        return .pullRequest(number: watched.number, checking: watched.snapshot.checksState == "pending")
    }

    private func listedOwner(of thread: T3Wire.ThreadShell) -> T3Wire.ThreadShell? {
        var current = thread
        var seen: Set<String> = []
        while !current.isListed {
            guard seen.insert(current.id).inserted,
                  let next = (current.lineage.parentThreadId ?? current.lineage.rootThreadId).flatMap({ threads[$0] })
            else { return nil }
            current = next
        }
        return current
    }

    private mutating func rebuildScratchProjectIDs() {
        guard scratchRoot != nil else {
            scratchProjectIDs = []
            return
        }
        scratchProjectIDs = Set(projectsByID.values.compactMap { isScratch($0) ? $0.id : nil })
    }

    private mutating func updateScratchProjectID(_ project: T3Wire.ProjectShell) {
        if isScratch(project) {
            scratchProjectIDs.insert(project.id)
        } else {
            scratchProjectIDs.remove(project.id)
        }
    }

    private func isScratch(_ project: T3Wire.ProjectShell) -> Bool {
        guard let scratchRoot else { return false }
        return FolderPath.standard(project.workspaceRoot) == scratchRoot
    }
}
