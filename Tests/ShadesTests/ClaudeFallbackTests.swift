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
    private let rules = Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false)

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
                usageLimitResetAt: resetAt
            )
        ])
        await until { self.controller.claudeLimit.resetAt == resetAt }
    }

    func testGeminiFriendlyName() {
        XCTAssertEqual(ModelNames.friendly(.fallback), "Gemini 4 Neon")
        XCTAssertEqual(ModelNames.friendly(model: "gemini-4-neon"), "Gemini 4 Neon")
    }

    func testWithClaudeOutWorkGoesToTheFallbackWhileTheFrontDoorStaysOnClaudeAndBothAreBackAtReset() async throws {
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

        XCTAssertEqual(started[0].model, .quick, "only Claude Code reads the router folder's settings, so the router never leaves Claude")
        XCTAssertEqual(started[0].projectID, backend.projects["/shades/router"])
        XCTAssertEqual(started[1].model, .fallback)
        XCTAssertEqual(controller.frontierName, "Gemini 4 Neon")

        let findings = await controller.runHealthCheck()
        let report = HealthCheck.report(findings, pid: 1, version: "1", at: clock)
        XCTAssertTrue(report.ok)
        XCTAssertEqual(findings.first { $0.check == "front door" }?.ok, true)
        let advice = try XCTUnwrap(findings.first { $0.check == HealthCheck.claudeFallback })
        XCTAssertTrue(advice.advice)
        XCTAssertTrue(advice.problem?.contains("Gemini 4 Neon") == true)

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
        XCTAssertEqual(started[3].model, .frontier)
        XCTAssertEqual(controller.frontierName, "Opus")
        XCTAssertNil(controller.claudeLimit.resetAt)

        let afterFindings = await controller.runHealthCheck()
        XCTAssertNil(afterFindings.first { $0.check == HealthCheck.claudeFallback })
    }

    func testTheFrontDoorWaitsForClaudeAndSaysWhenItsBack() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [[.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)]]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("What is 2 + 2?")
        let when = resetAt.formatted(date: .abbreviated, time: .shortened)
        await until { self.catSaid.contains { $0.contains("Claude") && $0.contains(when) } }

        XCTAssertTrue(catSaid.contains { $0.contains("Claude") && $0.contains(when) }, "the cat says Claude's out and when it's back, not \(catSaid)")
        XCTAssertEqual(started.map(\.model), [.quick], "the router waits for Claude and never starts on the fallback")
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)
    }

    func testAFollowUpThatHitsTheLimitKeepsTheConversationItFollowed() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [
            [.finished(fullText: "Four.")],
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)]
        ]
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("What is 2 + 2?")
        await until { self.catSaid.contains("Four.") }
        controller.askPressed()
        await until { self.stage.isInputVisible }
        stage.submitInput("And 3 + 3?")
        let when = resetAt.formatted(date: .abbreviated, time: .shortened)
        await until { self.catSaid.contains { $0.contains(when) } }

        XCTAssertEqual(backend.sent.map(\.mode), [.start, .followUp])
        XCTAssertEqual(backend.archived, [], "the thread it followed already holds an answer")
    }

    func testShadesBoxInTheKittyLitterWaitsForClaudeToo() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [[.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)]]
        controller.messagesAction(.send("What is 2 + 2?", to: .router, shownIn: .shades))
        let when = resetAt.formatted(date: .abbreviated, time: .shortened)
        await until { self.catSaid.contains { $0.contains("Claude") && $0.contains(when) } }

        XCTAssertTrue(catSaid.contains { $0.contains("Claude") && $0.contains(when) }, "the cat says Claude's out and when it's back, not \(catSaid)")
        XCTAssertEqual(started.map(\.model), [.quick])
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)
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

    func testAKittenKeptOffYourScreenIsNeverRetriedOnTheFallbackAndTheCatSaysWhenClaudesBack() async {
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
    }

    func testAKittenThatSeesYourScreenIsRetriedOnTheFallbackInItsOwnProject() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)],
            [.finished(fullText: "Finished on Neon.")]
        ]
        controller.messagesAction(.startTopic("Fix the build", with: builder, id: "sent-builder"))
        await until { self.started.count == 2 }

        XCTAssertEqual(started.map(\.model), [.frontier, .fallback])
        XCTAssertEqual(started.map(\.projectID), ["project-builder", "project-builder"])
        await until { self.backend.archived.contains("thread-1") }
    }

    func testAHandOffRetriedOnTheFallbackShowsOnceInTheKittyLitterAsTheThreadDoingTheWork() async {
        let resetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }
        backend.replyTo = { prompt in
            if prompt.text.hasPrefix("You are Shades,") { return nil }
            return prompt.model.isClaude ? [.usageLimited(message: "Claude API rate limit reached. Try again later.", resetAt: resetAt)] : [.finished(fullText: "Done.")]
        }
        backend.routerSays["fix the build"] = "HANDOFF: Fix the build"
        controller.messagesAction(.send("fix the build", to: .router, shownIn: .shades))
        await until { self.controller.messagesThreads["thread-3"] != nil }
        XCTAssertEqual(started.map(\.model), [.quick, .frontier, .fallback])

        let working = AgentThread(id: "thread-3", title: "Fix the build", projectTitle: nil, status: .completed, model: ModelChoice.fallback.model, updatedAt: clock)
        backend.said["thread-3"] = [Exchange(id: "x", asker: .you, askedAt: clock, ask: started.last?.text, reply: "Done.", repliedAt: clock)]
        backend.listed = [working]
        controller.threadsChanged([working])
        _ = controller.channels.open(threads: [working])
        await until { self.controller.channels.passes > 0 }
        let posts = controller.channels.open(threads: [working]).channel(.shades)?.posts ?? []
        let threads = posts.compactMap { post -> String? in
            if case .thread(let id) = post { return id }
            return nil
        }
        XCTAssertEqual(threads, ["thread-3"], "the Claude thread that hit the limit is archived, so only the one doing the work shows")
        controller.channels.close()
    }

    func testFrontierUsageLimitRetriesImmediatelyOnNeon() async {
        let resetAt = clock.addingTimeInterval(7200)
        controller.threadsChanged([])
        await until { self.controller.threadListArrived }

        backend.replies = [
            [.usageLimited(message: "Claude API rate limit reached.", resetAt: resetAt)],
            [.finished(fullText: "Finished on Neon.")]
        ]
        controller.startFrontier(title: "Ship it", text: "Ship it", snapshot: nil)
        await until { self.started.count == 2 }

        XCTAssertEqual(started.map(\.model), [.frontier, .fallback])
        XCTAssertEqual(controller.claudeLimit.resetAt, resetAt)
        await until { self.backend.archived.contains("thread-1") }
    }
}
