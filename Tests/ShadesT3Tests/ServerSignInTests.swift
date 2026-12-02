import ShadesCore
@testable import ShadesT3
import XCTest

final class ServerSignInTests: XCTestCase {
    private typealias FakeServer = T3AuthTests.FakeServer

    private static let usable = #"{"authenticated":true,"scopes":["orchestration:read","orchestration:operate"],"permissions":["orchestration:read","orchestration:operate","filesystem:read"]}"#
    private var folder: URL!
    private var ssh: URL!

    override func setUpWithError() throws {
        FakeServer.sessions = [:]
        FakeServer.issued = nil
        FakeServer.asked = []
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

    private func server(address: String = "https://box.example.ts.net", environment: String = "e", host: String = "box") -> Server {
        Server(address: URL(string: address)!, environmentID: environment, signInHost: host)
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
        XCTAssertEqual(request.url?.absoluteString, "wss://box.example.ts.net/ws?orchestrationProtocol=2")
        XCTAssertEqual(store.load(), T3Credential(sessionID: "new-1", token: "t-new"))
        XCTAssertEqual(sshCalls, [[
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T", "--", "box",
            #"PATH="$HOME/.t3/bin:$PATH" t3 'auth' 'session' 'issue' '--ttl' '30d' '--label' 'Shades test' '--json' '--scope' 'orchestration:read' '--scope' 'orchestration:operate' '--scope' 'filesystem:read'"#,
        ]])
    }

    func testAHostThatCouldBeReadAsAnOptionIsRefusedBeforeSSHRuns() async throws {
        for host in ["-oProxyCommand=touch /tmp/x", "-v", "box -oProxyCommand=x", "a=b", "someone@box", "box;id", "", "box\n-v", "bo x", "$(id)", "bóx"] {
            let machine = T3Machine.server(server(host: host), ssh: ssh)
            do {
                _ = try await machine.run(.issueSession(ttl: "30d", label: "Shades"))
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
        XCTAssertThrowsError(try SecureShell.arguments(for: .issueSession(ttl: "30d", label: "it's mine"), on: "box"))
    }

    func testSSHCantHangOnAPromptAndKeepsItsHostChecking() throws {
        let arguments = try SecureShell.arguments(for: .issueSession(ttl: "30d", label: "Shades"), on: "box")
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
        XCTAssertEqual(FakeServer.asked.compactMap { $0.value(forHTTPHeaderField: "Authorization") }, [], "no sign-in went to it")
    }

    func testAnAddressThatIsntHTTPSIsNeverAsked() async throws {
        for address in ["http://box.example.ts.net", "http://10.0.0.2:3773", "ftp://box.example.ts.net", "https://someone:secret@box.example.ts.net"] {
            do {
                _ = try await auth(server(address: address)).socketRequest(forceNewSession: false)
                XCTFail("\(address) was asked")
            } catch {
                XCTAssertEqual(error as? T3Error, .serverAddressNotSecure, address)
            }
        }
        XCTAssertEqual(FakeServer.asked.count, 0)
        XCTAssertEqual(sshCalls, [])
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

    func testASignInThatCantBeRenewedIsUsedUntilItEnds() async throws {
        try answerSSH(with: "exit 255")
        let soon = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3 * 24 * 60 * 60))
        FakeServer.sessions = ["t-saved": Self.usable.replacingOccurrences(of: "}", with: #","expiresAt":"\#(soon)"}"#)]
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
