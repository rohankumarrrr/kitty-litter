import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class AnswerOnceModelTests: XCTestCase {
    private enum Event: String, CaseIterable {
        case phoneAllows = "you press Allow on your phone"
        case phoneIgnores = "you press Ignore on your phone"
        case hubNeverHears = "you press Allow, T3 takes it, and the hub never hears back"
        case macReadsT3 = "your Mac reads T3"
        case macHearsHub = "your Mac hears what you did on your phone"
        case macMissesAck = "your Mac hears it again, since the hub never heard back"
        case macDenies = "you press Deny on your Mac"
        case sendingFails = "T3 can't be reached for your next press"
        case replyIsLost = "T3 takes your next press and your Mac never hears back"
        case pressIsRefused = "T3 refuses your next press for good"
        case restarts = "the app restarts"
    }

    @MainActor
    private final class World {
        static let clock = Date(timeIntervalSince1970: 1_795_723_200)
        let kitten = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
        let backend = FakeBackend()
        let block: String
        let request: String
        var controller: AppController!
        var unheard: [[String: Any]] = []
        var heard: [[String: Any]] = []
        var isAnswered = false
        var hasRead = false
        var trouble: String?

        init(_ asked: ChangeRequests.Request) {
            switch asked {
            case .idea(let idea):
                block = #"{"idea":"\#(idea.idea)","why":"\#(idea.why)","size":"\#(idea.size)"}"#
                request = IdeaEntry(id: "", idea: idea, threadID: "w", threadTitle: "", at: Self.clock, askedIn: "run-1").request
            default:
                block = #"{"ask":"\#(asked.ask!.ask)"}"#
                request = InboxEntry(id: "", kind: .decision, text: "", threadID: "w", threadTitle: "", at: Self.clock, ask: asked.ask, askedIn: "run-1").request!
            }
            backend.runs["w"] = [EndedRun(id: "run-1", report: "It's ready.\n\n```shades-request\n\(block)\n```", endedAt: Self.clock)]
            start(with: Inbox(since: .distantPast))
        }

        func start(with inbox: Inbox) {
            controller = AppController(
                dependencies: AppDependencies(
                    backend: backend, context: FakeContext(log: Log()), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(),
                    settings: Settings(), saveSettings: { _ in }, kittens: { [kitten] in [kitten] }, home: NSTemporaryDirectory(),
                    routerFolder: { "/shades/router" }, inbox: inbox
                ),
                stage: FakeStage(log: Log()),
                now: { Self.clock }
            )
            controller.threadListWait = 0
            controller.reportDelay = 0
            controller.reviewTimeout = 0
        }

        var card: String? { controller.inbox.entries.first { $0.ask != nil }?.id ?? controller.inbox.ideas.first?.id }
        var isIdea: Bool { block.hasPrefix(#"{"idea""#) }
        var answersT3Took: Int { backend.sent.filter { $0.mode == .forward }.count + (backend.taken[request] == "phone" ? 1 : 0) }

        func can(_ event: Event) -> Bool {
            switch event {
            case .hubNeverHears: backend.taken[request] == nil && !hasRead
            case .phoneAllows, .phoneIgnores: unheard.isEmpty && heard.isEmpty && (event == .phoneIgnores || backend.taken[request] == nil)
            case .macReadsT3: !hasRead
            case .macHearsHub: !unheard.isEmpty
            case .macMissesAck: !heard.isEmpty
            case .macDenies: card != nil
            case .sendingFails, .replyIsLost: backend.forwardError == nil && !backend.losesAnswersToWhatWasSent && !backend.refusesNextAnswer
            case .pressIsRefused: backend.forwardError == nil && !backend.losesAnswersToWhatWasSent && !backend.refusesNextAnswer && backend.refusedNumbers.isEmpty && backend.taken[request] == nil
            case .restarts: true
            }
        }

        func run(_ event: Event) async throws {
            switch event {
            case .phoneAllows:
                backend.taken[request] = "phone"
                tellHub("accept")
            case .phoneIgnores: tellHub("ignore")
            case .hubNeverHears:
                backend.taken[request] = "phone"
                backend.runs["w"]!.append(EndedRun(id: "run-2", report: "On it.", endedAt: Self.clock, answers: [request]))
            case .macReadsT3:
                hasRead = true
                if backend.runs["w"]!.count > 1 { isAnswered = true }
                let thread = AgentThread(id: "w", title: "Clawde: Tidy", projectTitle: nil, status: .completed, model: "m", updatedAt: Self.clock, projectPath: kitten.folder, lastRunID: "run-1", lastRunEndedAt: Self.clock)
                controller.threadsChanged([thread])
                await until { self.controller.inbox.missingRequests(in: self.backend.runs["w"]!, at: Self.clock).isEmpty }
                await controller.changeFiling["w"]?.value
            case .macHearsHub:
                heard = unheard
                unheard = []
                _ = controller.applyPhoneHubReconcile(heard)
                isAnswered = true
            case .macMissesAck: _ = controller.applyPhoneHubReconcile(heard)
            case .macDenies:
                let id = card!
                let isRefused = backend.refusesNextAnswer && backend.taken[request] == nil
                let heardBack = backend.forwardError == nil && !backend.losesAnswersToWhatWasSent && !isRefused
                if isIdea { controller.answerIdea(id, .later) } else { controller.deny(id) }
                await controller.forwardTask?.value
                backend.forwardError = nil
                backend.losesAnswersToWhatWasSent = false
                backend.refusesNextAnswer = false
                isAnswered = isAnswered || heardBack
                if heardBack, backend.taken[request] == "phone" ? controller.waiting.stood[id] == nil : !controller.waiting.stood.isEmpty {
                    trouble = "Your Mac was wrong about whether an answer from your phone stood"
                }
                if !heardBack, card == nil { trouble = "Your Mac can't tell whether your answer got there, and its card is gone" }
            case .sendingFails: backend.forwardError = URLError(.networkConnectionLost)
            case .replyIsLost: backend.losesAnswersToWhatWasSent = true
            case .pressIsRefused: backend.refusesNextAnswer = true
            case .restarts: start(with: try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(controller.inbox)))
            }
        }

        private func tellHub(_ value: String) {
            unheard = [["id": "server:w:run-1:0", "kind": isIdea ? "ideaAction" : "ignoreAsk", "request": request, "threadId": "w", "value": value]]
        }

        var problem: String? {
            if let trouble { return trouble }
            if answersT3Took > 1 { return "T3 took \(answersT3Took) answers to one request" }
            if isAnswered, card != nil { return "A card you answered is on your Mac" }
            if hasRead, !isAnswered, card == nil { return "A card nobody answered is gone from your Mac" }
            return nil
        }

        var key: String {
            "\(answersT3Took) \(backend.taken[request] ?? "-") \(unheard.count) \(heard.count) \(heard.first?["value"] ?? "") \(isAnswered) \(hasRead) \(card != nil) \(controller.inbox.isSettled(request)) \(backend.forwardError != nil) \(backend.losesAnswersToWhatWasSent) \(backend.refusesNextAnswer) \(backend.refusedNumbers) \(controller.inbox.triesRefused(of: request))"
        }
    }

    private func everyOrder(of asked: ChangeRequests.Request) async throws -> Int {
        var seen: Set<String> = []
        var orders: [[Event]] = [[]]
        while !orders.isEmpty {
            var next: [[Event]] = []
            for order in orders {
                let world = World(asked)
                for event in order { try await world.run(event) }
                if let problem = world.problem {
                    XCTFail("\(problem), after: \(order.map(\.rawValue).joined(separator: ", "))")
                    return seen.count
                }
                guard seen.insert(world.key).inserted else { continue }
                next += Event.allCases.filter(world.can).map { order + [$0] }
            }
            orders = next
        }
        return seen.count
    }

    func testAnAskIsAnsweredOnceAndItsCardNeverComesBackWhicheverOfYourPhoneAndYourMacGetsThereFirst() async throws {
        let states = try await everyOrder(of: .ask(AskRequest(ask: "Merge the tidy-up", readFromWords: false)))
        XCTAssertGreaterThan(states, 20)
    }

    func testAnIdeaIsAnsweredOnceAndNeverComesBackWhicheverOfYourPhoneAndYourMacGetsThereFirst() async throws {
        let states = try await everyOrder(of: .idea(IdeaRequest(idea: "Sort by date", why: "Faster", size: "small")))
        XCTAssertGreaterThan(states, 20)
    }
}
