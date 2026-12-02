import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class ServerOutOfReachTests: XCTestCase {
    private enum Outage {
        case refusesConnections, answersWithErrors, neverAnswers
    }

    private final class Tries: @unchecked Sendable {
        private let lock = NSLock()
        private var made = 0
        var count: Int { lock.withLock { made } }
        func add() { lock.withLock { made += 1 } }
    }

    private final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isOn: Bool { lock.withLock { on } }
        func turnOn() { lock.withLock { on = true } }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    private static let project = #"{"id":"p1","title":"Steve","workspaceRoot":"/home/someone/kittens/steve"REPOSITORY}"#
    private static let repository = "github.com/someone/kitten-steve"

    private let isBack = Switch()
    private let namedRepository = Switch()
    private let held = DispatchSemaphore(value: 0)
    private let tries = Tries()

    private static func snapshot(to id: Any, withRepository: Bool) -> String {
        let project = project.replacingOccurrences(of: "REPOSITORY", with: withRepository ? #","repositoryIdentity":{"canonicalKey":"\#(repository)"}"# : "")
        let roots = withRepository ? #","resolvedRepositoryIdentityRoots":["/home/someone/kittens/steve"]"# : ""
        return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"threads":[],"projects":[\#(project)]}\#(roots)}]}"#
    }

    private func standIn(_ outage: Outage) async throws -> LocalT3 {
        let local = try await LocalT3 { [isBack, held] asked in
            if !isBack.isOn {
                if outage == .neverAnswers { held.wait() }
                return (503, [:], "")
            }
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { [namedRepository] frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any] else { return nil }
            if frame.contains("subscribeShell"), let id = request["id"] { return Self.snapshot(to: id, withRepository: false) }
            guard frame.contains("Ack"), !namedRepository.isOn, let id = request["requestId"] else { return nil }
            namedRepository.turnOn()
            return Self.snapshot(to: id, withRepository: true)
        }
        if outage == .refusesConnections { local.stop() }
        addTeardownBlock { [held] in
            local.stop()
            for _ in 0..<500 { held.signal() }
        }
        return local
    }

    private func backend(at origin: String, quickestRetry: Double = 0.2, probeTimeout: TimeInterval = 0.3) -> T3Backend {
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        let address = machine.origin
        machine.origin = { [tries] in
            tries.add()
            return try address()
        }
        machine.quickestRetry = quickestRetry
        machine.probeTimeout = probeTimeout
        return T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
    }

    private func looksThingsUpDuring(_ outage: Outage) async throws -> Int {
        let server = backend(at: try await standIn(outage).origin, quickestRetry: 3600)
        for _ in 0..<40 {
            _ = await server.repository(atPath: "/home/someone/code/app")
            _ = await server.projectPath(forRepository: Self.repository)
            _ = await server.allThreads()
            _ = await server.exchanges(threadID: "t")
            _ = try? await server.report(threadID: "t", run: nil)
            _ = await server.origin(of: "t")
            _ = await server.threads(matching: "checkout")
            _ = await server.picture(threadID: "t", path: "a.png")
            _ = await server.scheduledTasks()
        }
        await server.disconnect()
        return tries.count
    }

    func testLookupsWhileThisMacIsOfflineNeverTryTheServerAgain() async throws {
        let made = try await looksThingsUpDuring(.refusesConnections)
        XCTAssertEqual(made, 1, "one try, and the next when the delay is up")
    }

    func testLookupsWhileTheServerFailsNeverTryItAgain() async throws {
        let made = try await looksThingsUpDuring(.answersWithErrors)
        XCTAssertEqual(made, 1, "one try, and the next when the delay is up")
    }

    func testLookupsWhileTheServerNeverAnswersNeverTryItAgain() async throws {
        let made = try await looksThingsUpDuring(.neverAnswers)
        XCTAssertEqual(made, 1, "one try, and the next when the delay is up")
    }

    func testTheFirstLaunchAfterTheServersBackDoesntWaitForTheDelay() async throws {
        let server = backend(at: try await standIn(.answersWithErrors).origin, quickestRetry: 3600, probeTimeout: 4)
        _ = await server.allThreads()
        isBack.turnOn()
        let stillAway = await server.allThreads()
        XCTAssertNil(stillAway, "a lookup leaves the delay alone")
        XCTAssertEqual(tries.count, 1)

        let projects = try await server.projects()
        XCTAssertEqual(projects.map(\.id), ["p1"])
        XCTAssertEqual(tries.count, 2)
        await server.disconnect()
    }

    func testALaunchDuringATryThatsAlreadyLostGetsOneOfItsOwn() async throws {
        let server = backend(at: try await standIn(.neverAnswers).origin, quickestRetry: 3600, probeTimeout: 2)
        let lookup = Task { await server.allThreads() }
        await until { self.tries.count == 1 }
        let launch = Task { try await server.projects() }
        isBack.turnOn()
        _ = await lookup.value
        held.signal()
        let projects = try await launch.value
        XCTAssertEqual(projects.map(\.id), ["p1"], "the server came back while the first try was still waiting on it")
        await server.disconnect()
    }

    func testAProjectsRepositoryArrivingLaterPassesTheThreadsOnAgain() async throws {
        isBack.turnOn()
        let server = backend(at: try await standIn(.answersWithErrors).origin)
        var lists = server.watchThreads().makeAsyncIterator()
        _ = await lists.next()
        _ = await lists.next()
        let repository = await server.repository(atPath: "/home/someone/kittens/steve")
        XCTAssertEqual(repository, Self.repository, "whoever places threads by repository hears once it's known")
        await server.disconnect()
    }
}
