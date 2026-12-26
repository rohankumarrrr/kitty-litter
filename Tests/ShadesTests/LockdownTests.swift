@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class LockdownTests: XCTestCase {
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var clock = Date(timeIntervalSince1970: 100_000)
    private var kittens: [Kitten] = []
    private var savedSettings: Settings?
    private var reported: [String?] = []
    private var controller: AppController!
    private let builder = Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder")
    private let money = Kitten(name: "Money", role: "Bills", covers: "bills and subscriptions", folder: "/k/money")
    private let rules = Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false)
    private let screen = ScreenSnapshot(appName: "Editor", windowTitle: "invoice.swift", selectedText: "let total = 0")

    override func setUp() async throws {
        stage = FakeStage(log: Log())
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder", "/k/money": "project-money", "/k/rules": "project-rules", "/shades/router": "project-router"]
        kittens = [builder, money, rules]
        controller = makeController()
    }

    private func makeController(settings: Settings = Settings(frontierMode: .auto)) -> AppController {
        var settings = settings
        settings.quickMode = .approvalRequired
        let controller = AppController(
            dependencies: .fakes(backend: backend, settings: settings) {
                $0.saveSettings = { [unowned self] in self.savedSettings = $0 }
                $0.kittens = { [unowned self] in self.kittens }
                $0.routerFolder = { "/shades/router" }
                $0.reportHealth = { [unowned self] _, lockdown in self.reported.append(lockdown) }
            },
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func settle() async {
        for _ in 0..<50 {
            await controller.replyTask?.value
            await controller.lockdownTurn?.value
            await controller.flow?.value
            await controller.frontierTask?.value
            await controller.forwardTask?.value
            await controller.messagesTurn?.value
            await controller.reportTask?.value
            await Task.yield()
        }
    }

    private func thread(_ id: String, title: String = "Work", of kitten: Kitten, status: AgentStatus = .running) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: kitten.name, status: status, model: "m", updatedAt: clock, runtimeMode: .auto, projectPath: kitten.folder, lastRunID: "run-1", lastRunEndedAt: clock)
    }

    private func ask(_ words: String) async {
        controller.ask(words, snapshot: screen)
        await settle()
    }

    func testAnAskGoesStraightToTheKittenWithItsScreenMarkedAndNoRouter() async {
        controller.lockdownPicked(builder)
        await ask("Add subscriptions to the invoice page")
        XCTAssertEqual(backend.sent.count, 1, "no router turn first")
        let sent = backend.sent[0]
        XCTAssertEqual(sent.mode, .start)
        XCTAssertEqual(sent.prompt.projectID, "project-builder", "not the money kitten, whatever the words say")
        XCTAssertTrue(sent.prompt.text.hasPrefix("Add subscriptions to the invoice page"))
        XCTAssertTrue(sent.prompt.text.contains("<screen>"))
        XCTAssertTrue(sent.prompt.text.contains("let total = 0"))
        XCTAssertEqual(controller.settings.lockdown?.thread, "thread-1")
    }

    func testLaterAsksCarryOnInItsThreadAsRepliesWhileItWorksSays() async {
        controller.lockdownPicked(builder)
        await ask("Start the page")
        controller.threadsChanged([thread("thread-1", of: builder)])
        await ask("Now the total")
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .forward])
        XCTAssertEqual(backend.sent[1].threadID, "thread-1")
        XCTAssertEqual(backend.sent[1].behavior, .steer)
        XCTAssertTrue(backend.sent[1].prompt.text.contains("<screen>"))

        var queued = controller.settings
        queued.followUpBehavior = .queue
        controller.settingsEdited(queued)
        await ask("And tests")
        XCTAssertEqual(backend.sent[2].threadID, "thread-1")
        XCTAssertEqual(backend.sent[2].behavior, .queue)
    }

    func testTwoQuickAsksStartOneThread() async {
        controller.lockdownPicked(builder)
        controller.threadsChanged([])
        controller.ask("One", snapshot: nil)
        await settle()
        controller.threadsChanged([thread("thread-1", of: builder)])
        controller.ask("Two", snapshot: nil)
        await settle()
        XCTAssertEqual(backend.sent.filter { $0.mode == .start }.count, 1)
    }

    func testTheNextAskCarriesOnInANewThreadBeforeT3ListsItWithoutTheScreenUntilItsModeIsKnown() async {
        controller.lockdownPicked(builder)
        await ask("Start the page")
        await ask("Now the total")
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .forward])
        XCTAssertEqual(backend.sent[1].threadID, "thread-1")
        XCTAssertFalse(backend.sent[1].prompt.text.contains("let total = 0"), "its mode could have changed since it started")
        XCTAssertTrue(stage.bubbles.contains(.line(CatWords.sentTo("Builder"), threadID: "thread-1")), "it says where, by the kitten's name")
    }

    func testAKittenThatDoesntSeeTheScreenGetsNoneOfItInItsNextAskEither() async {
        controller.lockdownPicked(rules)
        await ask("Look at this")
        await ask("And this")
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .forward])
        XCTAssertFalse(backend.sent[1].prompt.text.contains("let total = 0"))
        XCTAssertTrue(backend.sent[1].prompt.attachments.isEmpty)
    }

    func testAKittenThatDoesntSeeTheScreenGetsNoneOfIt() async {
        controller.lockdownPicked(rules)
        await ask("Look at this")
        XCTAssertEqual(backend.sent.count, 1)
        XCTAssertFalse(backend.sent[0].prompt.text.contains("let total = 0"))
        XCTAssertFalse(backend.sent[0].prompt.text.contains("<screen>"))
        XCTAssertTrue(backend.sent[0].prompt.attachments.isEmpty)
    }

    func testStartANewThreadMeansTheNextAskStartsOne() async {
        controller.lockdownPicked(builder)
        await ask("First")
        controller.threadsChanged([thread("thread-1", of: builder)])
        controller.lockdownNewThread()
        await ask("Second")
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start])
        XCTAssertEqual(controller.settings.lockdown?.thread, "thread-2")
    }

    func testWhatYouSayToTheCatInMessagesGoesToTheKitten() async {
        controller.lockdownPicked(builder)
        controller.messagesAction(.send("Add a header", to: .router, shownIn: .shades))
        await settle()
        XCTAssertEqual(backend.sent.count, 1)
        XCTAssertEqual(backend.sent[0].prompt.projectID, "project-builder")
        XCTAssertFalse(backend.sent[0].prompt.text.contains("<screen>"), "Messages never takes your screen")
    }

    private var saidInShades: [ChannelMessage] {
        guard let book = stage.channelsUpdated.last ?? stage.channelsShown.last, let shades = book.channel(.shades) else { return [] }
        return shades.posts.flatMap { post -> [ChannelMessage] in
            switch post {
            case .message(let message), .alsoSent(let message, _): return [message]
            case .thread(let id): return book.threads[id]?.messages ?? []
            }
        }
    }

    private var catSaid: [String] { saidInShades.filter { $0.speaker == .cat }.compactMap(\.text) }

    private func carryOnWith(_ kitten: Kitten) {
        controller = makeController(settings: Settings(frontierMode: .auto, lockdown: Lockdown(kitten: kitten.id, thread: "t")))
        controller.threadsChanged([thread("t", of: kitten)])
        controller.channelsPressed()
    }

    func testWhatYouAskIsPassedOnOnlyOnceTheKittensThreadHasIt() async throws {
        carryOnWith(builder)
        let (going, letGo) = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task { for await _ in going {} }
        controller.messagesAction(.send("Add a header", to: .router, shownIn: .shades))
        await until { !self.backend.sent.isEmpty }
        XCTAssertEqual(catSaid, [], "T3 hasn't answered yet")
        XCTAssertEqual(controller.inbox.shadesRoutes.last?.kind, .routing)

        letGo.finish()
        await settle()
        XCTAssertEqual(catSaid, [CatWords.passedOnToSession])
        let route = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(route.kind, .lockdown)
        XCTAssertEqual(route.threadID, "t")
        XCTAssertEqual(route.kittenName, builder.name)
    }

    func testWhatNeverReachedTheKittensThreadSaysWhyAndNeverThatItWasPassedOn() async throws {
        for (kitten, files, problem) in [
            (builder, [], CatWords.problem(URLError(.notConnectedToInternet), while: .agents)),
            (rules, [Drop.bytes(Data("Invoice 12".utf8), name: "invoice.txt")], CatWords.cantTakeFiles("Work")),
        ] {
            carryOnWith(kitten)
            backend.forwardError = files.isEmpty ? URLError(.notConnectedToInternet) : nil
            controller.messagesAction(.send("Add a header", to: .router, shownIn: .shades, files: files))
            await controller.attachTask?.value
            await settle()
            XCTAssertFalse(catSaid.contains(CatWords.passedOnToSession), kitten.name)
            XCTAssertEqual(saidInShades.first { $0.speaker == .you }?.failure, problem, kitten.name)
            let route = try XCTUnwrap(controller.inbox.shadesRoutes.last)
            XCTAssertEqual(route.kind, .failed, kitten.name)
            XCTAssertEqual(route.note, problem, kitten.name)
        }
    }

    func testWhatTheKittensThreadAlreadyHasNeverSaysItFailedWhenTheConnectionDrops() async throws {
        carryOnWith(builder)
        backend.replies = [[]]
        backend.droppedAfterReply = URLError(.networkConnectionLost)
        controller.messagesAction(.send("Add a header", to: .router, shownIn: .shades))
        await settle()
        XCTAssertNil(try XCTUnwrap(saidInShades.first { $0.speaker == .you }).failure)
        XCTAssertEqual(controller.inbox.shadesRoutes.last?.kind, .lockdown)
    }

    func testTypingInAnotherKittensChannelStillGoesThere() async {
        controller.lockdownPicked(builder)
        controller.messagesAction(.startTopic("Pay the bill", with: money, id: "topic-1"))
        await settle()
        XCTAssertEqual(backend.sent.map(\.prompt.projectID), ["project-money"])
    }

    func testFixGoesToTheKitten() async {
        controller.lockdownPicked(builder)
        controller.sendFix("", snapshot: screen)
        await settle()
        XCTAssertEqual(backend.sent.count, 1)
        XCTAssertEqual(backend.sent[0].prompt.projectID, "project-builder")
        XCTAssertTrue(backend.sent[0].prompt.text.hasPrefix(CatWords.fixThis))
    }

    func testAFixIntoAPinnedFullAccessThreadTakesTheScreenAndOneWithUnknownModeLeavesItOut() async throws {
        controller = makeController(settings: Settings(lockdown: Lockdown(kitten: builder.id, thread: "t")))
        var pinned = thread("t", of: builder)
        pinned.runtimeMode = .fullAccess
        controller.threadsChanged([pinned])
        await controller.beginFix()
        let fullBox = try XCTUnwrap(stage.input)
        XCTAssertEqual(fullBox.caption, CatWords.fixCaption(modelName: builder.name))
        XCTAssertTrue(fullBox.allowsEmpty)
        stage.type("")
        await settle()
        let fullSent = try XCTUnwrap(backend.sent.last)
        XCTAssertEqual(fullSent.mode, .forward)
        XCTAssertEqual(fullSent.threadID, "t")
        XCTAssertTrue(fullSent.prompt.text.contains("marked in red"))
        XCTAssertEqual(fullSent.prompt.attachments.count, 1)

        controller.sendFix("The total is wrong", snapshot: screen)
        await settle()
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("let total = 0") == true, "screen text reaches a pinned full-access thread")

        pinned.runtimeMode = nil
        controller.threadsChanged([pinned])
        await controller.beginFix()
        let box = try XCTUnwrap(stage.input)
        XCTAssertEqual(box.caption, CatWords.cantSeeYourScreen(builder.name), "the Fix box says the screen won't go")
        XCTAssertFalse(box.allowsEmpty, "so it needs your words")
        stage.type("The total is wrong")
        await settle()
        let sent = try XCTUnwrap(backend.sent.last)
        XCTAssertEqual(sent.mode, .forward)
        XCTAssertEqual(sent.threadID, "t")
        XCTAssertTrue(sent.prompt.text.hasPrefix("The total is wrong"))
        XCTAssertFalse(sent.prompt.text.contains("marked in red"), "never pointed at a screenshot it doesn't get")
        XCTAssertTrue(sent.prompt.attachments.isEmpty)

        controller.sendFix("The total is wrong", snapshot: screen)
        await settle()
        XCTAssertFalse(backend.sent.last?.prompt.text.contains("let total = 0") == true, "screen text reached a thread with unknown mode")
    }



    func testItSurvivesARestartAndCarriesOnInTheSameThread() async throws {
        controller.lockdownPicked(builder)
        await ask("Start the page")
        controller = makeController(settings: try XCTUnwrap(savedSettings))
        controller.threadsChanged([thread("thread-1", of: builder)])
        await ask("Carry on")
        XCTAssertEqual(backend.sent.last?.mode, .forward)
        XCTAssertEqual(backend.sent.last?.threadID, "thread-1")
    }

    func testOffTheRouterIsBack() async {
        controller.lockdownPicked(builder)
        controller.lockdownPicked(builder)
        XCTAssertNil(controller.settings.lockdown)
        await ask("Hello")
        XCTAssertEqual(backend.sent.first?.prompt.projectID, "project-router")
    }

    func testAKittenThatsGoneHoldsTheAskRatherThanRoutingIt() async {
        controller.lockdownPicked(builder)
        kittens = [money]
        await ask("Hello")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertEqual(stage.bubble, .line(CatWords.lockdownKittenGone, threadID: nil))
    }

    func testALockdownThatCouldntBeReadHoldsEverythingAndSaysSoUntilYouTurnItOff() async throws {
        controller = makeController(settings: Settings(frontierMode: .auto, lockdown: .holdingEverything))
        controller.threadsChanged([thread("thread-1", of: builder)])
        await ask("Hello")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertEqual(stage.bubble, .line(CatWords.lockdownUnreadable, threadID: nil))
        XCTAssertTrue(controller.lockdownHolds(.thread("thread-1")))
        controller.lockdownOff()
        XCTAssertNil(controller.settings.lockdown)
    }

    func testOnlyItsKittensWorkPopsUpAndTheRestWaitsForOneCatchUp() async {
        controller.lockdownPicked(builder)
        let other = thread("m", of: money)
        let own = thread("b", of: builder)
        controller.threadsChanged([other, own])
        backend.reports = ["m": "Paid.", "b": "Built."]
        var done = [other, own]
        done[0].status = .completed
        done[1].status = .completed
        done[0].lastRunID = "run-2"
        done[1].lastRunID = "run-2"
        controller.threadsChanged(done)
        await settle()
        XCTAssertEqual(controller.away, [.thread("m")], "the money kitten's report waits")
        XCTAssertEqual(stage.bubble, .notice(caption: "Builder: Work", text: "Built.", threadID: "b", asks: false), "its own still comes")

        controller.lockdownPicked(builder)
        XCTAssertTrue(controller.catchingUp)
        controller.bubbleDismissed(byClick: false)
        if case .inbox = stage.bubble {} else { XCTFail("one catch-up once it's off, not \(String(describing: stage.bubble))") }
    }

    func testTheCatsOwnLinesWait() {
        controller.lockdownPicked(builder)
        XCTAssertFalse(controller.mayPopUp(.line("Something finished")))
        XCTAssertEqual(controller.away, [.line("Something finished")])
    }

    func testHealthSaysWhichKittenItsOnFor() async {
        controller.lockdownPicked(builder)
        await settle()
        await controller.healthTask?.value
        XCTAssertEqual(reported.last, "Builder")
        controller.lockdownPicked(builder)
        await controller.healthTask?.value
        XCTAssertEqual(reported.last, .some(nil))
    }

    func testTheSelfCheckNamesTheSettingsInUseThatCouldntBeReadUntilOnesSavedOverThem() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"lockdown": 7}"#.utf8).write(to: file)
        controller = makeController(settings: Settings.load(from: file))
        XCTAssertEqual(controller.settings.lockdown, .holdingEverything)

        await controller.runHealthCheck()
        XCTAssertTrue(try XCTUnwrap(controller.health).contains { $0.check == HealthCheck.settings && $0.problem?.contains("lockdown") == true })
        XCTAssertFalse(try XCTUnwrap(controller.health).contains { $0.check == "lockdown" }, "its kitten isn't gone, it just isn't known")

        controller.lockdownPicked(builder)
        await controller.healthTask?.value
        XCTAssertEqual(savedSettings?.couldntRead, ["lockdown"], "saving still knows to keep the old file")
        XCTAssertFalse(try XCTUnwrap(controller.health).contains { $0.check == HealthCheck.settings })
    }

    func testTheSelfCheckSaysWhenItsKittenIsGone() {
        var facts = HealthFacts()
        facts.lockdownKittenGone = true
        XCTAssertEqual(HealthCheck.findings(from: facts).first { $0.check == "lockdown" }?.ok, false)
        XCTAssertNil(HealthCheck.findings(from: HealthFacts()).first { $0.check == "lockdown" })
    }

    func testInboxBubbleDuringLockdownNamesOnlyItsKitten() async {
        kittens = kittens.map { var kitten = $0; kitten.usesInbox = true; return kitten }
        controller.lockdownPicked(builder)
        let rent = thread("m", title: "Rent is overdue", of: money)
        let page = thread("b", title: "Invoice page", of: builder)
        controller.threadsChanged([rent, page])
        backend.reports = ["m": "Rent is overdue. Pay it?", "b": "Built the invoice page."]
        backend.replyTo = { prompt in
            if prompt.text.contains("Rent is overdue. Pay it?") { return [.finished(fullText: "DECISION: Pay the rent?")] }
            if prompt.text.contains("Built the invoice page.") { return [.finished(fullText: "SHIPPED: The invoice page.")] }
            return nil
        }
        var moneyDone = rent
        moneyDone.status = .completed
        moneyDone.lastRunID = "run-2"
        controller.threadsChanged([moneyDone, page])
        await settle()
        var builderDone = page
        builderDone.status = .completed
        builderDone.lastRunID = "run-2"
        controller.threadsChanged([moneyDone, builderDone])
        await settle()
        let shown = stage.bubbles.compactMap { bubble -> String? in
            if case .inbox(let words)? = bubble { return words }
            return nil
        }
        XCTAssertFalse(shown.contains { $0.contains("Money") || $0.contains("Rent") }, "another kitten's inbox row reached the bubble: \(shown)")
    }

    func testItsOwnApprovalComesUpAfterAnotherKittensWasHeld() async {
        controller.lockdownPicked(builder)
        let theirs = ApprovalRequest(id: "a-m", threadID: "m", threadTitle: "Bills", kind: .command, summary: "pay", createdAt: clock)
        let ours = ApprovalRequest(id: "a-b", threadID: "b", threadTitle: "Page", kind: .command, summary: "npm test", createdAt: clock.addingTimeInterval(1))
        var other = thread("m", title: "Bills", of: money, status: .waitingForApproval)
        other.pendingApprovals = [theirs]
        let ownIdle = thread("b", title: "Page", of: builder)
        controller.threadsChanged([other, ownIdle])
        await settle()
        var own = thread("b", title: "Page", of: builder, status: .waitingForApproval)
        own.pendingApprovals = [ours]
        controller.threadsChanged([other, own])
        await settle()
        if case .approval(let request, _, _)? = stage.bubble {
            XCTAssertEqual(request.id, "a-b")
        } else {
            XCTFail("its own approval didn't come up by itself; bubble is \(String(describing: stage.bubble))")
        }
    }

    func testItsOwnApprovalsCounterLeavesOutHeldOnes() async {
        controller.lockdownPicked(builder)
        let theirs = ApprovalRequest(id: "a-m", threadID: "m", threadTitle: "Bills", kind: .command, summary: "pay", createdAt: clock)
        let ours = ApprovalRequest(id: "a-b", threadID: "b", threadTitle: "Page", kind: .command, summary: "npm test", createdAt: clock.addingTimeInterval(1))
        var other = thread("m", title: "Bills", of: money, status: .waitingForApproval)
        other.pendingApprovals = [theirs]
        var own = thread("b", title: "Page", of: builder, status: .waitingForApproval)
        own.pendingApprovals = [ours]
        controller.threadsChanged([other, own])
        await settle()
        XCTAssertTrue(controller.away.contains(.approval("a-m")))
        XCTAssertFalse(controller.away.contains(.approval("a-b")))
        guard case .approval(let request, let position, let total)? = stage.bubble else { return XCTFail("\(String(describing: stage.bubble))") }
        XCTAssertEqual(request.id, "a-b")
        XCTAssertEqual("\(position) of \(total)", "1 of 1", "the bubble says there's another approval after this one")
    }

    func testClickingTheCatOpensTheAskBoxWhenOnlyAnotherKittensApprovalWaits() async {
        controller.lockdownPicked(builder)
        let theirs = ApprovalRequest(id: "a-m", threadID: "m", threadTitle: "Bills", kind: .command, summary: "pay", createdAt: clock)
        var other = thread("m", title: "Bills", of: money, status: .waitingForApproval)
        other.pendingApprovals = [theirs]
        controller.threadsChanged([other])
        await settle()
        controller.catClicked()
        await settle()
        XCTAssertNotNil(stage.input, "the click did nothing: no Ask box and no bubble")
    }

    func testEscOnTheThinkingBubbleTakesTheAskBack() async {
        controller.ask("Never mind this", snapshot: screen)
        controller.bubbleDismissed(byClick: false)
        await settle()
        let withoutLockdown = backend.sent.count
        controller.lockdownPicked(builder)
        controller.ask("Never mind this", snapshot: screen)
        controller.bubbleDismissed(byClick: false)
        await settle()
        XCTAssertEqual(withoutLockdown, 0)
        XCTAssertEqual(backend.sent.count, 0, "an ask taken back with Esc still went to the kitten")
    }

    func testUnlistedThreadGetsNoScreenThroughTheStartedFallback() async {
        var full = controller.settings
        full.frontierMode = .fullAccess
        controller.settingsEdited(full)
        controller.lockdownPicked(builder)
        var release: CheckedContinuation<Void, Never>?
        let gate = Task { await withCheckedContinuation { release = $0 } }
        backend.heldBeforeStarted = gate
        controller.ask("Start the page", snapshot: nil)
        for _ in 0..<20 { await Task.yield() }
        await controller.replyTask?.value
        await controller.flow?.value
        var auto = controller.settings
        auto.frontierMode = .auto
        controller.settingsEdited(auto)
        backend.heldBeforeStarted = nil
        release?.resume()
        await settle()
        controller.ask("Now the total", snapshot: screen)
        await settle()
        let second = backend.sent.last
        XCTAssertEqual(backend.sent.first?.prompt.runtimeMode, .fullAccess)
        XCTAssertEqual(second?.threadID, "thread-1")
        XCTAssertFalse(second?.prompt.text.contains("let total = 0") == true, "screen text reached an unlisted thread whose mode isn't known yet")
    }

    func testAnAskRightAfterARestartCarriesOnInThePinnedThread() async throws {
        controller.lockdownPicked(builder)
        controller.ask("Start the page", snapshot: nil)
        await settle()
        let pinned = controller.settings.lockdown?.thread
        controller = makeController(settings: try XCTUnwrap(savedSettings))
        controller.threadListWait = 2
        controller.ask("Carry on", snapshot: nil)
        await settle()
        XCTAssertEqual(backend.sent.last?.mode, .forward)
        XCTAssertEqual(controller.settings.lockdown?.thread, pinned)
    }
}
