@testable import Shades
import ShadesCore
import TestSupport
import XCTest

private final class ActivityFeedBackend: AgentBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _threads: [AgentThread]? = []
    private var _words: [String: [Exchange]] = [:]
    private var _reads: [String] = []
    private var _heldIDs: Set<String> = []
    private var _gates: [(id: String, continuation: CheckedContinuation<Void, Never>)] = []

    var threads: [AgentThread]? {
        get { lock.withLock { _threads } }
        set { lock.withLock { _threads = newValue } }
    }

    var heldIDs: Set<String> {
        get { lock.withLock { _heldIDs } }
        set { lock.withLock { _heldIDs = newValue } }
    }

    var reads: [String] { lock.withLock { _reads } }
    var heldReads: Int { lock.withLock { _gates.count } }

    func say(_ words: String, in threadID: String, at date: Date = Date(timeIntervalSince1970: 1)) {
        let exchange = Exchange(id: "\(threadID):\(words)", asker: .you, askedAt: date, ask: words)
        lock.withLock { _words[threadID] = [exchange] }
    }

    func release(id: String) {
        let gates = lock.withLock {
            let matching = _gates.filter { $0.id == id }.map(\.continuation)
            _gates.removeAll { $0.id == id }
            return matching
        }
        gates.forEach { $0.resume() }
    }

    func releaseAll() {
        let gates = lock.withLock {
            let all = _gates.map(\.continuation)
            _gates = []
            _heldIDs = []
            return all
        }
        gates.forEach { $0.resume() }
    }

    func allThreads() async -> [AgentThread]? {
        lock.withLock { _threads }
    }

    func exchanges(threadID: String) async -> [Exchange]? {
        let snapshot = lock.withLock {
            _reads.append(threadID)
            return _words[threadID, default: []]
        }
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                if _heldIDs.contains(threadID) {
                    _gates.append((threadID, continuation))
                    return true
                }
                return false
            }
            if !held { continuation.resume() }
        }
        return snapshot
    }

    func transcript(threadID: String) async -> ThreadTranscript? {
        await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0, runs: []) }
    }

    func connect() async throws { fatalError() }
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { fatalError() }
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { fatalError() }
    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> { fatalError() }
    func watchThreads() -> AsyncStream<[AgentThread]> { fatalError() }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws { fatalError() }
    func archive(threadID: String) async throws { fatalError() }
    func settle(threadID: String) async throws { fatalError() }
    func open(threadID: String) async throws { fatalError() }
}

