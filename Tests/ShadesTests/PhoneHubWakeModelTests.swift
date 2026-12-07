@testable import Shades
import TestSupport
import XCTest

final class PhoneHubWakeModelTests: XCTestCase {
    func testEveryOrderRecoversCleanlyAfterSleepDarkWakeWedgedSocketsAndNetworkLoss() throws {
        let exploration = try explore(from: World(), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertNil(exploration.counterexample, "\n\(exploration.counterexample?.description ?? "")")
        XCTAssertTrue(exploration.reachedEveryState, "every order fits in the bound")
        XCTAssertGreaterThan(exploration.statesSeen, 1_000, "it explored too little to mean anything")
    }

    func testModelCatchesReconnectDuringDarkWakeWhenSleepGuardIsMissing() throws {
        let exploration = try explore(from: World(reconnectOnDarkWake: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "opened a socket while sleeping")
    }

    func testModelCatchesPermanentWedgeWhenVerifyTimeoutWaitsOnSocketClose() throws {
        let exploration = try explore(from: World(verifyTimeoutWaitsOnClose: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "wedged connecting socket has no active recovery")
    }

    func testModelCatchesStaleGenerationCallbackCorruptingActiveConnection() throws {
        let exploration = try explore(from: World(ignoreGenerationCheck: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "stale generation corrupted active connection")
    }

    func testModelCatchesReusingHalfOpenPreSleepSocketOnWake() throws {
        let exploration = try explore(from: World(reusePreSleepSocketOnWake: true), steps: World.steps, upTo: 24, checking: \.problem)
        XCTAssertEqual(exploration.counterexample?.problem, "didWake reused a pre-sleep socket")
    }
}

private struct World: Hashable {
    enum NetworkState: Hashable {
        case down
        case wifi
        case wifiAndTunnel

        var path: PhoneHubNetworkPath {
            switch self {
            case .down: PhoneHubNetworkPath(isSatisfied: false, interfaces: [])
            case .wifi: PhoneHubNetworkPath(isSatisfied: true, interfaces: ["en0"])
            case .wifiAndTunnel: PhoneHubNetworkPath(isSatisfied: true, interfaces: ["en0", "utun4"])
            }
        }
    }

    enum SocketKind: Hashable {
        case handshaking(wedged: Bool)
        case awaitingPong(wedged: Bool)
        case connected(wedged: Bool)
    }

    static let maxGenerations = 5
    static let maxSleeps = 2
    static let maxNetworkChanges = 3

    var reconnectOnDarkWake = false
    var verifyTimeoutWaitsOnClose = false
    var ignoreGenerationCheck = false
    var reusePreSleepSocketOnWake = false

    var lifecycle = PhoneHubLifecycle(
        quickestRetryMs: 500,
        slowestRetryMs: 2_000,
        wakeMaxRetryMs: 1_000,
        wakeFastRetryBudget: 2
    )
    var started = false
    var stopped = false
    var isSleeping = false
    var network: NetworkState = .wifiAndTunnel
    var sleepCount = 0
    var networkChanges = 0

    var openSockets: [Int: SocketKind] = [:]
    var hubGeneration: Int?
    var hubMacAwake = false
    var verifyTimerGen: Int?
    var heartbeatGen: Int?
    var retryTimerActive = false
    var staleClosedGen: Int?

    var openedWhileSleeping = false
    var syncedAwakeWhileSleeping = false
    var staleCorruptedActive = false
    var reusedPreSleepSocket = false

    mutating func run(_ effects: [PhoneHubLifecycle.Effect]) {
        for effect in effects {
            switch effect {
            case .openSocket(let gen):
                if isSleeping { openedWhileSleeping = true }
                openSockets[gen] = .handshaking(wedged: false)
            case .closeSocket(let gen, _):
                if openSockets.removeValue(forKey: gen) != nil {
                    staleClosedGen = gen
                }
                if hubGeneration == gen {
                    hubGeneration = nil
                    hubMacAwake = false
                }
            case .startVerifyTimer(let gen):
                verifyTimerGen = gen
            case .cancelVerifyTimer:
                verifyTimerGen = nil
            case .startHeartbeat(let gen):
                heartbeatGen = gen
            case .cancelHeartbeat:
                heartbeatGen = nil
            case .scheduleRetry:
                retryTimerActive = true
            case .cancelRetry:
                retryTimerActive = false
            case .sendSleeping(let gen):
                if hubGeneration == gen {
                    hubMacAwake = false
                }
            case .syncAwake(let gen):
                if isSleeping { syncedAwakeWhileSleeping = true }
                if openSockets[gen] != nil {
                    hubGeneration = gen
                    hubMacAwake = true
                }
            case .clearLiveSessions, .setStatus:
                break
            }
        }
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
        step("start", when: { !$0.started }) { world in
            world.started = true
            world.run(world.lifecycle.start())
            world.run(world.lifecycle.networkPathChanged(world.network.path))
        },
        step("handshake send succeeds", when: { world in
            guard case .handshaking(let gen) = world.lifecycle.phase,
                  case .handshaking(wedged: false)? = world.openSockets[gen],
                  world.network == .wifiAndTunnel
            else { return false }
            return true
        }) { world in
            guard case .handshaking(let gen) = world.lifecycle.phase else { return }
            world.openSockets[gen] = .awaitingPong(wedged: false)
            world.hubGeneration = gen
            world.hubMacAwake = true
            world.run(world.lifecycle.verifySendSucceeded(generation: gen))
        },
        step("handshake send fails", when: { world in
            guard case .handshaking(let gen) = world.lifecycle.phase,
                  case .handshaking(wedged: false)? = world.openSockets[gen]
            else { return false }
            return true
        }) { world in
            guard case .handshaking(let gen) = world.lifecycle.phase else { return }
            world.run(world.lifecycle.attemptFailed(generation: gen, reason: "offline"))
        },
        step("socket wedges in send or receive", when: { world in
            switch world.lifecycle.phase {
            case .handshaking(let gen):
                if case .handshaking(wedged: false)? = world.openSockets[gen] { return true }
                return false
            case .awaitingPong(let gen):
                if case .awaitingPong(wedged: false)? = world.openSockets[gen] { return true }
                return false
            case .connected(let gen):
                if case .connected(wedged: false)? = world.openSockets[gen] { return true }
                return false
            case .sleeping(holdingGeneration: let gen?):
                if case .connected(wedged: false)? = world.openSockets[gen] { return true }
                return false
            default:
                return false
            }
        }) { world in
            switch world.lifecycle.phase {
            case .handshaking(let gen):
                world.openSockets[gen] = .handshaking(wedged: true)
            case .awaitingPong(let gen):
                world.openSockets[gen] = .awaitingPong(wedged: true)
            case .connected(let gen), .sleeping(holdingGeneration: let gen?):
                world.openSockets[gen] = .connected(wedged: true)
            default:
                break
            }
        },
        step("pong arrives", when: { world in
            guard case .awaitingPong(let gen) = world.lifecycle.phase,
                  case .awaitingPong(wedged: false)? = world.openSockets[gen]
            else { return false }
            return true
        }) { world in
            guard case .awaitingPong(let gen) = world.lifecycle.phase else { return }
            world.openSockets[gen] = .connected(wedged: false)
            world.run(world.lifecycle.pongReceived(generation: gen))
        },
        step("verify timer fires", when: { world in
            world.verifyTimerGen != nil
        }) { world in
            guard let gen = world.verifyTimerGen else { return }
            world.verifyTimerGen = nil
            if world.verifyTimeoutWaitsOnClose {
                switch world.openSockets[gen] {
                case .handshaking(wedged: true)?, .awaitingPong(wedged: true)?:
                    return
                default:
                    break
                }
            }
            world.run(world.lifecycle.attemptFailed(generation: gen, reason: "timeout"))
        },
        step("heartbeat detects dead socket", when: { world in
            world.heartbeatGen != nil
        }) { world in
            guard let gen = world.heartbeatGen else { return }
            world.run(world.lifecycle.attemptFailed(generation: gen, reason: "heartbeat"))
        },
        step("socket drops", when: { world in
            switch world.lifecycle.phase {
            case .connected(let gen):
                if case .connected(wedged: false)? = world.openSockets[gen] {
                    return true
                }
                return false
            case .sleeping(holdingGeneration: let gen?):
                if case .connected(wedged: false)? = world.openSockets[gen] { return true }
                return false
            default:
                return false
            }
        }) { world in
            switch world.lifecycle.phase {
            case .connected(let gen):
                world.run(world.lifecycle.attemptFailed(generation: gen, reason: "drop"))
            case .sleeping(holdingGeneration: let gen?):
                world.run(world.lifecycle.attemptFailed(generation: gen, reason: "darkwake-drop"))
                if world.reconnectOnDarkWake {
                    world.run([.openSocket(generation: world.lifecycle.generation + 1)])
                }
            default:
                break
            }
        },
        step("retry timer fires", when: { world in
            world.retryTimerActive && world.lifecycle.generation < Self.maxGenerations
        }) { world in
            world.retryTimerActive = false
            world.run(world.lifecycle.retryTimerFired())
        },
        step("Mac sleeps", when: { world in
            world.started && !world.stopped && !world.isSleeping && world.sleepCount < Self.maxSleeps
        }) { world in
            world.isSleeping = true
            world.sleepCount += 1
            world.run(world.lifecycle.willSleep())
        },
        step("Mac wakes", when: { world in
            world.started && !world.stopped && world.isSleeping && world.lifecycle.generation < Self.maxGenerations
        }) { world in
            let heldBeforeWake: Int? = if case .sleeping(holdingGeneration: let held) = world.lifecycle.phase {
                held
            } else {
                nil
            }
            world.isSleeping = false
            if world.reusePreSleepSocketOnWake, heldBeforeWake != nil {
                world.reusedPreSleepSocket = true
                return
            }
            world.run(world.lifecycle.didWake())
        },
        step("network drops", when: { world in
            world.started && !world.stopped && world.network != .down && world.networkChanges < Self.maxNetworkChanges
        }) { world in
            world.network = .down
            world.networkChanges += 1
            world.run(world.lifecycle.networkPathChanged(world.network.path))
        },
        step("Wi-Fi comes up", when: { world in
            world.started && !world.stopped && world.network == .down && world.networkChanges < Self.maxNetworkChanges && world.lifecycle.generation < Self.maxGenerations
        }) { world in
            world.network = .wifi
            world.networkChanges += 1
            world.run(world.lifecycle.networkPathChanged(world.network.path))
        },
        step("Tailscale comes up", when: { world in
            world.started && !world.stopped && world.network == .wifi && world.networkChanges < Self.maxNetworkChanges && world.lifecycle.generation < Self.maxGenerations
        }) { world in
            world.network = .wifiAndTunnel
            world.networkChanges += 1
            world.run(world.lifecycle.networkPathChanged(world.network.path))
        },
        step("late callback arrives from abandoned socket", when: { world in
            guard let stale = world.staleClosedGen else { return false }
            return world.lifecycle.activeGeneration != nil && world.lifecycle.activeGeneration != stale
        }) { world in
            guard let stale = world.staleClosedGen else { return }
            let activeBefore = world.lifecycle.activeGeneration
            if world.ignoreGenerationCheck, let active = activeBefore {
                world.run(world.lifecycle.attemptFailed(generation: active, reason: "stale"))
                if world.lifecycle.activeGeneration != active {
                    world.staleCorruptedActive = true
                }
                return
            }
            world.run(world.lifecycle.attemptFailed(generation: stale, reason: "late-error"))
            world.run(world.lifecycle.pongReceived(generation: stale))
            if world.lifecycle.activeGeneration != activeBefore {
                world.staleCorruptedActive = true
            }
        },
        step("stop", when: { $0.started && !$0.stopped }) { world in
            world.stopped = true
            world.run(world.lifecycle.stop())
        },
    ]

    var problem: String? {
        if openedWhileSleeping {
            return "opened a socket while sleeping"
        }
        if syncedAwakeWhileSleeping {
            return "synced mac_awake while sleeping"
        }
        if staleCorruptedActive {
            return "stale generation corrupted active connection"
        }
        if reusedPreSleepSocket {
            return "didWake reused a pre-sleep socket"
        }
        if openSockets.count > 1 {
            return "leaked multiple open sockets simultaneously"
        }
        if !started { return nil }
        if stopped {
            if !openSockets.isEmpty || verifyTimerGen != nil || heartbeatGen != nil || retryTimerActive {
                return "stopped client left sockets or timers active"
            }
            return nil
        }
        if isSleeping {
            if verifyTimerGen != nil || heartbeatGen != nil || retryTimerActive {
                return "sleeping client kept active verify, heartbeat, or retry timer"
            }
            return nil
        }
        switch lifecycle.phase {
        case .connected(let gen):
            if heartbeatGen != gen {
                return "connected without heartbeat for active generation"
            }
            if hubGeneration != gen || !hubMacAwake {
                return "connected while awake without hub marked macAwake"
            }
            if openSockets[gen] == nil {
                return "connected without an open socket"
            }
        case .handshaking(let gen), .awaitingPong(let gen):
            if verifyTimerGen != gen {
                return "wedged connecting socket has no active recovery"
            }
            if openSockets[gen] == nil {
                return "connecting without an open socket"
            }
        case .waitingToRetry:
            if !retryTimerActive {
                return "waiting to retry without retry timer"
            }
            if !openSockets.isEmpty {
                return "waiting to retry leaked an open socket"
            }
        case .sleeping, .stopped:
            return "awake and started client is stuck in \(lifecycle.phase)"
        }
        return nil
    }
}
