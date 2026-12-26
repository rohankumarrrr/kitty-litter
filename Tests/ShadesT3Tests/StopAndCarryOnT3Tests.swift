import Foundation
import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class StopAndCarryOnT3Tests: XCTestCase {
    private final class Recorded: @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [[String: Any]] = []
        var commands: [[String: Any]] { lock.withLock { _commands } }
        func add(_ payload: [String: Any]) { lock.withLock { _commands.append(payload) } }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","diagnostics:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private func standIn(
        rejectContinuation: Bool = false,
        rejectStop: Bool = false
    ) async throws -> (T3Backend, Recorded) {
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
                  let id = request["id"],
                  request["tag"] as? String == "orchestration.dispatchCommand",
                  let payload = request["payload"] as? [String: Any]
            else { return nil }
            recorded.add(payload)
            let type = payload["type"] as? String
            if type == "run.interrupt", rejectStop {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Run already finished."}}]}}"#
            }
            if type == "message.dispatch", rejectContinuation, payload["manualContinuationOfRunId"] != nil {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"This thread can no longer be resumed from that run."}}]}}"#
            }
            return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":2}}}"#
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shades-t3-stop-\(UUID().uuidString)")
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
        return (backend, recorded)
    }

    func testStopRunDispatchesInterruptWithHoldQueueTrueAndReturnsFalseWhenRejected() async throws {
        let (backend, recorded) = try await standIn()
        let taken = try await backend.stopRun(threadID: "t-stop", runID: "run-9")
        XCTAssertTrue(taken)
        XCTAssertEqual(recorded.commands.count, 1)
        let sent = try XCTUnwrap(recorded.commands.first)
        XCTAssertEqual(sent["type"] as? String, "run.interrupt")
        XCTAssertNotNil(sent["commandId"] as? String)
        XCTAssertEqual(sent["threadId"] as? String, "t-stop")
        XCTAssertEqual(sent["runId"] as? String, "run-9")
        XCTAssertEqual(sent["holdQueue"] as? Bool, true)

        let (rejecting, rejectedLog) = try await standIn(rejectStop: true)
        let refused = try await rejecting.stopRun(threadID: "t-stop", runID: "run-9")
        XCTAssertFalse(refused)
        XCTAssertEqual(rejectedLog.commands.count, 1)
    }

    func testContinueRunUsesManualContinuationWhenAcceptedAndFallsBackToAgentMessageWithoutModelSelectionOnPlainFailure() async throws {
        let note = Prompts.manualCarryOn()
        let (accepting, acceptedLog) = try await standIn(rejectContinuation: false)
        let resumed = try await accepting.continueRun(threadID: "t-1", after: "run-interrupted", text: note)
        XCTAssertTrue(resumed)
        XCTAssertEqual(acceptedLog.commands.count, 1)
        let first = try XCTUnwrap(acceptedLog.commands.first)
        XCTAssertEqual(first["type"] as? String, "message.dispatch")
        XCTAssertEqual(first["threadId"] as? String, "t-1")
        XCTAssertEqual(first["manualContinuationOfRunId"] as? String, "run-interrupted")
        XCTAssertEqual(first["createdBy"] as? String, "agent")
        XCTAssertNil(first["modelSelection"])
        XCTAssertEqual(first["text"] as? String, note)

        let (plainFailure, fallbackLog) = try await standIn(rejectContinuation: true)
        let carried = try await plainFailure.continueRun(threadID: "t-2", after: "run-failed", text: note)
        XCTAssertTrue(carried)
        XCTAssertEqual(fallbackLog.commands.count, 2)
        let attempt1 = fallbackLog.commands[0]
        let attempt2 = fallbackLog.commands[1]
        XCTAssertEqual(attempt1["manualContinuationOfRunId"] as? String, "run-failed")
        XCTAssertNil(attempt2["manualContinuationOfRunId"])
        XCTAssertNotEqual(attempt1["commandId"] as? String, attempt2["commandId"] as? String)
        XCTAssertEqual(attempt2["createdBy"] as? String, "agent")
        XCTAssertNil(attempt2["modelSelection"])
        XCTAssertEqual(attempt2["text"] as? String, note)
    }
}
