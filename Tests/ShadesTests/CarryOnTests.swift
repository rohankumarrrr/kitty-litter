@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class CarryOnTests: XCTestCase {
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var clock = Date(timeIntervalSince1970: 1_795_723_200)
    private var savedLimit = ClaudeUsageLimit()
    private var savedInbox = Inbox(since: .distantPast)
    private let builder = Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder", usesInbox: true)
    private let rules = Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false, usesInbox: true)
    private var kittens: [Kitten] = []
    private let own = ModelChoice(provider: "claudeAgent", model: "claude-sonnet-5-5", effort: "")
    private var settings = Settings()
    private var resetAt: Date { Date(timeIntervalSince1970: 1_795_723_200 + 3600) }

    override func setUp() async throws {
        kittens = [builder, rules]
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder"]
        backend.scheduled = []
        stage = FakeStage(log: Log())
        controller = launch()
    }

    private static func onDisk(_ limit: ClaudeUsageLimit) -> ClaudeUsageLimit {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-fallback-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNoThrow(try limit.save(to: file))
        return .load(from: file)
    }

    private func launch() -> AppController {
        let controller = AppController(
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
                inbox: savedInbox,
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                claudeLimit: savedLimit,
                saveClaudeLimit: { [unowned self] in self.savedLimit = Self.onDisk($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        controller.askT3AgainAfter = 0.002
        return controller
    }

    private func thread(
        _ id: String = "w",
        run: Int,
        _ status: AgentStatus,
        on model: ModelChoice? = nil,
        stopped: Bool = false,
        in folder: String? = "/k/builder",
        mode: RuntimeMode = .fullAccess,
        machine: Machine = .mac,
        isDelegated: Bool = false
    ) -> AgentThread {
        let model = model ?? own
        if backend.origins[id] == nil { backend.origins[id] = ThreadOrigin(title: "Work", projectPath: folder, startedBy: .person) }
        var thread = AgentThread(
            id: id,
            title: "Work",
            projectTitle: nil,
            status: status,
            model: model.model,
            effort: model.effort,
            updatedAt: clock,
            runtimeMode: mode,
            projectPath: folder,
            lastRunID: id == "w" ? "run-\(run)" : "\(id)-run-\(run)",
            lastRunEndedAt: status.isActive ? nil : clock,
            isDelegated: isDelegated,
            lastRunStartedAt: clock.addingTimeInterval(-30),
            provider: model.provider,
            stoppedByUsageLimit: stopped,
            usageLimitResetAt: stopped ? resetAt : nil
        )
        thread.machine = machine
        return thread
    }

    private func stop(_ id: String = "w", run: Int = 1, in folder: String? = "/k/builder") async -> Bool {
        controller.threadsChanged([thread(id, run: run, .running, in: folder)])
        let stopped = thread(id, run: run, .failed, stopped: true, in: folder)
        controller.threadsChanged([stopped])
        return await controller.carriesOn(after: stopped)
    }

    private var started: [AgentPrompt] { backend.sent.filter { $0.mode == .start }.map(\.prompt) }

    func testAKittensTurnStoppedPartwayIsCarriedOnAtOnceInItsOwnThreadAndOnlyOnce() async {
        let carriedOn = await stop()
        XCTAssertTrue(carriedOn)
        for _ in 0..<3 { controller.threadsChanged([thread(run: 1, .failed, stopped: true)]) }
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])

        XCTAssertEqual(backend.carriedOn, [.init(threadID: "w", run: "run-1", model: .fallback)])
        XCTAssertTrue(started.isEmpty)
    }

    func testWorkCarriedOnInAProjectIsToldToKeepToTheSettingsOfTheKittenWhoStartedIt() async {
        backend.origins["c"] = ThreadOrigin(title: "Plan it", projectPath: builder.folder, startedBy: .person)
        backend.origins["w"] = ThreadOrigin(title: "Work", projectPath: "/code/site", startedBy: .thread("c"))
        let carriedOn = await stop(in: "/code/site")
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carryOnNotes, [Prompts.carryOn(for: [builder.folder])])
    }

    func testAHandOffStoppedPartwayKeepsItsThreadAndEverythingDoneInIt() async {
        controller.threadsChanged([])
        backend.replies = [[.text(delta: "I've opened the pull request."), .usageLimited(message: "Claude usage limit reached.", resetAt: resetAt)]]
        controller.startFrontier(title: "Ship it", text: "Ship it", snapshot: nil)
        await until { self.controller.claudeLimit.resetAt != nil }
        let carriedOn = await stop("thread-1", in: nil)

        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["thread-1"])
        XCTAssertEqual(started.count, 1, "the work was started over, which opens the pull request twice")
        XCTAssertEqual(backend.archived, [], "its thread holds what it already did")
    }

    func testAThreadYouReplyToAndOneAScheduleWakesWithClaudeOutAreCarriedOnToo() async {
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback), thread("idle", run: 5, .completed)])
        controller.messagesAction(.send("And the tests?", to: .thread(id: "idle", title: "Work"), shownIn: .of(builder)))
        await until { self.backend.sent.contains { $0.mode == .forward && $0.threadID == "idle" } }
        let carriedOn = await stop("idle", run: 6)

        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.run), ["run-1", "idle-run-6"])
    }

    func testItsNextTurnAfterTheResetIsOnTheModelItHad() async {
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        XCTAssertEqual(backend.switched, [:], "T3 ends a turn that's going when its thread changes model")

        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": .theOneOf(run: "run-1")])
        controller.threadsChanged([thread(run: 2, .completed)])
        controller.threadsChanged([thread(run: 3, .running)])
        XCTAssertEqual(savedLimit.moves, [:])
        XCTAssertEqual(backend.switchesAsked, 1)
    }

    private func stopInAuto() async -> Bool {
        backend.modes["w"] = .auto
        controller.threadsChanged([thread(run: 1, .running, mode: .auto)])
        let stopped = thread(run: 1, .failed, stopped: true, mode: .auto)
        controller.threadsChanged([stopped])
        return await controller.carriesOn(after: stopped)
    }

    func testWorkInAutoUpgradesToFullAccessOnGeminiAndRestoresAutoOnClaude() async {
        let carriedOn = await stopInAuto()
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.modesSet, [.fullAccess])
        XCTAssertEqual(backend.modes["w"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["w"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(backend.carriedOn.count, 1)

        controller.threadsChanged([thread(run: 2, .completed, on: .fallback, mode: .fullAccess)])
        XCTAssertEqual(backend.modes["w"], .fullAccess)
        clock = resetAt.addingTimeInterval(1)
        controller = launch()
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback, mode: .fullAccess)])
        await until { !self.backend.switched.isEmpty }
        controller.threadsChanged([thread(run: 2, .completed, mode: .fullAccess)])
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modes["w"], .auto)
        XCTAssertEqual(backend.modesSet, [.fullAccess, .auto])
    }

    func testLegacyHeldGeminiThreadUpgradesToFullAccessAndKeepsOriginalAutoForClaude() async {
        var withHeld = ClaudeUsageLimit(resetAt: resetAt)
        withHeld.holdMode(of: "held", from: .auto, to: .approvalRequired)
        withHeld.holdMode(of: "moved", from: .auto, to: .approvalRequired)
        withHeld.holdMode(of: "unlisted-moved", from: .auto, to: .approvalRequired)
        savedLimit = Self.onDisk(withHeld)
        backend.modes["held"] = .approvalRequired
        backend.modes["moved"] = .fullAccess
        backend.modes["unlisted-moved"] = .fullAccess
        controller = launch()
        controller.threadsChanged([
            thread("held", run: 2, .completed, on: .fallback, mode: .approvalRequired),
            thread("moved", run: 2, .completed, on: .fallback, mode: .fullAccess),
        ])
        await until {
            self.backend.modes["held"] == .fullAccess
                && self.savedLimit.heldModes["moved"] == nil
                && self.savedLimit.heldModes["unlisted-moved"] == nil
        }
        XCTAssertEqual(backend.modes["held"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["held"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(backend.modes["moved"], .fullAccess)
        XCTAssertEqual(backend.modes["unlisted-moved"], .fullAccess)
        XCTAssertEqual(backend.modesSet, [.fullAccess])

        controller.threadsChanged([thread("held", run: 2, .completed, mode: .fullAccess)])
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modes["held"], .auto)
    }

    func testAPreviouslyHeldThreadCarriedOnToGeminiUpgradesToFullAccessEvenIfRestoreFailedOnce() async {
        var withHeld = ClaudeUsageLimit()
        withHeld.holdMode(of: "w", from: .auto, to: .approvalRequired)
        savedLimit = Self.onDisk(withHeld)
        backend.modes["w"] = .approvalRequired
        backend.modeChangesToRefuse = 1
        controller = launch()
        let stopped = thread(run: 1, .failed, stopped: true, mode: .approvalRequired)
        controller.threadsChanged([stopped])
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.modes["w"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["w"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(backend.carriedOn.count, 1)
    }

    func testWorkInAutoAsksFirstOnAFallbackWithoutAutoAndHasAutoBackOnClaude() async {
        let heldFallback = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        settings.fallbackModel = heldFallback
        controller = launch()
        let carriedOn = await stopInAuto()
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.modesSet, [.approvalRequired], "set before it's carried on, or it runs commands without asking")
        XCTAssertEqual(backend.carriedOn.count, 1)

        controller.threadsChanged([thread(run: 2, .completed, on: heldFallback, mode: .approvalRequired)])
        XCTAssertEqual(backend.modes["w"], .approvalRequired)
        clock = resetAt.addingTimeInterval(1)
        controller = launch()
        controller.threadsChanged([thread(run: 2, .completed, on: heldFallback, mode: .approvalRequired)])
        await until { !self.backend.switched.isEmpty }
        controller.threadsChanged([thread(run: 2, .completed, mode: .approvalRequired)])
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modesSet, [.approvalRequired, .auto])
    }

    func testWorkT3WontCarryOnHasAutoBackAtOnce() async {
        settings.fallbackModel = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        controller = launch()
        backend.refusesCarryOns = true
        let carriedOn = await stopInAuto()
        XCTAssertFalse(carriedOn)
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modes["w"], .auto)
    }

    func testNonFullAccessModesUpgradeToFullAccessOnGeminiAndStayAsIsOnGrok() async {
        for mode in [RuntimeMode.fullAccess, .autoAcceptEdits, .approvalRequired] {
            backend.modes["g-\(mode)"] = mode
            let stopped = thread("g-\(mode)", run: 1, .failed, stopped: true, mode: mode)
            controller.threadsChanged([stopped])
            let carriedOn = await controller.carriesOn(after: stopped)
            XCTAssertTrue(carriedOn)
            XCTAssertEqual(backend.modes["g-\(mode)"], .fullAccess, "\(mode) on Gemini must run in full-access")
        }
        XCTAssertNil(savedLimit.heldModes["g-fullAccess"])
        XCTAssertEqual(savedLimit.heldModes["g-autoAcceptEdits"], .init(original: .autoAcceptEdits, held: .fullAccess))
        XCTAssertEqual(savedLimit.heldModes["g-approvalRequired"], .init(original: .approvalRequired, held: .fullAccess))

        settings.fallbackModel = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        savedLimit = ClaudeUsageLimit()
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder"]
        controller = launch()
        for mode in [RuntimeMode.fullAccess, .autoAcceptEdits, .approvalRequired] {
            let stopped = thread("\(mode)", run: 1, .failed, stopped: true, mode: mode)
            controller.threadsChanged([stopped])
            let carriedOn = await controller.carriesOn(after: stopped)
            XCTAssertTrue(carriedOn)
        }
        XCTAssertEqual(backend.modesSet, [])
        XCTAssertEqual(savedLimit.heldModes, [:])
    }

    func testAHandOffStartedOnGeminiStartsInFullAccessAndRestoresItsUsualModelAndModeAfterTheReset() async {
        settings.frontierMode = .auto
        controller = launch()
        _ = await stop()
        backend.replies = [[.finished(fullText: "Done.")]]
        controller.startFrontier(title: "Look at this", text: "Look at this", snapshot: ScreenSnapshot(appName: "Safari", pageText: "a page"))
        await until { self.controller.claudeLimit.moves["thread-1"] != nil }
        XCTAssertEqual(started.first?.model, .fallback)
        XCTAssertEqual(started.first?.runtimeMode, .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["thread-1"], .init(original: .auto, held: .fullAccess))

        backend.modes["thread-1"] = .fullAccess
        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: .fallback, in: nil, mode: .fullAccess)])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: .fallback, in: nil, mode: .fullAccess)])
        await until { self.backend.switched["thread-1"] != nil }
        XCTAssertEqual(backend.switched["thread-1"], .model(.frontier))
        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: .frontier, in: nil, mode: .fullAccess)])
        await until { self.backend.modes["thread-1"] == .auto }
        XCTAssertEqual(backend.modes["thread-1"], .auto)
        XCTAssertNil(savedLimit.heldModes["thread-1"])
    }

    func testAHandOffStartedOnAFallbackWithoutAutoGoesToItsUsualModelAndModeAfterTheReset() async {
        let heldFallback = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        settings.fallbackModel = heldFallback
        settings.frontierMode = .auto
        controller = launch()
        _ = await stop()
        backend.replies = [[.finished(fullText: "Done.")]]
        controller.startFrontier(title: "Look at this", text: "Look at this", snapshot: ScreenSnapshot(appName: "Safari", pageText: "a page"))
        await until { self.controller.claudeLimit.moves["thread-1"] != nil }
        XCTAssertEqual(started.first?.model, heldFallback)
        XCTAssertEqual(started.first?.runtimeMode, .approvalRequired, "Auto there allows everything, so it's held")

        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: heldFallback, in: nil, mode: .approvalRequired)])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: heldFallback, in: nil, mode: .approvalRequired)])
        await until { self.backend.switched["thread-1"] != nil }
        XCTAssertEqual(backend.switched["thread-1"], .model(.frontier))
        controller.threadsChanged([thread("thread-1", run: 1, .completed, on: .frontier, in: nil, mode: .approvalRequired)])
        await until { self.backend.modes["thread-1"] == .auto }
        XCTAssertEqual(backend.modes["thread-1"], .auto)
    }

    func testAThreadGetsYourScreenInAutoOnClaudeAndInFullAccessOnGeminiButNeverInAutoOnGeminiOrAHeldProvider() async {
        let held = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        let cases: [(ModelChoice, RuntimeMode, Bool)] = [
            (.fallback, .auto, false),
            (.fallback, .fullAccess, true),
            (.frontier, .auto, true),
            (.frontier, .fullAccess, true),
            (held, .auto, false),
            (held, .fullAccess, true),
        ]
        for (model, mode, gets) in cases {
            let before = backend.sent.count
            let open = thread("open", run: 1, .completed, on: model, mode: mode)
            controller.threadsChanged([open])
            controller.forward("and this?", to: open, snapshot: ScreenSnapshot(appName: "Safari", pageText: "Page-5ad1"), behavior: .steer)
            await until { self.backend.sent.count > before }
            XCTAssertEqual(backend.sent.last?.prompt.text.contains("Page-5ad1"), gets, "\(model.provider) in \(mode.rawValue)")
        }
    }

    func testAThreadWaitingOnItsPullRequestIsBackBeforeThatWakesIt() async {
        _ = await stop()
        clock = resetAt.addingTimeInterval(1)
        var waiting = thread(run: 2, .running, on: .fallback)
        waiting.turnEnded = true
        controller.threadsChanged([waiting])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": .theOneOf(run: "run-1")])
    }

    func testAThreadMovedBeforeARestartIsBackAfterTheResetAndSoIsOneT3NoLongerLists() async {
        _ = await stop()
        controller = launch()
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        await until { self.backend.switched["w"] != nil }
        XCTAssertEqual(backend.switched, ["w": .theOneOf(run: "run-1")])

        clock = resetAt.addingTimeInterval(-60)
        controller = launch()
        _ = await stop("settled")
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([])
        await until { self.backend.switched["settled"] != nil && self.savedLimit.moves["settled"] == nil }
        XCTAssertEqual(backend.switched["settled"], .theOneOf(run: "settled-run-1"))
    }

    func testAModelYouPickYourselfWhileClaudesOutStays() async {
        _ = await stop()
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .completed, on: ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "low"))])
        XCTAssertEqual(savedLimit.moves, [:])
        XCTAssertEqual(backend.switched, [:])
    }

    func testNonKittenThreadsMoveWhileDelegatedThreadsStayPut() async {
        let yours = await stop("yours", in: "/code/mine")
        XCTAssertTrue(yours)

        backend.origins["launched"] = ThreadOrigin(title: "Work", projectPath: "/code/mine", startedBy: .thread("w"))
        backend.origins["w"] = ThreadOrigin(title: "Work", projectPath: "/k/builder", startedBy: .person)
        let launched = await stop("launched", in: "/code/mine")
        XCTAssertTrue(launched)

        controller.threadsChanged([thread("child", run: 1, .running, in: "/code/mine", isDelegated: true)])
        let delegated = thread("child", run: 1, .failed, stopped: true, in: "/code/mine", isDelegated: true)
        controller.threadsChanged([delegated])
        let movedDelegated = await controller.carriesOn(after: delegated)
        XCTAssertFalse(movedDelegated)
    }

    func testASettledThreadAndOneWhoseLimitIsOverStayPut() async {
        var settled = thread("settled", run: 1, .failed, stopped: true)
        settled.settledAt = clock
        controller.threadsChanged([settled])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread("late", run: 1, .failed, stopped: true)])
        XCTAssertTrue(controller.carryOns.isEmpty)
    }

    func testCarriedOnWorkReachesTheInboxOnceWhenItsDoneAndNeverAsAFailure() async {
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "SHIPPED: The build works.")] : nil }
        backend.runReports = ["run-1": "Error: Claude usage limit reached.", "run-2": "The build works."]
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        let last = thread(run: 2, .completed, on: .fallback)
        controller.threadsChanged([last])
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty }

        XCTAssertEqual(controller.inbox.entries.map(\.text), ["The build works."])
    }

    func testWhatCarriedOnWorkAsksYouForBecomesOneCardAndOneReportHoweverOftenTheListIsRead() async {
        let asks = "Ready.\n\n```shades-request\n{\"ask\": \"Merge #1.\"}\n```"
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "NOTE: Ready.")] : nil }
        backend.runReports = ["run-1": "Error: Claude usage limit reached.\n\n\(asks)", "run-2": asks]
        backend.runs["w"] = []
        _ = await stop()
        for _ in 0..<2 { controller.threadsChanged([thread(run: 1, .failed, stopped: true)]) }
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        backend.runs["w"] = [EndedRun(id: "run-2", report: asks, endedAt: clock)]
        let last = thread(run: 2, .completed, on: .fallback)
        for _ in 0..<2 { controller.threadsChanged([last]) }
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty && self.controller.inbox.entries.contains { $0.ask != nil } }
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([last])
        controller.threadsChanged([thread(run: 2, .completed)])
        for task in controller.changeFiling.values { await task.value }

        XCTAssertEqual(controller.inbox.entries.compactMap(\.ask?.ask), ["Merge #1."])
        XCTAssertEqual(controller.inbox.entries.filter { $0.ask == nil }.map(\.text), ["Ready."])
    }

    func testWorkT3WontCarryOnIsReportedAsStoppedAndNotAskedForAgain() async {
        backend.refusesCarryOns = true
        backend.runReports = ["run-1": "Error: Claude usage limit reached."]
        let carriedOn = await stop()
        XCTAssertFalse(carriedOn)
        await until { !self.controller.inbox.entries.isEmpty }
        controller.threadsChanged([thread(run: 1, .failed, stopped: true)])

        XCTAssertEqual(controller.inbox.entries.count, 1)
        XCTAssertEqual(backend.carriedOn.count, 1)
        XCTAssertEqual(savedLimit.moves, [:])
    }

    func testLosingT3PartwayAsksAgainUntilItAnswersAndNeverReportsAFailureMeanwhile() async {
        backend.runReports = ["run-1": "Error: Claude usage limit reached."]
        backend.carryOnError = URLError(.networkConnectionLost)
        controller.threadsChanged([thread(run: 1, .running)])
        let stopped = thread(run: 1, .failed, stopped: true)
        controller.threadsChanged([stopped])
        await until { self.backend.carriedOn.count > 2 }
        XCTAssertNotNil(savedLimit.moves["w"], "T3 may have taken it before the connection went, and then it still has to come back")
        XCTAssertEqual(controller.inbox.entries, [])

        backend.carryOnError = nil
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(Set(backend.carriedOn.map(\.run)), ["run-1"])
        await until { self.controller.filing.isEmpty }
        XCTAssertEqual(controller.inbox.entries, [])
    }

    func testLosingT3WhileTracingAThreadTracesItAgain() async {
        backend.untraceable = ["w"]
        backend.connectError = URLError(.networkConnectionLost)
        controller.threadsChanged([thread(run: 1, .running)])
        let stopped = thread(run: 1, .failed, stopped: true)
        controller.threadsChanged([stopped])
        await until { self.backend.connects > 2 }
        XCTAssertEqual(backend.carriedOn, [], "it may be a screenless kitten's")
        backend.untraceable = []
        backend.connectError = nil
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
    }

    func testWorkT3NeverAnsweredAboutBeforeTheResetIsReportedAndForgotten() async {
        backend.runReports = ["run-1": "Error: Claude usage limit reached."]
        backend.carryOnError = URLError(.networkConnectionLost)
        controller.threadsChanged([thread(run: 1, .running)])
        let stopped = thread(run: 1, .failed, stopped: true)
        controller.threadsChanged([stopped])
        await until { !self.backend.carriedOn.isEmpty }
        clock = resetAt.addingTimeInterval(1)
        await until { self.backend.listsAsked > 2 }
        XCTAssertNotNil(savedLimit.moves["w"], "nobody knows yet whether T3 took it")
        backend.listed = [stopped]
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertFalse(carriedOn)
        await until { !self.controller.inbox.entries.isEmpty }
        XCTAssertEqual(controller.inbox.entries.count, 1)

        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        XCTAssertEqual(savedLimit.moves, [:])
        XCTAssertEqual(backend.switchesAsked, 0, "you picked the fallback yourself, so it stays")
    }

    func testWorkT3TookJustBeforeTheConnectionWentIsPutBackAfterTheReset() async {
        backend.carryOnError = URLError(.networkConnectionLost)
        controller.threadsChanged([thread(run: 1, .running)])
        let stopped = thread(run: 1, .failed, stopped: true)
        controller.threadsChanged([stopped])
        await until { !self.backend.carriedOn.isEmpty }
        clock = resetAt.addingTimeInterval(1)
        let carried = thread(run: 2, .completed, on: .fallback)
        backend.listed = [carried]
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        controller.threadsChanged([carried])
        await until { !self.backend.switched.isEmpty }
        XCTAssertEqual(backend.switched, ["w": .theOneOf(run: "run-1")])
    }

    func testAMoveAnEarlierCopyNeverSentIsForgottenAfterTheReset() async {
        let stopped = thread(run: 1, .failed, stopped: true)
        savedLimit.noteThreads([stopped], now: clock)
        savedLimit.willCarryOn(stopped, on: .fallback)
        controller = launch()
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([stopped])
        XCTAssertEqual(savedLimit.moves, [:])
    }

    func testT3NotPuttingAThreadBackYetIsAskedAgain() async {
        _ = await stop()
        backend.refusesSwitches = true
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([thread(run: 2, .completed, on: .fallback)])
        await until { self.backend.switchesAsked > 1 }
        backend.refusesSwitches = false
        await until { !self.backend.switched.isEmpty }
        XCTAssertEqual(backend.switched, ["w": .theOneOf(run: "run-1")])
    }

    func testAStopOnTheFallbacksOwnLimitIsNeverTakenForClaudesEvenAfterARestart() async throws {
        _ = await stop()
        controller.threadsChanged([thread(run: 2, .running, on: .fallback)])
        clock = resetAt.addingTimeInterval(1)
        var onTheFallback = thread(run: 2, .failed, on: .fallback, stopped: true)
        onTheFallback.usageLimitResetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([onTheFallback])
        await until { !self.backend.switched.isEmpty }
        var back = thread(run: 2, .failed, stopped: true)
        back.usageLimitResetAt = onTheFallback.usageLimitResetAt
        for isAfterARestart in [false, true] {
            if isAfterARestart { controller = launch() }
            controller.threadsChanged([back])
            _ = await controller.carriesOn(after: back)
            XCTAssertNil(controller.claudeLimit.resetAt, "after a restart: \(isAfterARestart)")
            XCTAssertEqual(backend.carriedOn.map(\.run), ["run-1"])
        }
    }

    func testWhateverFrontierIsSetToWorkGoesToTheFallbackAndWhatWaitsStays() async {
        settings.frontierModel = ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "high")
        controller = launch()
        let carriedOn = await stop()
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.model), [.fallback])

        backend.untraceable = ["lost"]
        for (id, folder, goes) in [("router", "/shades/router", false), ("yours", "/code/mine", true), ("lost", "/k/builder", true)] {
            let goesOn = await stop(id, in: folder)
            XCTAssertEqual(goesOn, goes, id)
        }
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["w", "yours"])
        XCTAssertEqual(savedLimit.waiting["lost"], "lost-run-1")
    }

    private func claudeComesBack(_ listed: AgentThread) {
        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([listed])
    }

    private func waitingInRules(run: Int = 1) -> AgentThread { thread(run: run, .failed, stopped: true, in: "/k/rules") }

    func testWorkThatWaitsForClaudeIsResumedOnceOnItsOwnModelAndOnlyReportedWhenItsDone() async {
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "SHIPPED: The rules are in.")] : nil }
        backend.runReports = ["run-1": "Error: Claude usage limit reached.", "run-2": "The rules are in."]
        let waits = await stop(in: "/k/rules")
        XCTAssertTrue(waits)
        let stopped = waitingInRules()
        for _ in 0..<3 { controller.threadsChanged([stopped]) }
        XCTAssertEqual(backend.carriedOn, [], "it only works on Claude")
        await until { self.controller.filing.isEmpty }
        XCTAssertTrue(controller.filing.isEmpty)

        for _ in 0..<3 { claudeComesBack(stopped) }
        await until { !self.backend.carriedOn.isEmpty }
        _ = await controller.carriesOn(after: stopped)
        XCTAssertEqual(backend.carriedOn, [.init(threadID: "w", run: "run-1", model: nil)])
        XCTAssertEqual(backend.carryOnNotes, [Prompts.claudesBack])
        XCTAssertTrue(controller.inbox.entries.isEmpty, "it isn't over, so it didn't fail")

        controller.threadsChanged([thread(run: 2, .running, in: "/k/rules")])
        let last = thread(run: 2, .completed, in: "/k/rules")
        controller.threadsChanged([last])
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty }
        XCTAssertEqual(controller.inbox.entries.map(\.text), ["The rules are in."])
        XCTAssertEqual(backend.carriedOn.count, 1)
        XCTAssertTrue(savedLimit.moves.isEmpty)
    }

    func testARestartWhileItWaitsOrAfterTheResetStillResumesIt() async {
        for (isHandOff, restartsAfterTheReset) in [(false, false), (false, true), (true, false), (true, true)] {
            backend = FakeBackend()
            savedInbox = Inbox(since: .distantPast)
            savedLimit = ClaudeUsageLimit()
            clock = resetAt.addingTimeInterval(-3600)
            controller = launch()
            let folder = isHandOff ? "/code/mine" : "/k/rules"
            if isHandOff {
                backend.untraceable = ["w"]
                controller.inbox.startedForYou("w", at: clock)
                controller.keepInbox()
            }
            _ = await stop(in: folder)
            let stopped = thread(run: 1, .failed, stopped: true, in: folder)
            if restartsAfterTheReset { clock = resetAt.addingTimeInterval(8 * 3600) }
            controller = launch()
            controller.threadsChanged([stopped])
            let goesOn = await controller.carriesOn(after: stopped)
            XCTAssertTrue(goesOn, "a hand-off: \(isHandOff), restarted after the reset: \(restartsAfterTheReset)")
            if !restartsAfterTheReset { claudeComesBack(stopped) }
            await until { !self.backend.carriedOn.isEmpty }
            XCTAssertEqual(backend.carriedOn, [.init(threadID: "w", run: "run-1", model: nil)])
            XCTAssertTrue(controller.inbox.entries.isEmpty)
        }
    }

    func testWorkNobodyCanResumeIsReportedAsStopped() async {
        func reported(_ stopped: AgentThread) async {
            controller.threadsChanged([stopped])
            await until { !self.controller.inbox.entries.isEmpty && !self.controller.inbox.owes(stopped) }
        }
        backend.runReports = ["run-1": "Error: Claude usage limit reached."]
        controller.threadsChanged([thread(run: 1, .running, in: "/k/rules")])
        var noReset = waitingInRules()
        noReset.usageLimitResetAt = nil
        await reported(noReset)

        savedInbox = Inbox(since: .distantPast)
        controller = launch()
        let stopped = waitingInRules()
        _ = await stop(in: "/k/rules")
        XCTAssertFalse(savedLimit.waiting.isEmpty)
        clock = resetAt.addingTimeInterval(ClaudeUsageLimit.longestWaitToResume + 1)
        controller = launch()
        await reported(stopped)
        XCTAssertTrue(savedLimit.waiting.isEmpty)

        savedInbox = Inbox(since: .distantPast)
        clock = resetAt.addingTimeInterval(-3600)
        controller = launch()
        backend.refusesCarryOns = true
        _ = await stop(in: "/k/rules")
        XCTAssertTrue(controller.inbox.entries.isEmpty)
        claudeComesBack(stopped)
        await reported(stopped)
        XCTAssertEqual(backend.carriedOn.count, 1)
        XCTAssertTrue(savedLimit.resumed.isEmpty)
    }

    func testAStopAlreadyReportedIsNeverResumedOnTopOfWhateverCameOfIt() async {
        let stopped = waitingInRules()
        controller.inbox.skip(stopped)
        claudeComesBack(stopped)
        for (id, folder, isDelegated) in [("router", "/shades/router", false), ("delegated", "/code/mine", true), ("yours", "/code/mine", false), ("handedOver", "/code/mine", false)] {
            clock = resetAt.addingTimeInterval(-3600)
            if id == "router" || isDelegated {
                controller.threadsChanged([thread(id, run: 1, .running, in: folder, isDelegated: isDelegated)])
                let failed = thread(id, run: 1, .failed, stopped: true, in: folder, isDelegated: isDelegated)
                controller.threadsChanged([failed])
                _ = await controller.carriesOn(after: failed)
            }
            let left = thread(id, run: 1, .failed, stopped: true, in: folder, isDelegated: isDelegated)
            controller.inbox.startedForYou("handedOver", at: clock)
            claudeComesBack(left)
            let goesOn = await controller.carriesOn(after: left)
            XCTAssertFalse(goesOn, id)
        }
        XCTAssertEqual(backend.carriedOn, [])
    }

    func testOnlyTheLastOfSeveralStoppedTurnsIsResumed() async {
        _ = await stop(in: "/k/rules")
        for run in 2...6 { _ = await stop(run: run, in: "/k/rules") }
        claudeComesBack(waitingInRules(run: 6))
        await until { !self.backend.carriedOn.isEmpty }
        XCTAssertEqual(backend.carriedOn.map(\.run), ["run-6"], "a schedule asked six times while Claude was out, and once is enough")
    }

    func testLosingT3AtTheResetAsksAgainUntilItAnswers() async {
        _ = await stop(in: "/k/rules")
        backend.carryOnError = URLError(.networkConnectionLost)
        claudeComesBack(waitingInRules())
        await until { self.backend.carriedOn.count > 2 }
        backend.carryOnError = nil
        let goesOn = await controller.carriesOn(after: waitingInRules())
        XCTAssertTrue(goesOn)
        XCTAssertEqual(Set(backend.carriedOn.map(\.run)), ["run-1"])
    }

    func testAnAnswerYouGaveStaysGivenWhenTheAppResumesTheWork() async {
        let asked = thread(run: 1, .completed, in: "/k/rules")
        controller.inbox.skip(asked)
        controller.threadsChanged([asked])
        controller.inbox.flag("Which colour?", from: asked, startedBy: .you, at: clock, id: "row")
        controller.inbox.markReplied("row", at: clock + 60)
        controller.keepInbox()
        clock += 60
        let replied = clock
        func turn(_ status: AgentStatus, run: Int, stopped: Bool = false, at: Date) -> AgentThread {
            var turn = thread(run: run, status, stopped: stopped, in: "/k/rules")
            (turn.lastWordsFromYouAt, turn.lastMessageAt, turn.lastRunStartedAt) = (replied, at, at)
            return turn
        }
        controller.threadsChanged([turn(.running, run: 2, at: replied)])
        let stopped = turn(.failed, run: 2, stopped: true, at: replied)
        controller.threadsChanged([stopped])
        _ = await controller.carriesOn(after: stopped)
        claudeComesBack(stopped)
        await until { !self.backend.carriedOn.isEmpty }
        _ = await controller.carriesOn(after: stopped)
        controller.threadsChanged([turn(.running, run: 3, at: clock)])
        XCTAssertEqual(controller.inbox.entries.first?.repliedAt, replied, "the new turn is the rest of the one you started")
        controller = launch()
        controller.threadsChanged([turn(.running, run: 3, at: clock)])
        XCTAssertEqual(controller.inbox.entries.first?.repliedAt, replied)
    }

    func testAThreadTracedToTheFrontDoorStaysOnClaude() async {
        backend.origins["router"] = ThreadOrigin(title: "What's this?", projectPath: "/shades/router", startedBy: .person)
        backend.origins["w"] = ThreadOrigin(title: "Work", projectPath: "/k/builder", startedBy: .thread("router"))
        let carriedOn = await stop()
        XCTAssertFalse(carriedOn)
    }

    private func askWhichColour() {
        let asked = thread(run: 1, .completed)
        controller.inbox.skip(asked)
        controller.threadsChanged([asked])
        controller.inbox.flag("Which colour?", from: asked, startedBy: .you, at: clock, id: "row")
        controller.keepInbox()
        clock += 60
    }

    private func carriedOnBy(run: Int, _ status: AgentStatus, noted: Date) -> AgentThread {
        var carried = thread(run: run, status, on: .fallback)
        carried.lastRunStartedAt = noted
        carried.lastMessageAt = noted
        return carried
    }

    func testCarryingItOnNeverAnswersWhatItAskedYouEvenWhenTheAppRestartsRightAfter() async throws {
        askWhichColour()
        _ = await stop(run: 2)
        savedInbox = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(savedInbox))
        controller = launch()
        clock += 1
        controller.threadsChanged([carriedOnBy(run: 3, .running, noted: clock)])
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == "row" && $0.needsYou })
    }

    func testYourOwnReplyAnswersItWhetherOrNotT3TookTheNote() async {
        for refuses in [false, true] {
            savedInbox = Inbox(since: .distantPast)
            savedLimit = ClaudeUsageLimit()
            controller = launch()
            backend.refusesCarryOns = refuses
            askWhichColour()
            _ = await stop(run: 2)
            clock += 30
            var replied = thread(run: 4, .running, on: refuses ? nil : .fallback)
            replied.lastWordsFromYouAt = clock
            replied.lastMessageAt = clock
            replied.lastRunStartedAt = clock
            controller.threadsChanged([replied])
            XCTAssertFalse(controller.inbox.entries.contains { $0.id == "row" && $0.needsYou }, "T3 refused the note: \(refuses)")
        }
    }

    func testTheAnswerToYourReplyComesBackOnItsRowWhenItWasCarriedOn() async {
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "NOTE: Blue is in.")] : nil }
        backend.runReports = ["run-2": "Error: Claude usage limit reached.", "run-3": "Blue is in."]
        askWhichColour()
        controller.inbox.markReplied("row", at: clock)
        let replied = clock
        func turn(_ status: AgentStatus, stopped: Bool = false) -> AgentThread {
            var turn = thread(run: 2, status, stopped: stopped)
            (turn.lastWordsFromYouAt, turn.lastMessageAt, turn.lastRunStartedAt) = (replied, replied, replied)
            return turn
        }
        controller.threadsChanged([turn(.running)])
        controller.threadsChanged([turn(.failed, stopped: true)])
        _ = await controller.carriesOn(after: turn(.failed, stopped: true))
        await until { self.controller.filing.isEmpty }
        clock += 1
        let noted = clock
        for status in [AgentStatus.running, .completed] {
            clock += 60
            var carried = carriedOnBy(run: 3, status, noted: noted)
            carried.lastWordsFromYouAt = replied
            controller.threadsChanged([carried])
        }
        await until { self.controller.inbox.entries.first?.answer != nil }
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["row"])
        XCTAssertEqual(controller.inbox.entries.first?.answer, "Blue is in.")
    }

    func testAnAgentAlreadyToldBeforeTheLimitIsntToldAgainByTheRestOfTheWork() async {
        let boss = ThreadOrigin(title: "Boss", projectPath: "/k/builder", startedBy: .person)
        backend.origins = ["boss": boss, "w": ThreadOrigin(title: "Work", projectPath: "/k/builder", startedBy: .thread("boss"))]
        backend.runReports = ["run-1": "The build works.", "run-2": "Nothing left to do."]
        backend.said["boss"] = [Exchange(id: "told", asker: .agent(threadID: "w"), askedAt: clock - 5, ask: "The build works.")]
        backend.said["w"] = [Exchange(id: "asked", asker: .agent(threadID: "boss"), askedAt: clock - 30, ask: "Fix the build", opensRun: "run-2")]
        func launched(_ thread: AgentThread) -> AgentThread {
            var thread = thread
            thread.startedByAgent = true
            return thread
        }
        controller.threadsChanged([launched(thread(run: 1, .running))])
        controller.threadsChanged([launched(thread(run: 1, .failed, stopped: true))])
        _ = await controller.carriesOn(after: thread(run: 1, .failed, stopped: true))
        clock += 60
        controller.threadsChanged([launched(carriedOnBy(run: 2, .running, noted: clock))])
        let last = launched(carriedOnBy(run: 2, .completed, noted: clock))
        controller.threadsChanged([last])
        await until { !self.controller.inbox.owes(last) && self.controller.filing.isEmpty }
        XCTAssertEqual(backend.sent.filter { $0.threadID == "boss" }.count, 0)
    }

    func testAServerThreadStoppedByClaudesLimitCarriesOnThereWithNoMacPaths() async {
        let onServer = thread("srv-kitten", run: 1, .failed, stopped: true, in: builder.folder, machine: .server)
        let onServerBrain = thread("srv-brain", run: 1, .failed, stopped: true, in: "/home/someone/brain", machine: .server)
        controller.threadsChanged([onServer, onServerBrain])
        let movedKitten = await controller.carriesOn(after: onServer)
        let movedBrain = await controller.carriesOn(after: onServerBrain)
        XCTAssertTrue(movedKitten)
        XCTAssertTrue(movedBrain)
        XCTAssertEqual(Set(backend.carriedOn), [
            .init(threadID: "srv-kitten", run: "srv-kitten-run-1", model: .fallback),
            .init(threadID: "srv-brain", run: "srv-brain-run-1", model: .fallback),
        ])
        XCTAssertEqual(backend.carryOnNotes, [Prompts.carryOn(for: []), Prompts.carryOn(for: [])])
    }

    func testAnUntraceableThreadLeavesClaudeOnlyWhenNoKittenWaitsForClaudeAndClearsStaleWaiting() async {
        let fallbackRules = Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false, usesInbox: true, usesFallback: true)
        kittens = [builder, fallbackRules]
        backend.untraceable = ["lost", "srv-lost"]
        let stopped = thread("lost", run: 1, .failed, stopped: true, in: "/k/builder")
        savedLimit.wait(stopped)
        controller = launch()
        controller.threadsChanged([stopped])
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["lost"])
        XCTAssertNil(savedLimit.waiting["lost"])

        let serverStopped = thread("srv-lost", run: 1, .failed, stopped: true, in: "/home/someone/brain", machine: .server)
        controller.threadsChanged([serverStopped])
        let serverCarried = await controller.carriesOn(after: serverStopped)
        XCTAssertTrue(serverCarried)
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["lost", "srv-lost"])

        kittens = [builder, rules]
        backend.untraceable = ["srv-waits"]
        let serverWaits = thread("srv-waits", run: 1, .failed, stopped: true, in: "/home/someone/brain", machine: .server)
        controller.threadsChanged([serverWaits])
        let waitsOnServer = await controller.carriesOn(after: serverWaits)
        XCTAssertTrue(waitsOnServer)
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["lost", "srv-lost"])
        XCTAssertEqual(savedLimit.waiting["srv-waits"], "srv-waits-run-1")
    }

    func testASettledScheduledThreadCarriesOnWhileASettledNonScheduledThreadStaysPut() async {
        backend.scheduled = [ScheduledTask(title: "Daily picks", projectID: "p", runsAtSetTime: false, threadID: "routine")]
        var routine = thread("routine", run: 1, .failed, stopped: true, in: "/k/builder", machine: .server)
        routine.settledAt = clock
        var ordinary = thread("ordinary", run: 1, .failed, stopped: true, in: "/code/mine")
        ordinary.settledAt = clock
        controller.threadsChanged([routine, ordinary])
        await until { self.backend.carriedOn.contains { $0.threadID == "routine" } }
        XCTAssertEqual(backend.carriedOn.map(\.threadID), ["routine"])
    }

    func testAnIdleScheduledThreadSwitchesToFallbackWhileClaudesOutAndReturnsWithItsModelAndEffortAtReset() async {
        let opus = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh")
        let sonnet = ModelChoice(provider: "claudeAgent", model: "claude-sonnet-5-5", effort: "")
        backend.scheduled = [
            ScheduledTask(title: "Mac routine", projectID: "p1", runsAtSetTime: false, threadID: "mac-sched"),
            ScheduledTask(title: "Server routine", projectID: "p2", runsAtSetTime: false, threadID: "srv-sched"),
            ScheduledTask(title: "Disabled", projectID: "p2", enabled: false, runsAtSetTime: false, threadID: "disabled"),
            ScheduledTask(title: "Rules routine", projectID: "p3", runsAtSetTime: false, threadID: "rules-sched"),
        ]
        backend.modes["mac-sched"] = .auto
        backend.modes["srv-sched"] = .auto
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let macSched = thread("mac-sched", run: 1, .completed, on: opus, in: "/k/builder", mode: .auto)
        let srvSched = thread("srv-sched", run: 1, .completed, on: sonnet, in: "/k/builder", mode: .auto, machine: .server)
        let disabled = thread("disabled", run: 1, .completed, on: opus, in: "/code/mine", mode: .auto)
        let rulesSched = thread("rules-sched", run: 1, .completed, on: opus, in: "/k/rules", mode: .auto)

        controller.threadsChanged([trigger, macSched, srvSched, disabled, rulesSched])
        await until { self.backend.switched["mac-sched"] == .model(.fallback) && self.backend.switched["srv-sched"] == .model(.fallback) }
        XCTAssertNil(backend.switched["disabled"])
        XCTAssertNil(backend.switched["rules-sched"])
        XCTAssertEqual(backend.modes["mac-sched"], .fullAccess)
        XCTAssertEqual(backend.modes["srv-sched"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["mac-sched"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(savedLimit.heldModes["srv-sched"], .init(original: .auto, held: .fullAccess))
        XCTAssertTrue(savedLimit.serverThreads.contains("srv-sched"))
        XCTAssertEqual(savedLimit.moves["mac-sched"]?.usual, .model(opus))
        XCTAssertEqual(savedLimit.moves["srv-sched"]?.usual, .model(sonnet))

        let macOnFallback = thread("mac-sched", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .fullAccess)
        let srvOnFallback = thread("srv-sched", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .fullAccess, machine: .server)
        controller.threadsChanged([macOnFallback, srvOnFallback, disabled, rulesSched])

        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([macOnFallback, srvOnFallback, disabled, rulesSched])
        await until { self.backend.switched["mac-sched"] == .model(opus) && self.backend.switched["srv-sched"] == .model(sonnet) }
        XCTAssertEqual(backend.switched["mac-sched"], .model(opus))
        XCTAssertEqual(backend.switched["srv-sched"], .model(sonnet))

        let macBackOnClaude = thread("mac-sched", run: 1, .completed, on: opus, in: "/k/builder", mode: .fullAccess)
        let srvBackOnClaude = thread("srv-sched", run: 1, .completed, on: sonnet, in: "/k/builder", mode: .fullAccess, machine: .server)
        controller.threadsChanged([macBackOnClaude, srvBackOnClaude, disabled, rulesSched])
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modes["mac-sched"], .auto)
        XCTAssertEqual(backend.modes["srv-sched"], .auto)
    }

    func testARoutineNoKittenOwnsWaitsForClaudeOnTheServerWhileAKittensRoutineSwitches() async {
        backend.scheduled = [
            ScheduledTask(title: "Routine", projectID: "p1", runsAtSetTime: false, threadID: "routine"),
            ScheduledTask(title: "Builder routine", projectID: "p2", runsAtSetTime: false, threadID: "builder-routine"),
        ]
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let routine = thread("routine", run: 1, .completed, on: .frontier, in: "/home/someone/routines", mode: .auto, machine: .server)
        let builderRoutine = thread("builder-routine", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .auto, machine: .server)

        controller.threadsChanged([trigger, routine, builderRoutine])
        await until {
            self.backend.switched["builder-routine"] == .model(.fallback)
                && self.controller.switches["routine"] == nil
                && self.controller.switches["builder-routine"] == nil
        }
        XCTAssertNil(backend.switched["routine"], "a routine no kitten owns keeps to its folder's walls only on Claude")
        XCTAssertNil(savedLimit.moves["routine"])

        let missedRun = thread("routine", run: 2, .failed, on: .frontier, stopped: true, in: "/home/someone/routines", mode: .auto, machine: .server)
        controller.threadsChanged([missedRun])
        let waits = await controller.carriesOn(after: missedRun)
        XCTAssertTrue(waits)
        XCTAssertFalse(backend.carriedOn.contains { $0.threadID == "routine" })
        XCTAssertEqual(savedLimit.waiting["routine"], "routine-run-2")

        claudeComesBack(missedRun)
        await until { self.backend.carriedOn.contains { $0.threadID == "routine" } }
        XCTAssertEqual(backend.carriedOn.filter { $0.threadID == "routine" }, [.init(threadID: "routine", run: "routine-run-2", model: nil)])
        XCTAssertNil(backend.switched["routine"])
    }

    func testARoutineNoKittenOwnsWaitsWhateverTheAppLastHeardOfItsSchedule() async {
        let routineTask = ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "routine")
        let cases: [(name: String, scheduled: [ScheduledTask]?, serverListIn: Bool, machine: Machine)] = [
            ("T3 hasn't given the schedule list", nil, true, .mac),
            ("resumed since the app last looked", [routineTask], true, .mac),
            ("paused", [ScheduledTask(title: "Routine", projectID: "p", enabled: false, runsAtSetTime: false, threadID: "routine")], true, .mac),
            ("the server's list hasn't arrived", [], false, .server),
        ]
        for (name, scheduled, serverListIn, machine) in cases {
            backend = FakeBackend()
            savedLimit = ClaudeUsageLimit()
            controller = launch()
            backend.scheduled = scheduled
            backend.serverSchedulesArrived = serverListIn
            let stopped = thread("routine", run: 1, .failed, on: .frontier, stopped: true, in: "/home/someone/routines", machine: machine)
            controller.threadsChanged([stopped])
            let waits = await controller.carriesOn(after: stopped)
            XCTAssertTrue(waits, name)
            XCTAssertTrue(backend.carriedOn.isEmpty, name)
            XCTAssertEqual(savedLimit.waiting["routine"], "routine-run-1", name)
        }
    }

    func testWorkNoKittenOwnsAndNoScheduleNamesStillCarriesOn() async {
        backend.scheduled = [ScheduledTask(title: "Other", projectID: "p", runsAtSetTime: false, threadID: "other")]
        let carriedOn = await stop("yours", in: "/home/someone/routines")
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.carriedOn.map(\.model), [.fallback])
    }

    func testARoutineThatCantBeTracedToAKittenWaitsForClaudeEvenWithNoScreenlessKitten() async {
        kittens = [builder]
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "lost-routine")]
        backend.untraceable = ["lost-routine"]
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let lost = thread("lost-routine", run: 1, .completed, on: .frontier, in: "/home/someone/routines", mode: .auto, machine: .server)
        controller.threadsChanged([trigger, lost])
        await until { self.controller.switches["lost-routine"] == nil && self.backend.carriedOn.contains { $0.threadID == "trigger" } }
        XCTAssertNil(backend.switched["lost-routine"])
    }

    func testAnIdleScheduledThreadInAutoOnAHeldFallbackHoldsAutoAndGetsItBackAtReset() async {
        let heldFallback = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
        settings.fallbackModel = heldFallback
        controller = launch()
        backend.modes["sched"] = .auto
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")]
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let sched = thread("sched", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .auto)

        controller.threadsChanged([trigger, sched])
        await until { self.backend.switched["sched"] == .model(heldFallback) }
        XCTAssertEqual(backend.modesSet, [.approvalRequired])
        XCTAssertEqual(backend.modes["sched"], .approvalRequired)
        XCTAssertEqual(savedLimit.heldModes["sched"], .init(original: .auto, held: .approvalRequired))

        let onGrok = thread("sched", run: 1, .completed, on: heldFallback, in: "/k/builder", mode: .approvalRequired)
        controller.threadsChanged([onGrok])
        XCTAssertEqual(backend.modes["sched"], .approvalRequired)

        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([onGrok])
        await until { self.backend.switched["sched"] == .model(.frontier) }
        controller.threadsChanged([thread("sched", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .approvalRequired)])
        await until { self.savedLimit.heldModes.isEmpty }
        XCTAssertEqual(backend.modesSet, [.approvalRequired, .auto])
    }

    func testAManualSwitchBackDuringAnOutageIsRespectedForScheduledThreads() async {
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")]
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let sched = thread("sched", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .auto)
        controller.threadsChanged([trigger, sched])
        await until { self.backend.switched["sched"] == .model(.fallback) }
        let switchedCount = backend.switchesAsked

        let onFallback = thread("sched", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .fullAccess)
        controller.threadsChanged([onFallback])
        controller.threadsChanged([sched])
        controller.threadsChanged([sched])
        XCTAssertEqual(backend.switchesAsked, switchedCount)

        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([sched])
        var secondTrigger = thread("trigger2", run: 2, .failed, stopped: true, in: "/k/builder")
        secondTrigger.usageLimitResetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([secondTrigger, sched])
        await until { self.backend.switchesAsked > switchedCount }
        XCTAssertEqual(backend.switched["sched"], .model(.fallback))
    }

    func testLegacySavedLimitWithoutAwaitingFallbackOrHeldModesDecodesCleanly() throws {
        let json = #"{"resetAt":1795726800,"moves":{"t":{"to":{"provider":"antigravity","model":"gemini-4-neon","effort":"high"},"after":"run-1","isBack":false}},"heldFromAuto":["legacy"],"resumed":{},"waiting":{}}"#
        let decoded = try JSONDecoder().decode(ClaudeUsageLimit.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.moves["t"]?.after, "run-1")
        XCTAssertEqual(decoded.moves["t"]?.awaitingFallback, false)
        XCTAssertEqual(decoded.heldModes["legacy"], .init(original: .auto, held: .approvalRequired))
        XCTAssertTrue(decoded.serverThreads.isEmpty)
    }

    func testAlreadyMovedAntigravityThreadsUpgradeToFullAccessOnMacAndServerAndRestoreAtResetWhileRouterStaysAskFirst() async {
        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.started("srv-routine", on: .fallback, insteadOf: .frontier)
        limit.started("mac-auto", on: .fallback, insteadOf: .frontier)
        savedLimit = Self.onDisk(limit)
        backend.modes["srv-routine"] = .auto
        backend.modes["mac-auto"] = .approvalRequired
        backend.modes["mac-edits"] = .autoAcceptEdits
        backend.modes["router"] = .approvalRequired
        backend.modes["rules-stuck"] = .auto
        backend.scheduled = [ScheduledTask(title: "Daily check", projectID: "p", runsAtSetTime: false, threadID: "mac-edits")]
        controller = launch()

        let srvRoutine = thread("srv-routine", run: 1, .completed, on: .fallback, in: "/home/someone/brain", mode: .auto, machine: .server)
        let macAuto = thread("mac-auto", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .approvalRequired)
        let macEdits = thread("mac-edits", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .autoAcceptEdits)
        let router = thread("router", run: 1, .completed, on: .fallback, in: "/shades/router", mode: .approvalRequired)
        let rulesStuck = thread("rules-stuck", run: 1, .completed, on: .fallback, in: "/k/rules", mode: .auto)

        for _ in 0..<3 {
            controller.threadsChanged([srvRoutine, macAuto, macEdits, router, rulesStuck])
        }
        await until {
            self.backend.modes["srv-routine"] == .fullAccess
                && self.backend.modes["mac-auto"] == .fullAccess
                && self.backend.modes["mac-edits"] == .fullAccess
        }
        XCTAssertEqual(backend.modes["router"], .approvalRequired, "the off-Claude router stays ask-first")
        XCTAssertEqual(backend.modes["rules-stuck"], .auto, "a kitten waiting for Claude is not touched")
        XCTAssertEqual(backend.modesSet.count, 3, "concurrent thread updates deduplicate mode upgrades")
        XCTAssertEqual(savedLimit.heldModes["srv-routine"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(savedLimit.heldModes["mac-auto"], .init(original: .approvalRequired, held: .fullAccess))
        XCTAssertEqual(savedLimit.heldModes["mac-edits"], .init(original: .autoAcceptEdits, held: .fullAccess))
        XCTAssertTrue(savedLimit.serverThreads.contains("srv-routine"))

        let srvUpgraded = thread("srv-routine", run: 1, .completed, on: .fallback, in: "/home/someone/brain", mode: .fullAccess, machine: .server)
        let macAutoUpgraded = thread("mac-auto", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .fullAccess)
        let macEditsUpgraded = thread("mac-edits", run: 1, .completed, on: .fallback, in: "/k/builder", mode: .fullAccess)
        controller.threadsChanged([srvUpgraded, macAutoUpgraded, macEditsUpgraded, router, rulesStuck])

        clock = resetAt.addingTimeInterval(1)
        controller.threadsChanged([srvUpgraded, macAutoUpgraded, macEditsUpgraded, router, rulesStuck])
        await until { self.backend.switched["srv-routine"] == .model(.frontier) && self.backend.switched["mac-auto"] == .model(.frontier) }

        let srvBack = thread("srv-routine", run: 1, .completed, on: .frontier, in: "/home/someone/brain", mode: .fullAccess, machine: .server)
        let macAutoBack = thread("mac-auto", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .fullAccess)
        controller.threadsChanged([srvBack, macAutoBack, macEditsUpgraded, router, rulesStuck])
        await until { self.backend.modes["srv-routine"] == .auto && self.backend.modes["mac-auto"] == .approvalRequired }
        XCTAssertEqual(backend.modes["mac-edits"], .fullAccess, "still on Antigravity so stays full-access")
        XCTAssertEqual(savedLimit.heldModes["mac-edits"], .init(original: .autoAcceptEdits, held: .fullAccess))

        controller.threadsChanged([thread("mac-edits", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .fullAccess)])
        await until { self.backend.modes["mac-edits"] == .autoAcceptEdits }
        XCTAssertTrue(savedLimit.heldModes.isEmpty)
    }

    func testUnlistedHeldThreadOnAntigravityKeepsItsHeldEntryDuringStartupWhileClaudeIsOut() async {
        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.holdMode(of: "scheduled-routine", from: .auto, to: .fullAccess)
        savedLimit = Self.onDisk(limit)
        backend.modes["scheduled-routine"] = .fullAccess
        backend.modeChangesToRefuse = 1
        controller = launch()

        controller.threadsChanged([])
        await until { self.controller.modeReturns["scheduled-routine"] == nil }
        XCTAssertEqual(savedLimit.heldModes["scheduled-routine"], .init(original: .auto, held: .fullAccess))
        XCTAssertEqual(backend.modes["scheduled-routine"], .fullAccess)
    }

    func testStaleListedModeAfterModeReturnStillPreparesFullAccessForCarryOnAndScheduledSwitch() async {
        var withHeld = ClaudeUsageLimit()
        withHeld.holdMode(of: "w", from: .auto, to: .fullAccess)
        savedLimit = Self.onDisk(withHeld)
        backend.modes["w"] = .fullAccess
        controller = launch()

        let stopped = thread("w", run: 1, .failed, on: .frontier, stopped: true, mode: .fullAccess)
        controller.threadsChanged([stopped])
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.modes["w"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["w"], .init(original: .auto, held: .fullAccess))

        var schedHeld = ClaudeUsageLimit()
        schedHeld.holdMode(of: "sched", from: .auto, to: .fullAccess)
        savedLimit = Self.onDisk(schedHeld)
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder"]
        backend.modes["sched"] = .fullAccess
        let task = ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")
        backend.scheduled = [task]
        controller = launch()
        controller.noteScheduledTasks([task])

        let trigger = thread("trigger", run: 1, .failed, on: .frontier, stopped: true, mode: .fullAccess)
        let sched = thread("sched", run: 1, .completed, on: .frontier, mode: .fullAccess)
        controller.threadsChanged([trigger, sched])
        await until { self.backend.switched["sched"] == .model(.fallback) }
        XCTAssertEqual(backend.modes["sched"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["sched"], .init(original: .auto, held: .fullAccess))
    }

    func testStaleListedModeStillUpgradesLiveSupervisedThreadInUpgradeAndCarryOn() async {
        savedLimit = Self.onDisk(ClaudeUsageLimit(resetAt: resetAt))
        backend.modes["t"] = .approvalRequired
        controller = launch()

        controller.threadsChanged([thread("t", run: 1, .completed, on: .fallback, mode: .auto)])
        await until { self.backend.modes["t"] == .fullAccess && self.controller.modeUpgrades["t"] == nil }
        XCTAssertEqual(backend.modes["t"], .fullAccess)

        backend.modes["w"] = .approvalRequired
        let stopped = thread("w", run: 1, .failed, on: .frontier, stopped: true, mode: .auto)
        controller.threadsChanged([stopped])
        let carriedOn = await controller.carriesOn(after: stopped)
        XCTAssertTrue(carriedOn)
        XCTAssertEqual(backend.modes["w"], .fullAccess)
    }

    func testIdleScheduledAntigravityRoutineRefreshesTasksAndUpgradesOutsideOutage() async {
        backend.modes["mac-sched"] = .auto
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "mac-sched")]
        controller = launch()

        let sched = thread("mac-sched", run: 1, .completed, on: .fallback, mode: .auto)
        controller.threadsChanged([sched])
        await until { self.backend.modes["mac-sched"] == .fullAccess }
        XCTAssertEqual(backend.modes["mac-sched"], .fullAccess)
        XCTAssertEqual(savedLimit.heldModes["mac-sched"], .init(original: .auto, held: .fullAccess))
    }

    func testUnlistedWorkingServerThreadAtResetKeepsMoveAndHeldModeUntilRestored() async {
        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.willSwitch("srv-work", to: .fallback, insteadOf: .frontier, before: "r1", on: .server)
        limit.didSwitch("srv-work")
        limit.holdMode(of: "srv-work", from: .auto, to: .fullAccess, on: .server)
        savedLimit = Self.onDisk(limit)
        backend.modes["srv-work"] = .fullAccess
        backend.refusesSwitches = true
        backend.modeChangesToRefuse = 1
        clock = resetAt.addingTimeInterval(1)
        controller = launch()

        controller.threadsChanged([])
        await until { self.backend.switchesAsked >= 1 }
        XCTAssertNotNil(savedLimit.moves["srv-work"])
        XCTAssertNotNil(savedLimit.heldModes["srv-work"])

        backend.refusesSwitches = false
        controller.threadsChanged([thread("srv-work", run: 2, .completed, on: .fallback, mode: .fullAccess, machine: .server)])
        await until { self.backend.switched["srv-work"] == .model(.frontier) }
        controller.threadsChanged([thread("srv-work", run: 2, .completed, on: .frontier, mode: .fullAccess, machine: .server)])
        await until { self.backend.modes["srv-work"] == .auto && self.savedLimit.heldModes["srv-work"] == nil }
    }

    func testRefusedBringBackResidualIsBackAndTransientUpgradeRefusalStillUpgradeAntigravityThreads() async {
        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.started("w", on: .fallback, insteadOf: .frontier)
        savedLimit = Self.onDisk(limit)
        backend.modes["w"] = .auto
        backend.refusesSwitches = true
        controller = launch()

        clock = resetAt.addingTimeInterval(1)
        let stuck = thread("w", run: 1, .completed, on: .fallback, mode: .auto)
        controller.threadsChanged([stuck])
        await until { self.backend.switchesAsked >= 1 }

        backend.modeChangesToRefuse = 1
        var trigger = thread("trigger", run: 1, .failed, on: .frontier, stopped: true, mode: .fullAccess)
        trigger.usageLimitResetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([trigger, stuck])
        _ = await controller.carriesOn(after: trigger)
        await until { self.backend.modeChangesToRefuse == 0 && self.controller.modeUpgrades["w"] == nil }
        controller.threadsChanged([trigger, stuck])
        await until { self.backend.modes["w"] == .fullAccess }
        XCTAssertEqual(backend.modes["w"], .fullAccess)
        backend.refusesSwitches = false

        let task = ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")
        backend.scheduled = [task]
        backend.modes["sched"] = .auto
        controller.noteScheduledTasks([task])
        var returned = thread("sched", run: 1, .failed, on: .frontier, stopped: true, mode: .auto)
        returned.usageLimitResetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([returned])
        let carried = await controller.carriesOn(after: returned)
        XCTAssertTrue(carried)
        controller.threadsChanged([thread("sched", run: 2, .completed, on: .fallback, mode: .fullAccess)])
        clock = clock.addingTimeInterval(7200)
        controller.threadsChanged([thread("sched", run: 2, .completed, on: .fallback, mode: .fullAccess)])
        await until { self.backend.switched["sched"] != nil }
        controller.threadsChanged([thread("sched", run: 2, .completed, on: .frontier, mode: .fullAccess)])
        await until { self.backend.modes["sched"] == .auto && self.savedLimit.heldModes["sched"] == nil }
        XCTAssertNotNil(savedLimit.moves["sched"])
        controller.threadsChanged([thread("sched", run: 2, .completed, on: .fallback, mode: .auto)])
        await until { self.backend.modes["sched"] == .fullAccess }
        XCTAssertEqual(backend.modes["sched"], .fullAccess)
    }

    func testStartupRaceBetweenInFlightModeReturnAndServerThreadListUpgradesLegacyHeldAntigravityThread() async {
        final class HoldingSetModeBackend: AgentBackend, @unchecked Sendable {
            let inner: FakeBackend
            var onSetMode: ((RuntimeMode, String, RuntimeMode?) async throws -> Bool)?

            init(inner: FakeBackend) { self.inner = inner }
            func connect() async throws { try await inner.connect() }
            func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { inner.start(prompt) }
            func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { inner.followUp(threadID: threadID, prompt) }
            func watchThreads() -> AsyncStream<[AgentThread]> { inner.watchThreads() }
            func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws { try await inner.respond(to: request, with: decision) }
            func open(threadID: String) async throws { try await inner.open(threadID: threadID) }
            func origin(of threadID: String) async -> ThreadOrigin? { await inner.origin(of: threadID) }
            func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool {
                if let onSetMode { return try await onSetMode(mode, threadID, expected) }
                return try await inner.setMode(mode, of: threadID, from: expected)
            }
        }

        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.holdMode(of: "srv", from: .auto, to: .approvalRequired, on: .server)
        savedLimit = Self.onDisk(limit)
        backend.modes["srv"] = .approvalRequired

        let wrapper = HoldingSetModeBackend(inner: backend)
        var setModeEntered = false
        var releaseSetMode: CheckedContinuation<Bool, Never>?
        wrapper.onSetMode = { mode, id, expected in
            if mode == .auto, id == "srv" {
                setModeEntered = true
                return await withCheckedContinuation { continuation in
                    releaseSetMode = continuation
                }
            }
            return try await self.backend.setMode(mode, of: id, from: expected)
        }
        let app = AppController(
            dependencies: AppDependencies(
                backend: wrapper,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                routerFolder: { "/shades/router" },
                inbox: savedInbox,
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                claudeLimit: savedLimit,
                saveClaudeLimit: { [unowned self] in self.savedLimit = Self.onDisk($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        app.askT3AgainAfter = 0.002

        app.threadsChanged([])
        await until { setModeEntered }
        let srv = thread("srv", run: 1, .completed, on: .fallback, mode: .approvalRequired, machine: .server)
        app.threadsChanged([srv])
        releaseSetMode?.resume(returning: false)
        await until { self.backend.modes["srv"] == .fullAccess }
        XCTAssertEqual(backend.modes["srv"], .fullAccess)
    }

    func testScheduledSwitchRetriesAfterTransientError() async {
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")]
        backend.switchErrorsToThrow = 1
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let sched = thread("sched", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .auto)
        controller.threadsChanged([trigger, sched])
        await until { self.backend.switched["sched"] == .model(.fallback) }
        XCTAssertEqual(backend.switchesAsked, 2)
    }

    func testRestartRemembersServerThreadsForBringBackBeforeServerListsThem() async {
        let mac = FakeBackend()
        let server = FakeBackend()
        let both = BothMachines(mac: mac, server: server)
        var limit = ClaudeUsageLimit(resetAt: resetAt)
        limit.willSwitch("srv-settled", to: .fallback, insteadOf: .frontier, before: "r1", on: .server)
        limit.didSwitch("srv-settled")
        let restarted = AppController(
            dependencies: AppDependencies(
                backend: both,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { self.kittens },
                inbox: Inbox(since: .distantPast),
                claudeLimit: limit.kept,
                saveClaudeLimit: { self.savedLimit = $0 }
            ),
            stage: FakeStage(log: Log()),
            now: { self.clock }
        )
        restarted.askT3AgainAfter = 0.01
        clock = resetAt.addingTimeInterval(1)
        restarted.threadsChanged([])
        await until { server.switched["srv-settled"] == .model(.frontier) }
        XCTAssertNil(mac.switched["srv-settled"])
    }

    func testDidBringBackPreservesFallbackRunLimitWhenWatchThreadsLagged() async {
        backend.scheduled = [ScheduledTask(title: "Routine", projectID: "p", runsAtSetTime: false, threadID: "sched")]
        let trigger = thread("trigger", run: 1, .failed, stopped: true, in: "/k/builder")
        let sched = thread("sched", run: 1, .completed, on: .frontier, in: "/k/builder", mode: .auto)
        controller.threadsChanged([trigger, sched])
        await until { self.backend.switched["sched"] == .model(.fallback) }

        var fallbackLimited = thread("sched", run: 2, .failed, on: .frontier, in: "/k/builder", mode: .auto)
        fallbackLimited.stoppedByUsageLimit = true
        fallbackLimited.usageLimitResetAt = resetAt.addingTimeInterval(7200)
        backend.listed = [fallbackLimited]

        clock = resetAt.addingTimeInterval(1)
        controller.clearExpiredClaudeLimit()
        await until { self.backend.switched["sched"] == .model(.frontier) }
        await until { self.savedLimit.moves["sched"]?.awaitingFallback == false }

        controller.threadsChanged([fallbackLimited])
        XCTAssertFalse(savedLimit.isActive(at: clock), "Gemini's limit on run-2 must not re-trip Claude fallback")
    }
}
