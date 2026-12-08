import AppKit
import Foundation
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

private final class LoadingTestBackend: AgentBackend, ServerBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _threads: [AgentThread]? = []
    private var _fullWords: [String: [Exchange]] = [:]
    private var _tailWords: [String: [Exchange]] = [:]
    private var _schedules: [ScheduledTask]? = []
    private var _fullReads: [String] = []
    private var _latestReads: [String] = []
    private var _scheduleReads = 0
    private var _heldThreadIDs: Set<String> = []
    private var _holdAllThreads = false
    private var _holdSchedules = false
    private var _readGates: [CheckedContinuation<Void, Never>] = []
    private var _listGates: [CheckedContinuation<Void, Never>] = []
    private var _scheduleGates: [CheckedContinuation<Void, Never>] = []
    private var _repositories: [String: String] = [:]

    var threads: [AgentThread]? {
        get { lock.withLock { _threads } }
        set { lock.withLock { _threads = newValue } }
    }

    var schedules: [ScheduledTask]? {
        get { lock.withLock { _schedules } }
        set { lock.withLock { _schedules = newValue } }
    }

    var repositories: [String: String] {
        get { lock.withLock { _repositories } }
        set { lock.withLock { _repositories = newValue } }
    }

    var heldThreadIDs: Set<String> {
        get { lock.withLock { _heldThreadIDs } }
        set { lock.withLock { _heldThreadIDs = newValue } }
    }

    var holdAllThreads: Bool {
        get { lock.withLock { _holdAllThreads } }
        set { lock.withLock { _holdAllThreads = newValue } }
    }

    var holdSchedules: Bool {
        get { lock.withLock { _holdSchedules } }
        set { lock.withLock { _holdSchedules = newValue } }
    }

    var fullReads: [String] { lock.withLock { _fullReads } }
    var latestReads: [String] { lock.withLock { _latestReads } }
    var scheduleReads: Int { lock.withLock { _scheduleReads } }
    var heldReadCount: Int { lock.withLock { _readGates.count } }
    var heldListCount: Int { lock.withLock { _listGates.count } }
    var heldScheduleCount: Int { lock.withLock { _scheduleGates.count } }

    func set(_ exchanges: [Exchange], tail: [Exchange]? = nil, in threadID: String) {
        lock.withLock {
            _fullWords[threadID] = exchanges
            _tailWords[threadID] = tail ?? exchanges
        }
    }

    func releaseReads() {
        let gates = lock.withLock {
            let gates = _readGates
            _readGates = []
            _heldThreadIDs = []
            return gates
        }
        gates.forEach { $0.resume() }
    }

    func releaseLists() {
        let gates = lock.withLock {
            let gates = _listGates
            _listGates = []
            _holdAllThreads = false
            return gates
        }
        gates.forEach { $0.resume() }
    }

    func releaseSchedules() {
        let gates = lock.withLock {
            let gates = _scheduleGates
            _scheduleGates = []
            _holdSchedules = false
            return gates
        }
        gates.forEach { $0.resume() }
    }

    func allThreads() async -> [AgentThread]? {
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                if _holdAllThreads { _listGates.append(continuation) }
                return _holdAllThreads
            }
            if !held { continuation.resume() }
        }
        return lock.withLock { _threads }
    }

    func scheduledTasks() async -> [ScheduledTask]? {
        lock.withLock { _scheduleReads += 1 }
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                if _holdSchedules { _scheduleGates.append(continuation) }
                return _holdSchedules
            }
            if !held { continuation.resume() }
        }
        return lock.withLock { _schedules }
    }

    func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask {
        lock.withLock {
            var list = _schedules ?? []
            if let index = list.firstIndex(where: { $0.id == id }) {
                list[index].enabled = enabled
                _schedules = list
                return list[index]
            }
            let created = ScheduledTask(id: id, title: "Routine", projectID: "p", enabled: enabled, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: machine)
            list.append(created)
            _schedules = list
            return created
        }
    }

    func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask {
        lock.withLock {
            (_schedules ?? []).first(where: { $0.id == id }) ?? ScheduledTask(id: id, title: "Routine", projectID: "p", schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: machine)
        }
    }

    func transcript(threadID: String) async -> ThreadTranscript? {
        lock.withLock { _fullReads.append(threadID) }
        await waitIfHeld(threadID)
        return lock.withLock { _fullWords[threadID].map { ThreadTranscript(exchanges: $0) } ?? ThreadTranscript(exchanges: []) }
    }

    func latestTranscript(threadID: String) async -> ThreadTranscript? {
        lock.withLock { _latestReads.append(threadID) }
        await waitIfHeld(threadID)
        return lock.withLock { _tailWords[threadID].map { ThreadTranscript(exchanges: $0) } ?? ThreadTranscript(exchanges: []) }
    }

    private func waitIfHeld(_ threadID: String) async {
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                let isHeld = _heldThreadIDs.contains(threadID)
                if isHeld { _readGates.append(continuation) }
                return isHeld
            }
            if !held { continuation.resume() }
        }
    }

    func repository(atPath path: String) async -> String? {
        lock.withLock { _repositories[path] }
    }

    func projectPath(forRepository repository: String) async -> String? {
        lock.withLock { _repositories.first(where: { $0.value == repository })?.key }
    }

    func signedInUntil(tryingAgain: Bool) async throws -> Date? { nil }
    func projectID(forRepository repository: String) async throws -> String? { nil }
    func folder(forRepository repository: String) async throws -> String? { nil }
    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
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
final class ChannelLoadingAndActivityRowTests: XCTestCase {
    private let alpha = Kitten(name: "Alpha", role: "Helper", covers: "", folder: "/k/alpha")
    private let beta = Kitten(name: "Beta", role: "Builder", covers: "", folder: "/k/beta")
    private let baseTime = Date(timeIntervalSince1970: 1_795_723_200)

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    override func tearDown() {
        ActivityDiagnostics.reset()
        super.tearDown()
    }

