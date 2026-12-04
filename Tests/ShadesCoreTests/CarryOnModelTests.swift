@testable import ShadesCore
import TestSupport
import XCTest

final class CarryOnModelTests: XCTestCase {
    func testStoppedWorkIsCarriedOnOnceAndItsThreadIsBackOnItsOwnModelAfterTheReset() throws {
        for fallback in [ModelChoice.fallback, World.heldFallback] {
            let exploration = try explore(from: World(fallback: fallback), steps: World.steps, upTo: 60, checking: \.problem)
            XCTAssertNil(exploration.counterexample, "\(fallback.provider)\n\(exploration.counterexample?.description ?? "")")
            XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound on \(fallback.provider)")
            XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything on \(fallback.provider)")
        }
    }

    func testAThreadStartedOnTheFallbackGoesToItsUsualModelAfterTheReset() throws {
        for start in [World.startedOn(.fallback), World.startedOn(.fallback, alreadyHeld: true), World.startedOn(World.heldFallback)] {
            let exploration = try explore(from: start, steps: World.steps, upTo: 60, checking: \.problem)
            XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
            XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        }
    }

    func testWorkThatWaitsForClaudeIsResumedOnceAfterTheResetAndNeverLeavesIt() throws {
        let exploration = try explore(from: World(waits: true), steps: World.steps, upTo: 60, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything")
    }

    func testAScheduledThreadSwitchesToTheFallbackWhileClaudesOutAndReturnsAtReset() throws {
        for fallback in [ModelChoice.fallback, World.heldFallback] {
            let exploration = try explore(from: World.scheduledThread(fallback: fallback), steps: World.steps, upTo: 60, checking: \.problem)
            XCTAssertNil(exploration.counterexample, "\(fallback.provider)\n\(exploration.counterexample?.description ?? "")")
            XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound on \(fallback.provider)")
            XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything on \(fallback.provider)")
        }
    }

    func testAScheduledThreadThatWaitsForClaudeNeverLeavesIt() throws {
        let exploration = try explore(from: World.scheduledThread(waits: true), steps: World.steps, upTo: 60, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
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
        case hold(after: Int)
        case holdForSwitch(before: Int)
        case carryOn(after: Int)
        case switchToFallback(before: Int)
        case resume(after: Int)
        case giveAutoBack
        case bringBack(ClaudeUsageLimit.Move)

        var isSwitchingToFallback: Bool {
            switch self {
            case .holdForSwitch, .switchToFallback: return true
            default: return false
            }
        }
    }

    struct Sending: Hashable {
        var command: Command
        var taken: Bool?

        var isWayBack: Bool { if case .bringBack = command { taken == nil } else { false } }
    }

    static let own = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh")
    static let another = ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "low")
    static let heldFallback = ModelChoice(provider: "grok", model: "grok-4", effort: "high")
    static let phases = 4
    static let mostRuns = 3

    var isTiedToItsRun = true
    var waits = false
    var scheduled = false
    var fallback = ModelChoice.fallback
    var runs = [Run(on: own)]
    var model = own
    var mode = RuntimeMode.auto
    var taken: Set<Command> = []
    var youPicked: ModelChoice?
    var phase = 0
    var app = ClaudeUsageLimit()
    var saved = ClaudeUsageLimit()
    var sending: [Sending] = []
    var tracing: Int?
    var tracingSwitch = false

    static func startedOn(_ fallback: ModelChoice, alreadyHeld: Bool = false) -> World {
        var world = World(fallback: fallback)
        let mode = alreadyHeld ? RuntimeMode.approvalRequired : RuntimeMode.auto.held(on: fallback.provider)
        (world.runs, world.model, world.mode) = ([Run(on: fallback)], fallback, mode)
        world.app.noteLimit(resetAt: Date(timeIntervalSince1970: 999), now: world.now)
        world.app.started("thread", on: fallback, insteadOf: own)
        if mode != .auto { world.app.holdFromAuto("thread") }
        world.save()
        return world
    }

    static func scheduledThread(fallback: ModelChoice = .fallback, waits: Bool = false) -> World {
        var world = World(waits: waits, scheduled: true, fallback: fallback)
        world.runs = [Run(on: own, end: .finished)]
        world.app.noteLimit(resetAt: Date(timeIntervalSince1970: 999), now: world.now)
        world.save()
        return world
    }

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
            effort: model.effort,
            updatedAt: .distantPast,
            runtimeMode: mode,
            lastRunID: "run-\(runs.count)",
            lastRunEndedAt: reset.map { $0.addingTimeInterval(-1) },
            provider: model.provider,
            stoppedByUsageLimit: reset != nil,
            usageLimitResetAt: reset
        )
    }

    mutating func save() { saved = app.kept }

    func stopped(_ run: Int) -> AgentThread {
        AgentThread(id: "thread", title: "Work", projectTitle: nil, status: .failed, model: Self.own.model, updatedAt: .distantPast, lastRunID: "run-\(run)", provider: Self.own.provider)
    }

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
        let scheduled: Set<String> = world.scheduled ? ["thread"] : []
        if !world.app.takeStoppedWork(in: [thread], scheduled: scheduled, at: world.now).isEmpty { world.tracing = world.runs.count }
        if !world.app.takeScheduledToSwitch(in: [thread], scheduled: scheduled, at: world.now).isEmpty { world.tracingSwitch = true }
        for (_, move) in world.app.takeThreadsToBringBack(listed: [thread], at: world.now) {
            world.sending.append(Sending(command: .bringBack(move)))
        }
        if !world.app.takeThreadsToGiveAutoBack(listed: [thread]).isEmpty { world.sending.append(Sending(command: .giveAutoBack)) }
        if !world.app.takeWorkToResume(in: [thread], at: world.now).isEmpty {
            world.app.willResume(thread)
            world.sending.append(Sending(command: .resume(after: world.runs.count)))
        }
        world.save()
    }

    static func trace(_ world: inout World) {
        guard let run = world.tracing else { return }
        world.tracing = nil
        guard world.app.isActive(at: world.now) else { return }
        guard !world.waits else {
            world.app.wait(world.stopped(run))
            return world.save()
        }
        world.app.willCarryOn(world.stopped(run), on: world.fallback)
        if RuntimeMode.auto.held(on: world.fallback.provider) != .auto {
            world.app.holdFromAuto("thread")
            world.sending.append(Sending(command: .hold(after: run)))
        } else {
            world.sending.append(Sending(command: .carryOn(after: run)))
        }
        world.save()
    }

    static func traceSwitch(_ world: inout World) {
        guard world.tracingSwitch else { return }
        world.tracingSwitch = false
        guard world.app.isActive(at: world.now), !world.waits else { return }
        guard world.app.canSwitch(world.listed, at: world.now) else { return }
        let run = world.runs.count
        world.app.willSwitch("thread", to: world.fallback, insteadOf: Self.own, before: "run-\(run)")
        if RuntimeMode.auto.held(on: world.fallback.provider) != .auto {
            world.app.holdFromAuto("thread")
            world.sending.append(Sending(command: .holdForSwitch(before: run)))
        } else {
            world.sending.append(Sending(command: .switchToFallback(before: run)))
        }
        world.save()
    }

    static func arrive(_ world: inout World) {
        guard let index = world.sending.firstIndex(where: { $0.taken == nil }) else { return }
        let isIdle = world.last.end != .working
        switch world.sending[index].command {
        case .hold, .holdForSwitch:
            if isIdle { world.mode = .approvalRequired }
            world.sending[index].taken = isIdle
        case .giveAutoBack:
            let takes = isIdle && RuntimeMode.auto.held(on: world.model.provider) == .auto
            if takes { world.mode = .auto }
            world.sending[index].taken = takes
        case .carryOn(let run):
            world.sending[index].taken = world.start(after: run, .carryOn(after: run)) { $0.model = $0.fallback }
        case .switchToFallback(let before):
            let takes = isIdle && world.runs.count == before
            if takes { world.model = world.fallback }
            world.sending[index].taken = takes
        case .resume(let run):
            world.sending[index].taken = world.start(after: run, .resume(after: run)) { _ in }
        case .bringBack:
            world.model = own
            world.sending[index].taken = true
        }
    }

    mutating func start(after run: Int, _ command: Command, _ change: (inout World) -> Void) -> Bool {
        if isTiedToItsRun, taken.contains(command) { return true }
        guard !isTiedToItsRun || runs.count == run && last.end != .working else { return false }
        taken.insert(command)
        change(&self)
        runs.append(Run(on: model, carriesOn: run))
        return true
    }

    static func hear(_ world: inout World) {
        guard let index = world.sending.firstIndex(where: { $0.taken != nil }) else { return }
        let heard = world.sending.remove(at: index)
        switch heard.command {
        case .hold(let run):
            if heard.taken == true {
                world.sending.append(Sending(command: .carryOn(after: run)))
            } else if run == world.runs.count {
                world.app.wontCarryOn(world.stopped(run))
            }
        case .holdForSwitch(let before):
            if heard.taken == true {
                world.sending.append(Sending(command: .switchToFallback(before: before)))
            } else {
                world.app.wontSwitch("thread")
            }
        case .giveAutoBack: world.app.triedToGiveAutoBack(to: "thread", isOver: heard.taken == true)
        case .carryOn(let run): if heard.taken == false { world.app.wontCarryOn(world.stopped(run)) }
        case .switchToFallback:
            if heard.taken == true {
                world.app.didSwitch("thread")
            } else {
                world.app.wontSwitch("thread")
            }
        case .resume(let run):
            if heard.taken == false { world.app.wontResume(world.stopped(run)) }
            world.app.stopWaiting(world.stopped(run))
        case .bringBack(let move):
            if heard.taken == true {
                world.app.didBringBack(move, of: "thread")
            } else {
                world.app.isNotBack(move, of: "thread")
            }
        }
        world.save()
    }

    static func lose(_ world: inout World) {
        var askingAgain: [Sending] = []
        for lost in world.sending {
            switch lost.command {
            case .giveAutoBack:
                world.app.triedToGiveAutoBack(to: "thread", isOver: false)
            case .hold(let run), .carryOn(let run):
                guard run == world.runs.count else { continue }
                if world.app.isActive(at: world.now) {
                    let holds = RuntimeMode.auto.held(on: world.fallback.provider) != .auto
                    askingAgain.append(Sending(command: holds ? .hold(after: run) : .carryOn(after: run)))
                } else {
                    world.app.wontCarryOn(world.stopped(run))
                }
            case .holdForSwitch(let before), .switchToFallback(let before):
                if !world.listed.isClaude {
                    world.app.didSwitch("thread")
                } else if world.listed.isWorking || world.runs.count != before {
                    world.app.wontSwitch("thread")
                } else if world.app.isActive(at: world.now) {
                    let holds = RuntimeMode.auto.held(on: world.fallback.provider) != .auto
                    askingAgain.append(Sending(command: holds ? .holdForSwitch(before: before) : .switchToFallback(before: before)))
                } else if world.model != world.fallback {
                    world.app.wontSwitch("thread")
                } else {
                    world.app.didSwitch("thread")
                }
            case .resume(let run):
                askingAgain.append(Sending(command: .resume(after: run)))
            case .bringBack(let move):
                world.app.isNotBack(move, of: "thread")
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
        step("another thread hits Claude's limit", when: { $0.scheduled && $0.claudeIsOut && !$0.app.isActive(at: $0.now) }) { world in
            world.app.noteLimit(resetAt: Date(timeIntervalSince1970: Double(world.phase) * 1_000 + 999), now: world.now)
            world.save()
        },
        step("the fallback's own limit stops the turn", when: { $0.last.end == .working && $0.last.on == $0.fallback }) { world in
            world.runs[world.runs.count - 1].end = .stopped(phase: world.phase)
        },
        step("the turn finishes", when: { $0.last.end == .working && !($0.last.on.isClaude && $0.claudeIsOut) }) { world in
            world.runs[world.runs.count - 1].end = .finished
        },
        step("you, a schedule or a wake starts a turn", when: { $0.last.end != .working && $0.runs.count < mostRuns && !$0.isComingBack }) { startRun(&$0) },
        step("you pick another model", when: { $0.last.end != .working && $0.youPicked == nil && $0.sending.isEmpty && $0.tracing == nil && !$0.tracingSwitch }) { world in
            world.youPicked = another
            world.model = another
        },
        step("you pick the fallback yourself", when: { world in
            world.last.end != .working && world.youPicked == nil && world.sending.isEmpty && world.tracing == nil && !world.tracingSwitch && world.model == own && !world.claudeIsOut && world.app.moves.values.allSatisfy(\.isBack)
        }) { world in
            world.youPicked = world.fallback
            world.model = world.fallback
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
        step("the app has traced the thread it stopped", when: { world in
            world.tracing != nil
                && !world.tracingSwitch
                && !world.sending.contains { $0.command == .giveAutoBack || $0.command.isSwitchingToFallback }
        }) { trace(&$0) },
        step("the app has traced the scheduled thread", when: { world in
            world.tracingSwitch && !world.sending.contains { $0.command == .giveAutoBack }
        }) { traceSwitch(&$0) },
        step("what the app sent reaches T3", when: { $0.sending.contains { $0.taken == nil } }) { arrive(&$0) },
        step("T3's answer reaches the app", when: { $0.sending.contains { $0.taken != nil } }) { hear(&$0) },
        step("the app loses T3 before it hears back", when: { !$0.sending.isEmpty }) { lose(&$0) },
        step("the app restarts", when: { _ in true }) { world in
            world.sending = []
            world.tracing = nil
            world.tracingSwitch = false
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
        if last.end == .working, last.on == fallback, mode == .auto, RuntimeMode.auto.held(on: fallback.provider) != .auto, youPicked == nil {
            return "it works on the fallback in Auto, where T3 allows everything without asking"
        }
        var read = self
        Self.read(&read)
        guard sending.isEmpty, tracing == nil, !tracingSwitch, read == self, last.end != .working else { return nil }
        if !waits, last.on.isClaude, model.isClaude, last.end == .stopped(phase: phase) {
            return "Claude's limit stopped run \(runs.count), the app read the list, and nothing carries it on"
        }
        if scheduled, !waits, claudeIsOut, app.isActive(at: now), youPicked == nil, model.isClaude {
            return "Claude's out, the app read the list, and the scheduled thread is still on \(model.model)"
        }
        if !claudeIsOut, last.on.isClaude, model.isClaude, case .stopped = last.end {
            return "Claude's back, the app read the list, and run \(runs.count) is still stopped"
        }
        if waits, runs.contains(where: { !$0.on.isClaude }), youPicked == nil { return "it waits for Claude, and ran on another model" }
        if scheduled, waits, youPicked == nil, model != Self.own { return "it waits for Claude, and left Claude for \(model.model)" }
        if !claudeIsOut, youPicked == nil, model != Self.own {
            return "Claude's back, the app read the list, and the thread's next turn is on \(model.model)"
        }
        if RuntimeMode.auto.held(on: model.provider) == .auto, mode != .auto, youPicked == nil {
            return "the thread is on \(model.provider) and still asks instead of running in Auto"
        }
        if !claudeIsOut, app.isActive(at: now) { return "Claude's back, and the app still takes it for out" }
        return nil
    }
}
