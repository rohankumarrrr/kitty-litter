import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

private final class Wave4ConfirmBackend: AgentBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _threads: [AgentThread] = []
    private var _words: [String: [Exchange]] = [:]
    private var _latestReads: [String] = []
    private var _allThreadsCalls = 0

    var threads: [AgentThread] {
        get { lock.withLock { _threads } }
        set { lock.withLock { _threads = newValue } }
    }

    var latestReads: [String] { lock.withLock { _latestReads } }
    var allThreadsCalls: Int { lock.withLock { _allThreadsCalls } }

    func set(_ exchanges: [Exchange], in threadID: String) {
        lock.withLock { _words[threadID] = exchanges }
    }

    func allThreads() async -> [AgentThread]? {
        lock.withLock {
            _allThreadsCalls += 1
            return _threads
        }
    }

    func exchanges(threadID: String) async -> [Exchange]? {
        lock.withLock { _words[threadID] ?? [] }
    }

    func transcript(threadID: String) async -> ThreadTranscript? {
        await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0) }
    }

    func latestTranscript(threadID: String) async -> ThreadTranscript? {
        lock.withLock {
            _latestReads.append(threadID)
            return ThreadTranscript(exchanges: _words[threadID] ?? [])
        }
    }

    func connect() async throws {}
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func watchThreads() -> AsyncStream<[AgentThread]> { AsyncStream { $0.finish() } }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {}
    func archive(threadID: String) async throws {}
    func settle(threadID: String) async throws {}
    func open(threadID: String) async throws {}
}

