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
    private var threads: [String: T3Wire.ThreadShell] = [:]
    private var projectsByID: [String: T3Wire.ProjectShell] = [:]

    init(scratchRoot: String? = nil) {
        self.scratchRoot = scratchRoot
    }

    mutating func apply(_ item: T3Wire.ShellItem) {
        switch item {
        case let .snapshot(threads, projects):
            self.threads = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            projectsByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            isLoaded = true
        case let .projectsOnly(projects):
            for project in projects { projectsByID[project.id] = project }
        case let .threadUpdated(thread, isActive):
            threads[thread.id] = isActive ? thread : nil
        case let .threadRemoved(id):
            threads[id] = nil
        case let .projectUpdated(project):
            projectsByID[project.id] = project
        case let .projectRemoved(id):
            projectsByID[id] = nil
        case .other:
            break
        }
    }

    func runtimeMode(of threadID: String) -> String? {
        threads[threadID]?.runtimeMode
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

    var projects: [T3Project] {
        projectsByID.values
            .filter { !isScratch($0) }
            .map { T3Project(id: $0.id, title: $0.title, path: $0.workspaceRoot, repository: $0.repositoryIdentity?.value?.canonicalKey) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var pendingApprovals: [PendingApproval] {
        threads.values.compactMap { thread in
            guard let pending = thread.pendingRuntimeRequest, let kind = T3Wire.approvalKind(pending.kind) else { return nil }
            return PendingApproval(requestID: pending.id, threadID: thread.id, kind: kind)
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
        for thread in threads.values {
            guard let pending = thread.pendingRuntimeRequest,
                  pending.kind == "user_input",
                  let words = questions[pending.id],
                  let owner = listedOwner(of: thread)
            else { continue }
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
        }
        for thread in threads.values {
            guard let pending = thread.pendingRuntimeRequest,
                  let kind = T3Wire.approvalKind(pending.kind),
                  let summary = summaries[pending.id],
                  let owner = listedOwner(of: thread)
            else { continue }
            approvalsByListedThread[owner.id, default: []].append(ApprovalRequest(
                id: pending.id,
                threadID: thread.id,
                threadTitle: owner.title,
                kind: kind,
                summary: summary,
                createdAt: pending.createdAt
            ))
        }

        return threads.values
            .filter(\.isListed)
            .map { thread in
                let approvals = (approvalsByListedThread[thread.id] ?? []).sorted { $0.createdAt < $1.createdAt }
                let awaiting = awaitedWork(of: thread)
                var listed = AgentThread(
                    id: thread.id,
                    title: thread.title,
                    projectTitle: projectsByID[thread.projectId].flatMap { isScratch($0) ? nil : $0.title },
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
                    projectPath: projectsByID[thread.projectId].flatMap { isScratch($0) ? nil : $0.workspaceRoot },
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
                listed.folders = projectsByID[thread.projectId].map { [$0.workspaceRoot] + [thread.worktreePath].compactMap { $0 } } ?? []
                return listed
            }
            .sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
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

    private func awaitedWork(of thread: T3Wire.ThreadShell) -> AwaitedWork? {
        guard thread.agentStatus == .completed else { return nil }
        let working = threads.values.filter { $0.lineage.parentThreadId == thread.id && $0.agentStatus.isActive }
        if let worker = working.min(by: { $0.id < $1.id }) { return .worker(title: worker.title) }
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

    private func isScratch(_ project: T3Wire.ProjectShell) -> Bool {
        guard let scratchRoot else { return false }
        return FolderPath.standard(project.workspaceRoot) == scratchRoot
    }
}
