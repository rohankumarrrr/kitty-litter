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
        case macPressesOldCard = "you press Deny on the card as it was when you first saw it"
        case asksWithOtherWords = "the thread asks again with another reason"
        case sendingFails = "T3 can't be reached for your next press"
        case replyIsLost = "T3 takes your next press and your Mac never hears back"
        case pressIsRefused = "T3 refuses your next press for good"
        case restarts = "the app restarts"
    }

    private enum Clock: String, CaseIterable {
        case stands = "no time passes"
        case moves = "every look at the clock is later than the last"
    }

    @MainActor
    private final class World {
        let clock: Clock
        var time = Date(timeIntervalSince1970: 1_795_723_200)
        let kitten = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
        let backend = FakeBackend()
        let isIdea: Bool
        let words: String
        var controller: AppController!
        var asking = 1
        var read = 0
        var answered: Set<Int> = []
        var answeredInRuns: Set<Int> = []
        var unheard: (asking: Int, action: [String: Any])?
        var heard: (asking: Int, action: [String: Any])?
        var firstSeen: ShownCard?
        var trouble: String?

        init(_ asked: ChangeRequests.Request, _ clock: Clock) {
            self.clock = clock
            isIdea = asked.idea != nil
            words = asked.idea?.idea ?? asked.ask!.ask
            end("It's ready.\n\n\(block)")
            start(with: Inbox(since: .distantPast))
        }

        private func now() -> Date {
            if clock == .moves { time.addTimeInterval(0.001) }
            return time
        }

        private var reason: String { asking == 1 ? "Faster" : "Tidier" }
        private var block: String {
            let asked = isIdea ? #"{"idea":"\#(words)","why":"\#(reason)","size":"small"}"# : #"{"ask":"\#(words)","why":"\#(reason)"}"#
            return "```shades-request\n\(asked)\n```"
        }

        private func end(_ report: String, answers: [HeldAnswer] = []) {
            let runs = backend.runs["w"] ?? []
            runOfAsking[asking] = runOfAsking[asking] ?? "run-\(runs.count + 1)"
            backend.runs["w"] = runs + [EndedRun(id: "run-\(runs.count + 1)", report: report, endedAt: now(), answers: answers)]
        }

        private var runOfAsking: [Int: String] = [:]

        func request(_ asking: Int) -> String {
            let run = runOfAsking[asking]
            if isIdea { return IdeaEntry(id: "", idea: IdeaRequest(idea: words, why: "", size: ""), threadID: "w", threadTitle: "", at: now(), askedIn: run).request }
            return InboxEntry(id: "", kind: .decision, text: "", threadID: "w", threadTitle: "", at: now(), ask: AskRequest(ask: words, readFromWords: false), askedIn: run).request!
        }

        func start(with inbox: Inbox) {
            controller = AppController(
                dependencies: AppDependencies(
                    backend: backend, context: FakeContext(log: Log()), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(),
                    settings: Settings(), saveSettings: { _ in }, kittens: { [kitten] in [kitten] }, home: NSTemporaryDirectory(),
                    routerFolder: { "/shades/router" }, inbox: inbox
                ),
                stage: FakeStage(log: Log()),
                now: { [weak self] in self?.now() ?? .distantPast }
            )
            controller.threadListWait = 0
            controller.reportDelay = 0
            controller.reviewTimeout = 0
        }

        var card: ShownCard? { controller.inbox.entries.first { $0.ask != nil }?.shown ?? controller.inbox.ideas.first?.shown }
        var askingOnCard: Int? {
            let request = controller.inbox.entries.first { $0.ask != nil }?.request ?? controller.inbox.ideas.first?.request
            return [1, 2].first { runOfAsking[$0] != nil && self.request($0) == request }
        }
        var isTakenByPhone: Bool { backend.taken[request(asking)] == "phone" }
        var hasTrouble: Bool { backend.forwardError != nil || backend.losesAnswersToWhatWasSent || backend.refusesNextAnswer }

        func can(_ event: Event) -> Bool {
            if hasTrouble, event != .macDenies, event != .macPressesOldCard { return false }
            return switch event {
            case .hubNeverHears: backend.taken[request(asking)] == nil && read < asking
            case .phoneAllows, .phoneIgnores: unheard == nil && heard == nil && (event == .phoneIgnores || backend.taken[request(asking)] == nil)
            case .macReadsT3: read < asking
            case .macHearsHub: unheard != nil
            case .macMissesAck: heard != nil
            case .macDenies: card != nil
            case .macPressesOldCard: firstSeen != nil && card != firstSeen
            case .asksWithOtherWords: asking == 1
            case .sendingFails, .replyIsLost: card != nil
            case .pressIsRefused: card != nil && backend.refusedNumbers.isEmpty && backend.taken[request(asking)] == nil
            case .restarts: true
            }
        }

        func run(_ event: Event) async throws {
            switch event {
            case .phoneAllows:
                backend.take(request(asking), as: "phone", in: "w")
                tellHub("accept")
            case .phoneIgnores: tellHub("ignore")
            case .hubNeverHears:
                backend.take(request(asking), as: "phone", in: "w")
                end("On it.", answers: [HeldAnswer(id: request(asking), text: "phone")])
                answeredInRuns.insert(asking)
            case .macReadsT3: await readT3()
            case .macHearsHub:
                heard = unheard
                unheard = nil
                _ = controller.applyPhoneHubReconcile([heard!.action])
                answered.insert(heard!.asking)
            case .macMissesAck: _ = controller.applyPhoneHubReconcile([heard!.action])
            case .macDenies: await press(card!)
            case .macPressesOldCard:
                let (before, told) = (controller.inbox, backend.answersTaken)
                await deny(firstSeen!)
                if backend.answersTaken != told || controller.inbox != before { trouble = "A press on a card that has changed since did something" }
            case .asksWithOtherWords:
                asking = 2
                end("Still ready.\n\n\(block)")
            case .sendingFails: backend.forwardError = URLError(.networkConnectionLost)
            case .replyIsLost: backend.losesAnswersToWhatWasSent = true
            case .pressIsRefused: backend.refusesNextAnswer = true
            case .restarts: start(with: try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(controller.inbox)))
            }
        }

        private func readT3() async {
            let thread = AgentThread(id: "w", title: "Clawde: Tidy", projectTitle: nil, status: .completed, model: "m", updatedAt: now(), projectPath: kitten.folder, lastRunID: backend.runs["w"]!.last!.id, lastRunEndedAt: now())
            controller.threadsChanged([thread])
            await until { self.controller.inbox.missingRequests(in: self.backend.runs["w"]!, at: self.time).isEmpty }
            await controller.changeFiling["w"]?.value
            read = asking
            answered.formUnion(answeredInRuns)
            firstSeen = firstSeen ?? card
        }

        private func deny(_ card: ShownCard) async {
            if isIdea { controller.inboxAction(.deferIdea(card)) } else { controller.inboxAction(.deny(card)) }
            await controller.forwardTask?.value
        }

        private func press(_ card: ShownCard) async {
            let pressed = askingOnCard!
            let held = backend.taken[request(pressed)]
            let hasMovedOn = pressed < asking && held == nil
            let isRefused = backend.refusesNextAnswer && held == nil && !hasMovedOn
            let heardBack = backend.forwardError == nil && !(backend.losesAnswersToWhatWasSent && !hasMovedOn) && !isRefused
            let told = backend.answersTaken
            await deny(card)
            backend.forwardError = nil
            backend.losesAnswersToWhatWasSent = false
            backend.refusesNextAnswer = false
            if hasMovedOn {
                if backend.answersTaken != told { trouble = "The thread was told an answer to words it had since changed" }
                if heardBack { await readT3() }
                return
            }
            if heardBack { answered.insert(pressed) }
            if heardBack, (held == "phone") != (controller.waiting.stood[card.id] != nil) {
                trouble = "Your Mac was wrong about whether an answer from your phone stood"
            }
            if !heardBack, self.card != nil, askingOnCard == pressed { return }
            if !heardBack { trouble = "Your Mac can't tell whether your answer got there, and its card is gone" }
        }

        private func tellHub(_ value: String) {
            unheard = (asking, ["id": "server:w:\(runOfAsking[asking]!):0", "kind": isIdea ? "ideaAction" : "ignoreAsk", "request": request(asking), "threadId": "w", "value": value])
        }

        var problem: String? {
            if let trouble { return trouble }
            for asked in (1...asking).map(request) {
                let answers = backend.answersTaken.filter { $0 == asked }.count + (backend.taken[asked] == "phone" ? 1 : 0)
                if answers > 1 { return "T3 took \(answers) answers to one request" }
            }
            if let askingOnCard, answered.contains(askingOnCard) { return "A card you answered is on your Mac" }
            if card != nil, askingOnCard == nil { return "A card is for no request the thread made" }
            if read > 0, !answered.contains(read), card == nil { return "A card nobody answered is gone from your Mac" }
            return nil
        }

        var key: String {
            let requests = (1...asking).map(request)
            let held = requests.map { "\(backend.taken[$0] ?? "-") \(backend.answersTaken.contains($0)) \(controller.inbox.isSettled($0)) \(controller.inbox.triesRefused(of: $0))" }
            let hub = [unheard, heard].map { $0.map { "\($0.asking) \($0.action["value"] ?? "")" } ?? "-" }
            let mac = "\(read) \(answered.sorted()) \(answeredInRuns.sorted()) \(askingOnCard ?? 0) \(firstSeen != nil) \(firstSeen == card)"
            let trouble = "\(backend.forwardError != nil) \(backend.losesAnswersToWhatWasSent) \(backend.refusesNextAnswer) \(backend.refusedNumbers.values.sorted())"
            return (held + hub + [mac, trouble]).joined(separator: " | ")
        }
    }

    private func everyOrder(of asked: ChangeRequests.Request, while clock: Clock) async throws -> Int {
        var seen: Set<String> = []
        var orders: [[Event]] = [[]]
        while !orders.isEmpty {
            var next: [[Event]] = []
            for order in orders {
                let world = World(asked, clock)
                for event in order { try await world.run(event) }
                if let problem = world.problem {
                    XCTFail("\(problem) while \(clock.rawValue), after: \(order.map(\.rawValue).joined(separator: ", "))")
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
        for clock in Clock.allCases {
            let states = try await everyOrder(of: .ask(AskRequest(ask: "Merge the tidy-up", readFromWords: false)), while: clock)
            XCTAssertGreaterThan(states, 20)
        }
    }

    func testAnIdeaIsAnsweredOnceAndNeverComesBackWhicheverOfYourPhoneAndYourMacGetsThereFirst() async throws {
        for clock in Clock.allCases {
            let states = try await everyOrder(of: .idea(IdeaRequest(idea: "Sort by date", why: "Faster", size: "small")), while: clock)
            XCTAssertGreaterThan(states, 20)
        }
    }
}
