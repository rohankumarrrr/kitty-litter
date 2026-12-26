import Foundation
@testable import Shades
import TestSupport
import XCTest

@MainActor
final class PhoneHubDeltaModelTests: XCTestCase {
    private func explored(scenes: [Int], changes: Int, takesDeltas: Bool = true, breaking: World.Mistake? = nil) throws -> Exploration {
        let all = PhoneHubScenes.all
        let stage = try Stage(scenes: scenes.map { all[$0] }, changes: changes, takesDeltas: takesDeltas, mistake: breaking)
        let exploration = try explore(from: World(stage), steps: World.steps(stage), upTo: 60, checking: \.problem)
        XCTAssertEqual(stage.hub.errors, [])
        return exploration
    }

    private func passes(_ exploration: Exploration, sawAtLeast states: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")", file: file, line: line)
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound", file: file, line: line)
        XCTAssertGreaterThan(exploration.statesSeen, states, "it explored too little to mean anything", file: file, line: line)
    }

    func testTheHubHoldsWhatAWholeSnapshotWouldGiveInEveryOrderOfTwoChanges() throws {
        passes(try explored(scenes: [0, 1, 3, 4, 7, 8], changes: 2), sawAtLeast: 1_000)
    }

    func testTheHubHoldsWhatAWholeSnapshotWouldGiveInEveryOrderOfThreeChanges() throws {
        passes(try explored(scenes: [2, 7, 8], changes: 3), sawAtLeast: 1_000)
    }

    func testAnOldHubIsOnlyEverSentWholeSnapshots() throws {
        passes(try explored(scenes: [0, 2, 3], changes: 2, takesDeltas: false), sawAtLeast: 300)
    }

    func testTheModelCatchesAThreadLeftOnTheHubAfterItsGone() throws {
        let exploration = try explored(scenes: [0, 4], changes: 1, breaking: .leavesWhatsGone)
        XCTAssertEqual(exploration.counterexample?.problem, "the hub holds something other than notes stay on the Mac")
    }

    func testTheModelCatchesWordsTakenAwayWaitingOnTheHubsDisk() throws {
        let exploration = try explored(scenes: [2, 3], changes: 1, breaking: .savesLater)
        XCTAssertEqual(exploration.counterexample?.problem, "the hub's disk still has privateFolders, readableServerFolders, listed ferry, message p1:ask, message p1:reply, reports r-plans")
    }

    func testTheModelCatchesARowThatKeepsItsPlaceButNotItsWordsWaitingOnTheHubsDisk() throws {
        let exploration = try explored(scenes: [7, 8], changes: 1, breaking: .savesOnlyWhenAnIDGoes)
        let threads = "listed chores, listed ferry, thread chores, message c2:ask, message c2:reply, message n2:reply"
        let waiting = "questions q-notes, reports r-notes, schedules w1, shadesRoutes s1"
        XCTAssertEqual(exploration.counterexample?.problem, "the hub's disk still has readableServerFolders, usage, usageLine, \(threads), \(waiting)")
    }

    func testTheModelCatchesASnapshotSentAfterTheMacSaidItSleeps() throws {
        let exploration = try explored(scenes: [0, 2], changes: 1, breaking: .sleepsFirst)
        XCTAssertEqual(exploration.counterexample?.problem, "something followed the Mac saying it sleeps")
    }
}

private final class Stage: Hashable {
    let scenes: [PhoneHubScene]
    let changes: Int
    let takesDeltas: Bool
    let mistake: World.Mistake?
    let hub: PhoneHubScript
    let whole: [String]
    let nothing: String
    private var remembered: [[String]: [String]] = [:]

    init(scenes: [PhoneHubScene], changes: Int, takesDeltas: Bool, mistake: World.Mistake?) throws {
        let hub = try PhoneHubScript()
        self.scenes = scenes
        self.changes = changes
        self.takesDeltas = takesDeltas
        self.mistake = mistake
        self.hub = hub
        whole = try scenes.map { try hub.tidied($0.contents.object) }
        nothing = try hub.tidied(["listed": [:], "threads": [:]])
    }

    static func == (a: Stage, b: Stage) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    func answer(_ question: [String], _ work: () -> [String]) -> [String] {
        if let known = remembered[question] { return known }
        let worked = work()
        remembered[question] = worked
        return worked
    }

