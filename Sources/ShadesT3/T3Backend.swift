import AppKit
import Foundation
import ShadesCore

public final class T3Backend: AgentBackend, ServerBackend, @unchecked Sendable {
    private static let outageLimit: Duration = .seconds(30)
    private static let catalogRefreshInterval: TimeInterval = 120

    private final class CatalogCache: @unchecked Sendable {
        private let lock = NSLock()
        private var list = T3ThreadList()
        private var fetchedAt: Date?
        private var hubIsLive = false
        private var connectionEpoch = 0
        private var liveVersion = 0

        var isLoaded: Bool { lock.withLock { list.isLoaded } }
        var fetchMark: (epoch: Int, version: Int) { lock.withLock { (connectionEpoch, liveVersion) } }

        func cachedThreads(maxAge: TimeInterval) -> [AgentThread]? {
            lock.withLock {
                guard hubIsLive, list.isLoaded,
                      let fetchedAt,
                      Date().timeIntervalSince(fetchedAt) < maxAge
                else { return nil }
                return list.threadsWithoutWords
            }
        }

        func replace(with list: T3ThreadList, epoch: Int, version: Int) {
            lock.withLock {
                let isSameMark = epoch == connectionEpoch && version == liveVersion
                if !isSameMark {
                    fetchedAt = nil
                    if !self.list.isLoaded {
                        var next = list
                        next.markCurrencyStale()
                        self.list = next
                    }
                    return
                }
                var next = list
                if !hubIsLive { next.markCurrencyStale() }
                self.list = next
                fetchedAt = Date()
            }
        }

        func mergeLive(_ items: [T3Wire.ShellItem], epoch: Int) {
            guard !items.isEmpty else { return }
            lock.withLock {
                guard epoch == connectionEpoch else { return }
                let hasSnapshot = items.contains {
                    if case .snapshot = $0 { return true }
                    return false
                }
                let hasNonSnapshot = items.contains {
                    if case .snapshot = $0 { return false }
                    return true
                }
                if hasSnapshot { hubIsLive = true }
                if list.isLoaded || hasNonSnapshot { liveVersion += 1 }
                guard list.isLoaded else { return }
                for item in items { list.mergeLive(item) }
            }
        }

        func invalidate(epoch: Int) {
            lock.withLock {
                hubIsLive = false
                connectionEpoch = max(connectionEpoch, epoch)
                fetchedAt = nil
                list.markCurrencyStale()
            }
        }

        func snapshot() -> T3ThreadList { lock.withLock { list } }
        func runtimeMode(of threadID: String) -> String? { lock.withLock { list.runtimeMode(of: threadID) } }
        func workspaceRoot(of threadID: String) -> String? { lock.withLock { list.workspaceRoot(of: threadID) } }
        func currency(of read: T3Wire.Projection, for threadID: String) -> T3ThreadList.Currency {
            lock.withLock {
                guard hubIsLive else { return .unloaded }
                return list.currency(of: read, for: threadID)
            }
        }
        func effortOptionID(for provider: String) -> String? { lock.withLock { list.effortOptionID(for: provider) } }
    }

    private let auth: T3Auth
    let socket: T3Socket
    private let hub: T3ThreadHub
    let reader: T3ThreadReader
    private let uploads: URLSession
    private let openLink: @Sendable (URL) async throws -> Void
    private let scratchRoot: String?
    private let serverWaits: ServerWaits?
    private let lock = NSLock()
    private var scratchProjectID: String?
    private let catalog = CatalogCache()
    private var learnedEffortOptionIDs: [String: String] = [:]
    private var knownRuntimeModes: [String: String] = [:]
    private var recentLaunchTranscripts: [String: (transcript: ThreadTranscript, at: Date)] = [:]
    private static let launchTranscriptTTL: TimeInterval = 15

    public static var defaultHome: URL { T3Auth.defaultHome }
    public static let openInT3: @Sendable (URL) async throws -> Void = { _ = try await NSWorkspace.shared.open($0, configuration: NSWorkspace.OpenConfiguration()) }

    public convenience init(
        home: URL? = nil,
        credentials: T3CredentialStoring = KeychainCredentialStore(),
        label: String = "Shades",
        sessionTTL: String = "30d",
        renewBefore: TimeInterval = 7 * 24 * 60 * 60,
        revokesSignInsItDidntMake: Bool = true,
        openLink: @escaping @Sendable (URL) async throws -> Void = T3Backend.openInT3
    ) {
        self.init(
            machine: .thisMac(home: home ?? T3Auth.defaultHome),
            credentials: credentials,
            label: label,
            sessionTTL: sessionTTL,
            renewBefore: renewBefore,
            revokesSignInsItDidntMake: revokesSignInsItDidntMake,
            openLink: openLink
        )
    }

    public convenience init(
        server: Server,
        credentials: T3CredentialStoring,
        label: String = "Shades",
        sessionTTL: String = "30d",
        renewBefore: TimeInterval = 7 * 24 * 60 * 60,
        revokesSignInsItDidntMake: Bool = true,
        waits: ServerWaits = .measured,
        openLink: @escaping @Sendable (URL) async throws -> Void = T3Backend.openInT3
    ) {
        var machine = T3Machine.server(server)
        machine.serverWaits = waits
        self.init(
            machine: machine,
            credentials: credentials,
            label: label,
            sessionTTL: sessionTTL,
            renewBefore: renewBefore,
            revokesSignInsItDidntMake: revokesSignInsItDidntMake,
            openLink: openLink
        )
    }

