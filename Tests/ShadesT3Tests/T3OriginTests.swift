import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class T3OriginTests: XCTestCase {
    private enum Answer {
        case refused
        case value(String)
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [String] = []
        var tags: [String] { lock.withLock { made } }
        func add(_ tag: String) { lock.withLock { made.append(tag) } }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    private static let shell = #"{"kind":"snapshot","snapshot":{"threads":[],"projects":[{"id":"p","title":"Site","workspaceRoot":"/code/site"}]}}"#
    private static let projection = #"{"thread":{"title":"Build it","projectId":"p","createdBy":"agent"},"runs":[{"id":"r1","userMessageId":"first","status":"completed","ordinal":1}],"turnItems":[]}"#
    private static let launchMessage = "turn-item:message:t"
    private static let firstRunsMessage = "turn-item:message:first"

    private let asked = Asked()

    private func message(from sender: String, intent: String = "turn_start") -> Answer {
        .value(#"{"item":{"id":"m","type":"user_message","status":"completed","createdBy":"agent","senderThreadId":"\#(sender)","inputIntent":"\#(intent)"}}"#)
    }

    private func whoStarted(projection: Answer = .value(T3OriginTests.projection), shell: String = T3OriginTests.shell, items: [String: Answer]) async throws -> ThreadOrigin? {
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        addTeardownBlock { local.stop() }
        local.reply = { [asked] frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String, let tag = request["tag"] as? String
            else { return nil }
            asked.add(tag)
            let answer: Answer
            switch tag {
            case "orchestration.subscribeShell": return #"{"_tag":"Chunk","requestId":"\#(id)","values":[\#(shell)]}"#
            case "orchestration.getThreadProjection": answer = projection
            case "orchestration.getTurnItem": answer = items[(request["payload"] as? [String: Any])?["itemId"] as? String ?? ""] ?? .value(#"{"item":null}"#)
            default: return nil
            }
            switch answer {
            case .refused: return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Failed to load turn item"}}]}}"#
            case .value(let value): return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":\#(value)}}"#
            }
        }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let machine = T3Machine.server(
            Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        let backend = T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
        _ = try await backend.projects()
        let origin = await backend.origin(of: "t")
        await backend.disconnect()
        return origin
    }

    func testAThreadWhoseFirstMessageT3DoesntHaveIsUnknown() async throws {
        let origin = try await whoStarted(items: [:])
        XCTAssertEqual(origin, ThreadOrigin(title: "Build it", projectPath: "/code/site", startedBy: .unknown, project: ProjectFolder(path: "/code/site")))
        XCTAssertEqual(asked.tags.filter { $0 == "orchestration.getTurnItem" }.count, 2, "the launch's message, then run 1's")
    }

    func testAThreadWhoseFirstMessageT3WouldntReadIsUnreadNotUnknown() async throws {
        let origin = try await whoStarted(items: [Self.launchMessage: .refused, Self.firstRunsMessage: .refused])
        XCTAssertEqual(origin?.startedBy, .unread, "T3 never said it didn't know, so nothing may remember that it did")
        XCTAssertEqual(origin?.projectPath, "/code/site", "and what it did say still counts")
    }

    func testALaunchMessageT3WouldntReadMayStillNameTheLauncherLater() async throws {
        let nothingAfter = try await whoStarted(items: [Self.launchMessage: .refused])
        XCTAssertEqual(nothingAfter?.startedBy, .unread)
        let restarted = try await whoStarted(items: [Self.launchMessage: .refused, Self.firstRunsMessage: message(from: "restarter", intent: "steer")])
        XCTAssertEqual(restarted?.startedBy, .unread)
    }

    func testAMessageThatWasReadIsTheAnswerWhateverElseFailed() async throws {
        let launched = try await whoStarted(items: [Self.launchMessage: message(from: "launcher"), Self.firstRunsMessage: .refused])
        XCTAssertEqual(launched?.startedBy, .thread("launcher"))
        let launchedIdle = try await whoStarted(items: [Self.firstRunsMessage: message(from: "writer")])
        XCTAssertEqual(launchedIdle?.startedBy, .thread("writer"))
        let restartedOnly = try await whoStarted(items: [Self.firstRunsMessage: message(from: "restarter", intent: "steer")])
        XCTAssertEqual(restartedOnly?.startedBy, .unknown)
    }

    func testAnArchivedThreadStillSaysWhichRepositoryItsIn() async throws {
        let archived = Self.projection.replacingOccurrences(of: #""createdBy":"agent""#, with: #""createdBy":"agent","archivedAt":"2026-11-05T04:00:00.000Z""#)
        let shell = Self.shell.replacingOccurrences(of: #""workspaceRoot""#, with: #""repositoryIdentity":{"canonicalKey":"example.com/site"},"workspaceRoot""#)
        let origin = try await whoStarted(projection: .value(archived), shell: shell, items: [:])
        XCTAssertEqual(origin?.project, ProjectFolder(path: "/code/site", repositories: ["example.com/site"]))
    }

    func testAnArchivedThreadStillSaysWhereItsWorktreeIs() async throws {
        let archived = Self.projection.replacingOccurrences(of: #""createdBy":"agent""#, with: #""createdBy":"agent","archivedAt":"2026-11-05T04:00:00.000Z","worktreePath":"/code/worktrees/one""#)
        let origin = try await whoStarted(projection: .value(archived), items: [:])
        XCTAssertEqual(origin?.folders, ["/code/site", "/code/worktrees/one"])
        XCTAssertEqual(origin?.projectPath, "/code/site")
    }

    func testAThreadT3WouldntReadHasNoOrigin() async throws {
        let origin = try await whoStarted(projection: .refused, items: [:])
        XCTAssertNil(origin)
    }
}