    func taken(_ at: World.At, _ snapshot: String, _ frame: String) -> (snapshot: String, savesNow: Bool)? {
        let known = answer(["taken", at.epoch, "\(at.revision)", snapshot, frame]) {
            let after = hub.call("taken", at.epoch, at.revision, snapshot, frame)
            guard after.isArray, let json = after.atIndex(0)?.toString() else { return [] }
            return [json, after.atIndex(1).toBool() ? "yes" : "no"]
        }
        return known.isEmpty ? nil : (known[0], known[1] == "yes")
    }

    func leaked(in frame: String, scene: Int) -> String {
        answer(["leaked", frame, "\(scene)"]) {
            let found = PhoneHubScenes.words.filter { frame.contains($0) && !whole[scene].contains($0) }
            return [found.joined(separator: ", ")]
        }[0]
    }

    func leftBehind(on disk: String, holding snapshot: String) -> String {
        if disk == snapshot { return "" }
        return answer(["left", disk, snapshot]) { [hub.call("whatsLeft", disk, snapshot).toString()] }[0]
    }
}

private struct World: Hashable {
    enum Mistake {
        case leavesWhatsGone, savesLater, savesOnlyWhenAnIDGoes, sleepsFirst
    }

    enum Frame: Hashable {
        case snapshot(String, scene: Int)
        case ping(String)
        case sleeping

        var isSnapshot: Bool {
            if case .snapshot = self { return true }
            return false
        }
    }

    struct At: Hashable {
        var epoch: String
        var revision: Int
    }

    struct Line: Hashable {
        var sync = PhoneHubSync(frames: PhoneHubFrames(makeEpoch: { "same-every-time" }))

        static func == (a: Line, b: Line) -> Bool { a.sync.isDue == b.sync.isDue && a.sync.arrivalAwaited == b.sync.arrivalAwaited }
        func hash(into hasher: inout Hasher) {
            hasher.combine(sync.isDue)
            hasher.combine(sync.arrivalAwaited)
        }
    }

    static let connections = 2
    static let sleeps = 1
    static let crashes = 1

    let stage: Stage
    var line = Line()
    var sentScene: Int?
    var sentRevision = 0

    var scene = 0
    var changes = 0
    var connections = 0
    var sleeps = 0
    var crashes = 0
    var isConnected = false
    var isAsleep = false
    var isChangeWaiting = false
    var toHub: [Frame] = []
    var toMac: [String] = []

    var at: At?
    var held: String
    var heldScene: Int?
    var disk: String
    var hubThinksMacIsAwake = false
    var hubHeardSleep = false
    var refused = false

    init(_ stage: Stage) {
        self.stage = stage
        held = stage.nothing
        disk = stage.nothing
    }