    init(
        machine: T3Machine,
        credentials: T3CredentialStoring,
        label: String,
        sessionTTL: String,
        renewBefore: TimeInterval,
        revokesSignInsItDidntMake: Bool,
        http: URLSession? = nil,
        openLink: @escaping @Sendable (URL) async throws -> Void
    ) {
        let auth = T3Auth(machine: machine, store: credentials, label: label, ttl: sessionTTL, renewBefore: renewBefore, revokesSignInsItDidntMake: revokesSignInsItDidntMake, http: http)
        let socket = T3Socket(quickestRetry: machine.quickestRetry, slowestRetry: machine.slowestRetry) { forceNewSession in
            try await auth.socketRequest(forceNewSession: forceNewSession)
        }
        self.auth = auth
        self.socket = socket
        reader = T3ThreadReader(socket: socket)
        scratchRoot = machine.scratchRoot
        serverWaits = machine.serverWaits
        let catalog = self.catalog
        hub = T3ThreadHub(
            socket: socket,
            scratchRoot: machine.scratchRoot,
            onShellItems: { items, epoch in catalog.mergeLive(items, epoch: epoch) },
            onEpochReset: { epoch in catalog.invalidate(epoch: epoch) }
        )
        let transferConfig = URLSessionConfiguration.ephemeral
        transferConfig.timeoutIntervalForRequest = 15
        transferConfig.timeoutIntervalForResource = max(120, machine.serverWaits?.sending(bytes: T3Wire.maxFileBytes) ?? 0)
        uploads = URLSession(configuration: transferConfig, delegate: StaysAtTheOrigin(), delegateQueue: nil)
        self.openLink = openLink
    }

    public func connect() async throws {
        try await socket.connect(isSomeoneWaiting: true)
        await hub.start()
    }

