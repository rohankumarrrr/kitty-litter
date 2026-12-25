import Foundation
@testable import ShadesCore
import TestSupport
import XCTest

final class SharedCardModelTests: XCTestCase {
    struct Turn: Hashable {
        var run: String
        var report: String
        var heard: [String] = []
    }

    struct World: Hashable {
        var inbox: Data
        var turns: [String: [Turn]] = [:]
        var asked: [String: String] = [:]
        var trouble: String?
    }

    static let threads = ["a", "b"]
    static let turnsEach = 3
    static let now = Date(timeIntervalSince1970: 1_795_723_200)
    static let change = ChangeRequest(file: "/made/up/.claude/settings.json", replace: "a", with: "b", why: "To build.")
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    func testEveryThreadSharingACardHearsOneAnswerToItsLatestAskingInWhateverOrderTheyAsk() throws {
        let start = World(inbox: try Self.encoder.encode(Inbox(since: .distantPast)))
        let result = try explore(from: start, steps: Self.threads.flatMap(Self.steps) + [Self.answerOnMac], upTo: 24, checking: Self.problem)
        XCTAssertNil(result.counterexample, "\n\(result.counterexample.map(String.init(describing:)) ?? "")")
        XCTAssertTrue(result.reachedEveryState)
        XCTAssertGreaterThan(result.statesSeen, 200)
    }

    static func steps(of thread: String) -> [Step<World>] {
        [
            Step("\(thread) asks for the change") { world in
                let block = #"{"file":"\#(change.file)","replace":"a","with":"b","why":"To build."}"#
                return try turn(of: thread, saying: "```shades-request\n\(block)\n```", in: world) { inbox, run in
                    let card = InboxEntry(id: "card-of-\(run)", kind: .decision, text: "Change a file", threadID: thread, threadTitle: thread, at: now, change: change, askedIn: run)
                    inbox.ask(card, startedBy: .you, held: false)
                    return true
                }
            },
            Step("\(thread) takes it back") { world in
                guard world.asked[thread] != nil else { return nil }
                return try turn(of: thread, saying: "```shades-request\n{\"withdraw\":\"\(change.file)\"}\n```", in: world) { inbox, _ in
                    inbox.withdraw(change.file, file: change.file, by: thread, at: now)
                    return false
                }
            },
            Step("your Mac reads that \(thread) heard your answer from your phone") { world in
                guard let request = world.asked[thread] else { return nil }
                var world = world
                var inbox = try decoded(world)
                inbox.settle(request, in: thread, at: now)
                hear(request, in: thread, &world)
                world.inbox = try encoder.encode(inbox)
                return world
            },
        ]
    }

    static let answerOnMac = Step<World>("you press Deny on your Mac") { world in
        var world = world
        var inbox = try decoded(world)
        guard let card = inbox.entries.first else { return nil }
        for (request, thread) in card.requests {
            let turns = (world.turns[thread] ?? []).map { turn in
                ThreadTurn(run: turn.run, report: turn.report, answers: turn.heard.map { HeldAnswer(id: $0, text: "Deny") })
            }
            let answer = CardAnswer(carriedOut: UnsentAnswer(id: request, threadID: thread, text: "Deny", at: now, isOnServer: false))
            let standing = ThreadRequests(turns).standing(of: answer)
            if standing != .asks { world.trouble = "\(thread) is waiting for an answer, and \(standing) keeps yours from it" }
            hear(request, in: thread, &world)
        }
        inbox.remove(card.id, because: .denied, at: now)
        world.inbox = try encoder.encode(inbox)
        return world
    }

    static func turn(of thread: String, saying report: String, in world: World, _ file: (inout Inbox, String) -> Bool) throws -> World? {
        let turns = world.turns[thread] ?? []
        guard turns.count < turnsEach else { return nil }
        var world = world
        var inbox = try decoded(world)
        let run = "run-\(turns.count + 1)-of-\(thread)"
        let isAsking = file(&inbox, run)
        world.turns[thread] = turns + [Turn(run: run, report: report)]
        world.asked[thread] = isAsking ? AnswerID.of(run: run, mark: change.mark(in: thread)) : nil
        world.inbox = try encoder.encode(inbox)
        return world
    }

    static func hear(_ request: String, in thread: String, _ world: inout World) {
        guard var turns = world.turns[thread], let last = turns.indices.last else { return }
        turns[last].heard.append(request)
        world.turns[thread] = turns
        world.asked[thread] = nil
    }

    static func decoded(_ world: World) throws -> Inbox { try JSONDecoder().decode(Inbox.self, from: world.inbox) }

    static func problem(_ world: World) -> String? {
        if let trouble = world.trouble { return trouble }
        guard let inbox = try? decoded(world) else { return "The inbox can't be read" }
        if inbox.entries.count > 1 { return "One change has \(inbox.entries.count) cards" }
        let onCard = Dictionary(inbox.entries.flatMap(\.requests).map { ($0.thread, $0.id) }, uniquingKeysWith: { first, _ in first })
        return onCard == world.asked ? nil : "The card is for \(onCard), and what's waiting is \(world.asked)"
    }
}