@MainActor
final class ActivityNavigationTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func thread(_ id: String, project: String? = "/k/steve", title: String = "Work", status: AgentStatus = .completed, offset: TimeInterval = 0) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: nil, status: status, model: "m", updatedAt: start.addingTimeInterval(offset), projectPath: project)
    }

    func testPassedOnArchivedTalkKeyCannotOpenOrWriteToMacOnlyCatsWorkOnPhone() throws {
        let handed = thread("handed", project: nil, title: "Fix: PRIVATE-TITLE", status: .waitingForApproval)
        let approval = ApprovalRequest(id: "ap", threadID: "handed", threadTitle: handed.title, kind: .command, summary: "Run: ls", createdAt: start)
        let transcripts = [
            "handed": [Exchange(id: "e1", asker: .you, askedAt: start, ask: "Check my screen", reply: "PRIVATE-CAT-REPLY", repliedAt: start)],
        ]
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [handed],
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [approval], shadesWork: [handed]),
            passedOn: ["talk-1": "handed"],
            catsWork: ["handed"],
            onPhone: [],
            hasPhone: true
        )

        let key = PhonePlace.key(.thread("talk-1", in: .activity))
        let place = PhonePlace(key, in: book)
        let view = PhoneView(place, in: book, now: start)
        let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
        let sendAction = PhoneAsk(act: "send", key: key, text: "delete prod").action(in: book) { "x" }

        XCTAssertNil(place.selection)
        XCTAssertNil(place.target)
        XCTAssertNil(sendAction)
        XCTAssertFalse(encoded.contains("PRIVATE-CAT-REPLY"))

        let unreadBook = ChannelBook.build(
            kittens: [steve],
            threads: [handed],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(approvals: [approval], shadesWork: [handed]),
            passedOn: ["talk-1": "handed"],
            catsWork: ["handed"],
            onPhone: [],
            hasPhone: true
        )
        let keys = MemoryPhoneKeys()
        let link = PhoneLink(keys: keys, grace: 60, hold: { unreadBook }, release: {}, act: { _ in }, sendPush: { _ in 201 }, now: { self.start })
        var watched: [Set<ChannelSelection>] = []
        link.onWatching = { watched.append($0) }
        let code = link.door.openPairing(now: start).code
        let token = try XCTUnwrap(link.door.pair(code, now: start))
        _ = link.respond(to: PhoneServer.Request(method: "GET", path: "/events", query: ["key": key, "page": "p1"], headers: ["authorization": "Bearer \(token)"], body: Data()))
        XCTAssertEqual(watched.last, [])
    }

    func testUnownedAwayThreadInActivityOpensOnPhoneAndIsNotLabeledShades() throws {
        let awayThread = thread("away-t", project: "/code/billing", title: "Deploy billing", status: .completed)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [awayThread],
            transcripts: ["away-t": [Exchange(id: "e1", asker: .you, askedAt: start, ask: "Check billing", reply: "Billing deployed.", repliedAt: start)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(away: [.thread("away-t")])
        )

        let macRows = ChannelRows.rows(.activity, in: book)
        let macDigest = macRows.compactMap { row -> ThreadDigest? in
            if case .digest(let digest) = row, digest.threadID == "away-t" { return digest }
            return nil
        }.first
        XCTAssertNil(macDigest?.channel)

        let activity = PhoneView(PhonePlace("activity", in: book), in: book, now: start, t3: [.mac: "env"])
        let row = try XCTUnwrap(activity.rows.first { $0.id == "away-t" })
        XCTAssertNotEqual(row.title, CatWords.shades)
        let open = try XCTUnwrap(row.open)
        XCTAssertEqual(PhonePlace(open, in: book).selection, .thread("away-t", in: .activity))
        XCTAssertEqual(row.reply?.text, "Billing deployed.")
    }

    func testClickingAnInFlightOrQueuedActivityThreadShowsReadingMessages() async throws {
        let backend = ActivityFeedBackend()
        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .milliseconds(20))
        defer { feed.close() }
        var latest: ChannelBook?
        feed.onChange = { latest = $0 }

        let a = thread("a")
        let queuedIndex = ChannelFeed.readsAtOnce + 1
        let workers = (1...queuedIndex).map { thread("w\($0)", project: "/code/billing", title: "Worker \($0)", status: .running) }
        backend.threads = [a] + workers
        backend.say("Steve ask", in: "a")
        for worker in workers { backend.say("Words of \(worker.id)", in: worker.id) }
        backend.heldIDs = Set(workers.map(\.id))
        feed.waiting = { Waiting(shadesWork: workers) }

        _ = feed.open(threads: [])
        let loaded = await until { latest?.isReading == false && backend.heldReads == ChannelFeed.readsAtOnce }
        XCTAssertTrue(loaded)

        feed.lookingAt = .thread("w1", in: .activity)
        let bookForInFlight = try XCTUnwrap(latest)
        XCTAssertTrue(bookForInFlight.readingThreads.contains("w1"))
        XCTAssertEqual(ChannelRows.thread("w1", in: bookForInFlight), [.note(CatWords.readingMessages)])

        let queuedID = "w\(queuedIndex)"
        feed.lookingAt = .thread(queuedID, in: .activity)
        let bookForQueued = try XCTUnwrap(latest)
        XCTAssertTrue(bookForQueued.readingThreads.contains(queuedID))
        XCTAssertEqual(ChannelRows.thread(queuedID, in: bookForQueued), [.note(CatWords.readingMessages)])

        backend.releaseAll()
    }

    func testPhoneLinkStopsWatchingThreadWhenItLeavesActivitySoChannelFeedEvictsIt() async throws {
        let backend = ActivityFeedBackend()
        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .milliseconds(20))
        defer { feed.close() }
        var latest: ChannelBook?
        let a = thread("a")
        var worker = thread("worker", project: "/code/billing", title: "Deploy", status: .running)
        var activeWaiting = Waiting(shadesWork: [worker])
        feed.waiting = { activeWaiting }
        backend.threads = [a, worker]
        backend.say("Steve ask", in: "a")
        backend.say("Worker words", in: "worker")

        let keys = MemoryPhoneKeys()
        let link = PhoneLink(
            keys: keys,
            grace: 60,
            hold: { feed.open(threads: backend.threads ?? []) },
            release: { feed.close() },
            act: { _ in },
            sendPush: { _ in 201 },
            now: { self.start }
        )
        defer { link.stop() }
        link.onWatching = { feed.phoneLookingAt($0) }
        feed.onChange = { book in
            latest = book
            link.publish(book)
        }

        let code = link.door.openPairing(now: start).code
        let token = try XCTUnwrap(link.door.pair(code, now: start))
        let response = link.respond(to: PhoneServer.Request(
            method: "GET",
            path: "/events",
            query: ["key": PhonePlace.key(.thread("worker", in: .activity)), "page": "p1"],
            headers: ["authorization": "Bearer \(token)"],
            body: Data()
        ))
        guard case .stream(let stream) = response else { return XCTFail("expected stream") }
        defer { stream.close() }

        let loaded = await until { latest?.threads["worker"]?.parent.text == "Worker words" }
        XCTAssertTrue(loaded)
        XCTAssertEqual(feed.threadsHeld, 2)

        worker.status = .completed
        worker.updatedAt = start.addingTimeInterval(10)
        activeWaiting = Waiting()
        backend.threads = [a, worker]
        let readsBefore = backend.reads.filter { $0 == "worker" }.count
        let passBefore = feed.passes
        feed.threadsChanged([])
        let passedOnce = await until { feed.passes > passBefore }
        XCTAssertTrue(passedOnce)

        worker.updatedAt = start.addingTimeInterval(20)
        backend.threads = [a, worker]
        let passSecond = feed.passes
        feed.threadsChanged([])
        let passedTwice = await until { feed.passes > passSecond }
        XCTAssertTrue(passedTwice)

        XCTAssertEqual(feed.threadsHeld, 1)
        XCTAssertNil(latest?.threads["worker"])
        XCTAssertEqual(backend.reads.filter { $0 == "worker" }.count, readsBefore)
    }

    func testChannelFeedDoesNotLeakEvictedInFlightOrPendingActivityReads() async throws {
        let backend = ActivityFeedBackend()
        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .milliseconds(20))
        defer { feed.close() }
        var latest: ChannelBook?
        feed.onChange = { latest = $0 }

        let a = thread("a")
        let queuedIndex = ChannelFeed.readsAtOnce + 1
        let queuedID = "w\(queuedIndex)"
        let workers = (1...queuedIndex).map { thread("w\($0)", project: "/code/billing", title: "W\($0)", status: .running) }
        var activeWaiting = Waiting(shadesWork: workers)
        feed.waiting = { activeWaiting }
        backend.threads = [a] + workers
        backend.say("Steve ask", in: "a")
        for worker in workers { backend.say("Words of \(worker.id)", in: worker.id) }
        backend.heldIDs = Set(workers.map(\.id))

        _ = feed.open(threads: [])
        let started = await until { latest?.isReading == false && backend.heldReads == ChannelFeed.readsAtOnce }
        XCTAssertTrue(started)

        activeWaiting = Waiting()
        backend.threads = [a]
        let passBefore = feed.passes
        feed.threadsChanged([])
        let pruned = await until { feed.passes > passBefore }
        XCTAssertTrue(pruned)

        backend.releaseAll()
        let drained = await until { backend.reads.contains(queuedID) || feed.threadsHeld > 1 }
        if drained {
            _ = await until { backend.heldReads == 0 }
        }
        XCTAssertFalse(backend.reads.contains(queuedID))
        XCTAssertEqual(feed.threadsHeld, 1)
    }

    func testSlowActivityReadDoesNotClobberNewerTranscript() async throws {
        let backend = ActivityFeedBackend()
        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .milliseconds(20))
        defer { feed.close() }
        var latest: ChannelBook?
        feed.onChange = { latest = $0 }

        let a = thread("a")
        var worker = thread("worker", project: "/code/billing", title: "Task", status: .running, offset: 0)
        feed.waiting = { Waiting(shadesWork: [worker]) }
        backend.threads = [a, worker]
        backend.say("Steve ask", in: "a")
        backend.say("Old words", in: "worker", at: start)
        backend.heldIDs = ["worker"]

        _ = feed.open(threads: [])
        let held = await until { latest?.isReading == false && backend.heldReads == 1 }
        XCTAssertTrue(held)

        worker.projectPath = steve.folder
        worker.updatedAt = start.addingTimeInterval(10)
        backend.threads = [a, worker]
        backend.say("New words", in: "worker", at: start.addingTimeInterval(10))
        backend.heldIDs = []
        feed.threadsChanged([])
        let gotNew = await until { latest?.threads["worker"]?.parent.text == "New words" }
        XCTAssertTrue(gotNew)

        backend.release(id: "worker")
        let clobbered = await until(seconds: 0.5) { latest?.threads["worker"]?.parent.text == "Old words" }
        XCTAssertFalse(clobbered)
        XCTAssertEqual(latest?.threads["worker"]?.parent.text, "New words")
    }

    func testPendingQuestionOnCompletedWorkerDoesNotDropLaunchersActivityTranscript() async throws {
        let backend = ActivityFeedBackend()
        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .milliseconds(20))
        defer { feed.close() }
        var latest: ChannelBook?
        feed.onChange = { latest = $0 }

        let newest = (0..<31).map { index in thread("k-\(index)", offset: TimeInterval(index + 10)) }
        let launcher = thread("old-launcher", project: steve.folder, title: "Launcher", status: .completed, offset: 0)
        var worker = thread("q-worker", project: "/code/other", title: "Worker", status: .completed, offset: 5)
        worker.pendingQuestion = AgentQuestion(id: "q1", threadID: "q-worker", threadTitle: "Worker", text: "Which?")
        feed.readRecord = { _ in WorkRecord(launchers: ["q-worker": "old-launcher"]) }
        backend.threads = newest + [launcher, worker]
        for item in backend.threads ?? [] { backend.say("Words of \(item.id)", in: item.id) }

        _ = feed.open(threads: [])
        let loaded = await until { latest?.isReading == false }
        XCTAssertTrue(loaded)
        let inIssues = latest?.issues.flatMap(\.threads).contains { $0.id == "old-launcher" } == true
        XCTAssertTrue(inIssues)
        let readLauncher = await until(seconds: 0.5) { latest?.threads["old-launcher"] != nil }
        XCTAssertTrue(readLauncher)
    }

    func testAwayDigestNotInYoursOpensFromActivityOnPhone() throws {
        let scheduled = thread("sched-away", project: steve.folder, title: "Nightly check", status: .completed)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [scheduled],
            transcripts: ["sched-away": [Exchange(id: "e1", asker: .schedule, askedAt: start, ask: "Run nightly check", reply: "All green.", repliedAt: start)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(away: [.thread("sched-away")])
        )

        let activity = PhoneView(PhonePlace("activity", in: book), in: book, now: start, t3: [.mac: "env"])
        let row = try XCTUnwrap(activity.rows.first { $0.id == "sched-away" })
        let open = try XCTUnwrap(row.open)
        let destination = PhonePlace(open, in: book)
        XCTAssertEqual(destination.selection, .thread("sched-away", in: .activity))
    }
}