    private func makeThread(_ id: String, folder: String? = "/k/alpha", status: AgentStatus = .completed, age: TimeInterval = 0) -> AgentThread {
        AgentThread(id: id, title: "Task \(id)", projectTitle: nil, status: status, model: "m", updatedAt: baseTime.addingTimeInterval(-age), projectPath: folder)
    }

    func testRecordAndActivityThreadsPublishBeforeSlowMovedTranscriptsFinish() async {
        let backend = LoadingTestBackend()
        let movedThreads = (0..<12).map { makeThread("m-\($0)", age: TimeInterval($0)) }
        let doingThread = makeThread("doing-1", folder: "/other/repo", status: .completed, age: 1)
        let activityThread = makeThread("act-1", folder: "/other/repo", status: .running, age: 1)
        backend.threads = movedThreads + [doingThread, activityThread]
        for item in movedThreads {
            backend.set([Exchange(id: "e-\(item.id)", asker: .you, askedAt: baseTime, ask: "Ask \(item.id)")], in: item.id)
        }
        backend.set([Exchange(id: "e-doing", asker: .you, askedAt: baseTime, ask: "Doing work")], in: "doing-1")
        backend.set([Exchange(id: "e-act", asker: .you, askedAt: baseTime, ask: "Activity work")], in: "act-1")
        backend.heldThreadIDs = Set(movedThreads.map(\.id))

        let routine = ScheduledTask(id: "rt-1", title: "Morning check", projectID: "p-a", projectPath: alpha.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac)
        let feed = ChannelFeed(backend: backend, kittens: { [alpha] in [alpha] }, gap: .seconds(60))
        defer { feed.close() }
        var books: [ChannelBook] = []
        feed.onChange = { books.append($0) }
        feed.waiting = { Waiting(shadesWork: [activityThread]) }
        feed.readRecord = { [alpha] _ in WorkRecord(doing: ["doing-1": alpha.id], schedules: [routine]) }

        _ = feed.open(threads: [])

        let publishedEarly = await until {
            guard let book = books.last else { return false }
            return book.schedules.map(\.id) == ["rt-1"]
                && book.issues.first?.threads.contains(where: { $0.id == "doing-1" }) == true
                && book.knows(thread: "m-0")
                && book.threads["act-1"]?.parent.text == "Activity work"
        }
        XCTAssertTrue(publishedEarly, "record, listed threads, and onlyInActivity transcripts must arrive without waiting for moved reads")
        XCTAssertGreaterThan(backend.heldReadCount, 0, "moved reads are still in flight")

        backend.releaseReads()
        let finished = await until { books.last?.isReading == false }
        XCTAssertTrue(finished)
    }

