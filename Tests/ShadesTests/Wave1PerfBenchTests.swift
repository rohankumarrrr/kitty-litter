import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class Wave1PerfBenchTests: XCTestCase {
    func testIncrementalGatherMatchesFreshGatherAcrossMutations() {
        let alpha = Kitten(name: "Alpha", role: "Dev", covers: "", folder: "/k/alpha")
        let beta = Kitten(name: "Beta", role: "Ops", covers: "", folder: "/k/beta")
        let at = Date(timeIntervalSince1970: 1_000_000)
        var t1 = AgentThread(id: "t1", title: "Work 1", projectTitle: "Alpha", status: .completed, model: "m", updatedAt: at, pullRequest: ThreadPullRequest(number: 1, state: "open", url: "https://github.com/example/app/pull/1"), projectPath: "/k/alpha")
        var sender = AgentThread(id: "sender", title: "Draft", projectTitle: nil, status: .completed, model: "m", updatedAt: at, projectPath: "/other/repo")
        let talk = AgentThread(id: "talk", title: "Question", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: at, projectPath: "/shades/router")

        var transcripts: [String: [Exchange]] = [
            "t1": [Exchange(id: "e1", asker: .agent(threadID: "sender"), askedAt: at, ask: "Check", reply: "Checked.", repliedAt: at.addingTimeInterval(5))],
            "talk": [Exchange(id: "e2", asker: .you, askedAt: at, ask: "Hi", reply: "Hello.", repliedAt: at.addingTimeInterval(2))],
        ]
        var reactions: [String: [Reaction]] = [:]
        var kittens = [alpha]

        func sources() -> ChannelBook.Sources {
            ChannelBook.Sources(kittens: kittens, threads: [t1, sender, talk], transcripts: transcripts, withShades: ["talk"], reactions: reactions)
        }
        func build(_ gathering: ChannelBook.Gathering) -> ChannelBook {
            ChannelBook.build(gathering, isReading: false, unreadable: 0, cantReachT3: false)
        }

        var prev = ChannelBook.gather(sources())
        XCTAssertEqual(build(prev), build(ChannelBook.gather(sources())))

        sender.title = "Beta: Draft"
        kittens = [alpha, beta]
        prev = ChannelBook.gather(sources(), reusing: prev)
        XCTAssertEqual(build(prev), build(ChannelBook.gather(sources())))
        XCTAssertEqual(build(prev).threads["t1"]?.parent.speaker, .kitten(beta.id))

        reactions["e1:reply"] = [.thumbsUp]
        prev = ChannelBook.gather(sources(), reusing: prev)
        XCTAssertEqual(build(prev), build(ChannelBook.gather(sources())))

        t1.pullRequest?.state = "merged"
        transcripts["sender"] = [Exchange(id: "e3", asker: .you, askedAt: at, ask: "New", reply: "Done.", repliedAt: at.addingTimeInterval(3))]
        prev = ChannelBook.gather(sources(), reusing: prev)
        XCTAssertEqual(build(prev), build(ChannelBook.gather(sources())))
        XCTAssertEqual(build(prev).pulls["example/app#1"], "merged")
    }

    func testMarkupPlainFastPathAndCacheRespectPullStateUpdates() {
        let plainSamples = [
            "Looks good to me.",
            "Moved the settings button, ready for release 42.",
            "A well-known edge case with café and emoji 🚀",
        ]
        for sample in plainSamples {
            XCTAssertTrue(Markup.isPlainText(sample), sample)
            let fast = Markup(sample)
            XCTAssertEqual(fast.blocks, [Markup.Block(kind: .paragraph, spans: [Markup.Span(text: sample)])])
        }
        for markdown in ["**bold**", "- item", "1. ordered", "https://example.com", "www.example.com", "a@b.com", " leading", "trailing "] {
            XCTAssertFalse(Markup.isPlainText(markdown), markdown)
        }
        let prText = "Merged: https://github.com/example/kittens/pull/31"
        XCTAssertEqual(Markup(prText, pulls: ["example/kittens#31": "open"]).blocks.first?.spans?.last?.pull?.state, "open")
        XCTAssertEqual(Markup(prText, pulls: ["example/kittens#31": "merged"]).blocks.first?.spans?.last?.pull?.state, "merged")
        XCTAssertNil(Markup(prText, pulls: [:]).blocks.first?.spans?.last?.pull?.state)
    }

    func testKittensLoadCachePicksUpDiskChangesImmediately() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kittens-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let alpha = root.appendingPathComponent("alpha", isDirectory: true)
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: alpha, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data(#"{"name":"Alpha","role":"One","covers":"one"}"#.utf8).write(to: alpha.appendingPathComponent("kitten.json"))

        XCTAssertEqual(Kittens.load(from: root).map(\.name), ["Alpha"])
        XCTAssertEqual(Kittens.load(from: root).map(\.name), ["Alpha"])

        try Data(#"{"name":"AlphaRenamed","role":"One","covers":"one"}"#.utf8).write(to: alpha.appendingPathComponent("kitten.json"))
        XCTAssertEqual(Kittens.load(from: root).map(\.name), ["AlphaRenamed"])

        try Data(#"{"name":"Beta","role":"Two","covers":"two"}"#.utf8).write(to: empty.appendingPathComponent("kitten.json"))
        XCTAssertEqual(Kittens.load(from: root).map(\.name), ["AlphaRenamed", "Beta"])

        try FileManager.default.removeItem(at: alpha)
        XCTAssertEqual(Kittens.load(from: root).map(\.name), ["Beta"])
    }

    func testViewedThreadTranscriptLoadsWhileReadRecordIsHeld() async {
        let alpha = Kitten(name: "Alpha", role: "Dev", covers: "", folder: "/k/alpha")
        let at = Date(timeIntervalSince1970: 1_000_000)
        let viewed = AgentThread(id: "viewed", title: "Viewed", projectTitle: "Alpha", status: .completed, model: "m", updatedAt: at, projectPath: "/k/alpha")
        let backend = BenchFeedBackend(
            threads: [viewed],
            transcripts: ["viewed": [Exchange(id: "e1", asker: .you, askedAt: at, ask: "Visible now", reply: "Right away.", repliedAt: at.addingTimeInterval(1))]]
        )
        let feed = ChannelFeed(backend: backend, kittens: { [alpha] }, gap: .seconds(60))
        feed.lookingAt = .thread("viewed", in: .channel(.of(alpha)))

        var releaseRecord: CheckedContinuation<WorkRecord, Never>?
        feed.readRecord = { _ in
            await withCheckedContinuation { continuation in
                releaseRecord = continuation
            }
        }
        var latestBook: ChannelBook?
        feed.onChange = { latestBook = $0 }
        _ = feed.open(threads: [viewed])

        let appearedBeforeRecord = await until { latestBook?.threads["viewed"]?.parent.text == "Visible now" }
        XCTAssertTrue(appearedBeforeRecord, "the viewed thread must render without waiting for readRecord")
        releaseRecord?.resume(returning: WorkRecord())
        let finished = await until { latestBook?.isReading == false }
        XCTAssertTrue(finished)
        feed.close()
    }

    func testWorkRecordResolvesLaunchersConcurrently() async {
        let backend = ConcurrentOriginBackend()
        let at = Date(timeIntervalSince1970: 1_000_000)
        let threads = (0..<4).map { index in
            AgentThread(id: "w\(index)", title: "Worker \(index)", projectTitle: "Alpha", status: .running, model: "m", updatedAt: at, projectPath: "/k/alpha", startedByAgent: true)
        }
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [] },
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: at)
            ),
            stage: FakeStage(log: Log()),
            now: { at }
        )
        let recordTask = Task { await controller.workRecord(of: threads) }
        let hitConcurrency = await until { backend.inFlightCount >= 4 }
        XCTAssertTrue(hitConcurrency, "launcher lookups should run in parallel, saw max \(backend.maxInFlight)")
        backend.releaseAll()
        let record = await recordTask.value
        XCTAssertEqual(record.launchers.count, 4)
    }
}