    mutating func send(_ turn: PhoneHubSync.Turn) {
        isChangeWaiting = false
        guard line.sync.mayTake(turn) else { return }
        for text in line.sync.framesToSend(stage.scenes[scene].contents) {
            if text.hasPrefix(#"{"type":"ping""#), let ts = line.sync.arrivalAwaited {
                toHub.append(.ping(ts))
            } else {
                sentRevision = text.contains(#""type":"snapshot_delta""#) ? sentRevision + 1 : 0
                sentScene = scene
                toHub.append(.snapshot(text, scene: scene))
            }
        }
    }

    mutating func save() {
        disk = held
    }

    mutating func hubTakes(_ text: String, scene: Int) {
        heldScene = scene
        if text.contains(#""type":"snapshot_sync""#) {
            held = stage.whole[scene]
            at = At(epoch: "same-every-time", revision: 0)
            save()
            hubThinksMacIsAwake = true
            return
        }
        let frame = stage.mistake == .leavesWhatsGone ? stage.hub.call("withoutWhatsGone", text).toString()! : text
        guard let was = at, let after = stage.taken(was, held, frame) else {
            refused = true
            return
        }
        let losesAnID = stage.mistake == .savesOnlyWhenAnIDGoes && stage.hub.call("losesAnID", held, after.snapshot).toBool()
        at = At(epoch: was.epoch, revision: was.revision + 1)
        held = after.snapshot
        switch stage.mistake {
        case .savesLater: break
        case .savesOnlyWhenAnIDGoes: if losesAnID { save() }
        default: if after.savesNow { save() }
        }
    }

    mutating func linkDrops() {
        isConnected = false
        isChangeWaiting = false
        toHub = []
        toMac = []
        line.sync.connectionStarted()
        sentScene = nil
        sentRevision = 0
        at = nil
        hubThinksMacIsAwake = false
        hubHeardSleep = false
    }

    static func step(_ name: String, when isPossible: @escaping (World) -> Bool, _ change: @escaping (inout World) -> Void) -> Step<World> {
        Step(name) { world in
            guard isPossible(world) else { return nil }
            var next = world
            change(&next)
            return next
        }
    }

    static func steps(_ stage: Stage) -> [Step<World>] {
        let changes = stage.scenes.indices.map { index in
            step("the Mac has: \(stage.scenes[index].name)", when: { $0.changes < stage.changes && $0.scene != index }) { world in
                world.scene = index
                world.changes += 1
                world.isChangeWaiting = world.isConnected && !world.isAsleep
            }
        }
        return changes + [
            step("the Mac connects", when: { !$0.isConnected && !$0.isAsleep && $0.connections < connections }) { world in
                world.connections += 1
                world.isConnected = true
                world.hubThinksMacIsAwake = true
                world.line.sync.connectionStarted()
                _ = world.line.sync.pongArrived(["type": "pong", "accepts": stage.takesDeltas ? ["snapshot_delta"] : []])
                world.send(.startingOver)
            },
            step("the wait after a change is up", when: \.isChangeWaiting) { $0.send(.whenClear) },
            step("the hub reads a frame", when: { !$0.toHub.isEmpty }) { world in
                switch world.toHub.removeFirst() {
                case .snapshot(let text, let scene):
                    world.hubTakes(text, scene: scene)
                case .ping(let ts):
                    if !world.isAsleep { world.toMac.append(ts) }
                case .sleeping:
                    world.hubThinksMacIsAwake = false
                    world.hubHeardSleep = true
                    world.save()
                }
            },
            step("the Mac reads a pong", when: { !$0.toMac.isEmpty }) { world in
                let pong: [String: Any] = ["type": "pong", "ts": world.toMac.removeFirst(), "accepts": stage.takesDeltas ? ["snapshot_delta"] : []]
                if world.line.sync.pongArrived(pong) { world.send(.whenClear) }
            },
            step("the hub's clock saves", when: { $0.disk != $0.held }) { $0.save() },
            step("the link drops", when: { $0.isConnected }) { world in
                world.linkDrops()
                world.save()
            },
            step("the hub crashes and comes back", when: { $0.crashes < crashes }) { world in
                world.crashes += 1
                world.linkDrops()
                world.held = world.disk
            },
            step("the Mac sleeps", when: { !$0.isAsleep && $0.sleeps < sleeps }) { world in
                world.sleeps += 1
                if world.isConnected {
                    if stage.mistake == .sleepsFirst { world.toHub.append(.sleeping) }
                    if world.isChangeWaiting || world.line.sync.isDue { world.send(.lastBeforeSleep) }
                    if stage.mistake != .sleepsFirst { world.toHub.append(.sleeping) }
                    world.line.sync.connectionStarted()
                    world.sentScene = nil
                    world.toMac = []
                }
                world.isAsleep = true
                world.isChangeWaiting = false
            },
            step("the Mac wakes", when: \.isAsleep) { world in
                world.isAsleep = false
                if world.isConnected {
                    world.linkDrops()
                    world.save()
                }
            },
        ]
    }

    var problem: String? {
        if refused { return "the hub couldn't use a delta" }
        for frame in toHub {
            guard case .snapshot(let text, let scene) = frame else { continue }
            if !stage.takesDeltas, text.contains("snapshot_delta") { return "an old hub was sent a delta" }
            let leaked = stage.leaked(in: text, scene: scene)
            if !leaked.isEmpty { return "a frame carries \(leaked), which \(stage.scenes[scene].name) leaves out" }
        }
        if let sleeping = toHub.firstIndex(of: .sleeping), sleeping != toHub.count - 1 { return "something followed the Mac saying it sleeps" }
        if hubHeardSleep, hubThinksMacIsAwake { return "the hub thinks a sleeping Mac is awake" }
        if !isAsleep, toHub.filter(\.isSnapshot).count > 1 { return "a second snapshot queued up behind the first" }
        guard let heldScene else { return nil }
        if at != nil, held != stage.whole[heldScene] { return "the hub holds something other than \(stage.scenes[heldScene].name)" }
        let left = stage.leftBehind(on: disk, holding: stage.whole[heldScene])
        if !left.isEmpty { return "the hub's disk still has \(left)" }
        if !hubThinksMacIsAwake, disk != held { return "the hub hasn't saved what it holds with the Mac away" }
        let isSettled = isConnected && !isAsleep && toHub.isEmpty && toMac.isEmpty && !isChangeWaiting && !line.sync.isDue && line.sync.arrivalAwaited == nil
        if isSettled, heldScene != scene { return "the hub never heard about \(stage.scenes[scene].name)" }
        return nil
    }
}
