import Foundation
import ShadesCore
import ShadesT3

struct ServerOutOfReach: LocalizedError {
    var mayHaveArrived = false
    var errorDescription: String? { CatWords.serverOutOfReach }
}

struct ScreenStaysOnThisMac: LocalizedError {
    var errorDescription: String? { CatWords.screenStaysOnThisMac }
}

final class BothMachines: AgentBackend, ServerBackend, @unchecked Sendable {
    typealias ServerSide = AgentBackend & ServerBackend

    static let longestWaitForTheServersList: TimeInterval = 1.5

    enum ServerUpdate: Sendable, Equatable {
        case threads
        case schedules
    }

    private let mac: AgentBackend
    private let server: ServerSide
    private let sendsScreen: Bool
    private let privacy: ServerPrivacy
    private var _onServerUpdate: (@Sendable (ServerUpdate) -> Void)?
    private var takingScreen: Set<String> = []
    private var listsFromServer = 0
    private var toPlaceHere: ServerList?
    private let lock = NSLock()
    private var onServer: Set<String> = []
    private var everyThreadThere: [AgentThread] = []
    private var isAskingTheServer = false
    private var scheduledTasksThere: [ScheduledTask]?
    private var isAskingTheServerForSchedules = false
    private var pathsHere: [String: String] = [:]
    private var repositoriesThere: [String: String] = [:]
    private var foldersThere: [ProjectFolder] = []

    private struct ServerList {
        let number: Int
        let threads: [AgentThread]
    }

    init(mac: AgentBackend, server: ServerSide, sendsScreen: Bool = false, privacy: ServerPrivacy = ServerPrivacy(nil)) {
        self.mac = mac
        self.server = server
        self.sendsScreen = sendsScreen
        self.privacy = privacy
    }

    var onServerUpdate: (@Sendable (ServerUpdate) -> Void)? {
        get { lock.withLock { _onServerUpdate } }
        set { lock.withLock { _onServerUpdate = newValue } }
    }

    private func mayGo(to threadID: String, text: String, attachments: [AgentAttachment]) -> Bool {
        if attachments.isEmpty, Prompts.withoutScreenBlocks(text) == text { return true }
        return sendsScreen && lock.withLock { takingScreen.contains(threadID) }
    }

    private func isOnServer(_ threadID: String) -> Bool {
        lock.withLock { onServer.contains(threadID) }
    }

    private func home(of threadID: String) -> AgentBackend {
        isOnServer(threadID) ? server : mac
    }

    private func asOnThisMac(_ threads: [AgentThread], asksTheServer: Bool = true, from list: Int? = nil) async -> [AgentThread] {
        var folders: [String: String] = [:]
        for path in Set(threads.compactMap(\.projectPath)) { folders[path] = await pathHere(forServerPath: path, asksTheServer: asksTheServer) }
        let places = threads.map { thread in
            ServerPrivacy.Place(
                project: thread.project,
                folders: thread.folders.isEmpty ? [thread.projectPath].compactMap { $0 } : thread.folders,
                onThisMac: thread.projectPath.flatMap { folders[$0] }
            )
        }
        let answers = await privacy.answers(for: Set(places + places.map(Self.wholeProject(of:))), waits: asksTheServer)
        let here = zip(threads, places).map { thread, place in
            var thread = thread
            let folderHere = place.onThisMac
            thread.machine = .server
            thread.mayBeSentScreen = sendsScreen && folderHere != nil
            if let folderHere { thread.projectPath = folderHere }
            thread.folders = folderHere.map { [$0] } ?? []
            thread.remoteFolders = place.folders
            thread.isPrivateOnServer = answers[place] ?? nil
            thread.project?.isPrivate = answers[Self.wholeProject(of: place)] ?? nil
            return thread
        }
        lock.withLock {
            onServer.formUnion(here.map(\.id))
            if let list, list != listsFromServer { return }
            for thread in here {
                if thread.takesScreen { takingScreen.insert(thread.id) } else { takingScreen.remove(thread.id) }
            }
        }
        return here
    }

    private static func wholeProject(of place: ServerPrivacy.Place) -> ServerPrivacy.Place {
        var whole = place
        if let project = place.project { whole.folders = [project.path] }
        return whole
    }

