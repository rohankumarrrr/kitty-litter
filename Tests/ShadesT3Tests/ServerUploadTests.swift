import ShadesCore
@testable import ShadesT3
import XCTest

final class ServerUploadTests: XCTestCase {
    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private func uploads(
        screen: ScreenSnapshot = ScreenSnapshot(appName: "App", screenshotJPEG: Data("PICTURE-OF-THE-SCREEN".utf8)),
        to ticket: (LocalT3, LocalT3) -> String
    ) async throws -> (yours: [LocalT3.Asked], elsewhere: [LocalT3.Asked], frames: [String], said: String) {
        let elsewhere = try await LocalT3 { _ in (204, [:], "") }
        let yours = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": (200, [:], Self.session)
            case "/ws": (200, [:], "")
            default: (204, [:], "")
            }
        }
        let url = ticket(yours, elsewhere)
        var frames: [String] = []
        yours.reply = { frame in
            frames.append(frame)
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any], let id = request["id"] else { return nil }
            if frame.contains("createUploadUrl") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"attachmentId":"a1","relativeUrl":"\#(url)"}}}"#
            }
            guard frame.contains("launchThread") else { return nil }
            return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"stopped here"}}]}}"#
        }
        defer {
            yours.stop()
            elsewhere.stop()
        }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let server = Server(address: URL(string: yours.origin)!, environmentID: "e", signInHost: "box", sendsScreen: true)
        let backend = T3Backend(
            machine: .server(server, ssh: URL(fileURLWithPath: "/usr/bin/false"), takesPlainHTTPToThisMac: true),
            credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in }
        )
        let kitten = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", runsOn: .server)
        let prompt = ServerPrompt(for: kitten, words: "hi", screen: screen, correction: false, model: .frontier, frontierMode: .auto, projectID: "p")!
        var said = "ended"
        do { for try await _ in backend.start(prompt) {} } catch { said = "\(error)" }
        await backend.disconnect()
        return (yours.asked, elsewhere.asked, frames, said)
    }

    func testAPictureGoesUpToTheServerItsTicketCameFrom() async throws {
        let seen = try await uploads { _, _ in "/api/upload/a1" }
        XCTAssertTrue(seen.yours.contains { $0.body.contains("PICTURE-OF-THE-SCREEN") })
        XCTAssertEqual(seen.elsewhere.count, 0)
    }

    func testAFileAndVideoUploadAsFileAttachmentsToTheServer() async throws {
        let screen = ScreenSnapshot(
            droppedNames: ["demo.mp4", "brief.pdf"],
            files: [
                AgentAttachment(name: "demo.mp4", mimeType: "video/mp4", data: Data("VIDEO-BYTES".utf8)),
                AgentAttachment(name: "brief.pdf", mimeType: "application/pdf", data: Data("PDF-BYTES".utf8)),
            ]
        )
        let seen = try await uploads(screen: screen) { _, _ in "/api/upload/a1" }
        XCTAssertTrue(seen.yours.contains { $0.body.contains("VIDEO-BYTES") })
        XCTAssertTrue(seen.yours.contains { $0.body.contains("PDF-BYTES") })
        let launch = try XCTUnwrap(seen.frames.first { $0.contains("launchThread") })
        XCTAssertTrue(launch.contains(#""type":"file""#))
        XCTAssertTrue(launch.contains(#""mimeType":"video\/mp4""#) || launch.contains(#""mimeType":"video/mp4""#))
        XCTAssertTrue(launch.contains(#""mimeType":"application\/pdf""#) || launch.contains(#""mimeType":"application/pdf""#))
    }

    func testATicketThatNamesAnotherHostUploadsNothingThere() async throws {
        let seen = try await uploads { _, elsewhere in "http://localhost:\(elsewhere.port)/take" }
        XCTAssertEqual(seen.elsewhere.count, 0, "the picture of the screen was uploaded to a host that isn't the server in settings")
    }
}
