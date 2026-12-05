import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class FollowUpRoutingTests: XCTestCase {
    private let alpha = Kitten(name: "Alpha", role: "Research", covers: "Comparing options", folder: "/k/alpha")
    private let beta = Kitten(name: "Beta", role: "System", covers: "System maintenance", folder: "/k/beta", seesScreen: false)
    private let clock = Date(timeIntervalSince1970: 2_000_000)

    private func makeController(kittens: [Kitten]) -> (AppController, FakeBackend) {
        let backend = FakeBackend()
        let stage = FakeStage(log: Log())
        let context = FakeContext(log: Log())
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        settings.quickMode = .approvalRequired
        settings.privateFolders = PrivateFolders([])
        let now = clock
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: context,
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { kittens },
                routerFolder: { "/shades/router" }
            ),
            stage: stage,
            now: { now }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return (controller, backend)
    }

    private func settle(_ controller: AppController) async {
        await controller.flow?.value
        await controller.replyTask?.value
        await controller.messagesTurn?.value
        await controller.forwardTask?.value
        await controller.frontierTask?.value
        await controller.reportTask?.value
    }

    func testInternalAgentHelperThreadIsExcludedFromFrontDoorRoster() async throws {
        let (controller, backend) = makeController(kittens: [alpha, beta])
        let parent = AgentThread(
            id: "parent-alpha",
            title: "Compare two options",
            projectTitle: "alpha",
            status: .completed,
            model: "m",
            updatedAt: clock.addingTimeInterval(-300),
            runtimeMode: .autoAcceptEdits,
            projectPath: alpha.folder,
            startedByAgent: false
        )
        let helper = AgentThread(
            id: "helper-beta",
            title: "Alpha: Check recent notes",
            projectTitle: "beta",
            status: .running,
            model: "m",
            updatedAt: clock.addingTimeInterval(-10),
            runtimeMode: .autoAcceptEdits,
            projectPath: beta.folder,
            startedByAgent: true
        )
        backend.origins[parent.id] = ThreadOrigin(title: parent.title, projectPath: alpha.folder, startedBy: .person)
        backend.origins[helper.id] = ThreadOrigin(title: helper.title, projectPath: beta.folder, startedBy: .thread(parent.id))
        controller.threadsChanged([helper, parent])

        XCTAssertEqual(controller.rosterThreads(excluding: nil).map(\.id), [parent.id])
        XCTAssertEqual(KittenBoard.owner(of: helper, among: [alpha, beta]), beta)
        XCTAssertTrue(KittenBoard.belongs(helper, to: beta))
        XCTAssertTrue(KittenBoard.belongs(helper, to: alpha))

        backend.routerSays["How does it compare to the other option?"] = "SEND TO: 1"
        controller.ask("How does it compare to the other option?", snapshot: nil)
        await settle(controller)

        let askRouterPrompt = try XCTUnwrap(backend.sent.first { $0.prompt.text.contains("Their question: How does it compare to the other option?") })
        XCTAssertTrue(askRouterPrompt.prompt.text.contains("Compare two options"))
        XCTAssertFalse(askRouterPrompt.prompt.text.contains("Alpha: Check recent notes"))
        XCTAssertEqual(backend.sent.last { $0.mode == .forward }?.threadID, parent.id)

        backend.routerSays["Look deeper into it"] = "SEND TO: 1"
        controller.messagesAction(.send("Look deeper into it", to: .router, shownIn: .shades))
        await settle(controller)

        let messagesRouterPrompt = try XCTUnwrap(backend.sent.last { $0.prompt.text.contains("Their question: Look deeper into it") })
        XCTAssertTrue(messagesRouterPrompt.prompt.text.contains("Compare two options"))
        XCTAssertFalse(messagesRouterPrompt.prompt.text.contains("Alpha: Check recent notes"))
        XCTAssertEqual(backend.sent.last { $0.mode == .forward }?.threadID, parent.id)
    }

    func testUserFacingAgentStartedThreadsRemainRoutableWhileInternalAndDelegatedStayOut() {
        let (controller, _) = makeController(kittens: [alpha, beta])

        let userStarted = AgentThread(id: "user-started", title: "User topic", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-60), projectPath: alpha.folder, startedByAgent: false)
        let dispatched = AgentThread(id: "dispatched", title: "Dispatched work", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-50), projectPath: alpha.folder, startedByAgent: true)
        let inMessages = AgentThread(id: "in-messages", title: "Messages work", projectTitle: nil, status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-40), projectPath: nil, startedByAgent: true)
        let repliedByYou = AgentThread(id: "replied-by-you", title: "Replied helper", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-30), projectPath: alpha.folder, startedByAgent: true, lastWordsFromYouAt: clock.addingTimeInterval(-25))
        let askingDirectly = AgentThread(id: "asking-directly", title: "Question helper", projectTitle: "alpha", status: .waitingForAnswer, model: "m", updatedAt: clock.addingTimeInterval(-20), projectPath: alpha.folder, startedByAgent: true)
        let waitingDecision = AgentThread(id: "waiting-decision", title: "Decision helper", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-15), projectPath: alpha.folder, startedByAgent: true)
        let waitingCard = AgentThread(id: "waiting-card", title: "Card helper", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-12), projectPath: alpha.folder, startedByAgent: true)
        let answeredDecision = AgentThread(id: "answered-decision", title: "Answered helper", projectTitle: "alpha", status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-11), projectPath: alpha.folder, startedByAgent: true)
        let internalHelper = AgentThread(id: "internal-helper", title: "Internal helper", projectTitle: "beta", status: .running, model: "m", updatedAt: clock.addingTimeInterval(-5), projectPath: beta.folder, startedByAgent: true)
        let delegated = AgentThread(id: "delegated-child", title: "Subagent", projectTitle: "alpha", status: .running, model: "m", updatedAt: clock.addingTimeInterval(-1), projectPath: alpha.folder, startedByAgent: true, isDelegated: true, lastWordsFromYouAt: clock)

        controller.inbox.startedForYou(dispatched.id, at: clock)
        controller.messagesThreads[inMessages.id] = clock
        _ = controller.inbox.flag("Should I proceed?", from: waitingDecision, startedBy: .agent, at: clock, id: "dec-1")
        let card = InboxEntry(
            id: "card-1",
            kind: .decision,
            text: "Pick an option",
            threadID: waitingCard.id,
            threadTitle: waitingCard.title,
            at: clock,
            choice: ChoiceRequest(
                choose: "Pick one",
                options: [
                    ChoiceRequest.Option(label: "A", does: "Do A"),
                    ChoiceRequest.Option(label: "B", does: "Do B"),
                ],
                why: "Needs your pick"
            )
        )
        controller.inbox.ask(card, startedBy: .agent, held: false)
        _ = controller.inbox.flag("Already handled?", from: answeredDecision, startedBy: .agent, at: clock, id: "dec-2")
        controller.inbox.markReplied("dec-2", at: clock)

        controller.threadsChanged([
            userStarted,
            dispatched,
            inMessages,
            repliedByYou,
            askingDirectly,
            waitingDecision,
            waitingCard,
            answeredDecision,
            internalHelper,
            delegated,
        ])

        let offered = Set(controller.rosterThreads(excluding: nil).map(\.id))
        XCTAssertEqual(offered, [
            userStarted.id,
            dispatched.id,
            inMessages.id,
            repliedByYou.id,
            askingDirectly.id,
            waitingDecision.id,
            waitingCard.id,
        ])
    }

    func testUnboundRoutineInOwnFolderBeatsCrossKittenTitlePrefix() {
        let task = ScheduledTask(
            id: "r-cross",
            title: "Alpha: Nightly check",
            projectID: "p-beta",
            projectPath: beta.folder,
            enabled: true,
            schedule: .interval(everyMs: 3_600_000),
            threadID: nil,
            machine: .mac
        )
        let book = ChannelBook.build(
            kittens: [alpha, beta],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            record: WorkRecord(schedules: [task]),
            now: clock
        )
        let groups = RoutineBoard.groups(in: book, now: clock)
        XCTAssertEqual(groups.map(\.kitten), [beta])
    }

    func testInternalHelperStaysOutOfRosterAfterAppRelaysSubHelperReport() async throws {
        var now = clock
        var savedInbox: Inbox?
        let backend = FakeBackend()
        let finding = "Found two options. Picked A, all done."
        backend.replyTo = { prompt in
            if prompt.text.hasPrefix("An AI coding agent ended its turn with something that waits") { return [.finished(fullText: "LEFT")] }
            guard prompt.text.hasPrefix("Below is the final report") else { return nil }
            return [.finished(fullText: prompt.text.contains(finding) ? "NOTE: Picked option A." : "NOTE: Nothing new.")]
        }
        backend.origins = [
            "worker": ThreadOrigin(title: "Alpha: worker", projectPath: alpha.folder, startedBy: .thread("helper")),
            "helper": ThreadOrigin(title: "Alpha: helper", projectPath: alpha.folder, startedBy: .thread("yours")),
            "yours": ThreadOrigin(title: "Compare two options", projectPath: alpha.folder, startedBy: .person),
        ]

        func makeThread(_ id: String, run: Int, status: AgentStatus = .completed, wordsFromYou: Date? = nil, runStarted: Date? = nil) -> AgentThread {
            AgentThread(
                id: id,
                title: id == "yours" ? "Compare two options" : "Alpha: \(id)",
                projectTitle: "alpha",
                status: status,
                model: "m",
                updatedAt: now,
                projectPath: alpha.folder,
                lastRunID: "\(id)-\(run)",
                lastRunEndedAt: status == .completed ? now : nil,
                startedByAgent: id != "yours",
                lastRunStartedAt: runStarted ?? now.addingTimeInterval(-10),
                lastWordsFromYouAt: wordsFromYou
            )
        }

        var listed: [String: AgentThread] = [:]
        var inbox = Inbox(since: .distantPast)
        for id in ["yours", "helper", "worker"] {
            listed[id] = makeThread(id, run: 1)
            backend.runs[id] = [EndedRun(id: "\(id)-1", report: "Started.", endedAt: now)]
            inbox.skip(listed[id]!)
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
                kittens: { [alpha] in [alpha] },
                routerFolder: { "/shades/router" },
                inbox: inbox,
                saveInbox: { savedInbox = $0 }
            ),
            stage: FakeStage(log: Log()),
            now: { now }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        await until(seconds: 2) { controller.readers.isEmpty && controller.judging.isEmpty }

        backend.said["helper"] = [Exchange(id: "launch-h", asker: .agent(threadID: "yours"), askedAt: now, ask: "Check details.", opensRun: "helper-1")]
        backend.said["worker"] = [Exchange(id: "launch-w", asker: .agent(threadID: "helper"), askedAt: now, ask: "Run lookup.", opensRun: "worker-1")]
        backend.said["yours"] = [Exchange(id: "launch-y", asker: .you, askedAt: now, ask: "Compare two options.", opensRun: "yours-1")]
        now = now.addingTimeInterval(600)

        XCTAssertEqual(controller.rosterThreads(excluding: nil).map(\.id), ["yours"])

        now = now.addingTimeInterval(60)
        let asked = now.addingTimeInterval(-5)
        listed["worker"] = makeThread("worker", run: 2, status: .running)
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        backend.said["worker", default: []].append(Exchange(id: "worker-2", asker: .agent(threadID: "helper"), askedAt: asked, ask: "Done?", reply: finding, opensRun: "worker-2"))
        backend.runs["worker", default: []].append(EndedRun(id: "worker-2", report: finding, startedAt: asked, endedAt: now))
        listed["worker"] = makeThread("worker", run: 2)
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        await until(seconds: 2) { controller.readers.isEmpty && controller.judging.isEmpty }

        let relays = backend.sent.filter { $0.mode == .forward && $0.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this") }
        XCTAssertEqual(relays.map(\.threadID), ["helper"])

        let deliveredAt = now
        listed["helper"] = makeThread("helper", run: 1, wordsFromYou: deliveredAt)
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        XCTAssertEqual(controller.rosterThreads(excluding: nil).map(\.id), ["yours"])

        now = now.addingTimeInterval(5)
        listed["helper"] = makeThread("helper", run: 2, status: .running, wordsFromYou: deliveredAt, runStarted: now)
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        XCTAssertEqual(controller.rosterThreads(excluding: nil).map(\.id), ["yours"])

        let data = try JSONEncoder().encode(try XCTUnwrap(savedInbox))
        let reloaded = try JSONDecoder().decode(Inbox.self, from: data)
        XCTAssertTrue(reloaded.isAppWrite(to: "helper", at: deliveredAt))

        now = now.addingTimeInterval(60)
        controller.reply("Actually check option B too", toThread: "helper", echoID: "echo-1", behavior: .queue)
        await settle(controller)
        listed["helper"] = makeThread("helper", run: 3, wordsFromYou: now, runStarted: now)
        controller.threadsChanged(listed.values.sorted { $0.id < $1.id })
        XCTAssertEqual(Set(controller.rosterThreads(excluding: nil).map(\.id)), ["yours", "helper"])
    }
}