    public func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        stream { [self] continuation in
            let attachments = try await readyToLaunch(prompt.attachments)
            let threadID = Self.newID()
            let messageID = Self.newID()
            let title = Self.title(for: prompt)
            let projectID = try await projectID(for: prompt)
            let chosen = await selection(for: prompt.model)
            func makeLaunch(commandID: String, selection: T3Wire.ModelSelection) -> T3Wire.LaunchThread {
                T3Wire.LaunchThread(
                    commandId: commandID,
                    threadId: threadID,
                    projectId: projectID,
                    title: title,
                    generateTitle: prompt.title == nil,
                    modelSelection: selection,
                    runtimeMode: prompt.runtimeMode.rawValue,
                    initialMessage: .init(messageId: messageID, text: prompt.text, attachments: attachments)
                )
            }

            let result: T3Wire.LaunchResult
            do {
                result = try await socket.call(T3Wire.Method.launchThread, makeLaunch(commandID: Self.newID(), selection: chosen))
            } catch T3Error.rejected(let reason) {
                if let retry = retrySelection(after: reason, for: prompt.model, sent: chosen) {
                    do {
                        result = try await socket.call(T3Wire.Method.launchThread, makeLaunch(commandID: Self.newID(), selection: retry))
                    } catch {
                        if prompt.projectID == nil { lock.withLock { scratchProjectID = nil } }
                        throw refusal(error)
                    }
                } else {
                    if prompt.projectID == nil { lock.withLock { scratchProjectID = nil } }
                    throw refusal(T3Error.rejected(reason))
                }
            } catch {
                if prompt.projectID == nil { lock.withLock { scratchProjectID = nil } }
                throw error
            }
            let launchTranscript = T3Transcript.transcript(
                in: result.projection.turnItems.compactMap(\.value),
                runs: result.projection.runs.compactMap(\.value),
                plans: result.projection.plans?.compactMap(\.value) ?? [],
                sender: catalog.snapshot().listedThreadID(of:)
            )
            lock.withLock {
                knownRuntimeModes[threadID] = prompt.runtimeMode.rawValue
                if !launchTranscript.exchanges.isEmpty {
                    let now = Date()
                    recentLaunchTranscripts = recentLaunchTranscripts.filter { now.timeIntervalSince($0.value.at) < Self.launchTranscriptTTL }
                    recentLaunchTranscripts[threadID] = (launchTranscript, now)
                }
            }
            continuation.yield(.started(threadID: threadID))

            let runID = result.projection.runs.lazy.compactMap(\.value).first { $0.userMessageId == messageID }?.id
            let tracker = TurnProgress(T3TurnTracker(threadID: threadID, messageID: messageID, threadTitle: title, runID: runID, provider: chosen.instanceId))
            await follow(threadID: threadID, afterSequence: result.sequence, tracker: tracker, continuation: continuation)
        }
    }

    func listsARun(missingFrom read: T3Wire.Projection, of threadID: String) async -> Bool {
        var hubState = await hub.currency(of: read, for: threadID)
        if hubState == .unloaded {
            await hub.waitForList()
            hubState = await hub.currency(of: read, for: threadID)
        }
        let catalogState = catalog.currency(of: read, for: threadID)
        if hubState == .missingRun || catalogState == .missingRun { return true }
        switch hubState {
        case .upToDate: return false
        case .missingThread, .missingRun, .unloaded: return true
        }
    }

    public func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        stream { [self] continuation in
            try await connect()
            let attachments = try await upload(prompt.attachments)
            try await setRuntimeMode(prompt.runtimeMode, on: threadID)
            continuation.yield(.started(threadID: threadID))
            await send(
                prompt.text,
                attachments: attachments,
                choice: prompt.model,
                model: await selection(for: prompt.model),
                title: prompt.title ?? "",
                to: threadID,
                steers: true,
                continuation: continuation
            )
        }
    }

    public func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        stream { [self] continuation in
            try await connect()
            let uploaded = try await upload(attachments)
            await send(
                text,
                attachments: uploaded,
                choice: nil,
                model: nil,
                title: "",
                to: threadID,
                steers: behavior == .steer,
                continuation: continuation,
                onDispatched: { continuation.yield(.started(threadID: threadID)) }
            )
        }
    }

    public func deliver(threadID: String, text: String) async throws {
        try await connect()
        var message = T3Wire.DispatchMessage(
            commandId: Self.newID(),
            threadId: threadID,
            messageId: T3Wire.relayID(),
            text: text,
            attachments: [],
            modelSelection: nil,
            deliveryIntent: "steer",
            createdBy: "agent"
        )
        do {
            let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, message)
        } catch T3Error.rejected {
            // Outside the repo: T3 won't steer a run that's still starting or already stopping.
            message.commandId = Self.newID()
            message.deliveryIntent = nil
            let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, message)
        }
    }

    public func stopRun(threadID: String, runID: String) async throws -> Bool {
        try await connect()
        return try await isTaken(T3Wire.InterruptRun(commandId: Self.newID(), threadId: threadID, runId: runID))
    }

    // Outside the repo: T3 accepts manualContinuationOfRunId only for interrupted or usage-limited runs, so plain failures fall back to an agent-authored message without it.
    public func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool {
        try await connect()
        if let run {
            let continuation = T3Wire.DispatchMessage(
                commandId: Self.newID(),
                threadId: threadID,
                messageId: T3Wire.continueID(after: run),
                text: text,
                attachments: [],
                modelSelection: nil,
                manualContinuationOfRunId: run,
                createdBy: "agent"
            )
            if try await isTaken(continuation) { return true }
        }
        let fallback = T3Wire.DispatchMessage(
            commandId: Self.newID(),
            threadId: threadID,
            messageId: T3Wire.continueID(after: run),
            text: text,
            attachments: [],
            modelSelection: nil,
            manualContinuationOfRunId: nil,
            createdBy: "agent"
        )
        return try await isTaken(fallback)
    }

    // Outside the repo: T3 takes a message that carries on a run only while that run is the thread's last, and one command ID only once.
    public func carryOn(threadID: String, after run: String, text: String, on model: ModelChoice?) async throws -> Bool {
        try await connect()
        let uploaded = model == nil ? [] : (try? await upload(await pictures(sentIn: run, of: threadID))) ?? []
        let chosen: T3Wire.ModelSelection?
        if let model { chosen = await selection(for: model) } else { chosen = nil }
        let baseCommandID = model == nil ? T3Wire.resumeID(after: run) : T3Wire.carryOnID(after: run)
        let learned = model.flatMap { provider in lock.withLock { learnedEffortOptionIDs[provider.provider] } }
        let initialCommandID = learned.map { "\(baseCommandID):\($0)" } ?? baseCommandID
        func makeMessage(commandID: String, selection: T3Wire.ModelSelection?) -> T3Wire.DispatchMessage {
            T3Wire.DispatchMessage(
                commandId: commandID,
                threadId: threadID,
                messageId: T3Wire.carryOnID(after: run),
                text: text,
                attachments: uploaded,
                modelSelection: selection,
                manualContinuationOfRunId: run,
                createdBy: "agent"
            )
        }
        do {
            let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, makeMessage(commandID: initialCommandID, selection: chosen))
            return true
        } catch T3Error.rejected(let reason) {
            guard let retry = retrySelection(after: reason, for: model, sent: chosen),
                  let supported = retry.options?.first?.id
            else { return false }
            return try await isTaken(makeMessage(commandID: "\(baseCommandID):\(supported)", selection: retry))
        }
    }

    // Outside the repo: T3 hands a thread's words to the next provider, but never the pictures that came with them.
    private func pictures(sentIn run: String, of threadID: String) async -> [AgentAttachment] {
        let sent = await reader.readWhole(threadID)?.turnItems.compactMap(\.value).filter { $0.isUserMessage && $0.runId == run } ?? []
        var pictures: [AgentAttachment] = []
        for file in sent.flatMap({ $0.attachments?.compactMap(\.value) ?? [] }) {
            guard let type = file.mimeType, T3Wire.imageTypes.contains(type.lowercased()), let data = await picture(attachmentID: file.id) else { continue }
            pictures.append(AgentAttachment(name: file.name, mimeType: type, data: data))
        }
        return pictures
    }

    public func switchModel(of threadID: String, to usual: UsualModel, whileStillAt expected: ExpectedRun = .any) async throws -> Bool {
        let thread = try await idleThread(threadID)
        if case .run(let expectedRun) = expected, thread?.latestRunID != expectedRun {
            return false
        }
        let selection: T3Wire.ModelSelection?
        switch usual {
        case .theOneOf(let run):
            selection = thread?.runs.compactMap(\.value).first { $0.id == run }?.modelSelection?.value
        case .model(let model):
            selection = thread == nil ? nil : await self.selection(for: model)
        }
        guard let selection else { return false }
        do {
            let _: T3Wire.DispatchResult = try await socket.call(
                T3Wire.Method.dispatchCommand,
                T3Wire.SwitchModel(commandId: Self.newID(), threadId: threadID, modelSelection: selection)
            )
            return true
        } catch T3Error.rejected(let reason) {
            guard case .model(let model) = usual,
                  let retry = retrySelection(after: reason, for: model, sent: selection)
            else { return false }
            return try await isTaken(T3Wire.SwitchModel(commandId: Self.newID(), threadId: threadID, modelSelection: retry))
        }
    }

    private func retrySelection(after rejection: String, for choice: ModelChoice?, sent: T3Wire.ModelSelection?) -> T3Wire.ModelSelection? {
        guard let choice,
              let supported = T3Wire.ModelSelection.supportedEffortOptionID(in: rejection),
              sent?.options?.first?.id != supported
        else { return nil }
        lock.withLock { learnedEffortOptionIDs[choice.provider] = supported }
        return T3Wire.ModelSelection(choice, effortOptionID: supported)
    }

    private func selection(for choice: ModelChoice) async -> T3Wire.ModelSelection {
        T3Wire.ModelSelection(choice, effortOptionID: await effortOptionID(for: choice.provider))
    }

    private func effortOptionID(for provider: String) async -> String {
        if let learned = lock.withLock({ learnedEffortOptionIDs[provider] }) { return learned }
        if provider == "antigravity", let id = await auth.antigravityEffortOptionID { return id }
        if let observed = await hub.effortOptionID(for: provider) { return observed }
        if let listed = catalog.effortOptionID(for: provider) { return listed }
        return T3Wire.ModelSelection.defaultEffortOptionID(for: provider)
    }

    public func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool {
        guard let thread = try await idleThread(threadID)?.thread else { return false }
        if thread.runtimeMode == mode.rawValue { return true }
        if let expected, thread.runtimeMode != expected.rawValue {
            return mode != .fullAccess
        }
        guard mode.held(on: thread.modelSelection?.instanceId ?? "") == mode else { return false }
        let taken = try await isTaken(T3Wire.SetRuntimeMode(commandId: Self.newID(), threadId: threadID, runtimeMode: mode.rawValue))
        if taken { lock.withLock { knownRuntimeModes[threadID] = mode.rawValue } }
        return taken
    }

    // Outside the repo: T3 can end a turn that's going when its thread changes provider or mode.
    private func idleThread(_ threadID: String) async throws -> T3Wire.Projection? {
        try await connect()
        guard let thread = await reader.readWhole(threadID) else { throw T3Error.connectionLost }
        return thread.isWorking ? nil : thread
    }

    private func isTaken(_ command: some Encodable & Sendable) async throws -> Bool {
        do {
            let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, command)
            return true
        } catch T3Error.rejected {
            return false
        }
    }

    private func send(
        _ text: String,
        attachments: [T3Wire.ChatAttachment],
        choice: ModelChoice?,
        model: T3Wire.ModelSelection?,
        title: String,
        to threadID: String,
        steers: Bool,
        continuation: AsyncThrowingStream<AgentReplyEvent, Error>.Continuation,
        onDispatched: (@Sendable () -> Void)? = nil
    ) async {
        let messageID = Self.newID()
        let message = T3Wire.DispatchMessage(
            commandId: Self.newID(),
            threadId: threadID,
            messageId: messageID,
            text: text,
            attachments: attachments,
            modelSelection: model,
            deliveryIntent: steers ? "steer" : nil
        )
        let tracker = TurnProgress(T3TurnTracker(threadID: threadID, messageID: messageID, threadTitle: title, provider: model?.instanceId ?? choice?.provider ?? ""))

        await follow(threadID: threadID, afterSequence: nil, tracker: tracker, continuation: continuation) { [self, socket] in
            var current = message
            var retriedSelection = false
            var droppedSteer = false
            while true {
                do {
                    let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, current)
                    break
                } catch T3Error.rejected(let reason) {
                    if !retriedSelection, let retry = retrySelection(after: reason, for: choice, sent: current.modelSelection) {
                        retriedSelection = true
                        current.commandId = Self.newID()
                        current.modelSelection = retry
                    } else if steers, !droppedSteer {
                        // Outside the repo: T3 won't steer a run that's still starting or already stopping.
                        droppedSteer = true
                        current.commandId = Self.newID()
                        current.deliveryIntent = nil
                    } else {
                        throw T3Error.rejected(reason)
                    }
                }
            }
            onDispatched?()
        }
    }

    public func watchThreads() -> AsyncStream<[AgentThread]> {
        AsyncStream { continuation in
            let id = UUID()
            let hub = self.hub
            continuation.onTermination = { _ in
                Task { await hub.remove(id: id) }
            }
            Task { [self] in
                await hub.add(continuation, id: id)
                await hub.start()
                try? await socket.connect()
            }
        }
    }

    public func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {
        try await connect()
        let now = try await hub.readAgain(request)
        guard now.shown == request.shown else { throw ApprovalChanged(now: now) }
        try await send(decision, to: request)
    }

    public func turnDown(_ request: ApprovalRequest) async throws {
        try await connect()
        try await send(.decline, to: request)
    }

    private func send(_ decision: ApprovalDecision, to request: ApprovalRequest) async throws {
        let command = T3Wire.RespondToRequest(
            commandId: Self.newID(),
            threadId: request.threadID,
            requestId: request.id,
            decision: decision.rawValue
        )
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, command)
    }

    public func answer(_ question: AgentQuestion, with answers: [[String]]) async throws {
        guard let form = question.form, let answers = T3Wire.answers(answers, to: form) else { throw T3Error.rejected("That question can't be answered from here.") }
        try await connect()
        guard try await hub.readAgain(question).shown == question.shown else { throw QuestionChanged() }
        let command = T3Wire.RespondToRequest(
            commandId: Self.newID(),
            threadId: question.threadID,
            requestId: question.id,
            answers: answers
        )
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, command)
    }

    public func projectID(atPath path: String) async -> String? {
        let wanted = FolderPath.standard(path)
        return (try? await projects())?.first { FolderPath.standard($0.path) == wanted }?.id
    }

    public func repository(atPath path: String) async -> String? {
        let wanted = FolderPath.standard(path)
        guard let all = try? await projectsIfConnected(),
              let repository = all.first(where: { FolderPath.standard($0.path) == wanted })?.repository,
              T3Project.onlyProject(in: all, forRepository: repository) != nil
        else { return nil }
        return repository
    }

    public func projectPath(forRepository repository: String) async -> String? {
        guard let all = try? await projectsIfConnected() else { return nil }
        return T3Project.onlyProject(in: all, forRepository: repository)?.path
    }

    public func folder(forRepository repository: String) async throws -> String? {
        T3Project.onlyProject(in: try await projects(), forRepository: repository)?.path
    }

    public func projectFolders() async -> [ProjectFolder] { await hub.projectFolders() }

    public func projectID(forRepository repository: String) async throws -> String? {
        T3Project.onlyProject(in: try await projects(), forRepository: repository)?.id
    }

    public func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        start(AgentPrompt(text: prompt.text, attachments: prompt.attachments, model: prompt.model, runtimeMode: prompt.runtimeMode, projectID: prompt.projectID))
    }

    public func addProject(atPath path: String, title: String) async throws -> String {
        try await connect()
        let command = T3Wire.CreateProject(commandId: Self.newID(), projectId: Self.newID(), title: title, workspaceRoot: path)
        let project: T3Wire.Project = try await socket.call(T3Wire.Method.mutateProject, command)
        return project.id
    }

    public func archive(threadID: String) async throws {
        try await connect()
        let command = T3Wire.ArchiveThread(commandId: Self.newID(), threadId: threadID)
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, command)
    }

    public func settle(threadID: String) async throws {
        try await connect()
        let command = T3Wire.SettleThread(commandId: Self.newID(), threadId: threadID)
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, command)
    }

    public func report(threadID: String, run: String?) async throws -> String? {
        let projection: T3Wire.Projection = try await socket.call(
            T3Wire.Method.getThreadProjection,
            T3Wire.GetThreadProjection(threadId: threadID)
        )
        return T3Wire.finalReport(in: projection.turnItems.compactMap(\.value), run: run)
    }

    public func threads(matching words: String) async -> [String]? {
        let query = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard query.count >= 2, let result: T3Wire.SearchResult = try? await socket.call(T3Wire.Method.searchThreads, T3Wire.SearchThreads(query: query)) else { return nil }
        var seen: Set<String> = []
        return result.matches.map(\.threadId).filter { seen.insert($0).inserted }
    }

    public func allThreads() async -> [AgentThread]? {
        guard (try? await socket.connect()) != nil else { return nil }
        if let cached = catalog.cachedThreads(maxAge: Self.catalogRefreshInterval) {
            return cached
        }
        let mark = catalog.fetchMark
        let scratchRoot = scratchRoot
        let list = await firstSnapshot(
            T3Wire.Method.subscribeShell,
            payload: T3Wire.encode(T3Wire.SubscribeShell.everything),
            of: T3Wire.ShellItem.self
        ) { items -> T3ThreadList? in
            var list = T3ThreadList(scratchRoot: scratchRoot)
            for item in items { list.apply(item) }
            return list.isLoaded ? list : nil
        }
        guard let list else { return nil }
        catalog.replace(with: list, epoch: mark.epoch, version: mark.version)
        return list.threadsWithoutWords
    }

    public func scheduledTasks() async -> [ScheduledTask]? {
        let tasks = await firstSnapshot(
            T3Wire.Method.subscribeScheduledTasks,
            payload: T3Wire.encode(T3Wire.Empty()),
            of: T3Wire.ScheduledTaskList.self
        ) { lists in lists.first?.scheduledTasks }
        guard let tasks else { return nil }
        return await resolvedProjectPaths(tasks)
    }

    public func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask {
        try await connect()
        let result: T3Wire.ScheduledTaskMutationResult = try await socket.call(
            T3Wire.Method.setScheduledTaskEnabled,
            T3Wire.SetScheduledTaskEnabled(id: id, enabled: enabled)
        )
        return await resolvedProjectPath(result.task.scheduledTask)
    }

    public func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask {
        try await connect()
        let result: T3Wire.ScheduledTaskMutationResult = try await socket.call(
            T3Wire.Method.runScheduledTaskNow,
            T3Wire.RunScheduledTaskNow(id: id)
        )
        return await resolvedProjectPath(result.task.scheduledTask)
    }

    private func resolvedProjectPaths(_ tasks: [ScheduledTask]) async -> [ScheduledTask] {
        guard !tasks.isEmpty else { return tasks }
        let hubProjects = Dictionary(await hub.cachedProjects().map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        let catalogCopy = catalog.snapshot()
        return tasks.map { task in
            var task = task
            if task.projectPath == nil {
                task.projectPath = hubProjects[task.projectID] ?? catalogCopy.projectPath(forID: task.projectID)
            }
            return task
        }
    }

    private func resolvedProjectPath(_ task: ScheduledTask) async -> ScheduledTask {
        await resolvedProjectPaths([task])[0]
    }

    public func usageLimits() async -> UsageLimitsRead? {
        guard (try? await socket.connect()) != nil else { return nil }
        guard let config: T3Wire.ServerConfig = try? await socket.call(T3Wire.Method.serverGetConfig, T3Wire.Empty()) else {
            return nil
        }
        return config.usageLimits
    }

    public func usageSummary(_ query: UsageQuery) async throws -> UsageSummary {
        try await socket.connect()
        let answer: T3Wire.UsageSummary = try await socket.call(T3Wire.Method.serverGetUsageSummary, T3Wire.UsageSummaryInput(query))
        return answer.summary
    }

    public func exchanges(threadID: String) async -> [Exchange]? {
        await transcript(threadID: threadID)?.exchanges
    }

    public func transcript(threadID: String) async -> ThreadTranscript? {
        if !catalog.isLoaded { _ = await allThreads() }
        guard let projection = await reader.read(threadID) else { return nil }
        let known = catalog.snapshot()
        return T3Transcript.transcript(
            in: projection.turnItems.compactMap(\.value),
            runs: projection.runs.compactMap(\.value),
            plans: projection.plans?.compactMap(\.value) ?? [],
            sender: known.listedThreadID(of:)
        )
    }

    public func latestTranscript(threadID: String) async -> ThreadTranscript? {
        let cached: ThreadTranscript? = lock.withLock {
            guard let entry = recentLaunchTranscripts.removeValue(forKey: threadID),
                  Date().timeIntervalSince(entry.at) < Self.launchTranscriptTTL
            else { return nil }
            return entry.transcript
        }
        if let cached { return cached }
        if !catalog.isLoaded { _ = await allThreads() }
        guard (try? await socket.connect()) != nil else { return nil }
        guard let projection: T3Wire.Projection = try? await socket.call(
            T3Wire.Method.getThreadProjection,
            T3Wire.GetThreadProjection(threadId: threadID)
        ) else { return nil }
        let known = catalog.snapshot()
        return T3Transcript.transcript(
            in: projection.turnItems.compactMap(\.value),
            runs: projection.runs.compactMap(\.value),
            plans: projection.plans?.compactMap(\.value) ?? [],
            sender: known.listedThreadID(of:)
        )
    }

    public func threadReadCounts() async -> ThreadReadCounts { await reader.counts }

    public func endedRuns(of thread: AgentThread) async throws -> [EndedRun] {
        guard let projection = await reader.read(thread.id) else { throw T3Error.connectionLost }
        return T3Wire.endedRuns(in: projection)
    }

    private func firstSnapshot<Snapshot, Item: Decodable>(
        _ method: String,
        payload: Data,
        of item: Item.Type,
        reading snapshot: @escaping @Sendable ([Item]) -> Snapshot?
    ) async -> Snapshot? {
        guard (try? await socket.connect()) != nil else { return nil }
        let found = AsyncStream<Snapshot?>.makeStream()
        let giveUp = OutageTimer(limit: Self.outageLimit) { found.continuation.yield(nil) }
        giveUp.start()
        defer { giveUp.cancel() }

        let subscription = await socket.subscribe(
            method,
            payload: { _ in payload },
            onConnectionChange: { isOpen in
                if !isOpen { found.continuation.yield(nil) }
            },
            onEnd: { _ in found.continuation.yield(nil) },
            onChunk: { frame in
                let items = (try? T3Wire.frames(T3Wire.ChunkFrame<Item>.self, in: frame))?.flatMap(\.items) ?? []
                if let value = snapshot(items) { found.continuation.yield(value) }
            }
        )

        var first: Snapshot?
        await withTaskCancellationHandler {
            for await next in found.stream {
                first = next
                break
            }
        } onCancel: {
            found.continuation.finish()
        }
        await socket.unsubscribe(subscription)
        return first
    }

    public func origin(of threadID: String) async -> ThreadOrigin? {
        guard let projection: T3Wire.Projection = try? await socket.call(
            T3Wire.Method.getThreadProjection,
            T3Wire.GetThreadProjection(threadId: threadID)
        ) else { return nil }
        let path = await hub.projects().first { $0.id == projection.thread.projectId }?.path
        var folder: ProjectFolder?
        if let id = projection.thread.projectId { folder = await hub.folder(ofProject: id) }
        var firstMessage: T3Wire.TurnItem?
        var couldntRead = false
        for id in projection.isFromPerson ? [] : projection.firstMessageItemIDs(threadID: threadID) where firstMessage == nil {
            do {
                let found: T3Wire.TurnItemResult = try await socket.call(T3Wire.Method.getTurnItem, T3Wire.GetTurnItem(threadId: threadID, itemId: id))
                firstMessage = found.item
            } catch {
                couldntRead = true
            }
        }
        let starter = projection.startedBy(firstMessage: firstMessage)
        return ThreadOrigin(
            title: projection.thread.title,
            projectPath: path,
            worktreePath: projection.thread.worktreePath,
            startedBy: starter == .unknown && couldntRead ? .unread : starter,
            project: folder
        )
    }

    public func open(threadID: String) async throws {
        guard let environmentID = await environmentID() else { throw T3Error.noEnvironment }
        guard let url = T3Wire.threadLink(environmentID: environmentID, threadID: threadID) else { throw T3Error.couldntOpen(code: 0) }
        do {
            try await openLink(url)
        } catch {
            throw T3Error.couldntOpen(code: (error as NSError).code)
        }
    }

    public func picture(attachmentID: String) async -> Data? {
        await asset(.attachment(id: attachmentID))
    }

    public func picture(threadID: String, attachmentID: String) async -> Data? {
        await picture(attachmentID: attachmentID)
    }

    public func picture(threadID: String, path: String) async -> Data? {
        await asset(.workspaceFile(threadID: threadID, path: path))
    }

    public func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment? {
        guard !id.isEmpty, maxBytes > 0 else { return nil }
        guard (try? await connect()) != nil else { return nil }
        let limit = min(maxBytes, T3Wire.maxFileBytes)
        guard let link: T3Wire.AssetURL = try? await socket.call(
                T3Wire.Method.createAssetURL,
                T3Wire.CreateAssetURL(resource: .attachment(id: id))
              ),
              let origin = try? await auth.currentOrigin(),
              let url = URL(string: link.relativeUrl, relativeTo: origin)?.absoluteURL,
              url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port,
              let downloaded = await BoundedDownload.fetchResponse(url: url, expectedMediaType: nil, maxBytes: limit)
        else { return nil }
        return DownloadedAttachment(id: id, mimeType: downloaded.mimeType, data: downloaded.data)
    }

    public func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData? {
        guard !threadID.isEmpty, let ref = WorkspaceFile.validate(path) else { return nil }
        guard (try? await connect()) != nil else { return nil }
        if ref.kind.usesAssetURL {
            return await fetchWorkspaceFileAsset(threadID: threadID, ref: ref)
        }
        if let cwd = await workspaceRoot(of: threadID), !cwd.isEmpty {
            if let result: T3Wire.ReadFileResult = try? await socket.call(
                T3Wire.Method.readFile,
                T3Wire.ReadFile(cwd: cwd, relativePath: ref.path)
            ) {
                if result.exists != false, !result.truncated, result.byteLength <= ref.kind.maxBytes {
                    let data = Data(result.contents.utf8)
                    if WorkspaceFile.isValidContent(data, for: ref.kind) {
                        return WorkspaceFileData(ref: ref, data: data)
                    }
                }
                if ref.kind != .other { return nil }
            }
        }
        guard ref.kind == .other else { return nil }
        return await fetchWorkspaceFileAsset(threadID: threadID, ref: ref)
    }

    private func fetchWorkspaceFileAsset(threadID: String, ref: WorkspaceFileRef) async -> WorkspaceFileData? {
        guard let link: T3Wire.AssetURL = try? await socket.call(
                T3Wire.Method.createAssetURL,
                T3Wire.CreateAssetURL(resource: .workspaceFile(threadID: threadID, path: ref.path))
              ),
              let origin = try? await auth.currentOrigin(),
              let url = URL(string: link.relativeUrl, relativeTo: origin)?.absoluteURL,
              url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port
        else { return nil }
        let expected: String? = ref.kind == .pdf ? ref.kind.mediaType : nil
        guard let downloaded = await BoundedDownload.fetchResponse(url: url, expectedMediaType: expected, maxBytes: ref.kind.maxBytes) else {
            return nil
        }
        if ref.kind == .image {
            let mime = downloaded.mimeType?.lowercased() ?? ""
            guard mime.hasPrefix("image/"), mime != "image/svg+xml" else { return nil }
        }
        guard WorkspaceFile.isValidContent(downloaded.data, for: ref.kind) else { return nil }
        return WorkspaceFileData(ref: ref, data: downloaded.data)
    }

    private func workspaceRoot(of threadID: String) async -> String? {
        if let root = await hub.workspaceRoot(of: threadID), !root.isEmpty { return root }
        if let root = catalog.workspaceRoot(of: threadID), !root.isEmpty { return root }
        if let projection: T3Wire.Projection = try? await socket.call(
            T3Wire.Method.getThreadProjection,
            T3Wire.GetThreadProjection(threadId: threadID)
        ) {
            if let worktree = projection.thread.worktreePath, !worktree.isEmpty { return worktree }
            if let projectID = projection.thread.projectId {
                if let path = await hub.cachedProjects().first(where: { $0.id == projectID })?.path, !path.isEmpty {
                    return path
                }
            }
        }
        guard !Task.isCancelled else { return nil }
        _ = await allThreads()
        return catalog.workspaceRoot(of: threadID)
    }

    private func asset(_ resource: T3Wire.Asset) async -> Data? {
        guard let link: T3Wire.AssetURL = try? await socket.call(T3Wire.Method.createAssetURL, T3Wire.CreateAssetURL(resource: resource)),
              let origin = try? await auth.currentOrigin(),
              let url = URL(string: link.relativeUrl, relativeTo: origin)?.absoluteURL,
              url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port,
              let (data, response) = try? await uploads.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.mimeType?.lowercased().hasPrefix("image/") == true,
              data.count <= T3Wire.maxImageBytes
        else { return nil }
        return data
    }

    public func projects() async throws -> [T3Project] {
        try await connect()
        return await hub.projects()
    }

    private func projectsIfConnected() async throws -> [T3Project] {
        try await socket.connect()
        await hub.start()
        return await hub.projects()
    }

    public func disconnect() async {
        await reader.letGo()
        await hub.stop()
        await socket.shutdown()
    }

    public func signOut() async {
        await auth.signOut()
    }

    private func stream(
        _ body: @escaping @Sendable (AsyncThrowingStream<AgentReplyEvent, Error>.Continuation) async throws -> Void
    ) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func follow(
        threadID: String,
        afterSequence: Int?,
        tracker: TurnProgress,
        continuation: AsyncThrowingStream<AgentReplyEvent, Error>.Continuation,
        sending: (@Sendable () async throws -> Void)? = nil
    ) async {
        let outcome = AsyncStream<Result<Void, Error>>.makeStream()
        let outage = OutageTimer(limit: Self.outageLimit) {
            outcome.continuation.yield(.failure(T3Error.connectionLost))
        }
        tracker.noteSequence(afterSequence)

        let subscription = await socket.subscribe(
            T3Wire.Method.subscribeThread,
            payload: { _ in
                T3Wire.encode(T3Wire.SubscribeThread(threadId: threadID, afterSequence: tracker.lastSequence))
            },
            onConnectionChange: { isOpen in
                if isOpen { outage.cancel() } else { outage.start() }
            },
            onEnd: { error in
                outcome.continuation.yield(error.map { .failure($0) } ?? .failure(T3Error.connectionLost))
            },
            onChunk: { frame in
                let items = (try? T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ThreadItem>.self, in: frame))?
                    .flatMap(\.items) ?? []
                for item in items {
                    for event in tracker.apply(item) { continuation.yield(event) }
                }
                if tracker.isFinished { outcome.continuation.yield(.success(())) }
            }
        )

        let sender = Task {
            do {
                try await sending?()
            } catch {
                outcome.continuation.yield(.failure(error))
            }
        }

        var result: Result<Void, Error> = .success(())
        for await next in outcome.stream {
            result = next
            break
        }
        sender.cancel()
        outage.cancel()
        await socket.unsubscribe(subscription)

        switch result {
        case .success: continuation.finish()
        case let .failure(error): continuation.finish(throwing: error)
        }
    }

    private func readyToLaunch(_ attachments: [AgentAttachment]) async throws -> [T3Wire.ChatAttachment] {
        guard let waits = serverWaits else {
            try await connect()
            return try await upload(attachments, within: nil)
        }
        do {
            try await within(waits.answer, orElse: .noAnswer) { try await self.connect() }
            let uploaded = try await upload(attachments, within: waits)
            try await within(waits.answer, orElse: .noAnswer) { try await self.connect() }
            return uploaded
        } catch let notStarted as ServerNotStarted {
            throw notStarted
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw refusal(error) as? ServerNotStarted ?? ServerNotStarted(.noAnswer)
        }
    }

    private func refusal(_ error: Error) -> Error {
        guard serverWaits != nil, let error = error as? T3Error else { return error }
        switch error {
        case .rejected, .attachmentNotSupported: return ServerNotStarted(.refused)
        default: return error
        }
    }

    private func upload(_ attachments: [AgentAttachment], within waits: ServerWaits? = nil) async throws -> [T3Wire.ChatAttachment] {
        if attachments.isEmpty { return [] }
        for attachment in attachments {
            guard !attachment.data.isEmpty else {
                throw T3Error.attachmentNotSupported(name: attachment.name, reason: "the file is empty.")
            }
            let mime = attachment.mimeType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !mime.isEmpty, mime.count <= AgentAttachment.maxMimeTypeLength else {
                throw T3Error.attachmentNotSupported(name: attachment.name, reason: "the file type isn't supported.")
            }
            let isImage = T3Wire.imageTypes.contains(mime)
            let limit = isImage ? T3Wire.maxImageBytes : T3Wire.maxFileBytes
            guard attachment.data.count <= limit else {
                throw T3Error.attachmentNotSupported(name: attachment.name, reason: isImage ? "images can be up to 10 MB." : "files can be up to 50 MB.")
            }
        }

        let origin = try await auth.currentOrigin()
        let sending = waits?.sending(bytes: attachments.reduce(0) { $0 + $1.data.count })
        return try await withThrowingTaskGroup(of: (Int, T3Wire.ChatAttachment).self) { group in
            for (index, attachment) in attachments.enumerated() {
                group.addTask { (index, try await self.upload(attachment, to: origin, answeringWithin: waits?.answer, sendingWithin: sending)) }
            }
            var uploaded: [(Int, T3Wire.ChatAttachment)] = []
            for try await result in group { uploaded.append(result) }
            return uploaded.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func upload(_ attachment: AgentAttachment, to origin: URL, answeringWithin answer: TimeInterval?, sendingWithin sending: TimeInterval?) async throws -> T3Wire.ChatAttachment {
        let mime = attachment.mimeType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kind = T3Wire.attachmentKind(for: mime)
        let ticket: T3Wire.UploadTicket = try await within(answer, orElse: .noAnswer) {
            try await self.socket.call(
                T3Wire.Method.createUploadURL,
                T3Wire.CreateUploadURL(type: kind, name: attachment.name, mimeType: mime, sizeBytes: attachment.data.count)
            )
        }
        guard let url = URL(string: ticket.relativeUrl, relativeTo: origin)?.absoluteURL,
              url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port
        else { throw T3Error.attachmentNotSupported(name: attachment.name, reason: "T3 Code named somewhere else to send it.") }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(mime, forHTTPHeaderField: "Content-Type")
        if let sending { request.timeoutInterval = sending }
        let uploads = uploads
        let response: URLResponse
        do {
            (_, response) = try await within(sending, orElse: .tooSlowToSend) { try await uploads.upload(for: request, from: attachment.data) }
        } catch let error as URLError where error.code == .timedOut && sending != nil {
            throw ServerNotStarted(.tooSlowToSend)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw T3Error.attachmentNotSupported(name: attachment.name, reason: "T3 Code wouldn't take the upload.")
        }
        return T3Wire.ChatAttachment(
            type: kind,
            id: ticket.attachmentId,
            name: attachment.name,
            mimeType: mime,
            sizeBytes: attachment.data.count
        )
    }

    // Outside the repo: setting a thread's runtime mode can end its provider session in T3, and the next turn pays to start one.
    private func setRuntimeMode(_ mode: RuntimeMode, on threadID: String) async throws {
        var current = await hub.runtimeMode(of: threadID) ?? catalog.runtimeMode(of: threadID) ?? lock.withLock { knownRuntimeModes[threadID] }
        if current == nil {
            let projection: T3Wire.Projection = try await socket.call(
                T3Wire.Method.getThreadProjection,
                T3Wire.GetThreadProjection(threadId: threadID)
            )
            current = projection.thread.runtimeMode
            if let current { lock.withLock { knownRuntimeModes[threadID] = current } }
        }
        guard current != mode.rawValue else { return }
        let change = T3Wire.SetRuntimeMode(commandId: Self.newID(), threadId: threadID, runtimeMode: mode.rawValue)
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, change)
        lock.withLock { knownRuntimeModes[threadID] = mode.rawValue }
    }

    private func projectID(for prompt: AgentPrompt) async throws -> String {
        if let projectID = prompt.projectID { return projectID }
        if let known = lock.withLock({ scratchProjectID }) { return known }
        let scratch: T3Wire.ScratchProject = try await socket.call(T3Wire.Method.ensureScratch, T3Wire.Empty())
        lock.withLock { scratchProjectID = scratch.projectId }
        return scratch.projectId
    }

    public func environmentID() async -> String? {
        await auth.environmentID
    }

    public func reach() async throws -> String? {
        _ = try await auth.reachableOrigin()
        return await auth.serverVersion
    }

    public func signedInUntil(tryingAgain: Bool) async throws -> Date? {
        if tryingAgain { await auth.forgetFailedSignIn() }
        try await connect()
        return await auth.sessionEndsAt
    }

    private static func newID() -> String { UUID().uuidString.lowercased() }

    private static func title(for prompt: AgentPrompt) -> String {
        if let title = prompt.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        let firstLine = prompt.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New thread" : String(trimmed.prefix(60))
    }
}

