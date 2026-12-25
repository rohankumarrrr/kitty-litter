import AppKit
import CZlib
import Foundation
import Network
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

private final class BenchTimer: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "shades.bench.timer", attributes: .concurrent)

    static func wait(milliseconds: Int) async {
        guard milliseconds > 0 else { return }
        await withCheckedContinuation { continuation in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(milliseconds))
            timer.setEventHandler {
                timer.cancel()
                continuation.resume()
            }
            timer.resume()
        }
    }
}

private final class Wave4BenchBackend: AgentBackend, ServerBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _listed: [AgentThread] = []
    private var _said: [String: [Exchange]] = [:]
    private var _projects: [String: String] = [:]
    private var _repositories: [String: String] = [:]
    private var _serverProjects: [String: String] = [:]
    private var _serverFolders: [String: String] = [:]
    private var _watcher: AsyncStream<[AgentThread]>.Continuation?
    private var _nextThread = 0
    private var _nextExchange = 0

    var dispatchDelayMs = 12
    var transcriptDelayMs = 15
    var allThreadsDelayMs = 25
    var projectLookupDelayMs = 12
    var serverLookupDelayMs = 35
    var finalReportDelayMs = 45
    var routerDelayMs = 20

    private var _transcriptReads = 0
    private var _allThreadsCalls = 0
    private var _projectLookups = 0
    private var _serverLookups = 0
    private var _finalReportCalls = 0
    private var _dispatchCalls = 0

    var transcriptReads: Int { lock.withLock { _transcriptReads } }
    var allThreadsCalls: Int { lock.withLock { _allThreadsCalls } }
    var projectLookups: Int { lock.withLock { _projectLookups } }
    var serverLookups: Int { lock.withLock { _serverLookups } }
    var finalReportCalls: Int { lock.withLock { _finalReportCalls } }
    var dispatchCalls: Int { lock.withLock { _dispatchCalls } }

    func resetCounters() {
        lock.withLock {
            _transcriptReads = 0
            _allThreadsCalls = 0
            _projectLookups = 0
            _serverLookups = 0
            _finalReportCalls = 0
            _dispatchCalls = 0
        }
    }

    func configure(
        listed: [AgentThread],
        said: [String: [Exchange]],
        projects: [String: String],
        repositories: [String: String] = [:],
        serverProjects: [String: String] = [:],
        serverFolders: [String: String] = [:]
    ) {
        lock.withLock {
            _listed = listed
            _said = said
            _projects = projects
            _repositories = repositories
            _serverProjects = serverProjects
            _serverFolders = serverFolders
        }
    }

    func pushListed() {
        let snapshot = lock.withLock { (_watcher, _listed) }
        snapshot.0?.yield(snapshot.1)
    }

    func connect() async throws {}

    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let isRouter = prompt.projectID == "project-router"
        let delay = isRouter ? routerDelayMs : dispatchDelayMs
        return AsyncThrowingStream { continuation in
            Task {
                await BenchTimer.wait(milliseconds: delay)
                let (threadID, listedSnapshot) = self.lock.withLock { () -> (String, [AgentThread]) in
                    self._dispatchCalls += 1
                    self._nextThread += 1
                    self._nextExchange += 1
                    let id = isRouter ? "router-\(self._nextThread)" : "t3-new-\(self._nextThread)"
                    let now = Date()
                    let path = self._projects.first(where: { $0.value == prompt.projectID })?.key
                    let askText = Prompts.question(in: prompt.text) ?? Prompts.dispatched(in: prompt.text) ?? Prompts.ownWords(in: prompt.text) ?? prompt.text
                    let exchange = Exchange(
                        id: "t3-official-\(self._nextExchange)",
                        asker: .you,
                        askedAt: now,
                        ask: askText,
                        reply: isRouter ? "Quick answer from Shades." : nil,
                        repliedAt: isRouter ? now : nil
                    )
                    self._said[id] = [exchange]
                    let thread = AgentThread(
                        id: id,
                        title: prompt.title ?? String(askText.prefix(60)),
                        projectTitle: isRouter ? "Shades router" : "Steve",
                        status: isRouter ? .completed : .running,
                        model: prompt.model.model,
                        updatedAt: now,
                        runtimeMode: prompt.runtimeMode,
                        projectPath: path,
                        lastRunID: "run-\(self._nextExchange)",
                        activeRunID: isRouter ? nil : "run-\(self._nextExchange)"
                    )
                    self._listed.insert(thread, at: 0)
                    return (id, self._listed)
                }
                let watcher = self.lock.withLock { self._watcher }
                continuation.yield(.started(threadID: threadID))
                watcher?.yield(listedSnapshot)
                if isRouter {
                    continuation.yield(.finished(fullText: "Quick answer from Shades."))
                }
                continuation.finish()
            }
        }
    }

    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let delay = dispatchDelayMs
        return AsyncThrowingStream { continuation in
            Task {
                await BenchTimer.wait(milliseconds: delay)
                let (threadID, listedSnapshot) = self.lock.withLock { () -> (String, [AgentThread]) in
                    self._dispatchCalls += 1
                    self._nextThread += 1
                    self._nextExchange += 1
                    let id = "t3-srv-\(self._nextThread)"
                    let now = Date()
                    let repo = self._serverProjects.first(where: { $0.value == prompt.projectID })?.key
                    let localPath = repo.flatMap { r in self._repositories.first(where: { $0.value == r })?.key }
                    let exchange = Exchange(
                        id: "t3-official-\(self._nextExchange)",
                        asker: .you,
                        askedAt: now,
                        ask: prompt.words
                    )
                    self._said[id] = [exchange]
                    var thread = AgentThread(
                        id: id,
                        title: String(prompt.words.prefix(60)),
                        projectTitle: "Steve",
                        status: .running,
                        model: prompt.model.model,
                        updatedAt: now,
                        runtimeMode: prompt.runtimeMode,
                        projectPath: localPath,
                        lastRunID: "run-\(self._nextExchange)",
                        activeRunID: "run-\(self._nextExchange)"
                    )
                    thread.machine = .server
                    self._listed.insert(thread, at: 0)
                    return (id, self._listed)
                }
                let watcher = self.lock.withLock { self._watcher }
                continuation.yield(.started(threadID: threadID))
                watcher?.yield(listedSnapshot)
                continuation.finish()
            }
        }
    }

    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let delay = routerDelayMs
        return AsyncThrowingStream { continuation in
            Task {
                await BenchTimer.wait(milliseconds: delay)
                let listedSnapshot = self.lock.withLock { () -> [AgentThread] in
                    self._dispatchCalls += 1
                    self._nextExchange += 1
                    let now = Date()
                    let askText = Prompts.question(in: prompt.text) ?? prompt.text
                    self._said[threadID, default: []].append(Exchange(
                        id: "t3-official-\(self._nextExchange)",
                        asker: .you,
                        askedAt: now,
                        ask: askText,
                        reply: "Quick follow-up answer.",
                        repliedAt: now
                    ))
                    if let idx = self._listed.firstIndex(where: { $0.id == threadID }) {
                        self._listed[idx].updatedAt = now
                        self._listed[idx].lastRunID = "run-\(self._nextExchange)"
                    }
                    return self._listed
                }
                let watcher = self.lock.withLock { self._watcher }
                continuation.yield(.started(threadID: threadID))
                watcher?.yield(listedSnapshot)
                continuation.yield(.finished(fullText: "Quick follow-up answer."))
                continuation.finish()
            }
        }
    }

    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let delay = dispatchDelayMs
        return AsyncThrowingStream { continuation in
            Task {
                await BenchTimer.wait(milliseconds: delay)
                let listedSnapshot = self.lock.withLock { () -> [AgentThread] in
                    self._dispatchCalls += 1
                    self._nextExchange += 1
                    let now = Date()
                    let cleanText = Prompts.dispatched(in: text) ?? Prompts.ownWords(in: text) ?? text
                    let exchange = Exchange(
                        id: "t3-official-\(self._nextExchange)",
                        asker: .you,
                        askedAt: now,
                        ask: cleanText
                    )
                    self._said[threadID, default: []].append(exchange)
                    if let idx = self._listed.firstIndex(where: { $0.id == threadID }) {
                        self._listed[idx].updatedAt = now
                        self._listed[idx].status = .running
                        self._listed[idx].lastRunID = "run-\(self._nextExchange)"
                        self._listed[idx].activeRunID = "run-\(self._nextExchange)"
                    }
                    return self._listed
                }
                let watcher = self.lock.withLock { self._watcher }
                continuation.yield(.started(threadID: threadID))
                watcher?.yield(listedSnapshot)
                continuation.finish()
            }
        }
    }

    func watchThreads() -> AsyncStream<[AgentThread]> {
        AsyncStream { continuation in
            let initial = lock.withLock { () -> [AgentThread] in
                _watcher = continuation
                return _listed
            }
            continuation.yield(initial)
        }
    }

    func allThreads() async -> [AgentThread]? {
        await BenchTimer.wait(milliseconds: allThreadsDelayMs)
        return lock.withLock {
            _allThreadsCalls += 1
            return _listed
        }
    }

    func exchanges(threadID: String) async -> [Exchange]? {
        await BenchTimer.wait(milliseconds: transcriptDelayMs)
        return lock.withLock {
            _transcriptReads += 1
            return _said[threadID] ?? []
        }
    }

    func transcript(threadID: String) async -> ThreadTranscript? {
        await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0, runs: []) }
    }

    func report(threadID: String, run: String?) async throws -> String? {
        await BenchTimer.wait(milliseconds: finalReportDelayMs)
        return lock.withLock {
            _finalReportCalls += 1
            return _said[threadID]?.last?.reply
        }
    }

    func projectID(atPath path: String) async -> String? {
        await BenchTimer.wait(milliseconds: projectLookupDelayMs)
        return lock.withLock {
            _projectLookups += 1
            return _projects[path]
        }
    }

    func repository(atPath path: String) async -> String? {
        await BenchTimer.wait(milliseconds: projectLookupDelayMs)
        return lock.withLock {
            _projectLookups += 1
            return _repositories[path]
        }
    }

    func projectID(forRepository repository: String) async throws -> String? {
        await BenchTimer.wait(milliseconds: serverLookupDelayMs)
        return lock.withLock {
            _serverLookups += 1
            return _serverProjects[repository]
        }
    }

    func projectFolders() async -> [ProjectFolder] { [] }

    func folder(forRepository repository: String) async throws -> String? {
        await BenchTimer.wait(milliseconds: serverLookupDelayMs)
        return lock.withLock {
            _serverLookups += 1
            return _serverFolders[repository]
        }
    }

    func signedInUntil(tryingAgain: Bool) async throws -> Date? { Date().addingTimeInterval(3600) }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {}
    func archive(threadID: String) async throws {}
    func settle(threadID: String) async throws {}
    func open(threadID: String) async throws {}
}

