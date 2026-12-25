import Foundation
import ShadesCore

actor T3ThreadHub {
    private let socket: T3Socket
    private let onShellItems: (@Sendable ([T3Wire.ShellItem]) -> Void)?
    private let onConnectionChange: (@Sendable (Bool) -> Void)?
    private var list: T3ThreadList
    private var watchers: [UUID: AsyncStream<[AgentThread]>.Continuation] = [:]
    private var isStarted = false
    private var subscription: UUID?
    private var published: [AgentThread]?
    private var publishedProjects: [T3Project] = []
    private var summaries: [String: String] = [:]
    private var questions: [String: T3ThreadList.QuestionWords] = [:]
    private var fetching: Set<String> = []
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    init(
        socket: T3Socket,
        scratchRoot: String?,
        onShellItems: (@Sendable ([T3Wire.ShellItem]) -> Void)? = nil,
        onConnectionChange: (@Sendable (Bool) -> Void)? = nil
    ) {
        self.socket = socket
        self.onShellItems = onShellItems
        self.onConnectionChange = onConnectionChange
        list = T3ThreadList(scratchRoot: scratchRoot)
    }

    func start() async {
        guard !isStarted else { return }
        isStarted = true
        let payload = T3Wire.encode(T3Wire.SubscribeShell())
        let onShellItems = onShellItems
        subscription = await socket.subscribe(
            T3Wire.Method.subscribeShell,
            retriesOnFailure: true,
            payload: { _ in payload },
            onConnectionChange: onConnectionChange,
            onEnd: { _ in }
        ) { [weak self] frame in
            let items = (try? T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ShellItem>.self, in: frame))?
                .flatMap(\.items) ?? []
            onShellItems?(items)
            await self?.apply(items)
        }
    }

    func stop() async {
        if let subscription { await socket.unsubscribe(subscription) }
        subscription = nil
        for watcher in watchers.values { watcher.finish() }
        watchers = [:]
        resumeWaiters()
    }

    func add(_ watcher: AsyncStream<[AgentThread]>.Continuation, id: UUID) {
        watchers[id] = watcher
        if let published { watcher.yield(published) }
    }

    func remove(id: UUID) {
        watchers[id] = nil
    }

    func runtimeMode(of threadID: String) -> String? {
        list.runtimeMode(of: threadID)
    }

    func workspaceRoot(of threadID: String) -> String? {
        list.workspaceRoot(of: threadID)
    }

    func effortOptionID(for provider: String) -> String? {
        list.effortOptionID(for: provider)
    }

    func folder(ofProject id: String) -> ProjectFolder? {
        list.folder(ofProject: id)
    }

    func projectFolders() -> [ProjectFolder] {
        list.projectFolders
    }

    func cachedProjects() -> [T3Project] {
        list.projects
    }

    func projects() async -> [T3Project] {
        if !list.isLoaded && !Task.isCancelled {
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if list.isLoaded || Task.isCancelled {
                        continuation.resume()
                    } else {
                        loadWaiters[id] = continuation
                    }
                }
            } onCancel: {
                Task { await self.cancelWaiter(id) }
            }
        }
        return list.projects
    }

    private func cancelWaiter(_ id: UUID) {
        loadWaiters.removeValue(forKey: id)?.resume()
    }

    private func resumeWaiters() {
        let pending = loadWaiters.values
        loadWaiters = [:]
        for waiter in pending { waiter.resume() }
    }

    private func apply(_ items: [T3Wire.ShellItem]) {
        guard !items.isEmpty else { return }
        for item in items {
            list.apply(item)
            if case .snapshot = item { published = nil }
        }
        if list.isLoaded {
            resumeWaiters()
        }
        fetchMissingSummaries()
        fetchMissingQuestions()
        publish()
    }

    private func publish() {
        guard list.isLoaded else { return }
        let threads = list.agentThreads(summaries: summaries, questions: questions)
        let projects = list.projects
        guard threads != published || projects != publishedProjects else { return }
        published = threads
        publishedProjects = projects
        for watcher in watchers.values { watcher.yield(threads) }
    }

    private func fetchMissingSummaries() {
        let pendingApprovals = list.pendingApprovals
        let pendingIDs = Set(pendingApprovals.map(\.requestID))
        summaries = summaries.filter { pendingIDs.contains($0.key) }

        for pending in pendingApprovals where summaries[pending.requestID] == nil && !fetching.contains(pending.requestID) {
            fetching.insert(pending.requestID)
            Task { [weak self] in
                guard let self else { return }
                let summary = await self.loadSummary(pending)
                await self.didLoad(summary, for: pending.requestID)
            }
        }
    }

    private func loadSummary(_ pending: T3ThreadList.PendingApproval) async -> String {
        let item = await requestItem(requestID: pending.requestID, threadID: pending.threadID)
        var related: T3Wire.TurnItem?
        if let ref = item?.nativeItemRef {
            related = await turnItem(id: T3Wire.providerItemID(ref), threadID: pending.threadID)
        }
        return T3Wire.approvalSummary(kind: pending.kind, item: item, related: related, provider: pending.provider)
    }

    private func requestItem(requestID: String, threadID: String) async -> T3Wire.TurnItem? {
        let id = T3Wire.approvalItemID(requestID: requestID)
        if let item = await turnItem(id: id, threadID: threadID) { return item }

        // Outside the repo: an approval's item ID is T3's convention, not a promise, so it may not be found.
        let projection: T3Wire.Projection? = try? await socket.call(
            T3Wire.Method.getThreadProjection,
            T3Wire.GetThreadProjection(threadId: threadID)
        )
        return projection?.turnItems.lazy.compactMap(\.value).first { $0.requestId == requestID }
    }

    private func turnItem(id: String, threadID: String) async -> T3Wire.TurnItem? {
        let request = T3Wire.GetTurnItem(threadId: threadID, itemId: id)
        let result: T3Wire.TurnItemResult? = try? await socket.call(T3Wire.Method.getTurnItem, request)
        return result?.item
    }

    private func didLoad(_ summary: String, for requestID: String) {
        fetching.remove(requestID)
        summaries[requestID] = summary
        publish()
    }

    private func fetchMissingQuestions() {
        let pendingQuestions = list.pendingQuestions
        let pendingIDs = Set(pendingQuestions.map(\.requestID))
        questions = questions.filter { pendingIDs.contains($0.key) }

        for pending in pendingQuestions where questions[pending.requestID] == nil && !fetching.contains(pending.requestID) {
            fetching.insert(pending.requestID)
            Task { [weak self] in
                guard let self else { return }
                let item = await self.requestItem(requestID: pending.requestID, threadID: pending.threadID)
                let first = item?.questions?.first
                let words = T3ThreadList.QuestionWords(
                    text: first?.question ?? "",
                    options: first?.options?.map(\.label) ?? [],
                    moreCount: max(0, (item?.questions?.count ?? 0) - 1),
                    form: T3Wire.answerForm(item?.questions)
                )
                await self.didLoad(words, for: pending.requestID)
            }
        }
    }

    private func didLoad(_ words: T3ThreadList.QuestionWords, for requestID: String) {
        fetching.remove(requestID)
        questions[requestID] = words
        publish()
    }
}
