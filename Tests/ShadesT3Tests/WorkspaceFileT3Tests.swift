import Foundation
import ShadesCore
@testable import ShadesT3
import XCTest

final class WorkspaceFileT3Tests: XCTestCase {
    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private func makeBackend(
        yours: LocalT3
    ) -> T3Backend {
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let server = Server(address: URL(string: yours.origin)!, environmentID: "e", signInHost: "box", sendsScreen: false)
        return T3Backend(
            machine: .server(server, ssh: URL(fileURLWithPath: "/usr/bin/false"), takesPlainHTTPToThisMac: true),
            credentials: store,
            label: "Shades test",
            sessionTTL: "30d",
            renewBefore: 3600,
            revokesSignInsItDidntMake: false,
            openLink: { _ in }
        )
    }

    private func baseServer(
        onAsset: @escaping (LocalT3.Asked) -> (Int, [String: String], String) = { _ in (404, [:], "") }
    ) async throws -> LocalT3 {
        try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment":
                return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session":
                return (200, [:], Self.session)
            case "/ws":
                return (200, [:], "")
            default:
                return onAsset(asked)
            }
        }
    }

    func testFetchesPDFViaWorkspaceFileAssetNeverMediaFile() async throws {
        let pdfBytes = "%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n"
        let yours = try await baseServer { asked in
            if asked.path == "/api/assets/pdf-1" {
                return (200, ["Content-Type": "application/pdf"], pdfBytes)
            }
            return (404, [:], "")
        }
        let lock = NSLock()
        var sawRPCs: [String] = []
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String
            else { return nil }
            lock.withLock { sawRPCs.append(frame) }
            if frame.contains("assets.createUrl") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/pdf-1"}}}"#
            }
            return nil
        }
        defer { yours.stop() }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let file = await backend.workspaceFile(threadID: "t-1", path: "outputs/report.pdf")
        XCTAssertEqual(file?.ref.path, "outputs/report.pdf")
        XCTAssertEqual(file?.ref.kind, .pdf)
        XCTAssertEqual(file?.data, Data(pdfBytes.utf8))

        let rpcs = lock.withLock { sawRPCs }
        XCTAssertTrue(rpcs.contains { $0.contains("workspace-file") && $0.contains("outputs\\/report.pdf") || $0.contains("outputs/report.pdf") })
        XCTAssertFalse(rpcs.contains { $0.contains("media-file") })
    }

    func testRejectsOffOriginPDFAndHTMLDisguisedAsPDF() async throws {
        let elsewhere = try await LocalT3 { _ in (200, ["Content-Type": "application/pdf"], "%PDF-1.4\nsecret") }
        let yours = try await baseServer { asked in
            if asked.path == "/api/assets/fake-pdf" {
                return (200, ["Content-Type": "application/pdf"], "<html><script>alert(1)</script></html>")
            }
            if asked.path == "/api/assets/html-mime" {
                return (200, ["Content-Type": "text/html"], "%PDF-1.4\nbody")
            }
            return (404, [:], "")
        }
        let elsewherePort = elsewhere.port
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String
            else { return nil }
            if frame.contains("off-origin.pdf") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"http://localhost:\#(elsewherePort)/take"}}}"#
            }
            if frame.contains("fake.pdf") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/fake-pdf"}}}"#
            }
            if frame.contains("wrong-mime.pdf") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/html-mime"}}}"#
            }
            return nil
        }
        defer {
            yours.stop()
            elsewhere.stop()
        }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let offOrigin = await backend.workspaceFile(threadID: "t-1", path: "outputs/off-origin.pdf")
        XCTAssertNil(offOrigin)
        XCTAssertTrue(elsewhere.asked.isEmpty)

        let fakePDF = await backend.workspaceFile(threadID: "t-1", path: "outputs/fake.pdf")
        XCTAssertNil(fakePDF)

        let wrongMime = await backend.workspaceFile(threadID: "t-1", path: "outputs/wrong-mime.pdf")
        XCTAssertNil(wrongMime)
    }

    func testFetchesTextFilesViaProjectsReadFileUsingThreadWorktreeAndRejectsTruncatedOrMissing() async throws {
        let yours = try await baseServer()
        let lock = NSLock()
        var readFilePayloads: [[String: Any]] = []
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String,
                  let tag = request["tag"] as? String
            else { return nil }
            if tag == "orchestration.getThreadProjection" {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"thread":{"title":"Work","projectId":"p1","worktreePath":"/worktrees/t-1"},"runs":[],"turnItems":[]}}}"#
            }
            if tag == "projects.readFile", let payload = request["payload"] as? [String: Any] {
                lock.withLock { readFilePayloads.append(payload) }
                let rel = payload["relativePath"] as? String ?? ""
                if rel == "outputs/notes.md" {
                    return ##"{"_tag":"Exit","requestId":"\##(id)","exit":{"_tag":"Success","value":{"relativePath":"outputs/notes.md","contents":"# Summary\nAll good.","byteLength":19,"truncated":false,"exists":true}}}"##
                }
                if rel == "outputs/huge.csv" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativePath":"outputs/huge.csv","contents":"a,b","byteLength":3,"truncated":true,"exists":true}}}"#
                }
                if rel == "outputs/missing.json" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativePath":"outputs/missing.json","contents":"","byteLength":0,"truncated":false,"exists":false}}}"#
                }
            }
            return nil
        }
        defer { yours.stop() }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let md = await backend.workspaceFile(threadID: "t-1", path: "outputs/notes.md")
        XCTAssertEqual(md?.ref.kind, .markdown)
        XCTAssertEqual(md?.data, Data("# Summary\nAll good.".utf8))

        let huge = await backend.workspaceFile(threadID: "t-1", path: "outputs/huge.csv")
        XCTAssertNil(huge)

        let missing = await backend.workspaceFile(threadID: "t-1", path: "outputs/missing.json")
        XCTAssertNil(missing)

        let payloads = lock.withLock { readFilePayloads }
        XCTAssertEqual(payloads.count, 3)
        XCTAssertTrue(payloads.allSatisfy { ($0["cwd"] as? String) == "/worktrees/t-1" })
    }

    func testHostilePathsNeverReachT3Socket() async throws {
        let yours = try await baseServer()
        let lock = NSLock()
        var sawFileRPC = false
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            if frame.contains("readFile") || frame.contains("createUrl") {
                lock.withLock { sawFileRPC = true }
            }
            return nil
        }
        defer { yours.stop() }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        for bad in ["../secret.pdf", "/etc/passwd.txt", ".env", "outputs/tool.command", "outputs/Bundle.app", "outputs/%2e%2e/a.pdf"] {
            let result = await backend.workspaceFile(threadID: "t-1", path: bad)
            XCTAssertNil(result)
        }
        XCTAssertFalse(lock.withLock { sawFileRPC })
    }

    func testFetchesGeneralAttachmentViaAssetURLWithOriginAndSizeChecks() async throws {
        let elsewhere = try await LocalT3 { _ in (200, ["Content-Type": "application/json"], #"{"secret":true}"#) }
        let jsonBody = #"{"theme":"opal","ok":true}"#
        let largeBody = String(repeating: "x", count: 2048)
        let yours = try await baseServer { asked in
            if asked.path == "/api/assets/att-json" {
                return (200, ["Content-Type": "application/json; charset=utf-8"], jsonBody)
            }
            if asked.path == "/api/assets/att-big" {
                return (200, ["Content-Type": "text/plain"], largeBody)
            }
            return (404, [:], "")
        }
        let elsewherePort = elsewhere.port
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String
            else { return nil }
            if frame.contains("att-json") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/att-json"}}}"#
            }
            if frame.contains("att-big") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/att-big"}}}"#
            }
            if frame.contains("att-off") {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"http://localhost:\#(elsewherePort)/take"}}}"#
            }
            return nil
        }
        defer {
            yours.stop()
            elsewhere.stop()
        }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let downloaded = await backend.attachment(threadID: "t-1", id: "att-json", maxBytes: 1024)
        XCTAssertEqual(downloaded?.data, Data(jsonBody.utf8))
        XCTAssertEqual(downloaded?.mimeType, "application/json")

        let oversized = await backend.attachment(threadID: "t-1", id: "att-big", maxBytes: 512)
        XCTAssertNil(oversized)

        let offOrigin = await backend.attachment(threadID: "t-1", id: "att-off", maxBytes: 1024)
        XCTAssertNil(offOrigin)
        XCTAssertTrue(elsewhere.asked.isEmpty)
    }

    func testWorkspaceFileHonorsCancellationWhenHubSnapshotNeverArrives() async throws {
        let yours = try await baseServer()
        let sawProjection = expectation(description: "getThreadProjection answered")
        let sawShell = expectation(description: "subscribeShell started")
        sawShell.assertForOverFulfill = false
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let object = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = object["id"] as? String,
                  let tag = object["tag"] as? String
            else { return nil }
            if tag == "orchestration.getThreadProjection" {
                sawProjection.fulfill()
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"thread":{"title":"Root","projectId":"p1","worktreePath":null},"runs":[],"turnItems":[]}}}"#
            }
            if tag == "orchestration.subscribeShell" {
                sawShell.fulfill()
                return nil
            }
            return nil
        }
        defer { yours.stop() }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let finished = expectation(description: "workspaceFile exits on cancellation")
        let fetchTask = Task {
            _ = await backend.workspaceFile(threadID: "t-root", path: "outputs/notes.md")
            finished.fulfill()
        }
        await fulfillment(of: [sawProjection, sawShell], timeout: 3)
        fetchTask.cancel()
        await fulfillment(of: [finished], timeout: 2)
    }

    func testFetchesImageViaAssetURLRejectingSVGAndSupportsDynamicOtherFallback() async throws {
        let pngBody = "GIF89a-RASTER-IMG"
        let binaryBody = "PK\u{03}\u{04}\u{00}\u{14}"
        let yours = try await baseServer { asked in
            switch asked.path {
            case "/api/assets/img-png":
                return (200, ["Content-Type": "image/png"], pngBody)
            case "/api/assets/img-svg":
                return (200, ["Content-Type": "image/svg+xml"], "<svg></svg>")
            case "/api/assets/doc-bin":
                return (200, ["Content-Type": "application/octet-stream"], binaryBody)
            default:
                return (404, [:], "")
            }
        }
        yours.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String,
                  let tag = request["tag"] as? String
            else { return nil }
            if tag == "orchestration.getThreadProjection" {
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"thread":{"title":"Work","projectId":"p1","worktreePath":"/worktrees/t-1"},"runs":[],"turnItems":[]}}}"#
            }
            if tag == "projects.readFile", let payload = request["payload"] as? [String: Any] {
                let rel = payload["relativePath"] as? String ?? ""
                if rel == "schema/api.proto" {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativePath":"schema/api.proto","contents":"syntax = \"proto3\";","byteLength":18,"truncated":false,"exists":true}}}"#
                }
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":{"_tag":"Fail","error":{"message":"binary"}}}}"#
            }
            if tag == "assets.createUrl" {
                if frame.contains("diagram.png") {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/img-png"}}}"#
                }
                if frame.contains("disguised.png") {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/img-svg"}}}"#
                }
                if frame.contains("report.docx") {
                    return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"relativeUrl":"/api/assets/doc-bin"}}}"#
                }
            }
            return nil
        }
        defer { yours.stop() }
        let backend = makeBackend(yours: yours)
        defer { Task { await backend.disconnect() } }

        let img = await backend.workspaceFile(threadID: "t-1", path: "images/diagram.png")
        XCTAssertEqual(img?.ref.kind, .image)
        XCTAssertEqual(img?.data, Data(pngBody.utf8))

        let svgDisguised = await backend.workspaceFile(threadID: "t-1", path: "images/disguised.png")
        XCTAssertNil(svgDisguised)

        let proto = await backend.workspaceFile(threadID: "t-1", path: "schema/api.proto")
        XCTAssertEqual(proto?.ref.kind, .other)
        XCTAssertEqual(proto?.data, Data(#"syntax = "proto3";"#.utf8))

        let docx = await backend.workspaceFile(threadID: "t-1", path: "outputs/report.docx")
        XCTAssertEqual(docx?.ref.kind, .other)
        XCTAssertEqual(docx?.data, Data(binaryBody.utf8))
    }
}