private final class GzipSSEClient: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "shades.bench.sse")
    private let lock = NSLock()
    private var headerDone = false
    private var rawBuffer = Data()
    private var chunkBuffer = Data()
    private var inflater = z_stream()
    private var inflaterReady = false
    private var textBuffer = ""
    private var events: [(json: [String: Any], raw: String, atNs: UInt64)] = []
    private var pings: [UInt64] = []
    private var onUpdate: (() -> Void)?

    init(port: UInt16, path: String, key: String) async throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: tcp))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    self.connection.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    self.connection.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
        let status = inflateInit2_(&inflater, 15 + 32, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        inflaterReady = status == Z_OK
        let req = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(key)\r\nAccept-Encoding: gzip\r\nConnection: keep-alive\r\n\r\n"
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(req.utf8), completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
        receiveLoop()
    }

    func close() {
        connection.cancel()
        lock.withLock {
            if inflaterReady {
                inflateEnd(&inflater)
                inflaterReady = false
            }
        }
    }

    func latestEventCount() -> Int {
        lock.withLock { events.count }
    }

    func waitForDeliveredMessage(containing needle: String, requiringPingFlush: Bool) async -> UInt64? {
        var matchedEventAt: UInt64?
        let ok = await until(seconds: 12) {
            self.lock.withLock {
                if matchedEventAt == nil {
                    for event in self.events.reversed() {
                        if let rows = event.json["rows"] as? [[String: Any]] {
                            let delivered = rows.contains { row in
                                let text = (row["text"] as? String) ?? ""
                                let id = (row["id"] as? String) ?? ""
                                let sending = (row["sending"] as? Bool) ?? false
                                return text.contains(needle) && !sending && !id.hasPrefix("sent-")
                            }
                            if delivered {
                                matchedEventAt = event.atNs
                                break
                            }
                        }
                    }
                }
                guard let eventAt = matchedEventAt else { return false }
                if !requiringPingFlush { return true }
                return self.pings.contains { $0 >= eventAt }
            }
        }
        guard ok else { return nil }
        return lock.withLock {
            guard let eventAt = matchedEventAt else { return nil }
            if !requiringPingFlush { return eventAt }
            return pings.first { $0 >= eventAt } ?? eventAt
        }
    }

    func waitForRouterDelivered(containing needle: String, requiringPingFlush: Bool) async -> UInt64? {
        var matchedEventAt: UInt64?
        let ok = await until(seconds: 12) {
            self.lock.withLock {
                if matchedEventAt == nil {
                    for event in self.events.reversed() {
                        if let rows = event.json["rows"] as? [[String: Any]] {
                            let delivered = rows.contains { row in
                                let text = (row["text"] as? String) ?? ""
                                let sending = (row["sending"] as? Bool) ?? false
                                return text.contains(needle) && !sending
                            }
                            if delivered {
                                matchedEventAt = event.atNs
                                break
                            }
                        }
                    }
                }
                guard let eventAt = matchedEventAt else { return false }
                if !requiringPingFlush { return true }
                return self.pings.contains { $0 >= eventAt }
            }
        }
        guard ok else { return nil }
        return lock.withLock {
            guard let eventAt = matchedEventAt else { return nil }
            if !requiringPingFlush { return eventAt }
            return pings.first { $0 >= eventAt } ?? eventAt
        }
    }

    func waitForInitialEvent() async -> Bool {
        await until(seconds: 5) {
            self.lock.withLock { !self.events.isEmpty }
        }
    }

    func waitForNextPing(after ns: UInt64) async -> UInt64? {
        let ok = await until(seconds: 5) {
            self.lock.withLock { self.pings.contains { $0 >= ns } }
        }
        guard ok else { return nil }
        return lock.withLock { pings.first { $0 >= ns } }
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.consume(data, atNs: DispatchTime.now().uptimeNanoseconds)
            }
            if !isComplete, error == nil {
                self.receiveLoop()
            }
        }
    }

    private func consume(_ data: Data, atNs: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        rawBuffer.append(data)
        if !headerDone {
            guard let end = rawBuffer.range(of: Data("\r\n\r\n".utf8)) else { return }
            headerDone = true
            let remainder = Data(rawBuffer[end.upperBound...])
            rawBuffer = Data()
            chunkBuffer.append(remainder)
        } else {
            chunkBuffer.append(data)
            rawBuffer = Data()
        }
        decodeChunks(atNs: atNs)
    }

    private func decodeChunks(atNs: UInt64) {
        while true {
            guard let lineEnd = chunkBuffer.range(of: Data("\r\n".utf8)) else { return }
            let sizeLine = String(decoding: chunkBuffer[..<lineEnd.lowerBound], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            guard let size = Int(sizeLine, radix: 16) else { return }
            let bodyStart = lineEnd.upperBound
            let bodyEnd = bodyStart + size
            guard chunkBuffer.count >= bodyEnd + 2 else { return }
            let compressed = Data(chunkBuffer[bodyStart..<bodyEnd])
            chunkBuffer.removeSubrange(chunkBuffer.startIndex..<(bodyEnd + 2))
            if size == 0 { return }
            let plain = inflateChunk(compressed)
            guard !plain.isEmpty else { continue }
            textBuffer += String(decoding: plain, as: UTF8.self)
            parseFrames(atNs: atNs)
        }
    }

    private func inflateChunk(_ input: Data) -> Data {
        guard inflaterReady, !input.isEmpty else { return Data() }
        var output = Data()
        let outSize = 16_384
        var outBuf = [UInt8](repeating: 0, count: outSize)
        input.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            inflater.next_in = UnsafeMutablePointer<UInt8>(mutating: base.assumingMemoryBound(to: UInt8.self))
            inflater.avail_in = uInt(input.count)
            while true {
                let status: Int32 = outBuf.withUnsafeMutableBufferPointer { dst in
                    inflater.next_out = dst.baseAddress
                    inflater.avail_out = uInt(outSize)
                    return inflate(&inflater, Z_SYNC_FLUSH)
                }
                let produced = outSize - Int(inflater.avail_out)
                if produced > 0 { output.append(contentsOf: outBuf[0..<produced]) }
                if status == Z_STREAM_END || status == Z_BUF_ERROR || inflater.avail_out > 0 { break }
                if status != Z_OK { break }
            }
        }
        return output
    }

    private func parseFrames(atNs: UInt64) {
        while let sep = textBuffer.range(of: "\n\n") {
            let block = String(textBuffer[..<sep.lowerBound])
            textBuffer.removeSubrange(textBuffer.startIndex..<sep.upperBound)
            for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
                if line == ": ping" {
                    pings.append(atNs)
                } else if line.hasPrefix("data: ") {
                    let payload = String(line.dropFirst(6))
                    if let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] {
                        events.append((json: obj, raw: payload, atNs: atNs))
                    }
                }
            }
        }
    }
}