    var serverFolders: [ProjectFolder] {
        lock.withLock { foldersThere }
    }

    private func readFoldersThere(for list: Int) async {
        let folders = await server.projectFolders()
        let places = folders.map { ServerPrivacy.Place(project: $0, folders: [$0.path], onThisMac: nil) }
        let answers = await privacy.answers(for: Set(places), waits: true)
        let answered = zip(folders, places).map { folder, place in
            var folder = folder
            folder.isPrivate = answers[place] ?? nil
            return folder
        }
        lock.withLock {
            if list == listsFromServer { foldersThere = answered }
        }
    }

    private func place(_ fromServer: [AgentThread]) async -> ServerList {
        let number = lock.withLock { () -> Int in
            listsFromServer += 1
            toPlaceHere = nil
            return listsFromServer
        }
        await readFoldersThere(for: number)
        let here = await asOnThisMac(fromServer, from: number)
        keepToPlace(ServerList(number: number, threads: fromServer))
        return ServerList(number: number, threads: here)
    }

    private func placeWhatThisMacCouldnt() async -> ServerList? {
        guard let list = lock.withLock({ toPlaceHere }) else { return nil }
        let here = await asOnThisMac(list.threads, asksTheServer: false, from: list.number)
        keepToPlace(list)
        return ServerList(number: list.number, threads: here)
    }

    private func keepToPlace(_ list: ServerList) {
        lock.withLock {
            guard list.number == listsFromServer else { return }
            let waitsForThisMac = list.threads.contains { $0.projectPath.map { pathsHere[$0] == nil && repositoriesThere[$0] != nil } == true }
            toPlaceHere = waitsForThisMac ? list : nil
        }
    }

    private func pathHere(forServerPath path: String, asksTheServer: Bool = true) async -> String? {
        if let known = lock.withLock({ pathsHere[path] }) { return known }
        if asksTheServer {
            let repository = await server.repository(atPath: path)
            lock.withLock { repositoriesThere[path] = repository }
        }
        guard let repository = lock.withLock({ repositoriesThere[path] }), let here = await mac.projectPath(forRepository: repository) else { return nil }
        lock.withLock { pathsHere[path] = here }
        return here
    }

    private func onTheServer<Value>(_ threadID: String, _ work: (AgentBackend) async throws -> Value) async throws -> Value {
        guard isOnServer(threadID) else { return try await work(mac) }
        do {
            return try await work(server)
        } catch {
            throw Self.said(error)
        }
    }

    private static func said(_ error: Error) -> Error {
        switch error {
        case T3Error.connectionLost, T3Error.timedOut:
            return ServerOutOfReach(mayHaveArrived: true)
        case is URLError, T3Error.notRunning, T3Error.unauthorized, T3Error.wrongServer,
             T3Error.serverOutOfReachBySSH, T3Error.serverSignInFailed, T3Error.serverAddressNotSecure, T3Error.serverSignInHostRefused:
            return ServerOutOfReach()
        default:
            return error
        }
    }

