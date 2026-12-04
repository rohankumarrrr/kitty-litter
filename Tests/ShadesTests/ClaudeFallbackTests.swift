@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ClaudeFallbackTests: XCTestCase {
    private var log: Log!
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var clock = Date(timeIntervalSince1970: 1_795_723_200)
    private var savedLimits: [ClaudeUsageLimit] = []
    private var controller: AppController!
    private let builder = Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder")
    private var rules = Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false)

    override func setUp() async throws {
        log = Log()
        stage = FakeStage(log: log)
        backend = FakeBackend()
        backend.projects = ["/k/builder": "project-builder", "/k/rules": "project-rules"]
        var settings = Settings()
        settings.quickModel = .quick
        settings.frontierModel = .frontier
        settings.quickMode = .approvalRequired
        settings.frontierMode = .autoAcceptEdits
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in [self.builder, self.rules] },
                systemFacts: { HealthFacts() },
                fileExists: { _ in true },
                screenBlockGaps: { _ in [] },
                routerFolder: { "/shades/router" },
                kittensCheckSummary: { nil },
                saveClaudeLimit: { [unowned self] in self.savedLimits.append($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.start()
    }

    private var started: [AgentPrompt] {
        backend.sent.filter { $0.mode == .start }.map(\.prompt)
    }

    private var catSaid: [String] {
        stage.bubbles.compactMap { bubble in
            switch bubble {
            case .line(let text, _), .notice(_, let text, _, _), .reply(let text, _, _, _, _): text
            default: nil
            }
        }
    }

    private func claudeGoesOut(until resetAt: Date) async {
        controller.threadsChanged([
            AgentThread(
                id: "failed-claude",
                title: "Blocked",
                projectTitle: "Shades",
                status: .failed,
                model: "claude-opus-5-5",
                updatedAt: clock,
                provider: "claudeAgent",
                stoppedByUsageLimit: true,
                usageLimitResetAt: resetAt
            )
        ])
        await until { self.controller.claudeLimit.resetAt == resetAt }
    }

    func testGeminiFriendlyName() {
        XCTAssertEqual(ModelNames.friendly(.fallback), "Gemini 4 Neon")
        XCTAssertEqual(ModelNames.friendly(model: "gemini-4-neon"), "Gemini 4 Neon")
    }

    func testWithClaudeOutBothTheFrontDoorAndWorkGoToTheFallbackAndReturnToClaudeAtReset() async throws {
        var auto = controller.settings
        auto.quickMode = .auto
        controller.apply(auto)

        let resetAt = clock.addingTimeInterval(3600)
        await claudeGoesOut(until: resetAt)
        XCTAssertEqual(savedLimits.last?.resetAt, resetAt)

        backend.replies = [
            [.finished(fullText: "HANDOFF: Fix the build")],
            [.finished(fullText: "Done.")]
        ]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("Fix the build")
        await until { self.started.count == 2 }

        XCTAssertEqual(started[0].model, .fallback)
        XCTAssertEqual(started[0].projectID, backend.projects["/shades/router"])
        XCTAssertEqual(started[0].runtimeMode, .approvalRequired, "an off-Claude front door never runs in auto")
        XCTAssertTrue(started[0].text.contains(Prompts.offClaudeFrontDoor))
        XCTAssertEqual(started[1].model, .fallback)
        XCTAssertEqual(started[1].runtimeMode, .fullAccess, "Antigravity work threads always start in full access")
        XCTAssertEqual(controller.frontierName, "Gemini 4 Neon")

        let findings = await controller.runHealthCheck()
        let report = HealthCheck.report(findings, pid: 1, version: "1", at: clock)
        XCTAssertTrue(report.ok)
        XCTAssertEqual(findings.first { $0.check == "front door" }?.ok, true)
        let advice = try XCTUnwrap(findings.first { $0.check == HealthCheck.claudeFallback })
        XCTAssertTrue(advice.advice)
        XCTAssertTrue(advice.problem?.contains("Gemini 4 Neon") == true)
        XCTAssertTrue(advice.problem?.contains("front door") == true)

        clock = resetAt.addingTimeInterval(1)
        backend.replies = [
            [.finished(fullText: "HANDOFF: Check again")],
            [.finished(fullText: "All good.")]
        ]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("Check again")
        await until { self.started.count == 4 }

        XCTAssertEqual(started[2].model, .quick)
        XCTAssertEqual(started[2].runtimeMode, .auto)
        XCTAssertFalse(started[2].text.contains(Prompts.offClaudeFrontDoor))
        XCTAssertEqual(started[3].model, .frontier)
        XCTAssertEqual(controller.frontierName, "Opus")
        XCTAssertNil(controller.claudeLimit.resetAt)

        let afterFindings = await controller.runHealthCheck()
        XCTAssertNil(afterFindings.first { $0.check == HealthCheck.claudeFallback })
    }

    func testTheFrontDoorRetriesImmediatelyOnTheFallbackWhenClaudeHitsItsLimit() async {
        var auto = controller.settings
        auto.quickMode = .auto
        controller.apply(auto)

        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)],
            [.finished(fullText: "Four.")]
        ]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("What is 2 + 2?")
        await until { self.catSaid.contains("Four.") }

        XCTAssertEqual(started.map(\.model), [.quick, .fallback])
        XCTAssertEqual(started[1].runtimeMode, .approvalRequired)
        XCTAssertTrue(started[1].text.contains(Prompts.offClaudeFrontDoor))
        XCTAssertEqual(backend.archived, ["thread-1"], "the empty failed Claude thread is discarded")
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)
    }

    func testAFollowUpThatHitsTheLimitKeepsTheConversationItFollowedAndAnswersOnTheFallback() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [
            [.finished(fullText: "Four.")],
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)],
            [.finished(fullText: "Six.")]
        ]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("What is 2 + 2?")
        await until { self.catSaid.contains("Four.") }
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("And 3 + 3?")
        await until { self.catSaid.contains("Six.") }

        XCTAssertEqual(backend.sent.map(\.mode), [.start, .followUp, .start])
        XCTAssertEqual(backend.sent.map(\.prompt.model), [.quick, .quick, .fallback])
        XCTAssertEqual(backend.archived, [], "the thread it followed already holds an answer")

        clock = resetAt.addingTimeInterval(1)
        backend.replies = [[.finished(fullText: "Eight.")]]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("And 4 + 4?")
        await until { self.catSaid.contains("Eight.") }

        XCTAssertEqual(backend.sent.map(\.mode), [.start, .followUp, .start, .start])
        XCTAssertEqual(backend.sent.last?.prompt.model, .quick, "once Claude resets, Ask starts fresh back on Opus")
    }

    func testShadesBoxInTheKittyLitterFallsBackImmediatelyAndReturnsToClaudeAtReset() async {
        var auto = controller.settings
        auto.quickMode = .auto
        controller.apply(auto)

        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }
        controller.channelsPressed()
        let shadesSaid: (String) -> Bool = { [weak self] text in
            guard let posts = self?.stage.channelsUpdated.last?.channel(.shades)?.posts else { return false }
            return posts.contains { post in
                switch post {
                case .message(let message), .alsoSent(let message, _): message.text == text
                case .thread: false
                }
            }
        }

        backend.replies = [
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)],
            [.finished(fullText: "Four.")],
            [.finished(fullText: "Six.")],
            [.finished(fullText: "Eight.")]
        ]
        controller.messagesAction(.send("What is 2 + 2?", to: .router, shownIn: .shades))
        let sawFour = await until { shadesSaid("Four.") }
        XCTAssertTrue(sawFour)

        XCTAssertEqual(started.map(\.model), [.quick, .fallback])
        XCTAssertEqual(started[1].runtimeMode, .approvalRequired)
        XCTAssertTrue(started[1].text.contains(Prompts.offClaudeFrontDoor))
        XCTAssertEqual(backend.archived, ["thread-1"])
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)

        controller.messagesAction(.send("And 3 + 3?", to: .router, shownIn: .shades))
        let sawSix = await until { shadesSaid("Six.") }
        XCTAssertTrue(sawSix)
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start, .followUp])
        XCTAssertEqual(backend.sent.last?.prompt.model, .fallback)

        clock = resetAt.addingTimeInterval(1)
        controller.messagesAction(.send("And 4 + 4?", to: .router, shownIn: .shades))
        let sawEight = await until { shadesSaid("Eight.") }
        XCTAssertTrue(sawEight)
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start, .followUp, .start])
        XCTAssertEqual(backend.sent.last?.prompt.model, .quick)
        XCTAssertEqual(backend.sent.last?.prompt.runtimeMode, .auto)
        XCTAssertFalse(backend.sent.last?.prompt.text.contains(Prompts.offClaudeFrontDoor) == true)

        let secondReset = clock.addingTimeInterval(3600)
        backend.replies = [
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: secondReset)],
            [.finished(fullText: "Ten.")]
        ]
        controller.messagesAction(.send("And 5 + 5?", to: .router, shownIn: .shades))
        let sawTen = await until { shadesSaid("Ten.") }
        XCTAssertTrue(sawTen)
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start, .followUp, .start, .followUp, .start])
        XCTAssertEqual(backend.archived, ["thread-1"], "the Shades thread it followed already holds an answer")
        XCTAssertEqual(backend.sent.last?.prompt.model, .fallback)
    }

    func testFrontDoorNeverRunsOffClaudeInFullAccessAndRejectsManualNonClaudeQuickModel() async {
        var settings = controller.settings
        settings.quickMode = .fullAccess
        controller.apply(settings)

        let resetAt = clock.addingTimeInterval(3600)
        await claudeGoesOut(until: resetAt)

        backend.replies = [[.finished(fullText: "Hi.")]]
        controller.ask("What's on screen?", snapshot: ScreenSnapshot(appName: "Safari", pageText: "secret page"))
        await until { self.catSaid.contains("Hi.") }

        XCTAssertEqual(started.last?.model, .fallback)
        XCTAssertEqual(started.last?.runtimeMode, .approvalRequired, "an off-Claude front door never runs in fullAccess")
        XCTAssertTrue(started.last?.text.contains("secret page") == true)

        var manual = controller.settings
        manual.quickModel = .fallback
        manual.quickMode = .auto
        controller.apply(manual)

        controller.ask("Hello", snapshot: nil)
        await until { self.catSaid.contains(CatWords.frontDoorNotClaude) }
        XCTAssertEqual(started.count, 1, "a manually chosen non-Claude front door is rejected even while Claude is out")

        let findings = await controller.runHealthCheck()
        XCTAssertEqual(findings.first { $0.check == "front door" }?.ok, false)
    }

    func testFrontDoorReportsClaudeOutOnlyWhenFallbackModelIsAlsoClaude() async {
        var settings = controller.settings
        settings.fallbackModel = .quick
        controller.apply(settings)

        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [[.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)]]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("What is 2 + 2?")
        let when = resetAt.formatted(date: .abbreviated, time: .shortened)
        await until { self.catSaid.contains { $0.contains("Claude") && $0.contains(when) } }

        XCTAssertEqual(started.map(\.model), [.quick])
    }

    func testRequestReviewsUseTheFallbackWhileClaudeIsOut() async {
        await claudeGoesOut(until: clock.addingTimeInterval(3600))
        backend.replyTo = { _ in [.finished(fullText: "I'd allow it.")] }
        let thread = AgentThread(id: "t", title: "Builder: fix", projectTitle: nil, status: .completed, model: "m", updatedAt: clock, projectPath: builder.folder)
        let review = await controller.lookInto("Review this request. Don't use any tools.", about: thread)
        XCTAssertEqual(review, "I'd allow it.")
        XCTAssertEqual(started.last?.model, .fallback)
        XCTAssertEqual(started.last?.runtimeMode, .approvalRequired)
        XCTAssertEqual(started.last?.projectID, backend.projects["/shades/router"])
    }

    func testRequestReviewRejectsManualNonClaudeModelEvenWhileClaudeIsOut() async {
        await claudeGoesOut(until: clock.addingTimeInterval(3600))
        backend.replyTo = { _ in [.finished(fullText: "I'd allow it.")] }
        let thread = AgentThread(id: "t", title: "Builder: fix", projectTitle: nil, status: .completed, model: "m", updatedAt: clock, projectPath: builder.folder)

        let manual = await controller.lookInto("Review this request.", about: thread, by: .fallback)
        XCTAssertNil(manual, "a manually passed non-Claude review model is rejected even while Claude is out")
        XCTAssertEqual(started.count, 0)

        var brokenQuick = controller.settings
        brokenQuick.quickModel = .fallback
        controller.apply(brokenQuick)
        let explicitClaude = await controller.lookInto("Review this request.", about: thread, by: .quick)
        XCTAssertEqual(explicitClaude, "I'd allow it.")
        XCTAssertEqual(started.last?.model, .fallback)
    }

    func testInFlightFallbackTurnLandingAfterResetNeverGetsFollowedUpByClaude() async {
        let resetAt = clock.addingTimeInterval(3600)
        await claudeGoesOut(until: resetAt)

        backend.whileFindingAProject = { [weak self] in
            guard let self else { return }
            self.backend.whileFindingAProject = nil
            self.clock = resetAt.addingTimeInterval(1)
            self.controller.clearExpiredClaudeLimit()
        }
        backend.replies = [
            [.finished(fullText: "From Gemini.")],
            [.finished(fullText: "Back on Claude.")]
        ]

        controller.ask("Before reset", snapshot: nil)
        let sawGemini = await until { self.catSaid.contains("From Gemini.") }
        XCTAssertTrue(sawGemini)
        XCTAssertEqual(backend.sent.map(\.mode), [.start])
        XCTAssertEqual(backend.sent.map(\.prompt.model), [.fallback])
        XCTAssertFalse(catSaid.contains(CatWords.frontDoorNotClaude))

        controller.ask("After reset", snapshot: nil)
        let sawClaude = await until { self.catSaid.contains("Back on Claude.") }
        XCTAssertTrue(sawClaude)
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start], "a Claude turn never follows up on a Gemini thread whose start landed after reset")
        XCTAssertEqual(backend.sent.map(\.prompt.model), [.fallback, .quick])
    }

    func testInFlightClaudeTurnLandingAfterLimitNeverGetsFollowedUpByFallback() async {
        let resetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.whileFindingAProject = { [weak self] in
            guard let self else { return }
            self.backend.whileFindingAProject = nil
            self.controller.noteClaudeUsageLimit(resetAt: resetAt, message: "Claude API rate limit reached.")
        }
        backend.replies = [
            [.finished(fullText: "From Claude.")],
            [.finished(fullText: "On Gemini.")]
        ]

        controller.ask("Before limit", snapshot: nil)
        let sawClaude = await until { self.catSaid.contains("From Claude.") }
        XCTAssertTrue(sawClaude)
        XCTAssertEqual(backend.sent.map(\.mode), [.start])
        XCTAssertEqual(backend.sent.map(\.prompt.model), [.quick])

        controller.ask("During limit", snapshot: nil)
        let sawGemini = await until { self.catSaid.contains("On Gemini.") }
        XCTAssertTrue(sawGemini)
        XCTAssertEqual(backend.sent.map(\.mode), [.start, .start], "a fallback turn never follows up on a Claude thread whose start landed after limit entry")
        XCTAssertEqual(backend.sent.map(\.prompt.model), [.quick, .fallback])
    }

    func testAKittenKeptOffYourScreenStartsOnClaudeWithClaudeOut() async {
        await claudeGoesOut(until: clock.addingTimeInterval(3600))

        controller.messagesAction(.startTopic("Tighten the rules", with: rules, id: "sent-rules"))
        await until { self.started.count == 1 }
        controller.messagesAction(.startTopic("Fix the build", with: builder, id: "sent-builder"))
        await until { self.started.count == 2 }

        XCTAssertEqual(started[0].projectID, "project-rules")
        XCTAssertEqual(started[0].model, .frontier, "only Claude Code reads a folder's screen block, so a kitten kept off the screen never leaves Claude")
        XCTAssertEqual(started[1].projectID, "project-builder")
        XCTAssertEqual(started[1].model, .fallback)
    }

    func testAHandOffNamedForAKittenThatWaitsWaitsToo() async {
        let resetAt = clock.addingTimeInterval(3600)
        await claudeGoesOut(until: resetAt)
        backend.replies = [[.usageLimited(message: "Claude usage limit reached.", resetAt: resetAt)]]
        controller.handOff(task: "Rules: tighten the limits", question: "Rules: tighten the limits", snapshot: nil)
        await controller.frontierTask?.value
        XCTAssertEqual(started.first?.model, .frontier, "its thread counts as Rules', wherever it runs")
        XCTAssertEqual(catSaid.last?.hasPrefix("Rules only works on Claude"), true, "\(catSaid.last ?? "")")
    }

    func testAKittenKeptOffYourScreenWhoseFileLetsItUseTheFallbackStartsThereWithoutYourScreen() async {
        rules.usesFallback = true
        await claudeGoesOut(until: clock.addingTimeInterval(3600))
        controller.give("Tighten the rules on this page", to: rules, snapshot: ScreenSnapshot(appName: "Safari", pageText: "a page"), youPicked: true)
        await until { self.started.count == 1 }

        XCTAssertEqual(started.first?.model, .fallback)
        XCTAssertEqual(started.first?.projectID, "project-rules")
        XCTAssertEqual(started.first?.text.contains("a page"), false, "the fallback doesn't change what it's sent")
        XCTAssertEqual(started.first?.attachments, [])
    }

    func testAKittensThreadIsToldToKeepToItsOwnSettingsOnlyWhereNothingEnforcesThem() async {
        controller.give("Fix the build", to: builder, snapshot: nil, youPicked: true)
        await until { self.started.count == 1 }
        await claudeGoesOut(until: clock.addingTimeInterval(3600))
        controller.give("Fix the build", to: builder, snapshot: nil, youPicked: true)
        await until { self.started.count == 2 }
        controller.handOff(task: "Builder: fix the build", question: "Builder: fix the build", snapshot: nil)
        await until { self.started.count == 3 }
        controller.handOff(task: "Book a table", question: "Book a table", snapshot: nil)
        await until { self.started.count == 4 }

        XCTAssertEqual(started.map(\.model), [.frontier, .fallback, .fallback, .fallback])
        XCTAssertEqual(started.map { $0.text.contains("/k/builder/.claude/settings.json") }, [false, true, true, false])
        XCTAssertEqual(Prompts.ownWords(in: started[1].text), "Fix the build", "the note is the app's, not yours")
        XCTAssertEqual(Prompts.dispatched(in: started[2].text), "Builder: fix the build")
    }

    func testAKittenKeptOffYourScreenIsNeverCarriedOnOnTheFallbackAndTheCatSaysWhenClaudesBack() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [[.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)]]
        controller.messagesAction(.startTopic("Tighten the rules", with: rules, id: "sent-rules"))
        let when = resetAt.formatted(date: .abbreviated, time: .shortened)
        await until { self.catSaid.contains { $0.contains("Rules") && $0.contains(when) } }

        XCTAssertTrue(catSaid.contains { $0.contains("Rules") && $0.contains("Claude") && $0.contains(when) }, "the cat says Rules waits for Claude and when it's back, not \(catSaid)")
        XCTAssertEqual(started.map(\.model), [.frontier])
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)

        let stopped = AgentThread(
            id: "thread-1", title: "Tighten the rules", projectTitle: nil, status: .failed, model: "claude-opus-5-5", updatedAt: clock,
            projectPath: rules.folder, lastRunID: "run-1", provider: "claudeAgent", stoppedByUsageLimit: true, usageLimitResetAt: resetAt
        )
        backend.origins["thread-1"] = ThreadOrigin(title: stopped.title, projectPath: rules.folder, startedBy: .person)
        controller.threadsChanged([stopped])
        let carriesOn = await controller.carriesOn(after: stopped)
        XCTAssertFalse(carriesOn)
        XCTAssertEqual(backend.carriedOn, [])
    }
}
