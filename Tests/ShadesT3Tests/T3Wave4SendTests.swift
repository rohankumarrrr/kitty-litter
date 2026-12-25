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

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","diagnostics:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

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

    func testDeliverFollowUpAndForwardSteerByDefaultAndFallBackToQueueOnRejection() async throws {
        struct CapturedDispatch: Sendable {
            let commandID: String
            let messageID: String
            let deliveryIntent: String?
            let effortOptionID: String?
            let createdBy: String?
        }

        final class DispatchLog: @unchecked Sendable {
            private let lock = NSLock()
            private var _items: [CapturedDispatch] = []
            private var _subID: String?
            var rejectEffortOnce = false
            var rejectSteer = false
            var isStopping = false

            var items: [CapturedDispatch] { lock.withLock { _items } }
            var subID: String? {
                get { lock.withLock { _subID } }
                set { lock.withLock { _subID = newValue } }
            }

            func record(_ item: CapturedDispatch) -> String? {
                lock.withLock {
                    _items.append(item)
                    if rejectEffortOnce, item.effortOptionID == "thought_level" {
                        rejectEffortOnce = false
                        return #"Unsupported model option "thought_level". Supported options: thinking_level"#
                    }
                    if rejectSteer, item.deliveryIntent == "steer" {
                        return "Target run run-1 is starting and cannot be steered."
                    }
                    return nil
                }
            }

            func reset(rejectEffortOnce: Bool = false, rejectSteer: Bool = false) {
                lock.withLock {
                    _items.removeAll()
                    self.rejectEffortOnce = rejectEffortOnce
                    self.rejectSteer = rejectSteer
                }
            }
        }

        let dispatches = DispatchLog()
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.13","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { [weak local] frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String,
                  let tag = request["tag"] as? String
            else { return nil }
            let payload = request["payload"] as? [String: Any]
            switch tag {
            case "orchestration.subscribeThread":
                dispatches.subID = id
                return nil
            case "orchestration.getThreadProjection":
                let threadID = payload?["threadId"] as? String ?? "t-1"
                return """
                    {"_tag":"Exit","requestId":"\(id)","exit":{"_tag":"Success","value":{"thread":{"id":"\(threadID)","projectId":"proj-1","title":"Hello","runtimeMode":"full-access","createdAt":"2026-12-06T10:00:00.000Z","updatedAt":"2026-12-06T10:00:00.000Z"},"runs":[{"id":"run-1","userMessageId":"m-1","status":"completed","startedAt":"2026-12-06T10:00:00.000Z"}],"turnItems":[]}}}
                    """
            case "orchestration.dispatchCommand":
                let type = payload?["type"] as? String
                if type == "message.dispatch" {
                    let selection = payload?["modelSelection"] as? [String: Any]
                    let options = selection?["options"] as? [[String: Any]]
                    let item = CapturedDispatch(
                        commandID: payload?["commandId"] as? String ?? "",
                        messageID: payload?["messageId"] as? String ?? "",
                        deliveryIntent: payload?["deliveryIntent"] as? String,
                        effortOptionID: options?.first?["id"] as? String,
                        createdBy: payload?["createdBy"] as? String
                    )
                    if dispatches.isStopping {
                        _ = dispatches.record(item)
                        return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Interrupt","fiberId":1}]}}"#
                    }
                    if let rejection = dispatches.record(item) {
                        let escaped = String(decoding: (try? JSONEncoder().encode(rejection)) ?? Data("\"\"".utf8), as: UTF8.self)
                        return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":\#(escaped)}}]}}"#
                    }
                    if let subID = dispatches.subID {
                        let chunk = """
                            {"_tag":"Chunk","requestId":"\(subID)","values":[{"kind":"event","sequence":2,"event":{"type":"run.updated","payload":{"id":"run-2","userMessageId":"\(item.messageID)","status":"completed"}}}]}
                            """
                        DispatchQueue.global().async {
                            local?.push(chunk)
                        }
                    }
                }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":3}}}"#
            default:
                return nil
            }
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shades-t3-steer-\(UUID().uuidString)")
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

        dispatches.reset(rejectSteer: false)
        try await backend.deliver(threadID: "t-1", text: "Worker finished.")
        XCTAssertEqual(dispatches.items.count, 1)
        if dispatches.items.count == 1 {
            XCTAssertEqual(dispatches.items[0].deliveryIntent, "steer")
            XCTAssertEqual(dispatches.items[0].createdBy, "agent")
        }

        dispatches.reset(rejectSteer: true)
        try await backend.deliver(threadID: "t-1", text: "Worker finished while parent starting.")
        XCTAssertEqual(dispatches.items.count, 2)
        if dispatches.items.count == 2 {
            XCTAssertEqual(dispatches.items[0].deliveryIntent, "steer")
            XCTAssertNil(dispatches.items[1].deliveryIntent)
            XCTAssertEqual(dispatches.items[0].messageID, dispatches.items[1].messageID)
            XCTAssertNotEqual(dispatches.items[0].commandID, dispatches.items[1].commandID)
        }

        dispatches.reset(rejectSteer: false)
        for _ in 1...2 { try await backend.sendOnce("answer-1", threadID: "t-1", text: "Yes.", behavior: .steer) }
        XCTAssertEqual(dispatches.items.map(\.commandID), ["answer-1", "answer-1"], "sent again, it's the same command")
        XCTAssertEqual(Set(dispatches.items.map(\.messageID)).count, 1)
        XCTAssertEqual(dispatches.items.map(\.deliveryIntent), ["steer", "steer"])
        XCTAssertEqual(dispatches.items.map(\.createdBy), ["user", "user"])

        dispatches.reset(rejectSteer: true)
        for _ in 1...2 { try await backend.sendOnce("answer-2", threadID: "t-1", text: "Yes.", behavior: .steer) }
        XCTAssertEqual(dispatches.items.map(\.commandID), ["answer-2", "answer-2:queued", "answer-2", "answer-2:queued"], "each has one ID of its own")
        XCTAssertEqual(dispatches.items.map(\.deliveryIntent), ["steer", nil, "steer", nil])

        dispatches.reset(rejectSteer: false)
        dispatches.isStopping = true
        do {
            try await backend.sendOnce("answer-4", threadID: "t-1", text: "Yes.", behavior: .steer)
            XCTFail("T3 stopped partway through")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost, "stopping partway isn't a no")
        }
        XCTAssertEqual(dispatches.items.map(\.commandID), ["answer-4"], "T3 may have it, so it never goes again as another command")
        dispatches.isStopping = false

        dispatches.reset(rejectSteer: false)
        try await backend.sendOnce("answer-3", threadID: "t-1", text: "Yes.", behavior: .queue)
        XCTAssertEqual(dispatches.items.map(\.deliveryIntent), [nil])

        dispatches.reset(rejectEffortOnce: true, rejectSteer: true)
        let agPrompt = AgentPrompt(
            title: "Quick",
            text: "Another question",
            model: ModelChoice(provider: "antigravity", model: "gemini-4-neon", effort: "high"),
            runtimeMode: .fullAccess,
            projectID: "proj-1"
        )
        for try await _ in backend.followUp(threadID: "t-1", agPrompt) {}
        XCTAssertEqual(dispatches.items.count, 3, "\(dispatches.items)")
        if dispatches.items.count == 3 {
            XCTAssertEqual(dispatches.items[0].deliveryIntent, "steer")
            XCTAssertEqual(dispatches.items[0].effortOptionID, "thought_level")
            XCTAssertEqual(dispatches.items[1].deliveryIntent, "steer")
            XCTAssertEqual(dispatches.items[1].effortOptionID, "thinking_level")
            XCTAssertNil(dispatches.items[2].deliveryIntent)
            XCTAssertEqual(dispatches.items[2].effortOptionID, "thinking_level")
        }

        dispatches.reset(rejectSteer: false)
        for try await event in backend.forward(threadID: "t-1", text: "Queue this", attachments: [], behavior: .queue) {
            if case .started = event { break }
        }
        XCTAssertEqual(dispatches.items.count, 1)
        if dispatches.items.count == 1 {
            XCTAssertNil(dispatches.items[0].deliveryIntent)
        }

        await backend.disconnect()
    }
}
