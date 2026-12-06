import Foundation
import ShadesCore
@testable import ShadesT3
import XCTest

final class T3Wave4SendTests: XCTestCase {
    private final class Recorded: @unchecked Sendable {
        private let lock = NSLock()
        private var _tags: [String] = []
        private var _commandTypes: [String] = []

        var tags: [String] { lock.withLock { _tags } }
        var commandTypes: [String] { lock.withLock { _commandTypes } }

        func add(tag: String, commandType: String?) {
            lock.withLock {
                _tags.append(tag)
                if let commandType { _commandTypes.append(commandType) }
            }
        }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    func testLaunchCachesTranscriptForZeroRTTLatestTranscriptAndFollowUpSkipsRedundantModeRPC() async throws {
        let recorded = Recorded()
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.13","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String,
                  let tag = request["tag"] as? String
            else { return nil }
            let payload = request["payload"] as? [String: Any]
            let commandType = payload?["type"] as? String
            recorded.add(tag: tag, commandType: commandType)
            switch tag {
            case "orchestration.launchThread":
                let threadID = payload?["threadId"] as? String ?? "t-1"
                let initial = payload?["initialMessage"] as? [String: Any]
                let messageID = initial?["messageId"] as? String ?? "m-1"
                let text = initial?["text"] as? String ?? "Hello"
                let escaped = String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
                return """
                    {"_tag":"Exit","requestId":"\(id)","exit":{"_tag":"Success","value":{"threadId":"\(threadID)","sequence":1,"projection":{"thread":{"id":"\(threadID)","projectId":"proj-1","title":"Hello","runtimeMode":"full-access","createdAt":"2026-12-06T10:00:00.000Z","updatedAt":"2026-12-06T10:00:00.000Z"},"runs":[{"id":"run-1","userMessageId":"\(messageID)","status":"completed","startedAt":"2026-12-06T10:00:00.000Z","completedAt":"2026-12-06T10:00:01.000Z"}],"turnItems":[{"id":"item-1","type":"user_message","status":"completed","runId":"run-1","messageId":"\(messageID)","text":\(escaped),"startedAt":"2026-12-06T10:00:00.000Z"}]}}}}
                    """
            case "orchestration.subscribeThread":
                return """
                    {"_tag":"Chunk","requestId":"\(id)","values":[{"_tag":"event","sequence":2,"event":{"type":"run.completed","run":{"id":"run-1","status":"completed"}}}]}
                    """
            case "orchestration.getThreadProjection":
                let threadID = payload?["threadId"] as? String ?? "t-1"
                return """
                    {"_tag":"Exit","requestId":"\(id)","exit":{"_tag":"Success","value":{"thread":{"id":"\(threadID)","projectId":"proj-1","title":"Hello","runtimeMode":"full-access","createdAt":"2026-12-06T10:00:00.000Z","updatedAt":"2026-12-06T10:00:00.000Z"},"runs":[{"id":"run-2","userMessageId":"m-2","status":"running","startedAt":"2026-12-06T10:00:02.000Z"}],"turnItems":[{"id":"item-2","type":"user_message","status":"completed","runId":"run-2","messageId":"m-2","text":"Second message","startedAt":"2026-12-06T10:00:02.000Z"}]}}}
                    """
            case "orchestration.dispatchCommand":
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":3}}}"#
            default:
                return nil
            }
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shades-t3-wave4-\(UUID().uuidString)")
        let userdata = home.appendingPathComponent("userdata")
        try FileManager.default.createDirectory(at: userdata, withIntermediateDirectories: true)
        try Data(#"{"origin":"\#(local.origin)"}"#.utf8).write(to: userdata.appendingPathComponent("server-runtime.json"))
        addTeardownBlock {
            local.stop()
            try? FileManager.default.removeItem(at: home)
        }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let backend = T3Backend(
            home: home,
            credentials: store,
            label: "Shades test",
            sessionTTL: "30d",
            renewBefore: 3600,
            revokesSignInsItDidntMake: false,
            openLink: { _ in }
        )

        var startedID: String?
        let prompt = AgentPrompt(title: "Hello", text: "Hello from Wave 4", model: .frontier, runtimeMode: .fullAccess, projectID: "proj-1")
        for try await event in backend.start(prompt) {
            if case .started(let threadID) = event {
                startedID = threadID
                break
            }
        }
        let threadID = try XCTUnwrap(startedID)
        let projectionsBefore = recorded.tags.filter { $0 == "orchestration.getThreadProjection" }.count

        let firstRead = await backend.latestTranscript(threadID: threadID)
        XCTAssertEqual(firstRead?.exchanges.first?.id, "item-1")
        XCTAssertEqual(firstRead?.exchanges.first?.ask, "Hello from Wave 4")
        XCTAssertEqual(recorded.tags.filter { $0 == "orchestration.getThreadProjection" }.count, projectionsBefore)

        let secondRead = await backend.latestTranscript(threadID: threadID)
        XCTAssertEqual(secondRead?.exchanges.first?.id, "item-2")
        XCTAssertEqual(secondRead?.exchanges.first?.ask, "Second message")
        XCTAssertEqual(recorded.tags.filter { $0 == "orchestration.getThreadProjection" }.count, projectionsBefore + 1)

        let projectionsBeforeFollowUp = recorded.tags.filter { $0 == "orchestration.getThreadProjection" }.count
        let modeSetsBefore = recorded.commandTypes.filter { $0 == "thread.runtime-mode.set" }.count
        let followUpPrompt = AgentPrompt(title: "Hello", text: "Follow up", model: .frontier, runtimeMode: .fullAccess, projectID: "proj-1")
        for try await event in backend.followUp(threadID: threadID, followUpPrompt) {
            if case .started = event { break }
        }
        XCTAssertEqual(recorded.tags.filter { $0 == "orchestration.getThreadProjection" }.count, projectionsBeforeFollowUp)
        XCTAssertEqual(recorded.commandTypes.filter { $0 == "thread.runtime-mode.set" }.count, modeSetsBefore)
        await backend.disconnect()
    }
}
