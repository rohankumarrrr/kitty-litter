import ShadesCore
@testable import ShadesT3
import XCTest

final class T3ModeTests: XCTestCase {
    private final class Recorded: @unchecked Sendable {
        private let lock = NSLock()
        private var modes: [String] = []
        var dispatched: [String] { lock.withLock { modes } }
        func add(_ mode: String) { lock.withLock { modes.append(mode) } }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private func standIn(provider: String, runtimeMode: String) async throws -> (T3Backend, Recorded) {
        let recorded = Recorded()
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Work","runtimeMode":"\#(runtimeMode)","modelSelection":{"instanceId":"\#(provider)","model":"m"}},"runs":[],"turnItems":[]}}]}"#
            }
            if tag == "orchestration.dispatchCommand",
               let payload = request["payload"] as? [String: Any],
               let mode = payload["runtimeMode"] as? String {
                recorded.add(mode)
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":2}}}"#
            }
            return nil
        }
        addTeardownBlock { local.stop() }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine.probeTimeout = 1
        return (T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in }), recorded)
    }

    func testGivingAutoBackNeverOverwritesAModeThePersonPicked() async throws {
        let (fullAccess, fullAccessSent) = try await standIn(provider: "antigravity", runtimeMode: "full-access")
        let keptFullAccess = try await fullAccess.setMode(.auto, of: "held", from: .approvalRequired)
        XCTAssertTrue(keptFullAccess)
        let keptWhenHolding = try await fullAccess.setMode(.approvalRequired, of: "held", from: .auto)
        XCTAssertTrue(keptWhenHolding)
        XCTAssertEqual(fullAccessSent.dispatched, [])

        let (heldGemini, heldGeminiSent) = try await standIn(provider: "antigravity", runtimeMode: "approval-required")
        let restored = try await heldGemini.setMode(.auto, of: "held", from: .approvalRequired)
        XCTAssertTrue(restored)
        XCTAssertEqual(heldGeminiSent.dispatched, ["auto"])

        let (heldGrok, heldGrokSent) = try await standIn(provider: "grok", runtimeMode: "approval-required")
        let refusedOnGrok = try await heldGrok.setMode(.auto, of: "held", from: .approvalRequired)
        XCTAssertFalse(refusedOnGrok)
        XCTAssertEqual(heldGrokSent.dispatched, [])
    }
}