@MainActor
final class Wave4SendDeliveryBenchTests: XCTestCase {
    private let rounds = 5

    private func summarize(_ name: String, samples: [Double], extra: String = "") {
        let sorted = samples.sorted()
        let med = sorted[sorted.count / 2]
        let minVal = sorted.first ?? 0
        let maxVal = sorted.last ?? 0
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let suffix = extra.isEmpty ? "" : " " + extra
        print(String(format: "BENCH %@ median=%.2fms p95=%.2fms min=%.2fms max=%.2fms n=%d%@", name, med, p95, minVal, maxVal, sorted.count, suffix))
        XCTAssertGreaterThan(sorted.count, 0)
    }

    private func settle(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    private struct Harness {
        let controller: AppController
        let backend: Wave4BenchBackend
        let stage: FakeStage
        let window: ChannelsPanel
        let view: ChannelsView
        let kittens: [Kitten]
        let targetThreadID: String
        let inboxFile: URL
        let inboxWriteCount: () -> Int
        let resetInboxWrites: () -> Void
    }

    private func makeHarness(serverBackedKitten: Bool = false) async throws -> Harness {
        let now = Date()
        var kittens = Demo.kittens
        if serverBackedKitten {
            kittens[0].runsOn = .server
            kittens[0].project = "/projects/steve-app"
        }
        var threads = DemoBusy.threads
        let extraCount = max(0, 1000 - threads.count)
        for index in 0..<extraCount {
            let kitten = kittens[index % kittens.count]
            threads.append(AgentThread(
                id: "w4-extra-\(index)",
                title: "Extra work \(index)",
                projectTitle: kitten.name,
                status: .completed,
                model: "claude-opus-5-5",
                updatedAt: now.addingTimeInterval(-Double(index + 60) * 60),
                isSettled: true,
                projectPath: kitten.folder
            ))
        }
        var transcripts = DemoBusy.transcripts
        let targetThreadID = DemoBusy.longThread
        var projects: [String: String] = ["/shades/router": "project-router"]
        var repositories: [String: String] = [:]
        var serverProjects: [String: String] = [:]
        var serverFolders: [String: String] = [:]
        for (idx, kitten) in kittens.enumerated() {
            projects[kitten.folder] = "proj-\(idx)"
            if kitten.project != kitten.folder {
                let proj = kitten.project
                projects[proj] = "proj-ext-\(idx)"
                repositories[proj] = "git@github.com:example/repo-\(idx).git"
                serverProjects["git@github.com:example/repo-\(idx).git"] = "srv-proj-\(idx)"
            }
            repositories[kitten.folder] = "git@github.com:example/kitten-\(idx).git"
            serverProjects["git@github.com:example/kitten-\(idx).git"] = "srv-kitten-\(idx)"
            serverFolders["git@github.com:example/kitten-\(idx).git"] = "/home/user/kittens/\(kitten.id)"
        }
        for i in 0..<10 {
            let kitten = kittens[i % kittens.count]
            let id = "w4-recent-\(i)"
            let t = AgentThread(
                id: id,
                title: "Recent session \(i)",
                projectTitle: kitten.name,
                status: .completed,
                model: "claude-opus-5-5",
                updatedAt: now.addingTimeInterval(-Double(i + 1) * 120),
                projectPath: kitten.folder
            )
            threads.insert(t, at: 0)
            transcripts[id] = [Exchange(id: "ex-\(id)", asker: .you, askedAt: t.updatedAt.addingTimeInterval(-60), ask: "Do work \(i)", reply: "Completed task \(i) with all checks green.", repliedAt: t.updatedAt)]
        }

        let backend = Wave4BenchBackend()
        backend.configure(
            listed: threads,
            said: transcripts,
            projects: projects,
            repositories: repositories,
            serverProjects: serverProjects,
            serverFolders: serverFolders
        )

        var inbox = Inbox(since: now.addingTimeInterval(-86_400))
        for i in 0..<40 {
            let kitten = kittens[i % kittens.count]
            let tid = threads[i % min(threads.count, 50)].id
            let entryThread = AgentThread(id: tid, title: "Entry \(i)", projectTitle: kitten.name, status: .completed, model: "claude-opus-5-5", updatedAt: now.addingTimeInterval(-Double(i) * 300), projectPath: kitten.folder, lastRunID: "seed-run-\(i)")
            _ = inbox.file(SortedReport(decision: i < 8 ? "Approve step \(i)?" : nil, note: i >= 8 ? "Shipped item \(i)." : nil), from: entryThread, startedBy: .you, at: now.addingTimeInterval(-Double(i) * 300), id: { "seed-\(i)" })
        }
        for i in 0..<30 {
            inbox.recordRoute(ShadesRoute(id: "seed-route-\(i)", asked: "Earlier route \(i)", at: now.addingTimeInterval(-Double(i) * 400), kind: .answered, answer: "Done \(i)"))
        }

        let inboxFile = FileManager.default.temporaryDirectory.appendingPathComponent("wave4-bench-inbox-\(UUID().uuidString).json")
        var writeCount = 0
        let log = Log()
        let stage = FakeStage(log: log)
        var settings = Settings()
        settings.phone = true
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 860)
        let window = ChannelsPanel()
        let view = ChannelsView(frame: frame)
        window.contentView = view
        window.setFrame(frame, display: false)

        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                server: serverBackedKitten ? backend : nil,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { kittens },
                routerFolder: { "/shades/router" },
                inbox: inbox,
                saveInbox: { nextInbox in
                    writeCount += 1
                    try nextInbox.save(to: inboxFile)
                },
                phoneKeys: MemoryPhoneKeys(),
                servePhone: { _ in "https://mac.example.ts.net:4797" },
                stopServingPhone: {}
            ),
            stage: stage
        )
        let originalOnChange = controller.channels.onChange
        controller.channels.onChange = { [weak view] book in
            originalOnChange?(book)
            view?.show(book)
        }
        controller.start()
        let listReady = await until(seconds: 5) { controller.threadListArrived }
        XCTAssertTrue(listReady)
        let initialBook = controller.channels.open(threads: controller.latestThreads)
        view.show(initialBook)
        settle(window)
        let readDone = await until(seconds: 10) { controller.channels.passes >= 1 }
        XCTAssertTrue(readDone)
        settle(window)

        return Harness(
            controller: controller,
            backend: backend,
            stage: stage,
            window: window,
            view: view,
            kittens: kittens,
            targetThreadID: targetThreadID,
            inboxFile: inboxFile,
            inboxWriteCount: { writeCount },
            resetInboxWrites: { writeCount = 0 }
        )
    }

    func testScenario1DesktopReplyToExistingKittenThread() async throws {
        let harness = try await makeHarness()
        defer {
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }
        let steve = harness.kittens[0]
        let selection = ChannelSelection.thread(harness.targetThreadID, in: .channel(.of(steve)))
        harness.view.select(.channel(.of(steve)))
        harness.view.open(thread: harness.targetThreadID, from: .channel(.of(steve)))
        harness.controller.channels.lookingAt = selection
        settle(harness.window)

        var samples: [Double] = []
        var totalWrites = 0
        var totalReads = 0
        var totalListings = 0

        for round in 0..<rounds {
            let needle = "Wave4 desktop reply \(round) \(UUID().uuidString.prefix(8))"
            harness.backend.resetCounters()
            harness.resetInboxWrites()
            let t0 = DispatchTime.now().uptimeNanoseconds
            harness.controller.messagesAction(.send(needle, to: .thread(id: harness.targetThreadID, title: "Long"), shownIn: .of(steve)))
            let delivered = await until(seconds: 12) {
                harness.controller.channels.messages(in: harness.targetThreadID).contains {
                    $0.text == needle && !$0.isSending && !$0.exchangeID.hasPrefix("sent-")
                }
            }
            XCTAssertTrue(delivered, "desktop reply round \(round) did not reach official delivery")
            settle(harness.window)
            let dt = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
            samples.append(dt)
            totalWrites += harness.inboxWriteCount()
            totalReads += harness.backend.transcriptReads
            totalListings += harness.backend.allThreadsCalls
        }
        summarize(
            "desktop_reply_existing_thread",
            samples: samples,
            extra: "inboxWrites=\(totalWrites) transcriptReads=\(totalReads) allThreads=\(totalListings)"
        )
    }

    func testScenario2MobileReplyToExistingKittenThread() async throws {
        let harness = try await makeHarness()
        defer {
            harness.controller.stopPhone()
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }
        harness.controller.startPhone()
        await harness.controller.phoneTask?.value
        let pairedReady = await until(seconds: 5) { harness.stage.pairings.last??.code != nil }
        XCTAssertTrue(pairedReady)
        let port = try XCTUnwrap(harness.controller.phoneListening)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let code = try XCTUnwrap(harness.stage.pairings.last??.code)
        var pairReq = URLRequest(url: URL(string: "/pair", relativeTo: base)!)
        pairReq.httpMethod = "POST"
        pairReq.httpBody = Data(#"{"code":"\#(code)"}"#.utf8)
        pairReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairReq.setValue("1", forHTTPHeaderField: "X-Shades")
        let (pairBody, _) = try await session.data(for: pairReq)
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: pairBody) as? [String: Any])?["key"] as? String)

        let steve = harness.kittens[0]
        let placeKey = PhonePlace.key(.thread(harness.targetThreadID, in: .channel(.of(steve))))
        let encodedKey = placeKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let sse = try await GzipSSEClient(port: port, path: "/events?key=\(encodedKey)&page=bench1", key: key)
        defer { sse.close() }
        let gotInitial = await sse.waitForInitialEvent()
        XCTAssertTrue(gotInitial)

        var samplesEvent: [Double] = []
        var samplesFlush: [Double] = []
        for round in 0..<rounds {
            let needle = "Wave4 mobile reply \(round) \(UUID().uuidString.prefix(8))"
            let payload = try JSONSerialization.data(withJSONObject: ["act": "send", "key": placeKey, "text": needle])
            var actReq = URLRequest(url: URL(string: "/act", relativeTo: base)!)
            actReq.httpMethod = "POST"
            actReq.httpBody = payload
            actReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            actReq.setValue("1", forHTTPHeaderField: "X-Shades")
            actReq.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let t0 = DispatchTime.now().uptimeNanoseconds
            let (_, resp) = try await session.data(for: actReq)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
            let eventNs = await sse.waitForDeliveredMessage(containing: needle, requiringPingFlush: false)
            let flushNs = await sse.waitForDeliveredMessage(containing: needle, requiringPingFlush: true)
            let ev = try XCTUnwrap(eventNs, "mobile reply round \(round) never received official SSE")
            let fl = try XCTUnwrap(flushNs, "mobile reply round \(round) never received gzip flush ping")
            samplesEvent.append(Double(ev - t0) / 1_000_000)
            samplesFlush.append(Double(fl - t0) / 1_000_000)
        }
        summarize("mobile_reply_existing_thread_sse_event", samples: samplesEvent)
        summarize("mobile_reply_existing_thread_gzip_webkit_flush", samples: samplesFlush)

        let phone = DemoPhone()
        defer { phone.close() }
        let pairing2 = try XCTUnwrap(harness.controller.phone?.door.openPairing(now: Date()))
        phone.open(URL(string: "http://127.0.0.1:\(port)/?key=\(encodedKey)#pair=\(pairing2.code)")!)
        let wkLoaded = await until(seconds: 15) { await phone.run("document.querySelectorAll('#rows .bubble').length > 200") == "1" }
        XCTAssertTrue(wkLoaded)

        var wkSamples: [Double] = []
        for round in 0..<3 {
            let needle = "Wave4 WK reply \(round) \(UUID().uuidString.prefix(8))"
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = await phone.run("""
                (() => {
                    $('words').value = \(DemoPhone.quoted(needle));
                    $('words').dispatchEvent(new Event('input', { bubbles: true }));
                    $('box').requestSubmit();
                    return 'ok';
                })()
                """)
            let rendered = await until(seconds: 12) {
                let found = await phone.run("""
                    (() => {
                        const rows = [...document.querySelectorAll('#rows [data-id]')];
                        return rows.some((el) => {
                            const id = el.dataset.id || '';
                            return !id.startsWith('sent-') && !el.classList.contains('sending') && (el.textContent || '').includes(\(DemoPhone.quoted(needle)));
                        }) ? '1' : '0';
                    })()
                    """)
                return found == "1"
            }
            XCTAssertTrue(rendered, "WKWebView reply round \(round) did not render official message")
            wkSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        summarize("mobile_reply_existing_thread_wkwebview", samples: wkSamples)
    }

    func testScenario3DesktopNewKittenThread() async throws {
        let harness = try await makeHarness(serverBackedKitten: true)
        defer {
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }
        let steve = harness.kittens[0]
        harness.view.select(.channel(.of(steve)))
        settle(harness.window)

        var samples: [Double] = []
        var totalProjectLookups = 0
        var totalServerLookups = 0
        for round in 0..<rounds {
            let needle = "Wave4 new desktop topic \(round) \(UUID().uuidString.prefix(8))"
            let topicID = "sent-topic-\(round)"
            harness.backend.resetCounters()
            let t0 = DispatchTime.now().uptimeNanoseconds
            harness.controller.messagesAction(.startTopic(needle, with: steve, id: topicID))
            let delivered = await until(seconds: 12) {
                let book = harness.controller.channels.open(threads: harness.controller.latestThreads)
                guard let threadID = book.started[topicID],
                      let thread = book.threads[threadID]
                else { return false }
                return thread.parent.text == needle && !thread.parent.isSending && !thread.parent.exchangeID.hasPrefix("sent-")
            }
            XCTAssertTrue(delivered, "desktop new kitten thread round \(round) did not deliver official message")
            settle(harness.window)
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
            totalProjectLookups += harness.backend.projectLookups
            totalServerLookups += harness.backend.serverLookups
        }
        summarize(
            "desktop_new_kitten_thread",
            samples: samples,
            extra: "projectLookups=\(totalProjectLookups) serverLookups=\(totalServerLookups)"
        )
    }

    func testScenario4MobileNewKittenThread() async throws {
        let harness = try await makeHarness(serverBackedKitten: true)
        defer {
            harness.controller.stopPhone()
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }
        harness.controller.startPhone()
        await harness.controller.phoneTask?.value
        let pairedReady = await until(seconds: 5) { harness.stage.pairings.last??.code != nil }
        XCTAssertTrue(pairedReady)
        let port = try XCTUnwrap(harness.controller.phoneListening)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let code = try XCTUnwrap(harness.stage.pairings.last??.code)
        var pairReq = URLRequest(url: URL(string: "/pair", relativeTo: base)!)
        pairReq.httpMethod = "POST"
        pairReq.httpBody = Data(#"{"code":"\#(code)"}"#.utf8)
        pairReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairReq.setValue("1", forHTTPHeaderField: "X-Shades")
        let (pairBody, _) = try await session.data(for: pairReq)
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: pairBody) as? [String: Any])?["key"] as? String)

        let steve = harness.kittens[0]
        let channelKey = PhonePlace.key(.channel(.of(steve)))
        let encodedChannel = channelKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let channelSSE = try await GzipSSEClient(port: port, path: "/events?key=\(encodedChannel)&page=bench-chan", key: key)
        defer { channelSSE.close() }
        let gotChan = await channelSSE.waitForInitialEvent()
        XCTAssertTrue(gotChan)

        var samplesEvent: [Double] = []
        var samplesFlush: [Double] = []
        for round in 0..<rounds {
            let needle = "Wave4 mobile new topic \(round) \(UUID().uuidString.prefix(8))"
            let payload = try JSONSerialization.data(withJSONObject: ["act": "send", "key": channelKey, "text": needle])
            var actReq = URLRequest(url: URL(string: "/act", relativeTo: base)!)
            actReq.httpMethod = "POST"
            actReq.httpBody = payload
            actReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            actReq.setValue("1", forHTTPHeaderField: "X-Shades")
            actReq.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let t0 = DispatchTime.now().uptimeNanoseconds
            let (body, resp) = try await session.data(for: actReq)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
            let opened = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["open"] as? String)
            let encodedOpen = opened.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            let topicSSE = try await GzipSSEClient(port: port, path: "/events?key=\(encodedOpen)&page=bench-topic-\(round)", key: key)
            defer { topicSSE.close() }
            let evOpt = await topicSSE.waitForDeliveredMessage(containing: needle, requiringPingFlush: false)
            let flOpt = await topicSSE.waitForDeliveredMessage(containing: needle, requiringPingFlush: true)
            let ev = try XCTUnwrap(evOpt, "mobile new topic round \(round) missing official SSE")
            let fl = try XCTUnwrap(flOpt, "mobile new topic round \(round) missing gzip flush")
            samplesEvent.append(Double(ev - t0) / 1_000_000)
            samplesFlush.append(Double(fl - t0) / 1_000_000)
        }
        summarize("mobile_new_kitten_thread_sse_event", samples: samplesEvent)
        summarize("mobile_new_kitten_thread_gzip_webkit_flush", samples: samplesFlush)
    }

    func testScenario5ShadesRouterSendDesktopAndMobile() async throws {
        let harness = try await makeHarness()
        defer {
            harness.controller.stopPhone()
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }
        harness.view.select(.channel(.shades))
        settle(harness.window)

        var desktopSamples: [Double] = []
        var totalFinalReports = 0
        var totalProjectLookups = 0
        var totalInboxWrites = 0
        for round in 0..<rounds {
            let needle = "Wave4 router desktop \(round) \(UUID().uuidString.prefix(8))"
            harness.backend.resetCounters()
            harness.resetInboxWrites()
            let t0 = DispatchTime.now().uptimeNanoseconds
            harness.controller.messagesAction(.send(needle, to: .router, shownIn: .shades))
            let delivered = await until(seconds: 10) {
                let book = harness.controller.channels.open(threads: harness.controller.latestThreads)
                return book.channel(.shades)?.posts.contains { post in
                    if case .message(let m) = post { return m.text == needle && !m.isSending }
                    return false
                } == true || book.shadesRoutes.contains { $0.asked == needle && $0.kind == .answered }
            }
            XCTAssertTrue(delivered, "desktop router send round \(round) did not deliver")
            settle(harness.window)
            desktopSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
            totalFinalReports += harness.backend.finalReportCalls
            totalProjectLookups += harness.backend.projectLookups
            totalInboxWrites += harness.inboxWriteCount()
            await harness.controller.messagesTurn?.value
        }
        summarize(
            "desktop_shades_router_send",
            samples: desktopSamples,
            extra: "finalReports=\(totalFinalReports) projectLookups=\(totalProjectLookups) inboxWrites=\(totalInboxWrites)"
        )

        harness.controller.startPhone()
        await harness.controller.phoneTask?.value
        let pairedReady = await until(seconds: 5) { harness.stage.pairings.last??.code != nil }
        XCTAssertTrue(pairedReady)
        let port = try XCTUnwrap(harness.controller.phoneListening)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let code = try XCTUnwrap(harness.stage.pairings.last??.code)
        var pairReq = URLRequest(url: URL(string: "/pair", relativeTo: base)!)
        pairReq.httpMethod = "POST"
        pairReq.httpBody = Data(#"{"code":"\#(code)"}"#.utf8)
        pairReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairReq.setValue("1", forHTTPHeaderField: "X-Shades")
        let (pairBody, _) = try await session.data(for: pairReq)
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: pairBody) as? [String: Any])?["key"] as? String)

        let sse = try await GzipSSEClient(port: port, path: "/events?key=shades&page=bench-shades", key: key)
        defer { sse.close() }
        let gotInitial = await sse.waitForInitialEvent()
        XCTAssertTrue(gotInitial)

        var mobileSamples: [Double] = []
        for round in 0..<rounds {
            let needle = "Wave4 router mobile \(round) \(UUID().uuidString.prefix(8))"
            let payload = try JSONSerialization.data(withJSONObject: ["act": "send", "key": "shades", "text": needle])
            var actReq = URLRequest(url: URL(string: "/act", relativeTo: base)!)
            actReq.httpMethod = "POST"
            actReq.httpBody = payload
            actReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            actReq.setValue("1", forHTTPHeaderField: "X-Shades")
            actReq.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let t0 = DispatchTime.now().uptimeNanoseconds
            let (_, resp) = try await session.data(for: actReq)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
            let flOpt = await sse.waitForRouterDelivered(containing: needle, requiringPingFlush: true)
            let fl = try XCTUnwrap(flOpt, "mobile router round \(round) did not deliver")
            mobileSamples.append(Double(fl - t0) / 1_000_000)
            await harness.controller.messagesTurn?.value
        }
        summarize("mobile_shades_router_send_gzip_webkit_flush", samples: mobileSamples)
    }

    func testScenario6MicroPhaseBreakdown() async throws {
        let harness = try await makeHarness(serverBackedKitten: true)
        defer {
            harness.controller.stopPhone()
            harness.controller.channels.close()
            try? FileManager.default.removeItem(at: harness.inboxFile)
        }

        var keepInboxSamples: [Double] = []
        for _ in 0..<7 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            harness.controller.keepInbox()
            harness.controller.keepInbox()
            harness.controller.keepInbox()
            keepInboxSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        summarize("micro_keep_inbox_3x_sync_disk", samples: keepInboxSamples)

        let steve = harness.kittens[0]
        var serverPlaceSamples: [Double] = []
        var serverPlaceLookups = 0
        for round in 0..<7 {
            harness.backend.resetCounters()
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = await harness.controller.serverPlace(for: steve, words: "Build feature \(round)", correction: false)
            serverPlaceSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
            serverPlaceLookups += harness.backend.projectLookups + harness.backend.serverLookups
        }
        summarize("micro_server_place_warm", samples: serverPlaceSamples, extra: "lookups=\(serverPlaceLookups)")

        let sessions = harness.controller.rosterThreads(excluding: nil)
        XCTAssertGreaterThanOrEqual(sessions.count, 8)
        var briefsSamples: [Double] = []
        var briefsRPCs = 0
        for _ in 0..<7 {
            harness.backend.resetCounters()
            let t0 = DispatchTime.now().uptimeNanoseconds
            let built = await harness.controller.briefs(for: sessions)
            briefsSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
            briefsRPCs += harness.backend.finalReportCalls
            XCTAssertEqual(built.count, sessions.count)
        }
        summarize("micro_briefs_10_sessions", samples: briefsSamples, extra: "finalReportRPCs=\(briefsRPCs)")

        let book = harness.controller.channels.open(threads: harness.controller.latestThreads)
        let pane = ChannelPane(role: .thread)
        let paneFrame = NSRect(x: 0, y: 0, width: 760, height: 800)
        let paneWindow = ChannelsPanel()
        paneWindow.contentView = pane
        paneWindow.setFrame(paneFrame, display: false)
        let sel = ChannelSelection.thread(harness.targetThreadID, in: .channel(.of(steve)))
        pane.show(sel, in: book, isNewSelection: true)
        settle(paneWindow)

        var flipSamples: [Double] = []
        for round in 0..<7 {
            var sendingBook = book
            if var thread = sendingBook.threads[harness.targetThreadID] {
                thread.replies.append(ChannelMessage(
                    exchangeID: "sent-flip-\(round)",
                    kind: .ask,
                    speaker: .you,
                    text: "Optimistic flip \(round)",
                    at: Date(),
                    threadID: harness.targetThreadID,
                    threadTitle: thread.title,
                    isSending: true
                ))
                sendingBook.threads[harness.targetThreadID] = thread
            }
            pane.show(sel, in: sendingBook, isNewSelection: false)
            settle(paneWindow)

            var officialBook = book
            if var thread = officialBook.threads[harness.targetThreadID] {
                thread.replies.append(ChannelMessage(
                    exchangeID: "t3-flip-\(round)",
                    kind: .ask,
                    speaker: .you,
                    text: "Optimistic flip \(round)",
                    at: Date(),
                    threadID: harness.targetThreadID,
                    threadTitle: thread.title,
                    isSending: false
                ))
                officialBook.threads[harness.targetThreadID] = thread
            }
            let t0 = DispatchTime.now().uptimeNanoseconds
            pane.show(sel, in: officialBook, isNewSelection: false)
            settle(paneWindow)
            flipSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        summarize("micro_desktop_pane_flip_is_sending", samples: flipSamples)
    }
}
