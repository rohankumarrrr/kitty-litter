import CryptoKit
import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class QuietPhoneTests: XCTestCase {
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var clock = Date(timeIntervalSince1970: 100_000)
    private var atMac = true
    private var kittens: [Kitten] = []
    private var notified: [NeedsYouAlert] = []
    private var pushed: [URLRequest] = []
    private var savedHold = PhonePushHold()
    private var keys = MemoryPhoneKeys()
    private var controller: AppController!

    private let steve = Kitten(name: "Steve", role: "Careers", covers: "jobs", folder: "/k/steve")
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "the app", folder: "/k/clawde", seesScreen: false, usesInbox: true)
    private let subscription = WebPush.Subscription(
        endpoint: "https://web.push.apple.com/quiet-phone-test",
        p256dh: WebPush.string(P256.KeyAgreement.PrivateKey().publicKey.x963Representation),
        auth: WebPush.string(Data(repeating: 9, count: 16))
    )

    override func setUp() async throws {
        kittens = [steve, clawde]
        savedHold = PhonePushHold()
        keys = MemoryPhoneKeys()
        pushed = []
        notified = []
        atMac = true
        controller = makeController(hold: PhonePushHold())
    }

    override func tearDown() async throws {
        controller.phonePushTask?.cancel()
        controller.stopPhone()
    }

    private func makeController(hold: PhonePushHold, notifyFinished: FinishedNotifications = .off) -> AppController {
        stage = FakeStage(log: Log())
        backend = FakeBackend()
        var settings = Settings()
        settings.phone = true
        settings.notifyFinished = notifyFinished
        settings.quickMode = .approvalRequired
        let created = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { _ in },
                notify: { [unowned self] in self.notified.append($0) },
                phoneKeys: keys,
                servePhone: { _ in "https://mac.example.ts.net:4797" },
                stopServingPhone: {},
                sendPush: { [unowned self] request in
                    self.pushed.append(request)
                    return 201
                },
                isAtMac: { [unowned self] in self.atMac },
                phonePushHold: hold,
                savePhonePushHold: { [unowned self] in self.savedHold = $0.kept }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        created.threadListWait = 0
        created.reportDelay = 0
        created.phone = PhoneLink(
            keys: keys,
            grace: 0,
            hold: { nil },
            release: {},
            act: { [weak created] in created?.messagesAction($0) },
            sendPush: { [unowned self] request in
                self.pushed.append(request)
                return 201
            },
            now: { [unowned self] in self.clock }
        )
        _ = created.phone?.pushes.subscribe(subscription)
        return created
    }

    private func work(_ id: String, of kitten: Kitten? = nil, status: AgentStatus = .completed, machine: Machine = .mac, startedByAgent: Bool = false) -> AgentThread {
        var thread = AgentThread(
            id: id,
            title: "\(kitten?.name ?? "Work"): \(id)",
            projectTitle: nil,
            status: status,
            model: "m",
            updatedAt: clock,
            projectPath: kitten?.folder,
            lastRunID: "run-\(id)",
            lastRunEndedAt: clock,
            startedByAgent: startedByAgent
        )
        thread.machine = machine
        return thread
    }

    private func approvalThread(_ requestID: String, threadID: String = "t1", of kitten: Kitten? = nil, machine: Machine = .mac) -> AgentThread {
        var thread = work(threadID, of: kitten ?? steve, status: .waitingForApproval, machine: machine)
        thread.pendingApprovals = [
            ApprovalRequest(id: requestID, threadID: threadID, threadTitle: thread.title, kind: .command, summary: "swift test", createdAt: clock),
        ]
        return thread
    }

    private func questionThread(_ questionID: String, threadID: String = "tq", of kitten: Kitten? = nil) -> AgentThread {
        var thread = work(threadID, of: kitten ?? steve, status: .waitingForApproval)
        thread.pendingQuestion = AgentQuestion(id: questionID, threadID: threadID, threadTitle: thread.title, text: "Pick one", options: ["Yes"], askedAt: clock)
        return thread
    }

    private func finish(_ thread: AgentThread, report: String = "Done.", sorted: String? = nil) async {
        backend.reports[thread.id] = report
        if let sorted { backend.replies.append([.finished(fullText: sorted)]) }
        var running = thread
        running.status = .running
        let others = controller.latestThreads.filter { $0.id != thread.id }
        controller.threadsChanged(others + [running])
        controller.threadsChanged(others + [thread])
        await controller.reading[thread.id]?.value
        await controller.replyTask?.value
        await until { self.controller.readers[thread.id] == nil }
    }

    func testAtMacHoldsPhonePushForTheDelayThenSendsOnce() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1")])

        XCTAssertEqual(notified.map(\.id), ["r1"], "Mac still notifies right away")
        XCTAssertTrue(pushed.isEmpty, "phone waits while at the Mac")
        XCTAssertEqual(controller.phonePushHold.waiting.map(\.alert.id), ["r1"])

        clock = clock.addingTimeInterval(30)
        controller.flushPhonePushes()
        XCTAssertTrue(pushed.isEmpty, "still inside the minute wait")

        clock = clock.addingTimeInterval(30)
        controller.flushPhonePushes()
        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        controller.flushPhonePushes()
        controller.macLeft()
        XCTAssertEqual(pushed.count, 1, "never pushed twice")
    }

    func testAwayFromMacPushesImmediately() async {
        atMac = false
        controller.threadsChanged([approvalThread("r1")])

        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
    }

    func testAnsweringOnMacOrPhoneDropsWaitingPush() async {
        atMac = true
        let thread = approvalThread("r1")
        controller.threadsChanged([thread])
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)

        controller.answer(thread.pendingApprovals[0], .accept)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        let question = questionThread("q1")
        controller.threadsChanged([question])
        XCTAssertEqual(controller.phonePushHold.waiting.map(\.alert.id), ["q1"])

        controller.messagesAction(.answer(question.pendingQuestion!, [["Yes"]]))
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        clock = clock.addingTimeInterval(120)
        controller.flushPhonePushes()
        XCTAssertTrue(pushed.isEmpty)
    }

    func testOpeningOrSeeingInFrontDropsWaitingPushWhileKeepingUnreadDoesNot() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1", threadID: "t1")])
        controller.showInMessages("t1")
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        controller.threadsChanged([approvalThread("r2", threadID: "t2")])
        controller.openThread("t2")
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        controller.threadsChanged([approvalThread("r3", threadID: "t3")])
        controller.macSaw(.thread("t3", in: .channel(.of(steve))), keepingUnread: ["t3"])
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1, "explicitly kept unread stays waiting")

        controller.macSaw(.thread("t3", in: .channel(.of(steve))), keepingUnread: [])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        controller.threadsChanged([approvalThread("r4", threadID: "t4")])
        controller.macSaw(.activity, keepingUnread: [])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty, "seeing Activity drops waiting approval")

        clock = clock.addingTimeInterval(120)
        controller.flushPhonePushes()
        XCTAssertTrue(pushed.isEmpty)
    }

    func testVisitingOrReplyingInT3DropsWaitingPush() async {
        atMac = true
        var thread = approvalThread("r1", threadID: "t1")
        controller.threadsChanged([thread])
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)

        clock = clock.addingTimeInterval(15)
        thread.lastVisitedAt = clock
        controller.threadsChanged([thread])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        var second = approvalThread("r2", threadID: "t2")
        controller.threadsChanged([second])
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)

        clock = clock.addingTimeInterval(15)
        second.lastWordsFromYouAt = clock
        controller.threadsChanged([second])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
    }

    func testWithdrawnAlertDropsWaitingPush() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1", threadID: "t1")])
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)

        controller.threadsChanged([work("t1", of: steve, status: .running)])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        clock = clock.addingTimeInterval(120)
        controller.flushPhonePushes()
        XCTAssertTrue(pushed.isEmpty)
    }

    func testNewerAlertOnSameThreadReplacesWaitingPush() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1", threadID: "t1")])
        XCTAssertEqual(controller.phonePushHold.waiting.map(\.alert.id), ["r1"])

        clock = clock.addingTimeInterval(20)
        controller.threadsChanged([approvalThread("r2", threadID: "t1")])
        XCTAssertEqual(controller.phonePushHold.waiting.map(\.alert.id), ["r2"])

        clock = clock.addingTimeInterval(60)
        controller.flushPhonePushes()
        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)
    }

    func testMacLockOrSleepFlushesOnceAndNeverDoubles() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1", threadID: "t1")])
        XCTAssertTrue(pushed.isEmpty)

        clock = clock.addingTimeInterval(10)
        atMac = false
        controller.macLeft()
        controller.macLeft()
        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)

        clock = clock.addingTimeInterval(120)
        atMac = true
        controller.macWoke()
        XCTAssertEqual(pushed.count, 1)
    }

    func testAppRestartPreservesWaitingPushAndNeverDoublesAfterSend() async {
        atMac = true
        let open = approvalThread("r1", threadID: "t1")
        controller.threadsChanged([open])
        XCTAssertEqual(savedHold.waiting.map(\.alert.id), ["r1"])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-phone-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try? savedHold.save(to: file)

        clock = clock.addingTimeInterval(20)
        controller.stopPhone()
        controller = makeController(hold: PhonePushHold.load(from: file))
        XCTAssertEqual(controller.phonePushHold.waiting.first?.needsRevalidate, true)

        controller.threadsChanged([open])
        XCTAssertEqual(controller.phonePushHold.waiting.first?.needsRevalidate, false)
        XCTAssertTrue(pushed.isEmpty, "still inside the original minute")

        clock = clock.addingTimeInterval(40)
        controller.flushPhonePushes()
        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)

        try? savedHold.save(to: file)
        controller.stopPhone()
        controller = makeController(hold: PhonePushHold.load(from: file))
        controller.threadsChanged([open])
        clock = clock.addingTimeInterval(60)
        controller.flushPhonePushes()
        XCTAssertEqual(pushed.count, 1, "restarting after send never double-pushes")
    }

    func testAppRestartDropsWaitingPushAlreadyAnsweredWhileDown() async {
        atMac = true
        let open = approvalThread("r1", threadID: "t1")
        controller.threadsChanged([open])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-phone-drop-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try? savedHold.save(to: file)

        clock = clock.addingTimeInterval(70)
        controller.stopPhone()
        controller = makeController(hold: PhonePushHold.load(from: file))
        controller.threadsChanged([work("t1", of: steve, status: .completed)])
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
        XCTAssertTrue(pushed.isEmpty)
    }

    func testPolicyChangesDuringWaitCancelWaitingPush() async {
        atMac = true
        controller.threadsChanged([approvalThread("r1", threadID: "t1")])
        controller.setDoNotDisturb(true)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
        XCTAssertTrue(controller.away.contains(.approval("r1")))
        controller.setDoNotDisturb(false)

        controller.threadsChanged([approvalThread("r2", threadID: "t2")])
        controller.setNotifications(ChannelNotifications(muted: true), for: .of(steve))
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
        controller.setNotifications(ChannelNotifications(), for: .of(steve))

        controller.threadsChanged([approvalThread("r3", threadID: "t3")])
        controller.lockdownPicked(clawde)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
        controller.lockdownOff()

        controller.threadsChanged([approvalThread("r4", threadID: "t4")])
        var off = controller.settings
        off.phone = false
        controller.apply(off)
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)

        clock = clock.addingTimeInterval(120)
        controller.flushPhonePushes()
        XCTAssertTrue(pushed.isEmpty)
    }

    func testWhenAwayFinishedPushesOnlyAskedByYouAndOnlyWhenAway() async {
        var settings = controller.settings
        settings.notifyFinished = .whenAway
        controller.apply(settings)

        let mine = work("mine-away", of: steve)
        backend.said[mine.id] = [Exchange(id: "e1", asker: .you, askedAt: clock, ask: "Check my resume", opensRun: mine.lastRunID)]
        atMac = false
        await finish(mine, report: "Done.")
        await until { self.pushed.count == 1 }
        XCTAssertTrue(notified.isEmpty, "whenAway stays quiet on Mac")
        XCTAssertEqual(pushed.count, 1)

        let scheduled = work("sched-away", of: steve)
        backend.said[scheduled.id] = [Exchange(id: "e2", asker: .schedule, askedAt: clock, ask: "Daily check", opensRun: scheduled.lastRunID)]
        await finish(scheduled, report: "Checked.")
        XCTAssertEqual(pushed.count, 1, "scheduled routines don't buzz under whenAway")

        let worker = work("worker-away", of: steve, startedByAgent: true)
        backend.said[worker.id] = [Exchange(id: "e3", asker: .agent(threadID: "boss"), askedAt: clock, ask: "Subtask", opensRun: worker.lastRunID)]
        await finish(worker, report: "Subtask done.")
        XCTAssertEqual(pushed.count, 1, "agent-launched workers don't buzz under whenAway")

        let reportWake = work("report-wake", of: steve)
        backend.said[reportWake.id] = [Exchange(id: "e4", asker: .you, askedAt: clock, passesOnReportOf: "child", opensRun: reportWake.lastRunID)]
        await finish(reportWake, report: "Noted.")
        XCTAssertEqual(pushed.count, 1, "worker report wakes don't buzz under whenAway")

        atMac = true
        let stayedAtMac = work("mine-at-mac", of: steve)
        backend.said[stayedAtMac.id] = [Exchange(id: "e5", asker: .you, askedAt: clock, ask: "Tidy this", opensRun: stayedAtMac.lastRunID)]
        await finish(stayedAtMac, report: "Tidied.")
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)
        clock = clock.addingTimeInterval(65)
        controller.flushPhonePushes()
        XCTAssertTrue(controller.phonePushHold.waiting.isEmpty)
        XCTAssertEqual(pushed.count, 1, "stayed at Mac so whenAway dropped silently")

        let walkedAway = work("mine-walked-away", of: steve)
        backend.said[walkedAway.id] = [Exchange(id: "e6", asker: .you, askedAt: clock, ask: "Run build", opensRun: walkedAway.lastRunID)]
        await finish(walkedAway, report: "Built.")
        XCTAssertEqual(controller.phonePushHold.waiting.count, 1)
        atMac = false
        controller.macLeft()
        await until { self.pushed.count == 2 }
        XCTAssertEqual(pushed.count, 2, "locking or walking away during the minute sends it")
    }

    func testServerThreadFollowsTheSameQuietPhoneRules() async {
        atMac = true
        let remote = approvalThread("rs1", threadID: "remote-1", of: steve, machine: .server)
        controller.threadsChanged([remote])
        XCTAssertTrue(pushed.isEmpty, "server thread waits while at Mac")
        XCTAssertEqual(controller.phonePushHold.waiting.map(\.alert.id), ["rs1"])

        atMac = false
        controller.macLeft()
        await until { self.pushed.count == 1 }
        XCTAssertEqual(pushed.count, 1)
    }

    func testMacPresenceRules() {
        XCTAssertTrue(MacPresence.isAtMac(idleSeconds: 10, screenLocked: false, consoleActive: true, displayAsleep: false, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: 120, screenLocked: false, consoleActive: true, displayAsleep: false, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: -1, screenLocked: false, consoleActive: true, displayAsleep: false, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: 0, screenLocked: true, consoleActive: true, displayAsleep: false, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: 0, screenLocked: false, consoleActive: false, displayAsleep: false, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: 0, screenLocked: false, consoleActive: true, displayAsleep: true, systemSleeping: false))
        XCTAssertFalse(MacPresence.isAtMac(idleSeconds: 0, screenLocked: false, consoleActive: true, displayAsleep: false, systemSleeping: true))
    }
}
