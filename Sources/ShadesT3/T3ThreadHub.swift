import Foundation
import ShadesCore

actor T3ThreadHub {
    private let socket: T3Socket
    private let onShellItems: (@Sendable ([T3Wire.ShellItem], Int) -> Void)?
    private let onEpochReset: (@Sendable (Int) -> Void)?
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
    private var unanswered: [String: Int] = [:]
    private var waitingToAsk: Set<String> = []
    private let quickestAsk: Double
    private let slowestAsk: Double
    private final class ConnectionEpoch: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var current: Int { lock.withLock { value } }

        func advance(to epoch: Int) -> Int {
            lock.withLock {
                value = max(value, epoch)
                return value
            }
        }

        func bump() -> Int {
            lock.withLock {
                value += 1
                return value
            }
        }
    }

    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private let connectionEpoch = ConnectionEpoch()
    private var freshEpoch = -1

    init(
        socket: T3Socket,
        scratchRoot: String?,
        quickestAsk: Double = 1,
        slowestAsk: Double = 30,
        onShellItems: (@Sendable ([T3Wire.ShellItem], Int) -> Void)? = nil,
        onEpochReset: (@Sendable (Int) -> Void)? = nil,
        onConnectionChange: (@Sendable (Bool) -> Void)? = nil
    ) {
        self.socket = socket
        self.quickestAsk = quickestAsk
        self.slowestAsk = slowestAsk
        self.onShellItems = onShellItems
        self.onEpochReset = onEpochReset
        self.onConnectionChange = onConnectionChange
        list = T3ThreadList(scratchRoot: scratchRoot)
    }

    func start() async {
        guard !isStarted else { return }
        isStarted = true
        let payload = T3Wire.encode(T3Wire.SubscribeShell())
        let onEpochReset = onEpochReset
        let onConnectionChange = onConnectionChange
        let connectionEpoch = connectionEpoch
        subscription = await socket.subscribe(
            T3Wire.Method.subscribeShell,
            retriesOnFailure: true,
            payload: { _ in payload },
            onConnectionChange: { isOpen in
                onConnectionChange?(isOpen)
            },
            onEpochReset: { [weak self] epoch in
                let current = connectionEpoch.advance(to: epoch)
                onEpochReset?(current)
                Task { await self?.markCurrencyStale(epoch: current) }
            },
            onEnd: { [weak self] _ in
                let current = connectionEpoch.bump()
                onEpochReset?(current)
                Task { await self?.markCurrencyStale(epoch: current) }
            }
        ) { [weak self] frame, epoch in
            guard connectionEpoch.current == epoch else { return }
            let items = (try? T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ShellItem>.self, in: frame))?
                .flatMap(\.items) ?? []
            guard connectionEpoch.current == epoch else { return }
            await self?.apply(items, epoch: epoch)
        }
    }

    func stop() async {
        if let subscription { await socket.unsubscribe(subscription) }
        subscription = nil
        let current = connectionEpoch.bump()
        onEpochReset?(current)
        list.markCurrencyStale()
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

    private var isCurrencyFresh: Bool {
        list.isLoaded && list.isCurrencyFresh && freshEpoch == connectionEpoch.current
    }

    func currency(of read: T3Wire.Projection, for threadID: String) -> T3ThreadList.Currency {
        guard freshEpoch == connectionEpoch.current else { return .unloaded }
        return list.currency(of: read, for: threadID)
    }

    func waitForList(timeout: Duration = .seconds(1)) async {
        guard isStarted, !isCurrencyFresh, !Task.isCancelled else { return }
        let id = UUID()
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            await self?.cancelWaiter(id)
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isCurrencyFresh || Task.isCancelled {
                    continuation.resume()
                } else {
                    loadWaiters[id] = continuation
                }
            }
        } onCancel: {
            timer.cancel()
            Task { await self.cancelWaiter(id) }
        }
        timer.cancel()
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

    private func markCurrencyStale(epoch: Int) {
        guard epoch > freshEpoch else { return }
        list.markCurrencyStale()
    }

    private func apply(_ items: [T3Wire.ShellItem], epoch: Int) {
        guard !items.isEmpty, epoch == connectionEpoch.current else { return }
        var gotSnapshot = false
        for item in items {
            list.apply(item)
            if case .snapshot = item {
                gotSnapshot = true
                published = nil
                waitingToAsk = []
            }
        }
        if gotSnapshot, epoch == connectionEpoch.current {
            freshEpoch = epoch
        }
        onShellItems?(items, epoch)
        if isCurrencyFresh {
            resumeWaiters()
        }
        fetchMissingWords()
        publish()
    }

    private func fetchMissingWords() {
        fetchMissingSummaries()
        fetchMissingQuestions()
        unanswered = unanswered.filter { asked, _ in
            list.pendingApprovals.contains { $0.requestID == asked } || list.pendingQuestions.contains { $0.requestID == asked }
        }
    }

    private func mayAsk(about requestID: String) -> Bool {
        !fetching.contains(requestID) && !waitingToAsk.contains(requestID)
    }

    private func didntLoad(_ requestID: String) {
        fetching.remove(requestID)
        waitingToAsk.insert(requestID)
        let tries = unanswered[requestID, default: 0]
        unanswered[requestID] = tries + 1
        let wait = min(quickestAsk * pow(2, Double(tries)), slowestAsk)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            await self?.askAgain(about: requestID)
        }
    }

    private func askAgain(about requestID: String) {
        guard subscription != nil, waitingToAsk.remove(requestID) != nil else { return }
        fetchMissingWords()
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

        for pending in pendingApprovals where summaries[pending.requestID] == nil && mayAsk(about: pending.requestID) {
            fetching.insert(pending.requestID)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let summary = try await self.loadSummary(pending)
                    await self.didLoad(summary, for: pending.requestID)
                } catch {
                    await self.didntLoad(pending.requestID)
                }
            }
        }
    }

    private func loadSummary(_ pending: T3ThreadList.PendingApproval) async throws -> String {
        try await readApproval(pending).summary
    }

    private func fetchApprovalItems(requestID: String, threadID: String) async throws -> (item: T3Wire.TurnItem?, related: T3Wire.TurnItem?, isFound: Bool) {
        let item = try await requestItem(requestID: requestID, threadID: threadID)
        var related: T3Wire.TurnItem?
        if let ref = item?.nativeItemRef {
            related = try await turnItem(id: T3Wire.providerItemID(ref), threadID: threadID)
        }
        let isFound = item != nil && (item?.nativeItemRef == nil || related != nil)
        return (item, related, isFound)
    }

    private func readApproval(_ pending: T3ThreadList.PendingApproval) async throws -> (summary: String, isFound: Bool) {
        let fetched = try await fetchApprovalItems(requestID: pending.requestID, threadID: pending.threadID)
        return (T3Wire.approvalSummary(kind: pending.kind, item: fetched.item, related: fetched.related, provider: pending.provider), fetched.isFound)
    }

    private func freshProvider(for request: ApprovalRequest) -> String? {
        guard isCurrencyFresh else { return nil }
        if let listed = list.pendingApprovals.first(where: { $0.requestID == request.id }), !listed.provider.isEmpty {
            return listed.provider
        }
        return list.provider(of: request.threadID)
    }

    func readAgain(_ request: ApprovalRequest) async throws -> ApprovalRequest {
        let fetched = try await fetchApprovalItems(requestID: request.id, threadID: request.threadID)
        guard fetched.isFound else { throw T3Error.connectionLost }
        let driver = fetched.item?.nativeItemRef?.driver ?? ""
        let provider: String
        if !driver.isEmpty {
            provider = driver
        } else if let known = freshProvider(for: request) {
            provider = known
        } else {
            await waitForList()
            guard let known = freshProvider(for: request) else { throw T3Error.connectionLost }
            provider = known
        }
        let summary = T3Wire.approvalSummary(kind: request.kind, item: fetched.item, related: fetched.related, provider: provider)
        var now = request
        now.summary = summary
        guard now != request else { return request }
        if list.pendingApprovals.contains(where: { $0.requestID == request.id }) { didLoad(summary, for: request.id) }
        return now
    }

    func readAgain(_ question: AgentQuestion) async throws -> AgentQuestion {
        var now = question
        let read = try await readQuestion(requestID: question.id, threadID: question.threadID)
        guard read.isFound else { throw T3Error.connectionLost }
        (now.text, now.options, now.moreCount, now.form) = (read.words.text, read.words.options, read.words.moreCount, read.words.form)
        guard now != question else { return question }
        if list.pendingQuestions.contains(where: { $0.requestID == question.id }) { didLoad(read.words, for: question.id) }
        return now
    }

    private func readQuestion(requestID: String, threadID: String) async throws -> (words: T3ThreadList.QuestionWords, isFound: Bool) {
        let item = try await requestItem(requestID: requestID, threadID: threadID)
        let first = item?.questions?.first
        let words = T3ThreadList.QuestionWords(
            text: first?.question ?? "",
            options: first?.options?.map(\.label) ?? [],
            moreCount: max(0, (item?.questions?.count ?? 0) - 1),
            form: T3Wire.answerForm(item?.questions)
        )
        return (words, item != nil)
    }

    private func requestItem(requestID: String, threadID: String) async throws -> T3Wire.TurnItem? {
        let id = T3Wire.approvalItemID(requestID: requestID)
        if let item = try await turnItem(id: id, threadID: threadID) { return item }

        // Outside the repo: an approval's item ID is T3's convention, not a promise, so it may not be found.
        let projection: T3Wire.Projection? = try await unlessRefused {
            try await self.socket.call(T3Wire.Method.getThreadProjection, T3Wire.GetThreadProjection(threadId: threadID))
        }
        guard let projection, projection.matchesThread(threadID) else { return nil }
        return projection.turnItems.lazy.compactMap(\.value).first { $0.requestId == requestID }
    }

    private func turnItem(id: String, threadID: String) async throws -> T3Wire.TurnItem? {
        let result: T3Wire.TurnItemResult? = try await unlessRefused {
            try await self.socket.call(T3Wire.Method.getTurnItem, T3Wire.GetTurnItem(threadId: threadID, itemId: id))
        }
        guard let item = result?.item, item.threadId == nil || item.threadId == threadID else { return nil }
        return item
    }

    private func unlessRefused<Answer>(_ ask: () async throws -> Answer) async throws -> Answer? {
        do {
            return try await ask()
        } catch T3Error.rejected {
            return nil
        } catch T3Error.incompatibleServer {
            return nil
        }
    }

    private func didLoad(_ summary: String, for requestID: String) {
        fetching.remove(requestID)
        unanswered[requestID] = nil
        summaries[requestID] = summary
        publish()
    }

    private func fetchMissingQuestions() {
        let pendingQuestions = list.pendingQuestions
        let pendingIDs = Set(pendingQuestions.map(\.requestID))
        questions = questions.filter { pendingIDs.contains($0.key) }

        for pending in pendingQuestions where questions[pending.requestID] == nil && mayAsk(about: pending.requestID) {
            fetching.insert(pending.requestID)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let words = try await self.readQuestion(requestID: pending.requestID, threadID: pending.threadID).words
                    await self.didLoad(words, for: pending.requestID)
                } catch {
                    await self.didntLoad(pending.requestID)
                }
            }
        }
    }

    private func didLoad(_ words: T3ThreadList.QuestionWords, for requestID: String) {
        fetching.remove(requestID)
        unanswered[requestID] = nil
        questions[requestID] = words
        publish()
    }
}
