@testable import ShadesCore
import TestSupport
import XCTest

final class CarryOnModelTests: XCTestCase {
    func testStoppedWorkIsCarriedOnOnceAndItsThreadIsBackOnItsOwnModelAfterTheReset() throws {
        let exploration = try explore(from: World(), steps: World.steps, upTo: 60, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything")
    }

    func testAPlainMessageInsteadOfOneT3TiesToTheStoppedRunCarriesWorkOnTwice() throws {
        let exploration = try explore(from: World(isTiedToItsRun: false), steps: World.steps, upTo: 60, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "run 1 was carried on twice", "the model can't tell when work runs twice")
    }
}

private struct World: Hashable {
    enum End: Hashable { case working, finished, stopped(phase: Int) }

    struct Run: Hashable {
        var on: ModelChoice
        var end = End.working
        var carriesOn: Int?
    }

    enum Command: Hashable {
        case carryOn(after: Int)
        case bringBack(ClaudeUsageLimit.Move)
    }

    struct Sending: Hashable {
        var command: Command
        var listed: AgentThread
        var taken: Bool?

        var isWayBack: Bool { if case .bringBack = command { taken == nil } else { false } }
    }

    static let own = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh")
    static let another = ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "low")
    static let phases = 4
    static let mostRuns = 4

    var isTiedToItsRun = true
    var runs = [Run(on: own)]
    var model = own
    var taken: Set<Int> = []
    var youPicked: ModelChoice?
    var phase = 0
    var app = ClaudeUsageLimit()
    var saved = ClaudeUsageLimit()
    var sending: [Sending] = []

    var claudeIsOut: Bool { phase.isMultiple(of: 2) }
    var now: Date { Date(timeIntervalSince1970: Double(phase) * 1_000) }
    var last: Run { runs[runs.count - 1] }

    var listed: AgentThread {
        var reset: Date?
        if case .stopped(let phase) = last.end {
            reset = Date(timeIntervalSince1970: last.on.isClaude ? Double(phase) * 1_000 + 999 : 100_000)
        }
        return AgentThread(
            id: "thread",
            title: "Work",
            projectTitle: nil,
            status: last.end == .working ? .running : reset == nil ? .completed : .failed,
            model: model.model,
            updatedAt: .distantPast,
            lastRunID: "run-\(runs.count)",
            provider: model.provider,
            stoppedByUsageLimit: reset != nil,
            usageLimitResetAt: reset
        )
    }

    mutating func save() {
        saved = ClaudeUsageLimit(resetAt: app.resetAt)
        saved.moves = app.moves
    }

    func isLast(_ run: String?) -> Bool { run == "run-\(runs.count)" }

    static func step(_ name: String, when isPossible: @escaping (World) -> Bool, _ change: @escaping (inout World) -> Void) -> Step<World> {
        Step(name) { world in
            guard isPossible(world) else { return nil }
            var next = world
            change(&next)
            return next
        }
    }

    static func read(_ world: inout World) {
        let thread = world.app.followMoves(in: [world.listed])[0]
        world.app.clearIfReset(at: world.now)
        world.app.noteThreads([thread], now: world.now)
        for stopped in world.app.takeStoppedWork(in: [thread], at: world.now) {
            world.app.willCarryOn(stopped, on: .fallback)
            world.sending.append(Sending(command: .carryOn(after: world.runs.count), listed: stopped))
        }
        for (_, move) in world.app.takeThreadsToBringBack(listed: [thread], at: world.now) {
            world.sending.append(Sending(command: .bringBack(move), listed: thread))
        }
        world.save()
    }

    static func arrive(_ world: inout World) {
        guard let index = world.sending.firstIndex(where: { $0.taken == nil }) else { return }
        switch world.sending[index].command {
        case .carryOn(let run):
            var takes = world.isTiedToItsRun && world.taken.contains(run)
            let isLastRun = world.runs.count == run && world.last.end != .working
            if !takes, isLastRun || !world.isTiedToItsRun {
                takes = true
                world.taken.insert(run)
                world.runs.append(Run(on: .fallback, carriesOn: run))
                world.model = .fallback
            }
            world.sending[index].taken = takes
        case .bringBack:
            world.model = own
            world.sending[index].taken = true
        }
    }

