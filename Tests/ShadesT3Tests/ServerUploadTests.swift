import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class ServerUploadTests: XCTestCase {
    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private struct Seen {
        var yours: [LocalT3.Asked]
        var elsewhere: [LocalT3.Asked]
        var frames: [String]
        var said: String
        var heldUploads = 0
        var launched: Bool { frames.contains { $0.contains("launchThread") } }
    }

    private func uploads(
        screen: ScreenSnapshot = ScreenSnapshot(appName: "App", screenshotJPEG: Data("PICTURE-OF-THE-SCREEN".utf8)),
        waits: ServerWaits = .measured,
        answersTickets: Bool = true,
        whileTheUploadIsHeld: ((_ gaveUp: @escaping @Sendable () -> Bool) async -> Void)? = nil,
        to ticket: (LocalT3, LocalT3) -> String
    ) async throws -> Seen {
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
                guard answersTickets else { return nil }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"attachmentId":"a1","relativeUrl":"\#(url)"}}}"#
            }
            guard frame.contains("launchThread") else { return nil }
            return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"stopped here"}}]}}"#
        }
        let holds = whileTheUploadIsHeld != nil
        yours.holds = { holds && $0.path == url }
        defer {
            yours.stop()
            elsewhere.stop()
        }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let server = Server(address: URL(string: yours.origin)!, environmentID: "e", signInHost: "box", sendsScreen: true)
        var machine = T3Machine.server(server, ssh: URL(fileURLWithPath: "/usr/bin/false"), takesPlainHTTPToThisMac: true)
        machine.serverWaits = waits
        let backend = T3Backend(
            machine: machine,
            credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in }
        )
        let kitten = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", runsOn: .server)
        let prompt = ServerPrompt(for: kitten, words: "hi", screen: screen, correction: false, model: .frontier, frontierMode: .auto, projectID: "p")!
        let ended = Ended()
        let starting = Task { () -> String in
            defer { ended.mark() }
            do { for try await _ in backend.start(prompt) {} } catch { return "\(error)" }
            return "ended"
        }
        var heldUploads = 0
        if let whileTheUploadIsHeld {
            await until { yours.holding > 0 || ended.isMarked }
            heldUploads = yours.holding
            await whileTheUploadIsHeld { ended.isMarked }
            yours.letGo()
        }
        let said = await starting.value
        await backend.disconnect()
        return Seen(yours: yours.asked, elsewhere: elsewhere.asked, frames: frames, said: said, heldUploads: heldUploads)
    }

    private final class Ended: @unchecked Sendable {
        private let lock = NSLock()
        private var marked = false
        var isMarked: Bool { lock.withLock { marked } }
        func mark() { lock.withLock { marked = true } }
    }

    private static let quickWaits = ServerWaits(answer: 0.2, slowestUplinkBytesPerSecond: 1_000_000)

    func testAPictureSlowerToSendThanTheServerHasToAnswerStillLaunchesThere() async throws {
        let picture = Data("PICTURE-OF-THE-SCREEN".utf8)
        let waits = ServerWaits(answer: 0.2, slowestUplinkBytesPerSecond: Double(picture.count) / 30)
        var gaveUpWhileSending = true
        let seen = try await uploads(screen: ScreenSnapshot(appName: "App", screenshotJPEG: picture), waits: waits, whileTheUploadIsHeld: { gaveUp in
            gaveUpWhileSending = await until(seconds: waits.answer * 5) { gaveUp() }
        }) { _, _ in "/api/upload/a1" }
        XCTAssertEqual(seen.heldUploads, 1)
        XCTAssertFalse(gaveUpWhileSending, "a picture still on its way after the server's \(waits.answer) seconds to answer was given up on: \(seen.said)")
        XCTAssertTrue(seen.launched)
    }

    func testAPictureWithMoreTimeToSendThanURLSessionWaitsForProgressIsntGivenUpOnWhenProgressStops() async throws {
        let picture = Data("PICTURE-OF-THE-SCREEN".utf8)
        let waits = ServerWaits(answer: 0.2, slowestUplinkBytesPerSecond: Double(picture.count) / 60)
        var gaveUpWhileSending = true
        let seen = try await uploads(screen: ScreenSnapshot(appName: "App", screenshotJPEG: picture), waits: waits, whileTheUploadIsHeld: { gaveUp in
            gaveUpWhileSending = await until(seconds: 16) { gaveUp() }
        }) { _, _ in "/api/upload/a1" }
        XCTAssertFalse(gaveUpWhileSending, "a picture given \(waits.sending(bytes: picture.count)) seconds to send was given up on once its bytes had all gone and the server hadn't answered for 15: \(seen.said)")
        XCTAssertTrue(seen.launched)
    }

    func testAPictureThatTakesTooLongToSendNeverLaunchesThereEvenOnceItArrives() async throws {
        let seen = try await uploads(waits: Self.quickWaits, whileTheUploadIsHeld: { gaveUp in await until { gaveUp() } }) { _, _ in "/api/upload/a1" }
        XCTAssertEqual(seen.heldUploads, 1, "the picture reached the server and was still being taken when the wait ended")
        XCTAssertEqual(seen.said, "\(ServerNotStarted(.tooSlowToSend))")
        XCTAssertFalse(seen.launched, "it started there after the app had given up on it")
    }

    func testAServerThatNeverAnswersForATicketIsOutOfReachAndNothingLaunches() async throws {
        let seen = try await uploads(waits: Self.quickWaits, answersTickets: false) { _, _ in "/api/upload/a1" }
        XCTAssertEqual(seen.said, "\(ServerNotStarted(.noAnswer))")
        XCTAssertFalse(seen.yours.contains { $0.path == "/api/upload/a1" })
        XCTAssertFalse(seen.launched)
    }

    func testALaunchTheServerTurnsDownIsSaidToHaveNotStartedThere() async throws {
        let seen = try await uploads { _, _ in "/api/upload/a1" }
        XCTAssertTrue(seen.launched)
        XCTAssertEqual(seen.said, "\(ServerNotStarted(.refused))")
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
