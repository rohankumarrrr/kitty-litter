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

    func testRestoringModeNeverOverwritesAModeThePersonPickedAndAntigravityOnlyAcceptsFullAccess() async throws {
        let (personPicked, personPickedSent) = try await standIn(provider: "claudeAgent", runtimeMode: "auto-accept-edits")
        let keptChoice = try await personPicked.setMode(.auto, of: "held", from: .fullAccess)
        XCTAssertTrue(keptChoice)
        let keptWhenHolding = try await personPicked.setMode(.approvalRequired, of: "held", from: .auto)
        XCTAssertTrue(keptWhenHolding)
        XCTAssertEqual(personPickedSent.dispatched, [])

        let (backOnClaude, backOnClaudeSent) = try await standIn(provider: "claudeAgent", runtimeMode: "full-access")
        let restoredOnClaude = try await backOnClaude.setMode(.auto, of: "held", from: .fullAccess)
        XCTAssertTrue(restoredOnClaude)
        XCTAssertEqual(backOnClaudeSent.dispatched, ["auto"])

        let (stuckGemini, stuckGeminiSent) = try await standIn(provider: "antigravity", runtimeMode: "auto")
        let upgraded = try await stuckGemini.setMode(.fullAccess, of: "held", from: .auto)
        XCTAssertTrue(upgraded)
        XCTAssertEqual(stuckGeminiSent.dispatched, ["full-access"])

        let (fullGemini, fullGeminiSent) = try await standIn(provider: "antigravity", runtimeMode: "full-access")
        let refusedAutoOnGemini = try await fullGemini.setMode(.auto, of: "held", from: .fullAccess)
        XCTAssertFalse(refusedAutoOnGemini)
        XCTAssertEqual(fullGeminiSent.dispatched, [])

        let (heldGemini, heldGeminiSent) = try await standIn(provider: "antigravity", runtimeMode: "approval-required")
        let refusedAutoFromApproval = try await heldGemini.setMode(.auto, of: "held", from: .approvalRequired)
        XCTAssertFalse(refusedAutoFromApproval)
        let upgradedFromApproval = try await heldGemini.setMode(.fullAccess, of: "held", from: .approvalRequired)
        XCTAssertTrue(upgradedFromApproval)
        XCTAssertEqual(heldGeminiSent.dispatched, ["full-access"])

        let (heldGrok, heldGrokSent) = try await standIn(provider: "grok", runtimeMode: "approval-required")
        let refusedOnGrok = try await heldGrok.setMode(.auto, of: "held", from: .approvalRequired)
        XCTAssertFalse(refusedOnGrok)
        XCTAssertEqual(heldGrokSent.dispatched, [])

        let (staleClaude, staleClaudeSent) = try await standIn(provider: "claudeAgent", runtimeMode: "approval-required")
        let refusedStaleFullAccess = try await staleClaude.setMode(.fullAccess, of: "held", from: .auto)
        XCTAssertFalse(refusedStaleFullAccess)
        XCTAssertEqual(staleClaudeSent.dispatched, [])
        let unconditionalUpgrade = try await staleClaude.setMode(.fullAccess, of: "held", from: nil)
        XCTAssertTrue(unconditionalUpgrade)
        XCTAssertEqual(staleClaudeSent.dispatched, ["full-access"])
    }

    func testAntigravityUsesThoughtLevelOnNewerServerAndRetriesRejectedOptionID() async throws {
        let sentOptions = Recorded()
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
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Work","runtimeMode":"auto","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-5"}},"runs":[],"turnItems":[]}}]}"#
            }
            if tag == "orchestration.dispatchCommand",
               let payload = request["payload"] as? [String: Any],
               let selection = payload["modelSelection"] as? [String: Any],
               let options = selection["options"] as? [[String: Any]],
               let firstID = options.first?["id"] as? String {
                sentOptions.add(firstID)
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
        let backend = T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })

        let switched = try await backend.switchModel(of: "t", to: .model(.fallback))
        XCTAssertTrue(switched)
        XCTAssertEqual(sentOptions.dispatched, ["thought_level"])

        let retried = Recorded()
        let rejecting = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e2","serverVersion":"0.1.6","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        rejecting.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Work","runtimeMode":"auto","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-5"}},"runs":[],"turnItems":[]}}]}"#
            }
            if tag == "orchestration.dispatchCommand",
               let payload = request["payload"] as? [String: Any],
               let selection = payload["modelSelection"] as? [String: Any],
               let options = selection["options"] as? [[String: Any]],
               let firstID = options.first?["id"] as? String {
                retried.add(firstID)
                if firstID == "thinking_level" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Unsupported option 'thinking_level' (supported options: thought_level)"}}]}}"#
                }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":2}}}"#
            }
            return nil
        }
        addTeardownBlock { rejecting.stop() }
        let store2 = MemoryCredentialStore()
        store2.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine2 = T3Machine.server(
            Server(address: URL(string: rejecting.origin)!, environmentID: "e2", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine2.probeTimeout = 1
        let backend2 = T3Backend(machine: machine2, credentials: store2, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })

        let carried = try await backend2.carryOn(threadID: "t", after: "r1", text: "---\nCarry on.", on: .fallback)
        XCTAssertTrue(carried)
        let switchedAfter = try await backend2.switchModel(of: "t", to: .model(.fallback))
        XCTAssertTrue(switchedAfter)
        XCTAssertEqual(retried.dispatched, ["thinking_level", "thought_level", "thought_level"])
    }

    func testSwitchModelChecksExpectedLastRunWhenAsked() async throws {
        let switched = Recorded()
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
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Work","runtimeMode":"auto","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-5"}},"runs":[{"id":"run-2","userMessageId":"m2","status":"failed","ordinal":2}],"turnItems":[]}}]}"#
            }
            if tag == "orchestration.dispatchCommand",
               let payload = request["payload"] as? [String: Any],
               let selection = payload["modelSelection"] as? [String: Any],
               let model = selection["model"] as? String {
                switched.add(model)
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
        let backend = T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })

        let stale = try await backend.switchModel(of: "t", to: .model(.fallback), whileStillAt: .run("run-1"))
        XCTAssertFalse(stale)
        let matched = try await backend.switchModel(of: "t", to: .model(.fallback), whileStillAt: .run("run-2"))
        XCTAssertTrue(matched)
        XCTAssertEqual(switched.dispatched, [ModelChoice.fallback.model])
    }

    func testServerVersionBeatsStaleHubThreadsAndStartRetriesRejectedOptionID() async throws {
        let sentLaunchOptions = Recorded()
        let upgraded = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.13","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        upgraded.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeShell" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[{"id":"old","projectId":"p","title":"Old","status":"completed","updatedAt":"2026-01-01T00:00:00.000Z","modelSelection":{"instanceId":"antigravity","model":"gemini-4-neon","options":[{"id":"thinking_level","value":"high"}]}}]}}]}"#
            }
            if tag == "orchestration.launchThread",
               let payload = request["payload"] as? [String: Any],
               let threadID = payload["threadId"] as? String,
               let selection = payload["modelSelection"] as? [String: Any],
               let options = selection["options"] as? [[String: Any]],
               let firstID = options.first?["id"] as? String {
                sentLaunchOptions.add(firstID)
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"threadId":"\#(threadID)","sequence":2,"projection":{"thread":{"title":"New"},"runs":[],"turnItems":[]}}}}"#
            }
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{}}}"#
            }
            return nil
        }
        addTeardownBlock { upgraded.stop() }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: upgraded.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine.probeTimeout = 1
        let backend = T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
        _ = await backend.allThreads()
        for try await event in backend.start(AgentPrompt(text: "hi", model: .fallback, runtimeMode: .auto, projectID: "p")) {
            if case .started = event { break }
        }
        XCTAssertEqual(sentLaunchOptions.dispatched, ["thought_level"])

        let devOptions = Recorded()
        let dev = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e2","serverVersion":"dev","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        dev.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.launchThread",
               let payload = request["payload"] as? [String: Any],
               let threadID = payload["threadId"] as? String,
               let selection = payload["modelSelection"] as? [String: Any],
               let options = selection["options"] as? [[String: Any]],
               let firstID = options.first?["id"] as? String {
                devOptions.add(firstID)
                if firstID == "thinking_level" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Unknown option thinking_level; supported options: thought_level."}}]}}"#
                }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"threadId":"\#(threadID)","sequence":2,"projection":{"thread":{"title":"New"},"runs":[],"turnItems":[]}}}}"#
            }
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{}}}"#
            }
            return nil
        }
        addTeardownBlock { dev.stop() }
        let store2 = MemoryCredentialStore()
        store2.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine2 = T3Machine.server(
            Server(address: URL(string: dev.origin)!, environmentID: "e2", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine2.probeTimeout = 1
        let devBackend = T3Backend(machine: machine2, credentials: store2, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
        for try await event in devBackend.start(AgentPrompt(text: "hi", model: .fallback, runtimeMode: .auto, projectID: "p")) {
            if case .started = event { break }
        }
        XCTAssertEqual(devOptions.dispatched, ["thinking_level", "thought_level"])
    }

    func testCarryOnKeepsLearnedCommandIDAcrossRetriesAfterRejection() async throws {
        let commandIDs = Recorded()
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.6","orchestrationProtocolVersion":2}"#)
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
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Work","runtimeMode":"auto","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-5"}},"runs":[],"turnItems":[]}}]}"#
            }
            if tag == "orchestration.dispatchCommand",
               let payload = request["payload"] as? [String: Any],
               let commandID = payload["commandId"] as? String,
               let selection = payload["modelSelection"] as? [String: Any],
               let options = selection["options"] as? [[String: Any]],
               let firstID = options.first?["id"] as? String {
                commandIDs.add(commandID)
                if firstID == "thinking_level" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Unsupported option 'thinking_level' (supported options: thought_level)"}}]}}"#
                }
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
        let backend = T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })

        let first = try await backend.carryOn(threadID: "t", after: "r1", text: "---\nCarry on.", on: .fallback)
        XCTAssertTrue(first)
        let second = try await backend.carryOn(threadID: "t", after: "r1", text: "---\nCarry on.", on: .fallback)
        XCTAssertTrue(second)
        XCTAssertEqual(commandIDs.dispatched, ["shades-carry-on:r1", "shades-carry-on:r1:thought_level", "shades-carry-on:r1:thought_level"])
    }
}
