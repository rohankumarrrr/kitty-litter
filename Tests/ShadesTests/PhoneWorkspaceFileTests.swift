import AppKit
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
}