    private func toTheServer(
        _ threadID: String,
        text: String,
        attachments: [AgentAttachment],
        _ send: (AgentBackend) -> AsyncThrowingStream<AgentReplyEvent, Error>
    ) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        guard isOnServer(threadID) else { return send(mac) }
        guard mayGo(to: threadID, text: text, attachments: attachments) else {
            return AsyncThrowingStream { $0.finish(throwing: ScreenStaysOnThisMac()) }
        }
        let sent = send(server)
        return AsyncThrowingStream { continuation in
            let passing = Task {
                do {
                    for try await event in sent { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.said(error))
                }
            }
            continuation.onTermination = { _ in passing.cancel() }
        }
    }

    func connect() async throws { try await mac.connect() }

    func connect(for threadID: String) async throws {
        try await onTheServer(threadID) { try await $0.connect() }
    }

    func rememberOnServer(_ threadIDs: Set<String>) {
        lock.withLock { onServer.formUnion(threadIDs) }
    }

    var hasServerScheduledTasks: Bool {
        lock.withLock { scheduledTasksThere != nil }
    }

    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { mac.start(prompt) }

    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let started = server.start(prompt)
        return AsyncThrowingStream { continuation in
            let passing = Task { [weak self] in
                do {
                    for try await event in started {
                        if case .started(let threadID) = event { self?.lock.withLock { _ = self?.onServer.insert(threadID) } }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in passing.cancel() }
        }
    }

    func signedInUntil(tryingAgain: Bool) async throws -> Date? { try await server.signedInUntil(tryingAgain: tryingAgain) }

    func projectID(forRepository repository: String) async throws -> String? { try await server.projectID(forRepository: repository) }

    func projectFolders() async -> [ProjectFolder] { await server.projectFolders() }

    func folder(forRepository repository: String) async throws -> String? { try await server.folder(forRepository: repository) }

    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        toTheServer(threadID, text: prompt.text, attachments: prompt.attachments) { $0.followUp(threadID: threadID, prompt) }
    }

    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        toTheServer(threadID, text: text, attachments: attachments) { $0.forward(threadID: threadID, text: text, attachments: attachments, behavior: behavior) }
    }

    func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken {
        guard !isOnServer(answer.threadID) || mayGo(to: answer.threadID, text: answer.text, attachments: []) else { throw ScreenStaysOnThisMac() }
        return try await onTheServer(answer.threadID) { try await $0.answer(answer, after: refused, behavior: behavior, whileShown: isShown) }
    }

    func deliver(threadID: String, text: String) async throws {
        guard !isOnServer(threadID) || mayGo(to: threadID, text: text, attachments: []) else { throw ScreenStaysOnThisMac() }
        try await onTheServer(threadID) { try await $0.deliver(threadID: threadID, text: text) }
    }

    func stopRun(threadID: String, runID: String) async throws -> Bool {
        try await onTheServer(threadID) { try await $0.stopRun(threadID: threadID, runID: runID) }
    }

    func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool {
        guard !isOnServer(threadID) || mayGo(to: threadID, text: text, attachments: []) else { throw ScreenStaysOnThisMac() }
        return try await onTheServer(threadID) { try await $0.continueRun(threadID: threadID, after: run, text: text) }
    }

    func carryOn(threadID: String, after run: String, text: String, on model: ModelChoice?) async throws -> Bool {
        guard !isOnServer(threadID) || mayGo(to: threadID, text: text, attachments: []) else { throw ScreenStaysOnThisMac() }
        return try await onTheServer(threadID) { try await $0.carryOn(threadID: threadID, after: run, text: text, on: model) }
    }

    func switchModel(of threadID: String, to usual: UsualModel, whileStillAt expected: ExpectedRun) async throws -> Bool {
        try await onTheServer(threadID) { try await $0.switchModel(of: threadID, to: usual, whileStillAt: expected) }
    }

    func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool {
        try await onTheServer(threadID) { try await $0.setMode(mode, of: threadID, from: expected) }
    }

    func watchThreads() -> AsyncStream<[AgentThread]> {
        let fromMac = mac.watchThreads()
        let fromServer = server.watchThreads()
        return AsyncStream { continuation in
            let lists = Lists()
            let here = Task { [weak self] in
                for await threads in fromMac {
                    let placed = await self?.placeWhatThisMacCouldnt()
                    continuation.yield(lists.both(mac: threads, server: placed?.threads, number: placed?.number))
                }
            }
            let there = Task { [weak self] in
                for await threads in fromServer {
                    guard let placed = await self?.place(threads) else { return }
                    continuation.yield(lists.both(server: placed.threads, number: placed.number))
                }
            }
            continuation.onTermination = { _ in
                here.cancel()
                there.cancel()
            }
        }
    }

    func allThreads() async -> [AgentThread]? {
        askTheServerForEveryThread()
        guard let here = await mac.allThreads() else { return nil }
        return here + lock.withLock { everyThreadThere }
    }

    func listedThreads(for threadID: String) async -> [AgentThread]? {
        await home(of: threadID).allThreads()
    }

    private func askTheServerForEveryThread() {
        let isFirst = lock.withLock { () -> Bool in
            defer { isAskingTheServer = true }
            return !isAskingTheServer
        }
        guard isFirst else { return }
        Task { [weak self, server] in
            let asked = await server.allThreads()
            guard let self else { return }
            let here = await asked.asyncMap { await self.asOnThisMac($0) }
            let changed = self.lock.withLock { () -> Bool in
                defer { self.isAskingTheServer = false }
                guard let here else { return false }
                let changed = here != self.everyThreadThere
                if changed { self.everyThreadThere = here }
                return changed
            }
            if changed {
                let notify = self.lock.withLock { self._onServerUpdate }
                notify?(.threads)
            }
        }
    }

    func threads(matching words: String) async -> [String]? {
        let server = server
        let here = await mac.threads(matching: words)
        let there = await firstOf(seconds: Self.longestWaitForTheServersList) { await server.threads(matching: words) } ?? nil
        guard here != nil || there != nil else { return nil }
        return (here ?? []) + (there ?? [])
    }

    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {
        try await onTheServer(request.threadID) { try await $0.respond(to: request, with: decision) }
    }

    func turnDown(_ request: ApprovalRequest) async throws {
        try await onTheServer(request.threadID) { try await $0.turnDown(request) }
    }

    func answer(_ question: AgentQuestion, with answers: [[String]]) async throws {
        try await onTheServer(question.threadID) { try await $0.answer(question, with: answers) }
    }

    func open(threadID: String) async throws {
        try await onTheServer(threadID) { try await $0.open(threadID: threadID) }
    }

    func archive(threadID: String) async throws {
        try await onTheServer(threadID) { try await $0.archive(threadID: threadID) }
    }

    func settle(threadID: String) async throws {
        try await onTheServer(threadID) { try await $0.settle(threadID: threadID) }
    }

    func report(threadID: String, run: String?) async throws -> String? {
        try await onTheServer(threadID) { try await $0.report(threadID: threadID, run: run) }
    }

    func endedRuns(of thread: AgentThread) async throws -> [EndedRun] {
        try await onTheServer(thread.id) { try await $0.endedRuns(of: thread) }
    }

    func exchanges(threadID: String) async -> [Exchange]? { await home(of: threadID).exchanges(threadID: threadID) }

    func transcript(threadID: String) async -> ThreadTranscript? { await home(of: threadID).transcript(threadID: threadID) }

    func latestTranscript(threadID: String) async -> ThreadTranscript? { await home(of: threadID).latestTranscript(threadID: threadID) }

    func origin(of threadID: String) async -> ThreadOrigin? {
        guard isOnServer(threadID) else { return await mac.origin(of: threadID) }
        guard var origin = await server.origin(of: threadID) else { return nil }
        var here: String?
        if let path = origin.projectPath { here = await pathHere(forServerPath: path) }
        let place = ServerPrivacy.Place(project: origin.project, folders: origin.folders, onThisMac: here)
        origin.isPrivateOnServer = await privacy.answers(for: [place], waits: true)[place] ?? nil
        origin.machine = .server
        origin.folders = here.map { [$0] } ?? []
        guard let here else {
            origin.startedBy = .unknown
            return origin
        }
        origin.projectPath = here
        return origin
    }

    func picture(threadID: String, path: String) async -> Data? { await home(of: threadID).picture(threadID: threadID, path: path) }

    func picture(threadID: String, attachmentID: String) async -> Data? {
        await home(of: threadID).picture(threadID: threadID, attachmentID: attachmentID)
    }

    func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment? {
        await home(of: threadID).attachment(threadID: threadID, id: id, maxBytes: maxBytes)
    }

    func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData? {
        await home(of: threadID).workspaceFile(threadID: threadID, path: path)
    }

    func picture(attachmentID: String) async -> Data? { await mac.picture(attachmentID: attachmentID) }

    func environmentID() async -> String? { await mac.environmentID() }

    func environmentID(for machine: Machine) async -> String? {
        switch machine {
        case .mac: return await mac.environmentID()
        case .server: return await server.environmentID()
        }
    }

    func projectID(atPath path: String) async -> String? { await mac.projectID(atPath: path) }

    func repository(atPath path: String) async -> String? { await mac.repository(atPath: path) }

    func projectPath(forRepository repository: String) async -> String? { await mac.projectPath(forRepository: repository) }

    func addProject(atPath path: String, title: String) async throws -> String { try await mac.addProject(atPath: path, title: title) }

    func scheduledTasks() async -> [ScheduledTask]? {
        askTheServerForScheduledTasks()
        let here = await mac.scheduledTasks()
        let cached = lock.withLock { scheduledTasksThere }
        let there: [ScheduledTask]?
        if let cached {
            var placed: [ScheduledTask] = []
            placed.reserveCapacity(cached.count)
            for var task in cached {
                if let path = task.projectPath, let folderHere = await pathHere(forServerPath: path, asksTheServer: false) {
                    task.projectPath = folderHere
                }
                placed.append(task)
            }
            there = placed
        } else {
            there = nil
        }
        guard here != nil || there != nil else { return nil }
        return (here ?? []) + (there ?? [])
    }

    func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask {
        guard machine == .server else {
            return try await mac.setScheduledTaskEnabled(id: id, enabled: enabled, on: .mac)
        }
        do {
            let updated = try await server.setScheduledTaskEnabled(id: id, enabled: enabled, on: .server)
            return await recordServerScheduledTask(updated)
        } catch {
            throw Self.said(error)
        }
    }

    func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask {
        guard machine == .server else {
            return try await mac.runScheduledTaskNow(id: id, on: .mac)
        }
        do {
            let updated = try await server.runScheduledTaskNow(id: id, on: .server)
            return await recordServerScheduledTask(updated)
        } catch {
            throw Self.said(error)
        }
    }

    private func recordServerScheduledTask(_ raw: ScheduledTask) async -> ScheduledTask {
        var task = raw
        task.machine = .server
        if let threadID = task.threadID {
            lock.withLock { _ = onServer.insert(threadID) }
        }
        if let path = task.projectPath, let folderHere = await pathHere(forServerPath: path) {
            task.projectPath = folderHere
        }
        lock.withLock {
            if var list = scheduledTasksThere {
                if let index = list.firstIndex(where: { $0.id == task.id }) {
                    list[index] = task
                } else {
                    list.append(task)
                }
                scheduledTasksThere = list
            }
        }
        return task
    }

    private func askTheServerForScheduledTasks() {
        let isFirst = lock.withLock { () -> Bool in
            defer { isAskingTheServerForSchedules = true }
            return !isAskingTheServerForSchedules
        }
        guard isFirst else { return }
        Task { [weak self, server] in
            let asked = await server.scheduledTasks()
            guard let self else { return }
            let placed: [ScheduledTask]?
            if let asked {
                var items: [ScheduledTask] = []
                items.reserveCapacity(asked.count)
                for var task in asked {
                    task.machine = .server
                    if let path = task.projectPath, let folderHere = await self.pathHere(forServerPath: path) {
                        task.projectPath = folderHere
                    }
                    items.append(task)
                }
                placed = items
            } else {
                placed = nil
            }
            let changed = self.lock.withLock { () -> Bool in
                defer { self.isAskingTheServerForSchedules = false }
                guard let placed else { return false }
                let changed = placed != self.scheduledTasksThere
                self.scheduledTasksThere = placed
                self.onServer.formUnion(placed.compactMap(\.threadID))
                return changed
            }
            if changed {
                let notify = self.lock.withLock { self._onServerUpdate }
                notify?(.schedules)
            }
        }
    }
}

private final class Lists: @unchecked Sendable {
    private let lock = NSLock()
    private var mac: [AgentThread] = []
    private var server: [AgentThread] = []
    private var number = 0

    func both(mac: [AgentThread]? = nil, server: [AgentThread]? = nil, number: Int? = nil) -> [AgentThread] {
        lock.withLock {
            if let mac { self.mac = mac }
            if let server, let number, number >= self.number { (self.server, self.number) = (server, number) }
            return self.mac + self.server
        }
    }
}

private extension Optional {
    func asyncMap<Mapped>(_ transform: (Wrapped) async -> Mapped) async -> Mapped? {
        guard let self else { return nil }
        return await transform(self)
    }
}
