import Foundation
import ShadesCore
@testable import ShadesT3
import TestSupport

enum T3StandIn {
    static let serverSession = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    static let macSession = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","diagnostics:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    static func local(
        serverVersion: String = "1",
        environmentID: String = "e",
        session: String = serverSession,
        fallback: @escaping (LocalT3.Asked) -> (Int, [String: String], String) = { _ in (204, [:], "") }
    ) async throws -> LocalT3 {
        try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment":
                return (200, [:], #"{"environmentId":"\#(environmentID)","serverVersion":"\#(serverVersion)","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session":
                return (200, [:], session)
            case "/ws":
                return (200, [:], "")
            default:
                return fallback(asked)
            }
        }
    }

    static func serverBackend(
        for local: LocalT3,
        environmentID: String = "e",
        sendsScreen: Bool = false,
        probeTimeout: TimeInterval? = nil,
        serverWaits: ServerWaits? = nil
    ) -> T3Backend {
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let server = Server(address: URL(string: local.origin)!, environmentID: environmentID, signInHost: "box", sendsScreen: sendsScreen)
        var machine = T3Machine.server(server, ssh: URL(fileURLWithPath: "/usr/bin/false"), takesPlainHTTPToThisMac: true)
        if let probeTimeout { machine.probeTimeout = probeTimeout }
        if let serverWaits { machine.serverWaits = serverWaits }
        return T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
    }

    static func macBackend(for local: LocalT3, prefix: String) throws -> (backend: T3Backend, home: URL) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        let userdata = home.appendingPathComponent("userdata")
        try FileManager.default.createDirectory(at: userdata, withIntermediateDirectories: true)
        try Data(#"{"origin":"\#(local.origin)"}"#.utf8).write(to: userdata.appendingPathComponent("server-runtime.json"))
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let backend = T3Backend(home: home, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
        return (backend, home)
    }
}