private final class TurnProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var tracker: T3TurnTracker
    private var sequence: Int?

    init(_ tracker: T3TurnTracker) {
        self.tracker = tracker
    }

    var lastSequence: Int? { lock.withLock { sequence } }
    var isFinished: Bool { lock.withLock { tracker.isFinished } }

    func noteSequence(_ sequence: Int?) {
        lock.withLock { self.sequence = sequence }
    }

    func apply(_ item: T3Wire.ThreadItem) -> [AgentReplyEvent] {
        lock.withLock {
            switch item {
            case let .snapshot(_, next), let .event(_, next): sequence = next
            case .other: break
            }
            return tracker.apply(item)
        }
    }
}

private func within<Value: Sendable>(
    _ seconds: TimeInterval?,
    orElse late: ServerNotStarted.Reason,
    _ work: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    guard let seconds else { return try await work() }
    let first = FirstToSettle()
    let working = Task { try await work() }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            let limit = Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled, first.claim() else { return }
                working.cancel()
                continuation.resume(throwing: ServerNotStarted(late))
            }
            Task {
                let result = await working.result
                limit.cancel()
                if first.claim() { continuation.resume(with: result) }
            }
        }
    } onCancel: {
        working.cancel()
    }
}

private final class FirstToSettle: @unchecked Sendable {
    private let lock = NSLock()
    private var settled = false