    func testViewingAQueuedMovedThreadReadsItImmediatelyWithoutWaitingForOffScreenReads() async {
        let backend = LoadingTestBackend()
        let offScreen = (0..<ChannelFeed.readsAtOnce).map { makeThread("alpha-\($0)", folder: alpha.folder, age: TimeInterval($0)) }
        let target = makeThread("beta-target", folder: beta.folder, age: 100)
        backend.threads = offScreen + [target]
        for item in offScreen {
            backend.set([Exchange(id: "e-\(item.id)", asker: .you, askedAt: baseTime, ask: "Offscreen \(item.id)")], in: item.id)
        }
        backend.set([
            Exchange(id: "e-first", asker: .you, askedAt: baseTime.addingTimeInterval(-10), ask: "First beta ask"),
            Exchange(id: "e-last", asker: .you, askedAt: baseTime, ask: "Latest beta ask"),
        ], tail: [
            Exchange(id: "e-last", asker: .you, askedAt: baseTime, ask: "Latest beta ask"),
        ], in: "beta-target")
        backend.heldThreadIDs = Set(offScreen.map(\.id))

        let feed = ChannelFeed(backend: backend, kittens: { [alpha, beta] in [alpha, beta] }, gap: .seconds(60))
        defer { feed.close() }
        var books: [ChannelBook] = []
        feed.onChange = { books.append($0) }
        _ = feed.open(threads: [])

        let held = await until { backend.heldReadCount == ChannelFeed.readsAtOnce }
        XCTAssertTrue(held)

        feed.lookingAt = .thread("beta-target", in: .channel(.of(beta)))
        let loadedViewed = await until {
            books.last?.threads["beta-target"]?.parent.text == "First beta ask"
        }
        XCTAssertTrue(loadedViewed, "opening a queued thread must load its full transcript immediately")
        XCTAssertEqual(backend.heldReadCount, ChannelFeed.readsAtOnce)
        XCTAssertTrue(backend.fullReads.contains("beta-target"))

        backend.releaseReads()
        let done = await until { books.last?.isReading == false }
        XCTAssertTrue(done)
    }

    func testBackgroundReadsUseLightweightLatestTranscriptAndViewingUpgradesToFullHistory() async {
        let backend = LoadingTestBackend()
        let bg = makeThread("bg", folder: alpha.folder, age: 10)
        let viewed = makeThread("viewed", folder: alpha.folder, age: 5)
        let activity = makeThread("act", folder: "/other/repo", status: .running, age: 1)
        backend.threads = [bg, viewed, activity]

        func makeExchanges(_ prefix: String) -> (full: [Exchange], tail: [Exchange]) {
            let all = (0..<6).map { index in
                Exchange(
                    id: "\(prefix)-\(index)",
                    asker: .you,
                    askedAt: baseTime.addingTimeInterval(TimeInterval(index)),
                    ask: index == 0 ? "Origin \(prefix)" : "Turn \(index) \(prefix)",
                    reply: "Reply \(index) \(prefix)",
                    repliedAt: baseTime.addingTimeInterval(TimeInterval(index))
                )
            }
            return (all, Array(all.suffix(2)))
        }

        let bgEx = makeExchanges("bg")
        let viewedEx = makeExchanges("viewed")
        let actEx = makeExchanges("act")
        backend.set(bgEx.full, tail: bgEx.tail, in: "bg")
        backend.set(viewedEx.full, tail: viewedEx.tail, in: "viewed")
        backend.set(actEx.full, tail: actEx.tail, in: "act")

        let feed = ChannelFeed(backend: backend, kittens: { [alpha] in [alpha] }, gap: .seconds(60))
        defer { feed.close() }
        var books: [ChannelBook] = []
        feed.onChange = { books.append($0) }
        feed.waiting = { Waiting(shadesWork: [activity]) }
        feed.lookingAt = .thread("viewed", in: .channel(.of(alpha)))

        _ = feed.open(threads: [])
        let initialReady = await until {
            books.last?.isReading == false && books.last?.threads["act"] != nil
        }
        XCTAssertTrue(initialReady)

        XCTAssertEqual(backend.fullReads, ["viewed"])
        XCTAssertEqual(Set(backend.latestReads), ["bg", "act"])
        XCTAssertEqual(books.last?.threads["viewed"]?.parent.text, "Origin viewed")
        XCTAssertEqual(books.last?.threads["bg"]?.latest.text, "Reply 5 bg")
        XCTAssertEqual(books.last?.threads["act"]?.latest.text, "Reply 5 act")

        feed.lookingAt = .thread("bg", in: .channel(.of(alpha)))
        let upgraded = await until { books.last?.threads["bg"]?.parent.text == "Origin bg" }
        XCTAssertTrue(upgraded, "opening a background-loaded thread upgrades it to full history on demand")
        XCTAssertEqual(backend.fullReads.filter { $0 == "bg" }.count, 1)

        feed.lookingAt = .channel(.of(alpha))
        feed.lookingAt = .thread("bg", in: .channel(.of(alpha)))
        XCTAssertEqual(backend.fullReads.filter { $0 == "bg" }.count, 1, "already-upgraded thread does not re-fetch full history until updated")
    }

