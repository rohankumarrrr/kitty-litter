import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class ServerSignInTests: XCTestCase {
    private typealias FakeServer = T3AuthTests.FakeServer

    private static let usable = #"{"authenticated":true,"scopes":["orchestration:read","orchestration:operate"],"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"]}"#
    private static let scopes = T3Wire.scopes + [T3Wire.mintsSessions]
    private let host = "box-\(UUID().uuidString.lowercased()).example.ts.net"
    private var folder: URL!
    private var ssh: URL!

    override func setUpWithError() throws {
        FakeServer.sessions = [:]
        FakeServer.issued = nil
        FakeServer.asked = []
        FakeServer.posts = [:]
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("server-sign-in-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ssh = folder.appendingPathComponent("ssh")
        try answerSSH(with: #"printf '{"sessionId":"new-1","token":"t-new","expiresAt":"2030-01-01T00:00:00.000Z"}'"#)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func answerSSH(with body: String) throws {
        let tool = """
        #!/bin/sh
        cd "$(dirname "$0")"
        for word in "$@"; do printf '%s\\n' "$word" >> calls; done
        echo end >> calls
        \(body)
        """
        try Data(tool.utf8).write(to: ssh)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path)
    }

    private var sshCalls: [[String]] {
        let words = ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return words.split(separator: "end").map(Array.init)
    }

    private var asked: [URLRequest] { FakeServer.asked.filter { $0.url?.host == host } }

    private func server(address: String? = nil, environment: String = "e", host signInHost: String = "box") -> Server {
        Server(address: URL(string: address ?? "https://\(host)")!, environmentID: environment, signInHost: signInHost)
    }

    private func auth(_ server: Server, store: T3CredentialStoring = MemoryCredentialStore(), renewBefore: TimeInterval = 0) -> T3Auth {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return T3Auth(machine: .server(server, ssh: ssh), store: store, label: "Shades test", ttl: "30d", renewBefore: renewBefore, http: URLSession(configuration: configuration))
    }

    func testItSignsInOverSSHWithAFixedCommandAndKeepsTheSignInInItsOwnStore() async throws {
        FakeServer.sessions = ["t-new": Self.usable]
        let store = MemoryCredentialStore()
        let request = try await auth(server(), store: store).socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-new")
        XCTAssertEqual(request.url?.absoluteString, "wss://\(host)/ws?orchestrationProtocol=2")
        XCTAssertEqual(store.load(), T3Credential(sessionID: "new-1", token: "t-new"))
        XCTAssertEqual(sshCalls, [[
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T", "--", "box",
            #"PATH="$HOME/.local/bin:$HOME/.t3/bin:$PATH" t3 'auth' 'session' 'issue' '--ttl' '30d' '--label' 'Shades test' '--json' '--scope' 'orchestration:read' '--scope' 'orchestration:operate' '--scope' 'filesystem:read' '--scope' 'access:write'"#,
        ]])
    }

    func testAHostThatCouldBeReadAsAnOptionIsRefusedBeforeSSHRuns() async throws {
        for host in ["-oProxyCommand=touch /tmp/x", "-v", "box -oProxyCommand=x", "a=b", "someone@box", "box;id", "", "box\n-v", "bo x", "$(id)", "bóx"] {
            let machine = T3Machine.server(server(host: host), ssh: ssh)
            do {
                _ = try await machine.run(.issueSession(ttl: "30d", label: "Shades", scopes: Self.scopes))
                XCTFail("\(host) ran")
            } catch {
                XCTAssertEqual(error as? T3Error, .serverSignInHostRefused, host)
            }
        }
        XCTAssertEqual(sshCalls, [], "ssh never ran")
        for host in ["box", "box.example.ts.net", "my_box-2", "10.0.0.2"] {
            XCTAssertNoThrow(try SecureShell.arguments(for: .revokeSession(id: "abc-123"), on: host), host)
        }
    }

    func testNothingThatCouldEndAWordReachesTheRemoteCommand() throws {
        for id in ["x' ; touch /tmp/x ; '", "a\"b", "$(id)", "a`id`", "a\nb", "a;b", "a|b", "a&b", "a\\b", ""] {
            XCTAssertThrowsError(try SecureShell.arguments(for: .revokeSession(id: id), on: "box"), id)
        }
        XCTAssertThrowsError(try SecureShell.arguments(for: .issueSession(ttl: "30d", label: "it's mine", scopes: Self.scopes), on: "box"))
    }

    func testSSHCantHangOnAPromptAndKeepsItsHostChecking() throws {
        let arguments = try SecureShell.arguments(for: .issueSession(ttl: "30d", label: "Shades", scopes: Self.scopes), on: "box")
        XCTAssertEqual(Array(arguments.prefix(5)), ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T"])
        XCTAssertEqual(arguments[5], "--", "nothing after it is an option")
        XCTAssertEqual(arguments[6], "box")
        XCTAssertEqual(arguments.count, 8)
        for weakened in ["StrictHostKeyChecking", "UserKnownHostsFile", "GlobalKnownHostsFile", "ProxyCommand", "CheckHostIP"] {
            XCTAssertFalse(arguments.contains { $0.contains(weakened) }, weakened)
        }
        XCTAssertEqual(SecureShell.tool.path, "/usr/bin/ssh")
    }

    func testSomethingElseAtTheAddressIsToldNothing() async throws {
        FakeServer.sessions = ["t-saved": Self.usable]
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        do {
            _ = try await auth(server(environment: "the-real-box"), store: store).socketRequest(forceNewSession: false)
            XCTFail("it signed in")
        } catch {
            XCTAssertEqual(error as? T3Error, .wrongServer)
        }
        XCTAssertEqual(sshCalls, [])
        XCTAssertEqual(asked.compactMap { $0.value(forHTTPHeaderField: "Authorization") }, [], "no sign-in went to it")
    }

    func testAnAddressThatIsntHTTPSIsNeverAsked() async throws {
        for address in ["http://box.example.ts.net", "http://10.0.0.2:3773", "ftp://box.example.ts.net", "https://someone:secret@box.example.ts.net", "http://localhost:3773", "http://127.0.0.1:3773", "http://[::1]:3773"] {
            XCTAssertEqual(server(address: address).problem, .serverAddressNotSecure, "\(address) can't be saved as your server")
            do {
                _ = try await auth(server(address: address)).socketRequest(forceNewSession: false)
                XCTFail("\(address) was asked")
            } catch {
                XCTAssertEqual(error as? T3Error, .serverAddressNotSecure, address)
            }
        }
        XCTAssertEqual(FakeServer.asked.filter { $0.url?.scheme != "https" || $0.url?.user != nil }, [])
        XCTAssertEqual(sshCalls, [])
    }

    func testALineTheServersShellPrintsFirstDoesntLoseTheSignIn() async throws {
        try answerSSH(with: #"echo "Welcome to the box"; printf '{"sessionId":"new-1","token":"t-new","expiresAt":"2030-01-01T00:00:00.000Z"}\n'; echo "bye""#)
        FakeServer.sessions = ["t-new": Self.usable]
        let store = MemoryCredentialStore()
        let request = try await auth(server(), store: store).socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-new")
        XCTAssertEqual(store.load()?.sessionID, "new-1", "the session it made on the server is the one it keeps")
    }

    func testASignInThatFailedIsntTriedAgainUntilItsAskedFor() async throws {
        try answerSSH(with: "exit 255")
        let auth = auth(server())
        for _ in 1...3 {
            do {
                _ = try await auth.socketRequest(forceNewSession: false)
                XCTFail("it signed in")
            } catch {
                XCTAssertEqual(error as? T3Error, .serverOutOfReachBySSH)
            }
        }
        XCTAssertEqual(sshCalls.count, 1, "three tries to connect ran ssh once")
        await auth.forgetFailedSignIn()
        _ = try? await auth.socketRequest(forceNewSession: false)
        XCTAssertEqual(sshCalls.count, 2)
    }

    func testSSHHeldUpOnACheckInABrowserIsSSHNotGettingIn() async throws {
        try answerSSH(with: "kill -TERM $$")
        do {
            _ = try await auth(server()).socketRequest(forceNewSession: false)
            XCTFail("it signed in")
        } catch {
            XCTAssertEqual(error as? T3Error, .serverOutOfReachBySSH, "the limit on the whole call ends ssh the same way")
        }
    }

    func testTheServersT3TurningTheSignInDownIsToldApartFromSSHFailing() async throws {
        try answerSSH(with: "exit 1")
        do {
            _ = try await auth(server()).socketRequest(forceNewSession: false)
            XCTFail("it signed in")
        } catch {
            XCTAssertEqual(error as? T3Error, .serverSignInFailed)
        }
    }

    private func dueSoon(_ token: String) -> String {
        let soon = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3 * 24 * 60 * 60))
        FakeServer.sessions[token] = Self.usable.replacingOccurrences(of: "}", with: #","expiresAt":"\#(soon)"}"#)
        return soon
    }

    private func token(sessionID: String, kind: String = "session") -> String {
        let claims = Data(#"{"v":1,"kind":"\#(kind)","sid":"\#(sessionID)"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "\(claims).signature"
    }

    func testWithAWeekLeftItRenewsOverHTTPSWithoutSSHAndRevokesTheOldSession() async throws {
        _ = dueSoon("t-saved")
        let renewed = token(sessionID: "renewed-1")
        FakeServer.sessions[renewed] = Self.usable
        FakeServer.posts = [
            "/api/auth/pairing-token": { request, _ in
                request.value(forHTTPHeaderField: "Authorization") == "Bearer t-saved" ? (200, #"{"id":"p","credential":"one time+code","expiresAt":"2030-01-01T00:00:00.000Z"}"#) : (401, "")
            },
            "/oauth/token": { _, body in
                body.contains("subject_token=one%20time%2Bcode&") ? (200, #"{"access_token":"\#(renewed)","issued_token_type":"urn:ietf:params:oauth:token-type:access_token","token_type":"Bearer","expires_in":2592000,"scope":"orchestration:read"}"#) : (400, "")
            },
            "/api/auth/clients/revoke": { _, _ in (200, #"{"revoked":true}"#) },
        ]
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let auth = auth(server(), store: store, renewBefore: 7 * 24 * 60 * 60)
        let request = try await auth.socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(renewed)")
        XCTAssertEqual(sshCalls, [], "ssh never ran")
        XCTAssertEqual(store.load(), T3Credential(sessionID: "renewed-1", token: renewed), "kept under the session T3 named in it")
        let endsAt = await auth.sessionEndsAt
        XCTAssertEqual(try XCTUnwrap(endsAt).timeIntervalSinceNow, 30 * 24 * 60 * 60, accuracy: 60)

        let posts = { self.asked.filter { $0.httpMethod == "POST" } }
        let asked = try XCTUnwrap(posts().first { $0.url?.path == "/api/auth/pairing-token" })
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: Data(FakeServer.body(of: asked).utf8)) as? NSDictionary,
            ["label": "Shades test", "scopes": Self.scopes]
        )
        let exchange = try XCTUnwrap(posts().first { $0.url?.path == "/oauth/token" })
        XCTAssertNil(exchange.value(forHTTPHeaderField: "Authorization"), "the one-time code is the only credential it carries")
        XCTAssertTrue(FakeServer.body(of: exchange).contains("scope=orchestration%3Aread%20orchestration%3Aoperate%20filesystem%3Aread%20access%3Awrite&"))
        await until { posts().contains { $0.url?.path == "/api/auth/clients/revoke" } }
        let revoke = try XCTUnwrap(posts().first { $0.url?.path == "/api/auth/clients/revoke" })
        XCTAssertEqual(FakeServer.body(of: revoke), #"{"sessionId":"saved"}"#)
        XCTAssertEqual(revoke.value(forHTTPHeaderField: "Authorization"), "Bearer \(renewed)")
        XCTAssertTrue(posts().allSatisfy { $0.url?.scheme == "https" })
    }

    func testWhenTheServerWontRenewOverHTTPSItSignsInOverSSHAgain() async throws {
        _ = dueSoon("t-saved")
        FakeServer.sessions["t-new"] = Self.usable
        FakeServer.posts = ["/api/auth/pairing-token": { _, _ in (403, "") }]
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let request = try await auth(server(), store: store, renewBefore: 7 * 24 * 60 * 60).socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-new")
        XCTAssertEqual(sshCalls.count, 1)
    }

    func testASignInThatCantRenewItselfIsReplacedOverSSH() async throws {
        FakeServer.sessions = ["t-saved": Self.usable.replacingOccurrences(of: #","access:write""#, with: ""), "t-new": Self.usable]
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let request = try await auth(server(), store: store).socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-new")
        XCTAssertEqual(sshCalls.count, 1)
    }

    func testAnAnswerThatIsntASessionTokenIsNeverKept() async throws {
        for notASession in ["no claims here", token(sessionID: "ticket", kind: "websocket")] {
            FakeServer.asked = []
            _ = dueSoon("t-saved")
            FakeServer.sessions["t-new"] = Self.usable
            FakeServer.sessions[notASession] = Self.usable
            FakeServer.posts = [
                "/api/auth/pairing-token": { _, _ in (200, #"{"id":"p","credential":"code","expiresAt":"2030-01-01T00:00:00.000Z"}"#) },
                "/oauth/token": { _, _ in (200, #"{"access_token":"\#(notASession)","expires_in":10}"#) },
            ]
            let store = MemoryCredentialStore()
            store.save(T3Credential(sessionID: "saved", token: "t-saved"))
            let request = try await auth(server(), store: store, renewBefore: 7 * 24 * 60 * 60).socketRequest(forceNewSession: false)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-new", "it fell back to ssh")
            XCTAssertNotEqual(store.load()?.token, notASession)
        }
    }

    func testASignInThatComesDueWhileItsConnectedRenewsItself() async throws {
        let renewed = token(sessionID: "renewed-1")
        let nearlyDue = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3602))
        FakeServer.sessions["t-saved"] = Self.usable.replacingOccurrences(of: "}", with: #","expiresAt":"\#(nearlyDue)"}"#)
        FakeServer.sessions[renewed] = Self.usable
        FakeServer.posts = [
            "/api/auth/pairing-token": { _, _ in (200, #"{"id":"p","credential":"code","expiresAt":"2030-01-01T00:00:00.000Z"}"#) },
            "/oauth/token": { _, _ in (200, #"{"access_token":"\#(renewed)","expires_in":2592000}"#) },
            "/api/auth/clients/revoke": { _, _ in (200, #"{"revoked":true}"#) },
        ]
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let auth = auth(server(), store: store, renewBefore: 3600)
        let first = try await auth.socketRequest(forceNewSession: false)
        XCTAssertEqual(first.value(forHTTPHeaderField: "Authorization"), "Bearer t-saved", "not due yet")
        await until(seconds: 20) { store.load()?.sessionID == "renewed-1" }
        XCTAssertEqual(store.load()?.sessionID, "renewed-1", "it renewed by itself once it came due, with no new connection asking")
        XCTAssertEqual(sshCalls, [])
    }

    func testACopyTryingAFlowOutNeverRevokesASignInItDidntMake() async throws {
        FakeServer.sessions = ["t-saved": Self.usable.replacingOccurrences(of: #","access:write""#, with: ""), "t-new": Self.usable]
        let revokes = { self.asked.filter { $0.url?.path == "/api/auth/clients/revoke" }.map { FakeServer.body(of: $0) } }
        FakeServer.posts = ["/api/auth/clients/revoke": { _, _ in (200, #"{"revoked":true}"#) }]

        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let trial = T3Auth(machine: .server(server(), ssh: ssh), store: store, label: "Shades trial", ttl: "30d", renewBefore: 0, revokesSignInsItDidntMake: false, http: URLSession(configuration: configuration))
        _ = try await trial.socketRequest(forceNewSession: false)
        _ = try await trial.socketRequest(forceNewSession: true)
        await until { revokes().count == 1 }
        XCTAssertEqual(revokes(), [#"{"sessionId":"new-1"}"#], "only the one it made itself, never the one another copy saved")
    }

    func testASignInThatCantBeRenewedIsUsedUntilItEnds() async throws {
        try answerSSH(with: "exit 255")
        let soon = dueSoon("t-saved")
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let auth = auth(server(), store: store, renewBefore: 7 * 24 * 60 * 60)
        let request = try await auth.socketRequest(forceNewSession: false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t-saved")
        XCTAssertEqual(sshCalls.count, 1, "it tried to renew")
        let endsAt = await auth.sessionEndsAt
        XCTAssertEqual(endsAt.map { ISO8601DateFormatter().string(from: $0) }, soon)
        XCTAssertEqual(store.load()?.sessionID, "saved")
    }
}