    func claim() -> Bool {
        lock.withLock {
            defer { settled = true }
            return !settled
        }
    }
}

private final class BoundedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Outcome: Sendable {
        var data: Data
        var mimeType: String?
    }

    private let expectedMediaType: String?
    private let maxBytes: Int
    private let lock = NSLock()
    private var buffer = Data()
    private var responseMimeType: String?
    private var rejected = false
    private var continuation: CheckedContinuation<Outcome?, Never>?
    private var session: URLSession?
    private var task: URLSessionDataTask?

    private init(expectedMediaType: String?, maxBytes: Int) {
        self.expectedMediaType = expectedMediaType?.lowercased()
        self.maxBytes = maxBytes
    }

    static func fetch(url: URL, expectedMediaType: String, maxBytes: Int) async -> Data? {
        await fetchResponse(url: url, expectedMediaType: expectedMediaType, maxBytes: maxBytes)?.data
    }

    static func fetchResponse(url: URL, expectedMediaType: String?, maxBytes: Int) async -> Outcome? {
        let download = BoundedDownload(expectedMediaType: expectedMediaType, maxBytes: maxBytes)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                download.start(url: url, continuation: continuation)
            }
        } onCancel: {
            download.abort()
        }
    }

    private func start(url: URL, continuation: CheckedContinuation<Outcome?, Never>) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: url)
        let alreadyRejected = lock.withLock { () -> Bool in
            if rejected { return true }
            self.continuation = continuation
            self.session = session
            self.task = task
            return false
        }
        if alreadyRejected {
            session.invalidateAndCancel()
            continuation.resume(returning: nil)
            return
        }
        task.resume()
    }

    private func abort() {
        let toCancel = lock.withLock { () -> (URLSessionDataTask?, URLSession?, CheckedContinuation<Outcome?, Never>?) in
            rejected = true
            let pair = (task, session, continuation)
            task = nil
            session = nil
            continuation = nil
            return pair
        }
        toCancel.0?.cancel()
        toCancel.1?.invalidateAndCancel()
        toCancel.2?.resume(returning: nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              expectedMediaType == nil || http.mimeType?.lowercased() == expectedMediaType,
              http.expectedContentLength <= Int64(maxBytes)
        else {
            lock.withLock { rejected = true }
            completionHandler(.cancel)
            return
        }
        lock.withLock { responseMimeType = http.mimeType }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let overflow = lock.withLock { () -> Bool in
            if rejected || buffer.count + data.count > maxBytes {
                rejected = true
                return true
            }
            buffer.append(data)
            return false
        }
        if overflow { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let outcome = lock.withLock { () -> (CheckedContinuation<Outcome?, Never>?, Outcome?, URLSession?) in
            let next = continuation
            let finishedSession = self.session
            continuation = nil
            self.task = nil
            self.session = nil
            if error != nil || rejected { return (next, nil, finishedSession) }
            return (next, Outcome(data: buffer, mimeType: responseMimeType), finishedSession)
        }
        outcome.2?.finishTasksAndInvalidate()
        outcome.0?.resume(returning: outcome.1)
    }
}