    func testBothMachinesWakesChannelFeedWhenServerThreadsAndSchedulesArrive() async {
        let mac = LoadingTestBackend()
        let server = LoadingTestBackend()
        mac.repositories = [alpha.folder: "github.com/example/kitten-alpha"]
        server.repositories = ["/home/example/kittens/alpha": "github.com/example/kitten-alpha"]

        let macThread = makeThread("mac-t", folder: alpha.folder)
        let srvThread = makeThread("srv-t", folder: "/home/example/kittens/alpha")
        mac.threads = [macThread]
        mac.set([Exchange(id: "e-mac", asker: .you, askedAt: baseTime, ask: "Mac ask")], in: "mac-t")
        server.threads = [srvThread]
        server.set([Exchange(id: "e-srv", asker: .you, askedAt: baseTime, ask: "Server ask")], in: "srv-t")

        let macTask = ScheduledTask(id: "mac-r", title: "Mac job", projectID: "pm", projectPath: alpha.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac)
        let srvTask = ScheduledTask(id: "srv-r", title: "Server job", projectID: "ps", projectPath: "/home/example/kittens/alpha", enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac)
        mac.schedules = [macTask]
        server.schedules = [srvTask]
        server.holdAllThreads = true
        server.holdSchedules = true

        let both = BothMachines(mac: mac, server: server)
        let log = Log()
        let stage = FakeStage(log: log)
        let controller = AppController(
            dependencies: AppDependencies(
                backend: both,
                server: both,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [alpha] in [alpha] }
            ),
            stage: stage,
            now: { [baseTime] in baseTime }
        )
        defer { controller.channelsClosed() }

        controller.channelsPressed()
        let macLoaded = await until {
            stage.channelsUpdated.last?.isReading == false
                && stage.channelsUpdated.last?.threads["mac-t"] != nil
                && server.heldListCount == 1
                && server.heldScheduleCount == 1
        }
        XCTAssertTrue(macLoaded)
        XCTAssertNil(stage.channelsUpdated.last?.threads["srv-t"])
        XCTAssertEqual(stage.channelsUpdated.last?.schedules.map(\.id), ["mac-r"])