private final class BenchFeedBackend: AgentBackend, @unchecked Sendable {
    let threads: [AgentThread]
    let transcripts: [String: [Exchange]]

    init(threads: [AgentThread], transcripts: [String: [Exchange]]) {
        self.threads = threads
        self.transcripts = transcripts
    }

    func allThreads() async -> [AgentThread]? { threads }
    func exchanges(threadID: String) async -> [Exchange]? { transcripts[threadID] ?? [] }
    func transcript(threadID: String) async -> ThreadTranscript? { ThreadTranscript(exchanges: transcripts[threadID] ?? [], runs: []) }
    func connect() async throws {}
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func watchThreads() -> AsyncStream<[AgentThread]> { AsyncStream { $0.finish() } }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {}
    func archive(threadID: String) async throws {}
    func settle(threadID: String) async throws {}
    func open(threadID: String) async throws {}
}

private final class ConcurrentOriginBackend: AgentBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _inFlight = 0
    private var _maxInFlight = 0
    private var gates: [CheckedContinuation<Void, Never>] = []
    private var released = false

    var inFlightCount: Int { lock.withLock { _inFlight } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    func releaseAll() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            released = true
            let list = gates
            gates = []
            return list
        }
        for gate in pending { gate.resume() }
    }

    func origin(of threadID: String) async -> ThreadOrigin? {
        await withCheckedContinuation { continuation in
            let shouldWait = lock.withLock { () -> Bool in
                _inFlight += 1
                _maxInFlight = max(_maxInFlight, _inFlight)
                if released { return false }
                gates.append(continuation)
                return true
            }
            if !shouldWait { continuation.resume() }
        }
        return ThreadOrigin(title: threadID, projectPath: "/k/alpha", startedBy: .thread("parent-\(threadID)"))
    }

    func scheduledTasks() async -> [ScheduledTask]? { [] }
    func connect() async throws {}
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func watchThreads() -> AsyncStream<[AgentThread]> { AsyncStream { $0.finish() } }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {}
    func archive(threadID: String) async throws {}
    func settle(threadID: String) async throws {}
    func open(threadID: String) async throws {}
}