    static func hear(_ world: inout World) {
        guard let index = world.sending.firstIndex(where: { $0.taken != nil }) else { return }
        let heard = world.sending.remove(at: index)
        switch heard.command {
        case .carryOn: if heard.taken == false { world.app.wontCarryOn(heard.listed) }
        case .bringBack(let move): if heard.taken == false { world.app.isNotBack(move) }
        }
        world.save()
    }

    static func lose(_ world: inout World) {
        var askingAgain: [Sending] = []
        for lost in world.sending {
            switch lost.command {
            case .carryOn:
                guard world.isLast(lost.listed.lastRunID) else { continue }
                if world.app.isActive(at: world.now) {
                    askingAgain.append(Sending(command: lost.command, listed: lost.listed))
                } else {
                    world.app.wontCarryOn(lost.listed)
                }
            case .bringBack(let move):
                world.app.isNotBack(move)
            }
        }
        world.sending = askingAgain
        world.save()
    }

    static func startRun(_ world: inout World, carryingOn run: Int? = nil) {
        world.runs.append(Run(on: world.model, carriesOn: run))
    }

    static let steps: [Step<World>] = [
        step("Claude's limit stops the turn", when: { $0.last.end == .working && $0.last.on.isClaude && $0.claudeIsOut }) { world in
            world.runs[world.runs.count - 1].end = .stopped(phase: world.phase)
        },
        step("the fallback's own limit stops the turn", when: { $0.last.end == .working && $0.last.on == .fallback }) { world in
            world.runs[world.runs.count - 1].end = .stopped(phase: world.phase)
        },
        step("the turn finishes", when: { $0.last.end == .working && !($0.last.on.isClaude && $0.claudeIsOut) }) { world in
            world.runs[world.runs.count - 1].end = .finished
        },
        step("you, a schedule or a wake starts a turn", when: { $0.last.end != .working && $0.runs.count < mostRuns && !$0.isComingBack }) { startRun(&$0) },
        step("you pick another model", when: { $0.last.end != .working && $0.youPicked == nil && $0.sending.isEmpty }) { world in
            world.youPicked = another
            world.model = another
        },
        step("you pick the fallback yourself", when: { world in
            world.last.end != .working && world.youPicked == nil && world.sending.isEmpty && world.model == own && !world.claudeIsOut && world.app.moves.values.allSatisfy(\.isBack)
        }) { world in
            world.youPicked = .fallback
            world.model = .fallback
        },
        step("T3 won't put the thread back yet", when: { $0.isComingBack }) { world in
            guard let index = world.sending.firstIndex(where: \.isWayBack) else { return }
            world.sending[index].taken = false
        },
        step("Claude's limit resets, or it runs out again", when: { $0.phase + 1 < phases }) { $0.phase += 1 },
        step("T3 resumes the stopped run itself", when: { world in
            guard case .stopped(let phase) = world.last.end else { return false }
            return world.last.on.isClaude && world.model.isClaude && world.phase > phase && !world.isComingBack
        }) { startRun(&$0, carryingOn: $0.runs.count) },
        step("the app reads the thread list", when: { _ in true }) { read(&$0) },
        step("what the app sent reaches T3", when: { $0.sending.contains { $0.taken == nil } }) { arrive(&$0) },
        step("T3's answer reaches the app", when: { $0.sending.contains { $0.taken != nil } }) { hear(&$0) },
        step("the app loses T3 before it hears back", when: { !$0.sending.isEmpty }) { lose(&$0) },
        step("the app restarts", when: { _ in true }) { world in
            world.sending = []
            world.app = world.saved
        },
    ]

    var isComingBack: Bool { sending.contains(where: \.isWayBack) }

    var problem: String? {
        let carriedOn = runs.compactMap(\.carriesOn)
        if let twice = carriedOn.first(where: { run in carriedOn.filter { $0 == run }.count > 1 }) {
            return "run \(twice) was carried on twice"
        }
        if let youPicked, model != youPicked { return "you picked \(youPicked.model), and the app put the thread on \(model.model)" }
        var read = self
        Self.read(&read)
        guard sending.isEmpty, read == self, last.end != .working else { return nil }
        if last.on.isClaude, model.isClaude, last.end == .stopped(phase: phase) {
            return "Claude's limit stopped run \(runs.count), the app read the list, and nothing carries it on"
        }
        if !claudeIsOut, youPicked == nil, model != Self.own {
            return "Claude's back, the app read the list, and the thread's next turn is on \(model.model)"
        }
        if !claudeIsOut, app.isActive(at: now) { return "Claude's back, and the app still takes it for out" }
        return nil
    }
}