@MainActor
final class Wave4SendDeliveryTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Work", covers: "", folder: "/k/steve")
    private let baseTime = Date(timeIntervalSince1970: 1_767_268_800)

    func testConfirmSentDeliversOfficialMessageWithoutWaitingForFeedGap() async throws {
        let backend = Wave4ConfirmBackend()
        let thread = AgentThread(id: "t-1", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseTime, projectPath: steve.folder)
        backend.threads = [thread]
        let first = Exchange(id: "e1", asker: .you, askedAt: baseTime, ask: "Start")
        backend.set([first], in: "t-1")

        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .seconds(60))
        defer { feed.close() }
        var books: [ChannelBook] = []
        feed.onChange = { books.append($0) }
        _ = feed.open(threads: [thread])
        let initialDone = await until { books.last?.isReading == false }
        XCTAssertTrue(initialDone)
        let listingsBefore = backend.allThreadsCalls

        let optimistic = ChannelMessage(exchangeID: "sent-1", kind: .ask, speaker: .you, text: "Follow up", at: baseTime.addingTimeInterval(2), threadID: "t-1", threadTitle: "Work", isSending: true)
        feed.sent(optimistic, in: .of(steve), isReply: true)
        XCTAssertEqual(books.last?.threads["t-1"]?.latest.isSending, true)
        XCTAssertEqual(books.last?.threads["t-1"]?.latest.exchangeID, "sent-1")

        backend.set([first, Exchange(id: "e2", asker: .you, askedAt: baseTime.addingTimeInterval(2), ask: "Follow up")], in: "t-1")
        feed.confirmSent(in: "t-1")
        let confirmed = await until(seconds: 2) {
            books.last?.threads["t-1"]?.messages.contains { $0.exchangeID == "e2" && !$0.isSending } == true
        }
        XCTAssertTrue(confirmed)
        XCTAssertEqual(backend.allThreadsCalls, listingsBefore)
        XCTAssertTrue(backend.latestReads.contains("t-1"))
    }

    func testNewThreadDeliversWhetherThreadsChangedArrivesBeforeOrAfterStarted() async throws {
        for threadsChangedFirst in [true, false] {
            let backend = Wave4ConfirmBackend()
            let existing = AgentThread(id: "t-old", title: "Old", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseTime, projectPath: steve.folder)
            backend.threads = [existing]
            backend.set([Exchange(id: "e0", asker: .you, askedAt: baseTime, ask: "Old")], in: "t-old")

            let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .seconds(60))
            defer { feed.close() }
            var books: [ChannelBook] = []
            feed.onChange = { books.append($0) }
            _ = feed.open(threads: [existing])
            let ready = await until { books.last?.isReading == false }
            XCTAssertTrue(ready)

            let sentAt = baseTime.addingTimeInterval(5)
            let optimistic = ChannelMessage(exchangeID: "sent-new", kind: .ask, speaker: .you, text: "Brand new topic", at: sentAt, threadID: "", threadTitle: "", isSending: true)
            feed.sent(optimistic, in: .of(steve), startsThread: true)

            let created = AgentThread(id: "t-new", title: "Brand new topic", projectTitle: "Steve", status: .running, model: "m", updatedAt: sentAt, projectPath: steve.folder)
            backend.threads = [created, existing]
            backend.set([Exchange(id: "e-official", asker: .you, askedAt: sentAt, ask: "Brand new topic")], in: "t-new")

            if threadsChangedFirst {
                feed.threadsChanged(backend.threads)
                feed.started("sent-new", in: "t-new", title: "Brand new topic")
            } else {
                feed.started("sent-new", in: "t-new", title: "Brand new topic")
                feed.threadsChanged(backend.threads)
            }

            let delivered = await until(seconds: 2) {
                guard let thread = books.last?.threads["t-new"] else { return false }
                return thread.parent.exchangeID == "e-official" && !thread.parent.isSending && thread.parent.text == "Brand new topic"
            }
            XCTAssertTrue(delivered, "failed when threadsChangedFirst=\(threadsChangedFirst)")
        }
    }

    func testFreshReplyDistinguishesCacheMissFromFreshNilReplyAndReply() async {
        let backend = Wave4ConfirmBackend()
        let replied = AgentThread(id: "t-replied", title: "Replied", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseTime, projectPath: steve.folder)
        let unanswered = AgentThread(id: "t-unanswered", title: "Unanswered", projectTitle: "Steve", status: .running, model: "m", updatedAt: baseTime, projectPath: steve.folder)
        let unread = AgentThread(id: "t-unread", title: "Unread", projectTitle: "Other", status: .completed, model: "m", updatedAt: baseTime, projectPath: "/elsewhere")
        backend.threads = [replied, unanswered, unread]
        backend.set([Exchange(id: "e1", asker: .you, askedAt: baseTime, ask: "Q", reply: "All done.", repliedAt: baseTime)], in: "t-replied")
        backend.set([Exchange(id: "e2", asker: .you, askedAt: baseTime, ask: "Working")], in: "t-unanswered")

        let feed = ChannelFeed(backend: backend, kittens: { [steve] in [steve] }, gap: .seconds(60))
        defer { feed.close() }
        _ = feed.open(threads: backend.threads)
        let ready = await until { feed.passes >= 1 }
        XCTAssertTrue(ready)

        XCTAssertEqual(feed.freshReply(for: replied), .some("All done."))
        XCTAssertEqual(feed.freshReply(for: unanswered), .some(nil))
        XCTAssertNil(feed.freshReply(for: unread))

        var moved = replied
        moved.updatedAt = baseTime.addingTimeInterval(10)
        XCTAssertNil(feed.freshReply(for: moved))
    }

    func testInboxWriterOffloadsCoalescesAndFlushesLatestState() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wave4-inbox-writer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("inbox.json")
        let writer = InboxWriter(file: file)

        var inbox = Inbox(since: baseTime)
        for i in 0..<25 {
            inbox.recordRoute(ShadesRoute(id: "r-\(i)", asked: "Question \(i)", at: baseTime.addingTimeInterval(Double(i)), kind: .answered, answer: "Answer \(i)"))
            writer.schedule(inbox)
        }
        writer.flush()

        let loaded = Inbox.load(from: file, now: baseTime)
        XCTAssertEqual(loaded.shadesRoutes.count, 25)
        XCTAssertEqual(loaded.shadesRoutes.last?.id, "r-24")
        XCTAssertFalse(writer.saveFailed)
    }
}
