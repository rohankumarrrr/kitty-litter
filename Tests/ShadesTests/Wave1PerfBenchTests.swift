import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class Wave1PerfBenchTests: XCTestCase {
    private func bench(_ name: String, rounds: Int = 7, _ body: () -> Int) {
        var samples: [Double] = []
        var work = 0
        for _ in 0..<rounds {
            let start = DispatchTime.now().uptimeNanoseconds
            work = body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        print(String(format: "BENCH %@ median=%.2fms min=%.2fms max=%.2fms n=%d work=%d", name, sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count, work))
        XCTAssertGreaterThan(work, 0)
    }

    private func scaleThreads() -> (threads: [AgentThread], transcripts: [String: [Exchange]], talks: Set<String>) {
        var threads = DemoBusy.threads
        let now = Date()
        let extraCount = max(0, 1500 - threads.count)
        for index in 0..<extraCount {
            let pr: ThreadPullRequest? = index % 5 == 0
                ? ThreadPullRequest(number: 200 + index, state: index % 10 == 0 ? "open" : "merged", url: "https://github.com/example/repo-\(index % 12)/pull/\(200 + index)")
                : nil
            threads.append(AgentThread(
                id: "scale-other-\(index)",
                title: "Extra work \(index)",
                projectTitle: "repo-\(index % 12)",
                status: .completed,
                model: "claude-opus-5-5",
                updatedAt: now.addingTimeInterval(-Double(index) * 900),
                isSettled: true,
                pullRequest: pr,
                projectPath: "/demo/projects/repo-\(index % 12)"
            ))
        }
        for idx in threads.indices where threads[idx].pullRequest != nil && threads[idx].pullRequest?.url == nil {
            let number = threads[idx].pullRequest!.number
            threads[idx].pullRequest?.url = "https://github.com/example/kittens/pull/\(number)"
        }
        let talks = Set(threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        return (threads, DemoBusy.transcripts, talks)
    }

    func testBenchmarkChannelBookGatherAndPulls() {
        let (threads, transcripts, talks) = scaleThreads()
        let keys = Array(transcripts.keys.sorted())
        let baseKeys = Array(keys.dropLast(4))
        var baseTranscripts: [String: [Exchange]] = [:]
        for key in baseKeys { baseTranscripts[key] = transcripts[key] }

        bench("channel_book_gather_full_1500x270", rounds: 5) {
            let sources = ChannelBook.Sources(kittens: Demo.kittens, threads: threads, transcripts: transcripts, withShades: talks)
            let gathered = ChannelBook.gather(sources, said: { $0 })
            return gathered.sources.transcripts.count
        }

        let baseSources = ChannelBook.Sources(kittens: Demo.kittens, threads: threads, transcripts: baseTranscripts, withShades: talks)
        let fullSources = ChannelBook.Sources(kittens: Demo.kittens, threads: threads, transcripts: transcripts, withShades: talks)
        let baseGathering = ChannelBook.gather(baseSources, said: { $0 })
        bench("channel_book_gather_plus4_1500x270", rounds: 5) {
            let gathered = ChannelBook.gather(fullSources, reusing: baseGathering, said: { $0 })
            return gathered.sources.transcripts.count
        }

        let book = ChannelBook.build(kittens: Demo.kittens, threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, withShades: talks, said: { $0 })
        bench("channel_book_pulls_x50_1500", rounds: 7) {
            var total = 0
            for _ in 0..<50 { total += book.pulls.count }
            return total
        }
    }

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

    func testBenchmarkMarkup500Messages() {
        let pulls = ["example/kittens#31": "merged", "example/repo-1#205": "open"]
        let samples: [String] = (0..<500).map { index in
            switch index % 5 {
            case 0: return "Looks good to me, ready to ship version \(index)."
            case 1: return "Moved the settings button and checked both light and dark contrast on screen \(index)."
            case 2: return "**Summary \(index)**\n\n- Updated `ChannelBook` gather path\n- Verified with `swift test`\n- See https://github.com/example/kittens/pull/31"
            case 3: return "Here is the diff for step \(index):\n\n```swift\nlet count = \(index)\nprint(count)\n```"
            default: return "Merged [PR #\(index)](https://github.com/example/repo-1/pull/205) and cleaned up *old* helpers."
            }
        }
        var round = 0
        bench("markup_500_cold", rounds: 5) {
            round += 1
            var blocks = 0
            for (index, text) in samples.enumerated() {
                blocks += Markup("\(text) [r\(round)-\(index)]", pulls: pulls).blocks.count
            }
            return blocks
        }
        bench("markup_500_repeat", rounds: 5) {
            var blocks = 0
            for text in samples {
                blocks += Markup(text, pulls: pulls).blocks.count
            }
            return blocks
        }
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

    func testBenchmarkPlainWordsReadAhead270Threads() async {
        let (threads, transcripts, talks) = scaleThreads()
        let book = ChannelBook.build(kittens: Demo.kittens, threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, withShades: talks, said: { $0 })
        let expectedMessages = book.threads.values.reduce(0) { $0 + $1.messages.filter { $0.text != nil }.count }
        var samples: [Double] = []
        for _ in 0..<5 {
            let plain = PlainWords()
            let start = DispatchTime.now().uptimeNanoseconds
            plain.readAhead(book)
            let done = await until(seconds: 30) { plain.reads >= expectedMessages }
            XCTAssertTrue(done)
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        print(String(format: "BENCH plain_words_read_ahead_270 median=%.2fms min=%.2fms max=%.2fms n=%d messages=%d", sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count, expectedMessages))
    }

    func testSharedPlainWordsSkipsDuplicateReadAheadForSameBook() async {
        let alpha = Kitten(name: "Alpha", role: "Dev", covers: "", folder: "/k/alpha")
        let at = Date(timeIntervalSince1970: 1_000_000)
        let thread = AgentThread(id: "t1", title: "Work", projectTitle: "Alpha", status: .completed, model: "m", updatedAt: at, projectPath: "/k/alpha")
        let book = ChannelBook.build(
            kittens: [alpha],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: at, ask: "Find **Silkscreen**", reply: "Found it.", repliedAt: at.addingTimeInterval(1))]],
            isReading: false, unreadable: 0, cantReachT3: false
        )
        let plain = PlainWords()
        plain.readAhead(book)
        let done = await until { plain.reads >= 2 }
        XCTAssertTrue(done)
        plain.readAhead(book)
        XCTAssertEqual(plain.reads, 2)
    }

    func testBenchmarkKittensLoad50Times() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kittens-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<10 {
            let folder = root.appendingPathComponent("kitten-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let json = #"{"name":"Kitten \#(index)","role":"Helper \#(index)","covers":"area \#(index)","color":"\#(String(format: "#%06x", 0x336699 + index))","inbox":true,"seesScreen":true}"#
            try Data(json.utf8).write(to: folder.appendingPathComponent("kitten.json"))
        }
        bench("kittens_load_x50_10kittens", rounds: 7) {
            var count = 0
            for _ in 0..<50 { count += Kittens.load(from: root).count }
            return count
        }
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

    func testBenchmarkChannelFeedOpenAndRead270() async {
        let (threads, transcripts, talks) = scaleThreads()
        let backend = BenchFeedBackend(threads: threads, transcripts: transcripts)
        var samples: [Double] = []
        var firstViewedSamples: [Double] = []
        for _ in 0..<5 {
            let feed = ChannelFeed(backend: backend, kittens: { Demo.kittens }, gap: .seconds(60))
            feed.isWithShades = { talks.contains($0.id) }
            feed.lookingAt = .thread(DemoBusy.longThread, in: .channel(.of(Demo.kittens[0])))
            var latestBook: ChannelBook?
            var firstViewedAt: UInt64?
            let start = DispatchTime.now().uptimeNanoseconds
            feed.onChange = { book in
                latestBook = book
                if firstViewedAt == nil, book.threads[DemoBusy.longThread] != nil {
                    firstViewedAt = DispatchTime.now().uptimeNanoseconds
                }
            }
            _ = feed.open(threads: threads)
            let done = await until(seconds: 30) { latestBook?.isReading == false }
            XCTAssertTrue(done)
            let end = DispatchTime.now().uptimeNanoseconds
            samples.append(Double(end - start) / 1_000_000)
            if let firstViewedAt {
                firstViewedSamples.append(Double(firstViewedAt - start) / 1_000_000)
            }
            feed.close()
        }
        let sorted = samples.sorted()
        let firstSorted = firstViewedSamples.sorted()
        print(String(format: "BENCH channel_feed_full_pass_270 median=%.2fms min=%.2fms max=%.2fms n=%d", sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count))
        if !firstSorted.isEmpty {
            print(String(format: "BENCH channel_feed_first_viewed median=%.2fms min=%.2fms max=%.2fms n=%d", firstSorted[firstSorted.count / 2], firstSorted.first ?? 0, firstSorted.last ?? 0, firstSorted.count))
        }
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
