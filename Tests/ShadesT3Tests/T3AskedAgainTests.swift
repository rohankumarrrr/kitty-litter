import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class T3AskedAgainTests: XCTestCase {
    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: String]
        private var projection: String?
        private var decisions: [String] = []

        init(_ items: [String: String], projection: String? = nil) {
            self.items = items
            self.projection = projection
        }

        func item(_ id: String) -> String? { lock.withLock { items[id] } }
        func fallbackProjection() -> String? { lock.withLock { projection } }
        func show(_ item: String?, as id: String) { lock.withLock { items[id] = item } }
        func take(_ payload: [String: Any]?) { lock.withLock { decisions.append(payload?["decision"] as? String ?? "answers") } }
        var taken: [String] { lock.withLock { decisions } }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    private let asked = T3Wire.approvalItemID(requestID: "req")
    private let ran = "turn-item:provider:claudeAgent:native-item:n1"
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func standIn(_ items: [String: String], shell: String? = nil, projection: String? = nil) async throws -> (T3Backend, Script) {
        let script = Script(items, projection: projection)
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
            guard let asked = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any], let id = asked["id"] else { return nil }
            let payload = asked["payload"] as? [String: Any]
            switch asked["tag"] as? String {
            case "orchestration.getTurnItem":
                guard let item = script.item(payload?["itemId"] as? String ?? "") else { break }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"item":\#(item)}}}"#
            case "orchestration.getThreadProjection":
                guard let projection = script.fallbackProjection() else { break }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":\#(projection)}}"#
            case "orchestration.dispatchCommand":
                script.take(payload)
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":2}}}"#
            case "orchestration.subscribeShell":
                guard let shell else { return nil }
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[\#(shell)]}"#
            default: break
            }
            return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"No such thing"}}]}}"#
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
        return (T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in }), script)
    }

    private func command(_ input: String) -> String { #"{"id":"n","type":"command_execution","status":"running","input":"\#(input)"}"# }
    private let request = #"{"id":"i","type":"runtime_request","status":"waiting","prompt":"Run it","nativeItemRef":{"driver":"claudeAgent","nativeId":"n1"}}"#

    private func approval(_ summary: String) -> ApprovalRequest {
        ApprovalRequest(id: "req", threadID: "t", threadTitle: "Work", kind: .command, summary: summary, createdAt: day)
    }

    func testAnApprovalIsAnsweredOnlyWhileItAsksForWhatItsCardShowed() async throws {
        let (backend, script) = try await standIn([asked: request, ran: command("npm test")])
        try await backend.respond(to: approval("Run: npm test"), with: .accept)
        XCTAssertEqual(script.taken, ["accept"])

        script.show(command("npm publish"), as: ran)
        for decision in [ApprovalDecision.accept, .acceptForSession, .decline] {
            do {
                try await backend.respond(to: approval("Run: npm test"), with: decision)
                XCTFail("it asks for something else now")
            } catch {
                XCTAssertEqual(error as? ApprovalChanged, ApprovalChanged(now: approval("Run: npm publish")), "the card shows what it asks for now")
            }
        }
        XCTAssertEqual(script.taken, ["accept"])
        try await backend.respond(to: approval("Run: npm publish"), with: .decline)
        XCTAssertEqual(script.taken, ["accept", "decline"])
    }

    func testAnApprovalWhoseWordsCantBeReadAgainIsntAnswered() async throws {
        let (backend, script) = try await standIn([:])
        for summary in ["Run: npm test", "Run a command"] {
            do {
                try await backend.respond(to: approval(summary), with: .accept)
                XCTFail("nothing says what it asks for: \(summary)")
            } catch {
                XCTAssertEqual(error as? T3Error, .connectionLost)
            }
        }
        XCTAssertEqual(script.taken, [])
        try await backend.turnDown(approval("Run: npm test"))
        XCTAssertEqual(script.taken, ["decline"], "one the app turns down by itself needs no words")

        let (missingRelated, missingScript) = try await standIn([asked: request])
        do {
            try await missingRelated.respond(to: approval("Run: Run it"), with: .accept)
            XCTFail("the related command item could not be read")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        XCTAssertEqual(missingScript.taken, [])
    }

    func testAnApprovalWithoutNativeDriverRequiresFreshShellProvider() async throws {
        let promptOnly = #"{"id":"i","type":"runtime_request","status":"waiting","prompt":"It needs the network."}"#
        let (unloaded, unloadedScript) = try await standIn([asked: promptOnly], shell: nil)
        do {
            try await unloaded.respond(to: approval("Run: It needs the network."), with: .accept)
            XCTFail("must never fall back to an empty provider when shell is unloaded")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        XCTAssertEqual(unloadedScript.taken, [])

        let codexShell = #"{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[{"id":"t","projectId":"p","title":"Work","status":"waiting","updatedAt":"2026-01-01T00:00:00.000Z","providerInstanceId":"codex","modelSelection":{"instanceId":"codex","model":"gpt-5"},"lineage":{},"latestRunId":"run-1","activeRunId":"run-1","pendingRuntimeRequest":{"id":"req","kind":"command","createdAt":"2026-01-01T00:00:00.000Z","blocking":true}}]}}"#
        let (loaded, loadedScript) = try await standIn([asked: promptOnly], shell: codexShell)
        do {
            try await loaded.respond(to: approval("Run: It needs the network."), with: .accept)
            XCTFail("codex approval must format with Codex says, never Run:")
        } catch {
            XCTAssertEqual(error as? ApprovalChanged, ApprovalChanged(now: approval("Run a command\nCodex says: It needs the network.")))
        }
        XCTAssertEqual(loadedScript.taken, [])
        try await loaded.respond(to: approval("Run a command\nCodex says: It needs the network."), with: .accept)
        XCTAssertEqual(loadedScript.taken, ["accept"])
    }

    func testAQuestionIsAnsweredOnlyWhileItAsksWhatItsCardShowed() async throws {
        func item(_ second: String) -> String {
            #"{"id":"i","type":"user_input","status":"waiting","questions":[{"id":"q","question":"Which colour?","options":[{"label":"Red"},{"label":"\#(second)"}]}]}"#
        }
        let form = AnswerForm(parts: [AnswerForm.Part(key: "q", text: "Which colour?", options: ["Red", "Blue"], values: ["Red", "Blue"], takesOwnWords: true)])
        let question = AgentQuestion(id: "req", threadID: "t", threadTitle: "Work", text: "Which colour?", options: ["Red", "Blue"], form: form)
        let (backend, script) = try await standIn([asked: item("Blue")])
        try await backend.answer(question, with: [["Blue"]])
        XCTAssertEqual(script.taken, ["answers"])

        script.show(item("Green"), as: asked)
        do {
            try await backend.answer(question, with: [["Blue"]])
            XCTFail("Blue isn't there any more")
        } catch {
            XCTAssertTrue(error is QuestionChanged)
        }
        XCTAssertEqual(script.taken, ["answers"])

        let (missingQuestion, missingScript) = try await standIn([:])
        do {
            try await missingQuestion.answer(question, with: [["Blue"]])
            XCTFail("the question item could not be read")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        XCTAssertEqual(missingScript.taken, [])
    }

    func testFallbackProjectionWithWrongThreadIDIsRejectedForApprovals() async throws {
        let wrongProjection = #"{"thread":{"id":"other-thread","title":"Other"},"runs":[],"turnItems":[{"id":"i","type":"runtime_request","status":"waiting","requestId":"req","prompt":"npm test"}]}"#
        let (backend, script) = try await standIn([:], projection: wrongProjection)
        do {
            try await backend.respond(to: approval("Run: npm test"), with: .accept)
            XCTFail("wrong-thread fallback projection must never confirm an approval")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        XCTAssertEqual(script.taken, [])
    }
}
