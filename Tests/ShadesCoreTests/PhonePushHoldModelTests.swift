@testable import ShadesCore
import TestSupport
import XCTest

final class PhonePushHoldModelTests: XCTestCase {
    func testEveryOrderNeverLosesOrDoublesAPhonePush() throws {
        let exploration = try explore(from: World(), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything")
    }

    func testWhenAwayFinishedAlertsOnlyPushWhenAwayAndNeverDouble() throws {
        let exploration = try explore(from: World(onlyWhenAway: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        XCTAssertGreaterThan(exploration.statesSeen, 500, "it explored too little to mean anything")
    }

    func testModelCatchesALostPushWhenAppRestartsWithoutSaving() throws {
        let exploration = try explore(from: World(persists: false), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "alert 1 was lost", "the model must catch a lost push on restart")
    }

    func testModelCatchesADoublePushWhenSentIsForgotten() throws {
        let exploration = try explore(from: World(remembersSent: false), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "alert 1 was pushed twice", "the model must catch a double push")
    }

    func testModelCatchesABackgroundWindowDroppingAPush() throws {
        let exploration = try explore(from: World(backgroundCountsAsSeen: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "alert 1 was lost", "a window behind another app must not drop a push")
    }

    func testModelCatchesALostPushWhenSleepDropsWaitingInsteadOfFlushing() throws {
        let exploration = try explore(from: World(sleepDropsWaiting: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "alert 1 was lost", "Mac sleep must not lose a waiting push")
    }
}

private struct World: Hashable {
    enum AlertStatus: Hashable {
        case open
        case handled
        case replaced
        case expiredAtMac
    }

    struct Tracked: Hashable {
        var number: Int
        var key: String
        var onlyWhenAway: Bool
        var queuedAt: Int
        var status: AlertStatus = .open
        var allowedAtEnqueue = true
    }

    static let delay = 60
    static let halfDelay = 30
    static let maxTick = 120
    static let maxAlerts = 2

    var onlyWhenAway = false
    var persists = true
    var remembersSent = true
    var backgroundCountsAsSeen = false
    var sleepDropsWaiting = false

    var tick = 0
    var atMac = true
    var allowed = true
    var threadListArrived = true
    var restarts = 0
    var slept = false
    var alerts: [Tracked] = []
    var hold = PhonePushHold()
    var saved = PhonePushHold()
    var pushedCounts: [String: Int] = [:]
    var pushedWhileDisallowed: [String] = []
    var pushedPrematurely: [String] = []
    var pushedAwayOnlyAtMac: [String] = []
    var pushedAfterHandled: [String] = []
    var pushedAfterReplaced: [String] = []

    var now: Date { Date(timeIntervalSince1970: Double(tick)) }

    mutating func persist() {
        if persists { saved = hold.kept }
    }

    mutating func recordSent(_ sent: [PhonePushAlert], whileAtMac: Bool) {
        for alert in sent {
            pushedCounts[alert.key, default: 0] += 1
            if !allowed { pushedWhileDisallowed.append(alert.key) }
            if let tracked = alerts.first(where: { $0.key == alert.key }) {
                if tracked.status == .handled { pushedAfterHandled.append(alert.key) }
                if tracked.status == .replaced { pushedAfterReplaced.append(alert.key) }
                if tracked.onlyWhenAway && whileAtMac { pushedAwayOnlyAtMac.append(alert.key) }
                if whileAtMac && tick < tracked.queuedAt + Self.delay { pushedPrematurely.append(alert.key) }
            }
        }
    }

    func isStillValid(_ item: PhonePushHold.Waiting) -> Bool {
        guard allowed else { return false }
        guard let tracked = alerts.first(where: { $0.key == item.alert.key }) else { return false }
        return tracked.status == .open
    }

    mutating func flushNow() {
        let before = hold.waiting
        let due = hold.flush(at: now, atMac: atMac)
        if !remembersSent { hold.sent = [:] }
        if atMac {
            let sentKeys = Set(due.map(\.key))
            let stillWaiting = Set(hold.waiting.map(\.alert.key))
            for item in before where item.onlyWhenAway && !item.needsRevalidate && !sentKeys.contains(item.alert.key) && !stillWaiting.contains(item.alert.key) {
                if let index = alerts.firstIndex(where: { $0.key == item.alert.key && $0.status == .open }) {
                    alerts[index].status = .expiredAtMac
                }
            }
        }
        persist()
        recordSent(due, whileAtMac: atMac)
    }

    static func step(_ name: String, when isPossible: @escaping (World) -> Bool, _ change: @escaping (inout World) -> Void) -> Step<World> {
        Step(name) { world in
            guard isPossible(world) else { return nil }
            var next = world
            change(&next)
            return next
        }
    }

    static let steps: [Step<World>] = [
        step("alert arrives", when: { $0.alerts.count < Self.maxAlerts && $0.threadListArrived }) { world in
            let number = world.alerts.count + 1
            let key = "a-\(number)"
            let awayOnly = world.onlyWhenAway && number == 1
            if !awayOnly {
                for index in world.alerts.indices where world.alerts[index].status == .open {
                    if world.pushedCounts[world.alerts[index].key, default: 0] == 0 {
                        world.alerts[index].status = .replaced
                    }
                }
            }
            let tracked = Tracked(number: number, key: key, onlyWhenAway: awayOnly, queuedAt: world.tick, status: .open, allowedAtEnqueue: world.allowed)
            world.alerts.append(tracked)
            guard world.allowed else { return }
            let alert = PhonePushAlert(id: key, key: key, kind: awayOnly ? .finished : .approval, threadID: "t", opening: "activity")
            if let immediate = world.hold.enqueue(alert, atMac: world.atMac, onlyWhenAway: awayOnly, delay: TimeInterval(Self.delay), at: world.now) {
                if !world.remembersSent { world.hold.sent = [:] }
                world.persist()
                world.recordSent([immediate], whileAtMac: world.atMac)
            } else {
                world.persist()
            }
        },
        step("duplicate alert arrives", when: { $0.alerts.contains { $0.status == .open } && $0.threadListArrived }) { world in
            guard let existing = world.alerts.last(where: { $0.status == .open }) else { return }
            guard world.allowed else { return }
            let alert = PhonePushAlert(id: existing.key, key: existing.key, kind: existing.onlyWhenAway ? .finished : .approval, threadID: "t", opening: "activity")
            if let immediate = world.hold.enqueue(alert, atMac: world.atMac, onlyWhenAway: existing.onlyWhenAway, delay: TimeInterval(Self.delay), at: world.now) {
                if !world.remembersSent { world.hold.sent = [:] }
                world.persist()
                world.recordSent([immediate], whileAtMac: world.atMac)
            } else {
                world.persist()
            }
        },
        step("answered or withdrawn", when: { $0.alerts.contains { $0.status == .open } }) { world in
            guard let index = world.alerts.lastIndex(where: { $0.status == .open }) else { return }
            let key = world.alerts[index].key
            world.alerts[index].status = .handled
            world.hold.drop(alertID: key)
            world.persist()
        },
        step("seen in front or opened", when: { $0.alerts.contains { $0.status == .open } }) { world in
            for index in world.alerts.indices where world.alerts[index].status == .open {
                world.alerts[index].status = .handled
            }
            world.hold.drop(threadID: "t")
            world.persist()
        },
        step("visible in background window", when: { $0.atMac && !$0.hold.waiting.isEmpty }) { world in
            if world.backgroundCountsAsSeen {
                world.hold.drop(threadID: "t")
                world.persist()
            }
        },
        step("DND or mute or lockdown turns on", when: { $0.allowed }) { world in
            world.allowed = false
            _ = world.hold.dropAll()
            world.persist()
        },
        step("Mac locks or sleeps", when: { $0.atMac && !$0.slept }) { world in
            world.atMac = false
            world.slept = true
            if world.sleepDropsWaiting {
                _ = world.hold.dropAll()
                world.persist()
            } else {
                let due = world.hold.macLeft(at: world.now)
                if !world.remembersSent { world.hold.sent = [:] }
                world.persist()
                world.recordSent(due, whileAtMac: false)
            }
        },
        step("Mac wakes", when: { !$0.atMac }) { world in
            world.atMac = true
            if world.tick < Self.maxTick { world.tick = min(world.tick + Self.delay, Self.maxTick) }
            world.flushNow()
        },
        step("app restarts", when: { $0.restarts < 1 && !$0.alerts.isEmpty }) { world in
            world.restarts += 1
            world.threadListArrived = false
            world.hold = world.persists ? world.saved : PhonePushHold()
            if !world.remembersSent { world.hold.sent = [:] }
            world.hold.markRestarted()
        },
        step("threads arrive after restart", when: { !$0.threadListArrived }) { world in
            world.threadListArrived = true
            let snapshot = world
            world.hold.reconcile { snapshot.isStillValid($0) }
            world.persist()
            world.flushNow()
        },
        step("time advances 30s", when: { $0.tick < Self.maxTick }) { world in
            world.tick = min(world.tick + Self.halfDelay, Self.maxTick)
            world.flushNow()
        },
    ]

    var problem: String? {
        for (key, count) in pushedCounts where count > 1 {
            if let number = alerts.first(where: { $0.key == key })?.number {
                return "alert \(number) was pushed twice"
            }
            return "\(key) was pushed twice"
        }
        if let key = pushedWhileDisallowed.first {
            return "\(key) was pushed while disallowed"
        }
        if let key = pushedPrematurely.first {
            return "\(key) was pushed before the wait elapsed while at Mac"
        }
        if let key = pushedAwayOnlyAtMac.first {
            return "\(key) was pushed while at Mac despite onlyWhenAway"
        }
        if let key = pushedAfterHandled.first {
            return "\(key) was pushed after being handled"
        }
        if let key = pushedAfterReplaced.first {
            return "\(key) was pushed after being replaced"
        }
        for tracked in alerts where tracked.status == .open && tracked.allowedAtEnqueue && allowed {
            let count = pushedCounts[tracked.key, default: 0]
            let isWaiting = hold.waiting.contains { $0.alert.key == tracked.key }
            if !tracked.onlyWhenAway {
                if count == 0 && !isWaiting {
                    return "alert \(tracked.number) was lost"
                }
            } else {
                if !atMac && threadListArrived && count == 0 && !isWaiting {
                    return "away-only alert \(tracked.number) was lost while away"
                }
            }
        }
        return nil
    }
}
