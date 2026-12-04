import AppKit
import Darwin
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import WebKit
import XCTest

@MainActor
final class PhoneWorkspaceFileTests: XCTestCase {
    private var log: Log!
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var keys: MemoryPhoneKeys!
    private var controller: AppController!
    private var port: UInt16 = 0
    private let penny = Kitten(name: "Penny", role: "Finance", covers: "reports", folder: "/k/penny")
    private let noon = Date(timeIntervalSince1970: 1_000_000)
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

    override func setUp() async throws {
        log = Log()
        stage = FakeStage(log: log)
        backend = FakeBackend()
        keys = MemoryPhoneKeys()
        var settings = Settings()
        settings.phone = true
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in [self.penny] },
                routerFolder: { "/shades/router" },
                phoneKeys: keys,
                servePhone: { _ in "https://mac.example.ts.net:4797" },
                stopServingPhone: {},
                sendPush: { _ in 201 }
            ),
            stage: stage,
            now: { [unowned self] in self.noon }
        )
        backend.projects[penny.folder] = "project-penny"
        let kittenThread = AgentThread(id: "t-penny", title: "Monthly summary", projectTitle: "Penny", status: .completed, model: "m", updatedAt: noon, projectPath: penny.folder)
        let talkThread = AgentThread(id: "t-talk", title: "Quick look", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: noon, projectPath: "/shades/router")
        let catWorkThread = AgentThread(id: "t-cat-work", title: "Fix: screen thing", projectTitle: nil, status: .completed, model: "m", updatedAt: noon, projectPath: nil)
        backend.listed = [kittenThread, talkThread, catWorkThread]
        backend.said["t-penny"] = [
            Exchange(
                id: "e1",
                asker: .you,
                askedAt: noon,
                ask: "Send files",
                reply: "Saved [report.pdf](outputs/report.pdf), `outputs/notes.md`, `outputs/table.csv`, `outputs/data.json`, and `outputs/plain.txt`.",
                repliedAt: noon
            ),
        ]
        backend.said["t-talk"] = [
            Exchange(id: "e2", asker: .you, askedAt: noon, ask: "What is on screen?", reply: "Saved [capture.pdf](outputs/capture.pdf).", repliedAt: noon),
        ]
        backend.said["t-cat-work"] = [
            Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Fix it", reply: "Saved [capture.pdf](outputs/capture.pdf).", repliedAt: noon),
        ]
        backend.workspaceFiles["t-penny:outputs/report.pdf"] = Data("%PDF-1.4\nreport".utf8)
        backend.workspaceFiles["t-penny:outputs/notes.md"] = Data("# Notes".utf8)
        backend.workspaceFiles["t-penny:outputs/table.csv"] = Data("a,b\n1,2\n".utf8)
        backend.workspaceFiles["t-penny:outputs/data.json"] = Data("{\"ok\":true}".utf8)
        backend.workspaceFiles["t-penny:outputs/plain.txt"] = Data("plain text".utf8)
        backend.workspaceFiles["t-penny:outputs/unmentioned.pdf"] = Data("%PDF-1.4\nhidden".utf8)
        backend.workspaceFiles["t-talk:outputs/capture.pdf"] = Data("%PDF-1.4\nscreen".utf8)
        backend.workspaceFiles["t-cat-work:outputs/capture.pdf"] = Data("%PDF-1.4\nscreen".utf8)

        controller.catsWork["t-cat-work"] = noon
        controller.onPhone["t-cat-work"] = noon
        controller.latestThreads = [kittenThread, talkThread, catWorkThread]
        controller.phoneGrace = 2
        controller.startPhone()
        await controller.phoneTask?.value
        await until { stage.pairings.last??.code != nil }
        port = try XCTUnwrap(controller.phoneListening)
    }

    override func tearDown() async throws {
        controller.stopPhone()
    }

    private var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    private func send(_ method: String, _ path: String, json: String? = nil, key: String? = nil, headers: [String: String] = [:]) async throws -> (response: HTTPURLResponse, body: Data) {
        var request = URLRequest(url: URL(string: path, relativeTo: base)!)
        request.httpMethod = method
        if let json {
            request.httpBody = Data(json.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (body, response) = try await session.data(for: request)
        return (response as! HTTPURLResponse, body)
    }

    private func pair() async throws -> String {
        let code = try XCTUnwrap(stage.pairings.last??.code)
        let (paired, body) = try await send("POST", "/pair", json: #"{"code":"\#(code)"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(paired.statusCode, 200)
        return try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
    }

    private func pairAndHold() async throws -> (key: String, stream: Task<Void, Never>) {
        let key = try await pair()
        var eventsReq = URLRequest(url: URL(string: "/events?key=home", relativeTo: base)!)
        eventsReq.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, eventsResp) = try await session.bytes(for: eventsReq)
        XCTAssertEqual((eventsResp as? HTTPURLResponse)?.statusCode, 200)
        var iterator = bytes.lines.makeAsyncIterator()
        while let line = try await iterator.next() {
            if line.hasPrefix("data: ") { break }
        }
        // Outside the repo: URLSession keeps a stream's connection open only while its bytes iterator is held.
        let stream = Task { [iterator] in
            var iterator = iterator
            while (try? await iterator.next()) != nil {}
            _ = iterator
        }
        await until { controller.channels.messages(in: "t-penny").count == 2 && controller.channels.messages(in: "t-cat-work").count == 2 }
        return (key, stream)
    }

    func testServesAllowlistedFilesWithSandboxAttachmentHeadersAndEnforcesAllGuardrails() async throws {
        let (key, stream) = try await pairAndHold()
        defer { stream.cancel() }

        let (unauth, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"outputs/report.pdf"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(unauth.statusCode, 401)

        let (wrongMethod, _) = try await send("GET", "/workspace-file", key: key)
        XCTAssertEqual(wrongMethod.statusCode, 405)

        let (noHeader, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"outputs/report.pdf"}"#, key: key)
        XCTAssertEqual(noHeader.statusCode, 400)

        for bad in ["../secret.pdf", "/etc/passwd.txt", ".env", "outputs/evil.html", "outputs/vector.svg", "outputs/%2e%2e/a.pdf"] {
            let (resp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"\#(bad)"}"#, key: key, headers: ["X-Shades": "1"])
            XCTAssertEqual(resp.statusCode, 400, "must reject \(bad)")
        }

        let (talkResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-talk","path":"outputs/capture.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(talkResp.statusCode, 403)

        let (catWorkResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-cat-work","path":"outputs/capture.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(catWorkResp.statusCode, 403)

        let (unmentionedResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"outputs/unmentioned.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(unmentionedResp.statusCode, 404)

        let expected: [(path: String, mime: String, name: String, body: Data)] = [
            ("outputs/report.pdf", "application/pdf", "report.pdf", Data("%PDF-1.4\nreport".utf8)),
            ("outputs/notes.md", "text/markdown; charset=utf-8", "notes.md", Data("# Notes".utf8)),
            ("outputs/table.csv", "text/csv; charset=utf-8", "table.csv", Data("a,b\n1,2\n".utf8)),
            ("outputs/data.json", "application/json; charset=utf-8", "data.json", Data("{\"ok\":true}".utf8)),
            ("outputs/plain.txt", "text/plain; charset=utf-8", "plain.txt", Data("plain text".utf8)),
        ]
        for item in expected {
            let (resp, body) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"\#(item.path)"}"#, key: key, headers: ["X-Shades": "1"])
            XCTAssertEqual(resp.statusCode, 200, item.path)
            XCTAssertEqual(body, item.body, item.path)
            XCTAssertEqual(resp.value(forHTTPHeaderField: "Content-Type"), item.mime, item.path)
            XCTAssertEqual(resp.value(forHTTPHeaderField: "Content-Disposition"), "attachment; filename=\"\(item.name)\"", item.path)
            XCTAssertEqual(resp.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff", item.path)
            XCTAssertEqual(resp.value(forHTTPHeaderField: "Content-Security-Policy"), "default-src 'none'; sandbox", item.path)
        }

        let book = controller.channels.open(threads: controller.latestThreads)
        let catWorkPlace = PhonePlace(PhonePlace.key(.thread("t-cat-work", in: .channel(.shades))), in: book)
        let catWorkView = PhoneView(catWorkPlace, in: book, now: noon)
        XCTAssertTrue(catWorkView.rows.allSatisfy { $0.workspaceFiles == nil })

        let pennyPlace = PhonePlace(PhonePlace.key(.thread("t-penny", in: .channel(.of(penny)))), in: book)
        let pennyView = PhoneView(pennyPlace, in: book, now: noon)
        let replyRow = try XCTUnwrap(pennyView.rows.first { $0.id == "e1:reply" })
        XCTAssertEqual(replyRow.workspaceFiles?.map(\.path), expected.map(\.path))
    }

    func testPhonePageRendersSentFileCardAndSharesFetchedFileOnTap() async throws {
        let key = try await pair()
        let threadKey = PhonePlace.key(.thread("t-penny", in: .channel(.of(penny))))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: """
                localStorage.setItem('shades.key', '\(key)');
                window.__shared = null;
                navigator.canShare = (arg) => Boolean(arg && arg.files && arg.files.length);
                navigator.share = async (arg) => {
                  const f = arg.files[0];
                  window.__shared = { name: f.name, type: f.type, size: f.size, text: await f.text() };
                };
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let size = NSSize(width: 390, height: 844)
        let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        let panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.sharingType = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = web
        // Outside the repo: WKWebView lays out and runs timers only while its window is ordered in, and calls an occluded page hidden.
        panel.orderFrontRegardless()
        let seeEvenOffScreen = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: seeEvenOffScreen) { web.perform(seeEvenOffScreen, with: false) }
        defer {
            web.stopLoading()
            panel.close()
        }

        let url = URL(string: "/?key=\(threadKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? threadKey)", relativeTo: base)!
        web.load(URLRequest(url: url))

        let rendered = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("document.querySelectorAll('.sent-file').length")) as? Int) == 5
        }
        XCTAssertTrue(rendered)

        let firstName = try await web.evaluateJavaScript("document.querySelector('.sent-file-name').textContent") as? String
        XCTAssertEqual(firstName, "report.pdf")

        _ = try await web.evaluateJavaScript("document.querySelector('.sent-file-open').click()")
        let shared = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("window.__shared && window.__shared.name")) as? String) == "report.pdf"
        }
        XCTAssertTrue(shared)

        let sharedType = try await web.evaluateJavaScript("window.__shared.type") as? String
        let sharedText = try await web.evaluateJavaScript("window.__shared.text") as? String
        XCTAssertEqual(sharedType, "application/pdf")
        XCTAssertEqual(sharedText, "%PDF-1.4\nreport")
    }

    func testPhoneDownloadPreservesAllowedExtensionOnLongFilename() async throws {
        let longName = String(repeating: "b", count: 175) + ".html.txt"
        let server = PhoneServer()
        server.respond = { _ in
            .download(status: 200, type: "text/plain; charset=utf-8", body: Data("hello".utf8), filename: longName, kind: .text)
        }
        let port = try await server.start(port: 0)
        defer { server.stop() }

        let url = URL(string: "http://127.0.0.1:\(port)/workspace-file")!
        let (_, response) = try await URLSession.shared.data(from: url)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        let disposition = try XCTUnwrap(http.value(forHTTPHeaderField: "Content-Disposition"))
        XCTAssertTrue(disposition.hasSuffix(".txt\""), "got \(disposition)")
    }

    func testAsyncDownloadSurvivesPastRequestTimeout() async throws {
        let bodySize = 8 * 1024 * 1024
        let payload = Data(repeating: 0x41, count: bodySize)
        let server = PhoneServer(requestTimeout: 0.15, fileTimeout: 10)
        server.respond = { request in
            if request.path == "/workspace-file" {
                return .async {
                    .download(status: 200, type: "application/pdf", body: payload, filename: "big.pdf", kind: .pdf)
                }
            }
            return .status(404)
        }
        let port = try await server.start(port: 0)
        defer { server.stop() }

        let downloadSock = try Self.connectLoopback(port: port, recvBuffer: 4096)
        defer { close(downloadSock) }
        try Self.writeAll("GET /workspace-file HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", to: downloadSock)

        let timerProbeSock = try Self.connectLoopback(port: port, recvBuffer: 4096)
        defer { close(timerProbeSock) }
        try Self.writeAll("GET /incomplete", to: timerProbeSock)

        let probeClosed = await Task.detached { () -> Bool in
            var byte: UInt8 = 0
            return Darwin.recv(timerProbeSock, &byte, 1, 0) == 0
        }.value
        XCTAssertTrue(probeClosed)

        let totalRead = await Task.detached { () -> Int in
            var total = 0
            var chunk = [UInt8](repeating: 0, count: 65_536)
            while true {
                let n = Darwin.recv(downloadSock, &chunk, chunk.count, 0)
                if n <= 0 { break }
                total += n
            }
            return total
        }.value
        XCTAssertGreaterThanOrEqual(totalRead, bodySize)
    }

    private nonisolated static func connectLoopback(port: UInt16, recvBuffer: Int32) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EBADF) }
        var rcv = recvBuffer
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcv, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            close(fd)
            throw POSIXError(.ECONNREFUSED)
        }
        return fd
    }

    private nonisolated static func writeAll(_ text: String, to fd: Int32) throws {
        let bytes = Array(text.utf8)
        var written = 0
        while written < bytes.count {
            let n = bytes.withUnsafeBytes { ptr in
                Darwin.send(fd, ptr.baseAddress!.advanced(by: written), bytes.count - written, 0)
            }
            guard n > 0 else { throw POSIXError(.EPIPE) }
            written += n
        }
    }
}
