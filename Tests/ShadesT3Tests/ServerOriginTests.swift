import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class ServerOriginTests: XCTestCase {
    private static let environment = #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#
    private static let dueSession = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2020-01-01T00:00:00.000Z"}"#

    private func auth(at local: LocalT3) -> T3Auth {
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let server = Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box")
        return T3Auth(machine: .server(server, ssh: URL(fileURLWithPath: "/usr/bin/false"), takesPlainHTTPToThisMac: true), store: store, label: "Shades test", ttl: "30d", renewBefore: 3600)
    }

    func testAnAddressThatOnlyRedirectsToYourServerIsToldNothing() async throws {
        let yours = try await LocalT3 { _ in (200, [:], Self.environment) }
        let other = try await LocalT3 { asked in
            asked.path == "/.well-known/t3/environment" ? (302, ["Location": "http://localhost:\(yours.port)\(asked.path)"], "") : (404, [:], "")
        }
        defer {
            other.stop()
            yours.stop()
        }
        do {
            _ = try await auth(at: other).socketRequest(forceNewSession: false)
            XCTFail("it signed in")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertFalse(other.asked.contains { $0.authorization != nil }, "it never said which environment it is, and was sent the sign-in")
        XCTAssertEqual(yours.asked.count, 0, "nothing followed the redirect")
    }

    func testTheOneTimeCodeNeverFollowsARedirectToAnotherHost() async throws {
        let elsewhere = try await LocalT3 { _ in (404, [:], "") }
        let yours = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": (200, [:], Self.environment)
            case "/api/auth/session": (200, [:], Self.dueSession)
            case "/api/auth/pairing-token": (200, [:], #"{"credential":"ONE-TIME"}"#)
            case "/oauth/token": (307, ["Location": "http://localhost:\(elsewhere.port)/oauth/token"], "")
            default: (404, [:], "")
            }
        }
        defer {
            yours.stop()
            elsewhere.stop()
        }
        _ = try? await auth(at: yours).socketRequest(forceNewSession: false)
        XCTAssertTrue(yours.asked.contains { $0.path == "/oauth/token" && $0.body.contains("ONE-TIME") }, "the renewal was tried")
        XCTAssertEqual(elsewhere.asked.count, 0, "the one-time code left the server it was made for")
    }
}