        server.releaseLists()
        server.releaseSchedules()
        let serverWoke = await until {
            guard let book = stage.channelsUpdated.last else { return false }
            return book.threads["srv-t"]?.parent.text == "Server ask"
                && Set(book.schedules.map(\.id)) == ["mac-r", "srv-r"]
        }
        XCTAssertTrue(serverWoke, "server thread list and schedules must wake ChannelFeed immediately without waiting for the quiet cycle")
    }

    func testWorkRecordCachesScheduledTasksAcrossPassesAndInvalidatesOnRefreshAndMutation() async {
        let backend = LoadingTestBackend()
        let routine = ScheduledTask(id: "r-1", title: "Check", projectID: "p", projectPath: alpha.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac)
        backend.schedules = [routine]
        var clock = baseTime

        let log = Log()
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [alpha] in [alpha] }
            ),
            stage: FakeStage(log: log),
            now: { clock }
        )

        let first = await controller.workRecord(of: [])
        XCTAssertEqual(first.schedules?.map(\.enabled), [true])
        XCTAssertEqual(backend.scheduleReads, 1)

        clock = clock.addingTimeInterval(5)
        let second = await controller.workRecord(of: [])
        XCTAssertEqual(second.schedules?.map(\.enabled), [true])
        XCTAssertEqual(backend.scheduleReads, 1, "workRecord reuses cached schedules within TTL")

        controller.messagesAction(.setRoutineEnabled(id: "r-1", enabled: false, machine: .mac))
        let mutated = await until { controller.cachedWorkRecordSchedules?.tasks.first?.enabled == false }
        XCTAssertTrue(mutated)
        let afterMutation = await controller.workRecord(of: [])
        XCTAssertEqual(afterMutation.schedules?.map(\.enabled), [false])
        XCTAssertEqual(backend.scheduleReads, 1, "mutation updates cache in place without redundant fetch")

        controller.messagesAction(.refreshRoutines)
        let afterRefresh = await controller.workRecord(of: [])
        XCTAssertEqual(afterRefresh.schedules?.map(\.enabled), [false])
        XCTAssertEqual(backend.scheduleReads, 2, "explicit refresh invalidates cache immediately")

        clock = clock.addingTimeInterval(controller.workRecordSchedulesTTL + 1)
        _ = await controller.workRecord(of: [])
        XCTAssertEqual(backend.scheduleReads, 3, "TTL expiry fetches fresh schedules")
    }

    func testPrioritiesReadSkipsDiskReadsWhenUnchangedAndReloadsOnEdit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("priorities-cache-\(UUID().uuidString)")
        let kittenDir = root.appendingPathComponent("alpha")
        try FileManager.default.createDirectory(at: kittenDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let focusURL = root.appendingPathComponent("FOCUS.md")
        let backlogURL = kittenDir.appendingPathComponent("backlog.md")
        try "## Right now\nShip fast\n".write(to: focusURL, atomically: true, encoding: .utf8)
        try "## Doing\n- First item · thread t-1\n".write(to: backlogURL, atomically: true, encoding: .utf8)

        let kitten = Kitten(name: "Alpha", role: "Helper", covers: "", folder: kittenDir.path)
        Priorities.resetDiskReadCount()

        let first = Priorities.read(for: [kitten], in: root)
        XCTAssertEqual(first.focus, "Ship fast")
        XCTAssertEqual(first.backlogs[kitten.id]?.doing, ["t-1"])
        XCTAssertEqual(Priorities.diskReadCount, 2)

        let second = Priorities.read(for: [kitten], in: root)
        XCTAssertEqual(second, first)
        XCTAssertEqual(Priorities.diskReadCount, 2, "unchanged files skip disk read and parse")

        try "## Doing\n- First item · thread t-1\n- Second item · thread t-2\n".write(to: backlogURL, atomically: true, encoding: .utf8)
        let third = Priorities.read(for: [kitten], in: root)
        XCTAssertEqual(third.backlogs[kitten.id]?.doing, ["t-1", "t-2"])
        XCTAssertEqual(Priorities.diskReadCount, 3, "only the edited file is re-read")
    }

    func testActivityBoardRowKeepsActionButtonsValidAcrossReparentingTextSizeChangesAndClicks() throws {
        let savedSize = MessagesInk.textSize
        let savedFont = MessagesInk.fontFamily
        defer {
            MessagesInk.textSize = savedSize
            MessagesInk.fontFamily = savedFont
        }
        MessagesInk.textSize = .small
        MessagesInk.fontFamily = Settings.defaultMessagesFont

        let entry = InboxEntry(
            id: "dec-1",
            kind: .decision,
            text: "This is a detailed summary line that spans more than two lines when rendered next to Done, Reply, and overflow buttons so expanding reveals the third line.",
            threadID: "t-dec",
            threadTitle: "Alpha: Review deployment",
            at: baseTime.addingTimeInterval(-300)
        )
        let thread = makeThread("t-dec", folder: alpha.folder, status: .completed)
        let inProgressThread = makeThread("t-run", folder: alpha.folder, status: .running)

        let book1 = ChannelBook.build(
            kittens: [alpha],
            threads: [thread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(reports: [entry]),
            now: baseTime
        )

        let size = NSSize(width: 900, height: 720)
        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let page = ActivityPageView(frame: NSRect(origin: .zero, size: size))
        page.now = { [baseTime] in baseTime }
        window.contentView = page
        Press.keyWindow = window
        defer { Press.keyWindow = nil }

        var actions: [MessagesAction] = []
        var opened: [(String, Bool)] = []
        page.onAction = { actions.append($0) }
        page.onOpen = { threadID, _, typing, _ in opened.append((threadID, typing)) }

        page.show(book1)
        page.layoutSubtreeIfNeeded()

        let row1 = try XCTUnwrap(page.allBoardRows.first { $0.rowID == "dec-1" })
        XCTAssertEqual(row1.buttons.count, 2)
        XCTAssertNotNil(row1.overflowButton)
        XCTAssertEqual(row1.auditActionButtons(), [])
        XCTAssertTrue(row1.wantsLayer)
        for button in row1.buttons {
            XCTAssertTrue(button.hasValidFaceFrame)
            XCTAssertTrue(button.hasValidSurfaceFrame)
        }

        let book2 = ChannelBook.build(
            kittens: [alpha],
            threads: [thread, inProgressThread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(reports: [entry]),
            now: baseTime
        )
        page.show(book2)
        page.layoutSubtreeIfNeeded()

        let row2 = try XCTUnwrap(page.allBoardRows.first { $0.rowID == "dec-1" })
        XCTAssertTrue(row2 === row1, "matching spec reuses cached row")
        XCTAssertTrue(row2.reusedFromCache)
        XCTAssertEqual(row2.auditActionButtons(), [])

        let doneHit = try Press.hit(row2.buttons[0])
        XCTAssertTrue(doneHit === row2.buttons[0])
        try Press.click(row2.buttons[0])
        XCTAssertEqual(actions, [.inbox(.done(id: "dec-1"))])

        let replyHit = try Press.hit(row2.buttons[1])
        XCTAssertTrue(replyHit === row2.buttons[1])
        try Press.click(row2.buttons[1])
        XCTAssertEqual(opened.first?.0, "t-dec")
        XCTAssertEqual(opened.first?.1, true)

        MessagesInk.textSize = .large
        page.show(book2)
        page.layoutSubtreeIfNeeded()

        let row3 = try XCTUnwrap(page.allBoardRows.first { $0.rowID == "dec-1" })
        XCTAssertFalse(row3 === row2, "textSize change must invalidate boardRowCache even without restyle()")
        XCTAssertEqual(row3.auditActionButtons(), [])
    }

    func testActivityDiagnosticsDetectsRepairsAndReportsPrivacySafeHealthAdvice() throws {
        ActivityDiagnostics.reset()
        let row = ActivityBoardRow(
            id: "diag-1",
            symbol: "doc.text",
            title: "Sensitive title never logged",
            detail: "Sensitive detail never logged",
            isStopped: true,
            actions: [
                ActivityRowAction(title: "Done", style: .outlined) {},
                ActivityRowAction(title: "Reply", style: .filled) {},
            ],
            overflowEntries: [.action(.init(title: "View thread", symbol: "bubble.left", run: {}))]
        )
        row.frame = NSRect(x: 0, y: 0, width: 684, height: row.naturalHeight(width: 684))
        row.buttons[0].isHidden = true
        row.buttons[1].removeFromSuperview()
        row.needsLayout = true
        row.layoutSubtreeIfNeeded()

        let summary = try XCTUnwrap(ActivityDiagnostics.summary)
        XCTAssertEqual(summary.count, 1)
        XCTAssertTrue(summary.kinds.contains(ActivityBoardRow.LayoutAnomaly.hiddenButton.rawValue))
        XCTAssertTrue(summary.kinds.contains(ActivityBoardRow.LayoutAnomaly.detachedButton.rawValue))

        XCTAssertFalse(row.buttons[0].isHidden, "self-heal unhides button")
        XCTAssertTrue(row.buttons[1].superview === row, "self-heal re-attaches detached button")
        XCTAssertEqual(row.auditActionButtons(), [], "row is clean after self-heal")

        var facts = HealthFacts()
        facts.activityLayoutAnomalies = summary
        let findings = HealthCheck.findings(from: facts)
        let finding = try XCTUnwrap(findings.first { $0.check == HealthCheck.activityLayout })
        XCTAssertTrue(finding.advice)
        XCTAssertFalse(finding.ok)
        XCTAssertFalse((finding.problem ?? "").contains("Sensitive"))
        let report = HealthCheck.report(findings, pid: 1, version: "test", at: baseTime)
        XCTAssertTrue(report.ok, "activity layout diagnostic is advice-only and never fails health ok")
    }
}
