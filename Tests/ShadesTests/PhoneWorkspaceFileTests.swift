import AppKit
import Darwin
import PDFKit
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
                reply: "Saved [report.pdf](outputs/report.pdf), `outputs/notes.md`, `outputs/table.csv`, `outputs/data.json`, `outputs/plain.txt`, and `outputs/page.html`.",
                repliedAt: noon,
                files: [
                    ExchangeFile(name: "tokens.json", attachmentID: "att-tokens", mimeType: "application/json", byteCount: 28),
                    ExchangeFile(name: "logo.png", attachmentID: "att-logo", mimeType: "image/png", byteCount: 1200),
                ]
            ),
        ]
        backend.said["t-talk"] = [
            Exchange(id: "e2", asker: .you, askedAt: noon, ask: "What is on screen?", reply: "Saved [capture.pdf](outputs/capture.pdf).", repliedAt: noon, files: [ExchangeFile(name: "secret.json", attachmentID: "att-talk", mimeType: "application/json")]),
        ]
        backend.said["t-cat-work"] = [
            Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Fix it", reply: "Saved [capture.pdf](outputs/capture.pdf).", repliedAt: noon, files: [ExchangeFile(name: "cat.json", attachmentID: "att-cat", mimeType: "application/json")]),
        ]
        let samplePDF = Demo.samplePDF().flatMap { try? Data(contentsOf: $0) } ?? Data("%PDF-1.4\nreport".utf8)
        backend.workspaceFiles["t-penny:outputs/report.pdf"] = samplePDF
        backend.workspaceFiles["t-penny:outputs/notes.md"] = Data("# Notes\n\n**Hello**".utf8)
        backend.workspaceFiles["t-penny:outputs/table.csv"] = Data("a,b\n1,2\n".utf8)
        backend.workspaceFiles["t-penny:outputs/data.json"] = Data("{\"ok\":true}".utf8)
        backend.workspaceFiles["t-penny:outputs/plain.txt"] = Data("plain text".utf8)
        backend.workspaceFiles["t-penny:outputs/page.html"] = Data("<h1>Hi</h1><script>alert(1)</script>".utf8)
        backend.workspaceFiles["t-penny:outputs/unmentioned.pdf"] = Data("%PDF-1.4\nhidden".utf8)
        backend.workspaceFiles["t-talk:outputs/capture.pdf"] = Data("%PDF-1.4\nscreen".utf8)
        backend.workspaceFiles["t-cat-work:outputs/capture.pdf"] = Data("%PDF-1.4\nscreen".utf8)
        backend.attachments["t-penny:att-tokens"] = DownloadedAttachment(id: "att-tokens", mimeType: "application/json", data: Data(#"{"theme":"opal","v":1}"#.utf8))
        if let pic = Demo.samplePicture() {
            backend.attachments["t-penny:att-logo"] = DownloadedAttachment(id: "att-logo", mimeType: "image/png", data: pic)
            backend.keptPictures["t-penny:att-logo"] = pic
        }
        backend.attachments["t-penny:att-other"] = DownloadedAttachment(id: "att-other", mimeType: "text/plain", data: Data("nope".utf8))
        backend.attachments["t-talk:att-talk"] = DownloadedAttachment(id: "att-talk", mimeType: "application/json", data: Data("screen".utf8))
        backend.attachments["t-cat-work:att-cat"] = DownloadedAttachment(id: "att-cat", mimeType: "application/json", data: Data("cat".utf8))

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

    private func marks(on page: String) throws -> (width: Int, height: Int, red: Int, blue: Int) {
        let data = try XCTUnwrap(Data(base64Encoded: String(page.dropFirst("data:image/jpeg;base64,".count))))
        let picture = try XCTUnwrap(NSBitmapImageRep(data: data))
        var red = 0, blue = 0
        for x in stride(from: 5, to: picture.pixelsWide, by: 10) {
            for y in stride(from: 5, to: picture.pixelsHigh, by: 10) {
                guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.redComponent > 0.8, color.blueComponent < 0.3 { red += 1 }
                if color.blueComponent > 0.8, color.redComponent < 0.3 { blue += 1 }
            }
        }
        return (picture.pixelsWide, picture.pixelsHigh, red, blue)
    }

    func testAPDFsPageShowsWholeHoweverItsTurnedAndWhereverItStarts() throws {
        for start in [CGPoint.zero, CGPoint(x: 30, y: 50)] {
            var sheet = CGRect(origin: start, size: CGSize(width: 200, height: 400))
            let drawn = NSMutableData()
            let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: drawn)), mediaBox: &sheet, nil))
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: sheet.minX, y: sheet.minY, width: 40, height: 40))
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: sheet.maxX - 40, y: sheet.maxY - 40, width: 40, height: 40))
            context.endPDFPage()
            context.closePDF()
            let document = try XCTUnwrap(PDFDocument(data: drawn as Data))
            for turned in [0, 90, 180, 270] {
                document.page(at: 0)?.rotation = turned
                let data = try XCTUnwrap(document.dataRepresentation())
                let page = try XCTUnwrap(PhoneLink.renderPDFPages(data: data, start: 0, maxPages: 1)?.pages.first)
                let seen = try marks(on: page)
                XCTAssertEqual(seen.width > seen.height, turned % 180 != 0, "turned \(turned), the sheet lies the way it's read")
                XCTAssertEqual(seen.red, 64, "turned \(turned) from \(start): the mark in its first corner")
                XCTAssertEqual(seen.blue, 64, "turned \(turned) from \(start): the mark in its last corner")
            }
        }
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

        for bad in ["../secret.pdf", "/etc/passwd.txt", ".env", "outputs/tool.command", "outputs/Bundle.app", "outputs/%2e%2e/a.pdf"] {
            let (resp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"\#(bad)"}"#, key: key, headers: ["X-Shades": "1"])
            XCTAssertEqual(resp.statusCode, 400, "must reject \(bad)")
        }

        let (talkResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-talk","path":"outputs/capture.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(talkResp.statusCode, 403)

        let (catWorkResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-cat-work","path":"outputs/capture.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(catWorkResp.statusCode, 403)

        let (unmentionedResp, _) = try await send("POST", "/workspace-file", json: #"{"thread":"t-penny","path":"outputs/unmentioned.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(unmentionedResp.statusCode, 404)

        let pdfBody = try XCTUnwrap(backend.workspaceFiles["t-penny:outputs/report.pdf"])
        let expected: [(path: String, mime: String, name: String, body: Data)] = [
            ("outputs/report.pdf", "application/pdf", "report.pdf", pdfBody),
            ("outputs/notes.md", "text/markdown; charset=utf-8", "notes.md", Data("# Notes\n\n**Hello**".utf8)),
            ("outputs/table.csv", "text/csv; charset=utf-8", "table.csv", Data("a,b\n1,2\n".utf8)),
            ("outputs/data.json", "application/json; charset=utf-8", "data.json", Data("{\"ok\":true}".utf8)),
            ("outputs/plain.txt", "text/plain; charset=utf-8", "plain.txt", Data("plain text".utf8)),
            ("outputs/page.html", "text/plain; charset=utf-8", "page.html", Data("<h1>Hi</h1><script>alert(1)</script>".utf8)),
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

    func testAttachmentAndFilePreviewEndpointsEnforceOwnershipAndReturnStructuredPayloads() async throws {
        let (key, stream) = try await pairAndHold()
        defer { stream.cancel() }

        for endpoint in ["/attachment", "/file-preview"] {
            let (unauth, _) = try await send("POST", endpoint, json: #"{"thread":"t-penny","id":"att-tokens","source":"attachment"}"#, headers: ["X-Shades": "1"])
            XCTAssertEqual(unauth.statusCode, 401, endpoint)
            let (wrongMethod, _) = try await send("GET", endpoint, key: key)
            XCTAssertEqual(wrongMethod.statusCode, 405, endpoint)
            let (noHeader, _) = try await send("POST", endpoint, json: #"{"thread":"t-penny","id":"att-tokens","source":"attachment"}"#, key: key)
            XCTAssertEqual(noHeader.statusCode, 400, endpoint)
        }

        let (talkAtt, _) = try await send("POST", "/attachment", json: #"{"thread":"t-talk","id":"att-talk"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(talkAtt.statusCode, 403)
        let (catAtt, _) = try await send("POST", "/attachment", json: #"{"thread":"t-cat-work","id":"att-cat"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(catAtt.statusCode, 403)
        let (unlistedAtt, _) = try await send("POST", "/attachment", json: #"{"thread":"t-penny","id":"att-other"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(unlistedAtt.statusCode, 404)
        let (crossThreadAtt, _) = try await send("POST", "/attachment", json: #"{"thread":"t-penny","id":"att-talk"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(crossThreadAtt.statusCode, 404)

        let (attResp, attBody) = try await send("POST", "/attachment", json: #"{"thread":"t-penny","id":"att-tokens"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(attResp.statusCode, 200)
        XCTAssertEqual(attBody, Data(#"{"theme":"opal","v":1}"#.utf8))
        XCTAssertEqual(attResp.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
        XCTAssertEqual(attResp.value(forHTTPHeaderField: "Content-Disposition"), "attachment; filename=\"tokens.json\"")
        XCTAssertEqual(attResp.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        XCTAssertEqual(attResp.value(forHTTPHeaderField: "Content-Security-Policy"), "default-src 'none'; sandbox")

        let (pdfResp, pdfData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/report.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(pdfResp.statusCode, 200)
        let pdfJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pdfData) as? [String: Any])
        XCTAssertEqual(pdfJSON["kind"] as? String, "pdf")
        XCTAssertEqual(pdfJSON["pageCount"] as? Int, 1)
        let pages = try XCTUnwrap(pdfJSON["pages"] as? [String])
        XCTAssertEqual(pages.count, 1)
        XCTAssertTrue(pages[0].hasPrefix("data:image/jpeg;base64,"))

        let (mdResp, mdData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/notes.md"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(mdResp.statusCode, 200)
        let mdJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: mdData) as? [String: Any])
        XCTAssertEqual(mdJSON["kind"] as? String, "markdown")
        XCTAssertNotNil(mdJSON["markup"] as? [Any])
        XCTAssertEqual(mdJSON["text"] as? String, "# Notes\n\n**Hello**")

        let (htmlResp, htmlData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/page.html"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(htmlResp.statusCode, 200)
        let htmlJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: htmlData) as? [String: Any])
        XCTAssertEqual(htmlJSON["kind"] as? String, "code")
        XCTAssertEqual(htmlJSON["text"] as? String, "<h1>Hi</h1><script>alert(1)</script>")

        let (jsonResp, jsonData) = try await send("POST", "/file-preview", json: #"{"source":"attachment","thread":"t-penny","id":"att-tokens"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(jsonResp.statusCode, 200)
        let jsonPreview = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(jsonPreview["kind"] as? String, "json")
        XCTAssertEqual(jsonPreview["text"] as? String, #"{"theme":"opal","v":1}"#)

        let (imgResp, imgData) = try await send("POST", "/file-preview", json: #"{"source":"attachment","thread":"t-penny","id":"att-logo"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(imgResp.statusCode, 200)
        let imgPreview = try XCTUnwrap(JSONSerialization.jsonObject(with: imgData) as? [String: Any])
        XCTAssertEqual(imgPreview["kind"] as? String, "image")
        XCTAssertTrue((imgPreview["image"] as? String)?.hasPrefix("data:image/") == true)

        let tallPDF = "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 1080 60000] >> endobj\nxref\n0 4\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \ntrailer << /Size 4 /Root 1 0 R >>\nstartxref\n191\n%%EOF\n"
        backend.workspaceFiles["t-penny:outputs/report.pdf"] = Data(tallPDF.utf8)
        let (tallResp, tallData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/report.pdf"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(tallResp.statusCode, 200)
        let tallJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: tallData) as? [String: Any])
        let tallPages = try XCTUnwrap(tallJSON["pages"] as? [String])
        XCTAssertEqual(tallPages.count, 1)
        let base64 = String(tallPages[0].dropFirst("data:image/jpeg;base64,".count))
        let jpegBytes = try XCTUnwrap(Data(base64Encoded: base64))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: jpegBytes))
        XCTAssertLessThanOrEqual(rep.pixelsWide, 1080)
        XCTAssertLessThanOrEqual(rep.pixelsHigh, 1600)
    }

    func testPhonePageOpensInAppPreviewForWorkspaceAndAttachedFilesAndSharesFromSheet() async throws {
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
            ((try? await web.evaluateJavaScript("document.querySelectorAll('.sent-file').length")) as? Int) == 6
        }
        XCTAssertTrue(rendered)

        let firstName = try await web.evaluateJavaScript("document.querySelector('.sent-file-name').textContent") as? String
        XCTAssertEqual(firstName, "report.pdf")

        _ = try await web.evaluateJavaScript("document.querySelector('.sent-file-open').click()")
        let pdfOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && document.querySelectorAll('#filebody .file-pdf-page').length === 1")) as? Bool) == true
        }
        XCTAssertTrue(pdfOpened, "tapping PDF card opens in-app sheet with rendered PDF page")

        _ = try await web.evaluateJavaScript("$('fileshare').click()")
        let sharedPDF = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("window.__shared && window.__shared.name")) as? String) == "report.pdf"
        }
        XCTAssertTrue(sharedPDF)
        let sharedType = try await web.evaluateJavaScript("window.__shared.type") as? String
        XCTAssertEqual(sharedType, "application/pdf")

        _ = try await web.evaluateJavaScript("$('fileclose').click()")
        let closedPDF = await until(seconds: 4) {
            ((try? await web.evaluateJavaScript("$('filesheet').open")) as? Bool) == false
        }
        XCTAssertTrue(closedPDF)

        _ = try await web.evaluateJavaScript("document.querySelectorAll('.sent-file')[2].click()")
        let csvOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && document.querySelectorAll('#filebody table.file-table tbody tr').length === 1")) as? Bool) == true
        }
        XCTAssertTrue(csvOpened, "tapping CSV card renders a table in-app")
        _ = try await web.evaluateJavaScript("$('fileclose').click()")

        _ = try await web.evaluateJavaScript("document.querySelector('.file-btn').click()")
        let jsonOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && document.querySelectorAll('#filebody .jk').length >= 2")) as? Bool) == true
        }
        XCTAssertTrue(jsonOpened, "tapping attached JSON file renders pretty highlighted JSON")

        _ = try await web.evaluateJavaScript("window.__shared = null; $('fileshare').click()")
        let sharedJSON = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("window.__shared && window.__shared.name")) as? String) == "tokens.json"
        }
        XCTAssertTrue(sharedJSON)
        let sharedJSONText = try await web.evaluateJavaScript("window.__shared.text") as? String
        XCTAssertEqual(sharedJSONText, #"{"theme":"opal","v":1}"#)

        _ = try await web.evaluateJavaScript("$('fileclose').click()")
        _ = try await web.evaluateJavaScript("document.querySelector('.picture-btn').click()")
        let imgOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && Boolean(document.querySelector('#filebody .file-img'))")) as? Bool) == true
        }
        XCTAssertTrue(imgOpened, "tapping attached image opens in-app image preview")
        _ = try await web.evaluateJavaScript("$('fileclose').click()")

        _ = try await web.evaluateJavaScript("document.querySelectorAll('.sent-file')[5].click()")
        let htmlOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && $('filebody').textContent.includes('<h1>Hi</h1>')")) as? Bool) == true
        }
        XCTAssertTrue(htmlOpened)
        _ = try await web.evaluateJavaScript("window.__shared = null; $('fileshare').click()")
        let sharedHTML = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("window.__shared && window.__shared.name")) as? String) == "page.html"
        }
        XCTAssertTrue(sharedHTML)
        let sharedHTMLType = try await web.evaluateJavaScript("window.__shared.type") as? String
        XCTAssertEqual(sharedHTMLType, "text/plain", "HTML share must use server-sanitized text/plain MIME")

        let cappedCols = try await web.evaluateJavaScript("parseDelimitedText(Array.from({length: 300}, (_, i) => 'c' + i).join(',') + '\\n' + Array.from({length: 300}, (_, i) => i).join(','), ',').headers.length") as? Int
        XCTAssertEqual(cappedCols, 100, "phone CSV parser must cap columns at 100")

        _ = try await web.evaluateJavaScript("pairing()")
        let clearedBody = try await web.evaluateJavaScript("$('filebody').textContent") as? String
        let clearedTitle = try await web.evaluateJavaScript("$('filetitle').textContent") as? String
        let clearedGlobal = try await web.evaluateJavaScript("activePreviewData === null && activeFilePreview === null") as? Bool
        XCTAssertEqual(clearedBody, "")
        XCTAssertEqual(clearedTitle, "")
        XCTAssertEqual(clearedGlobal, true)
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

    func testRemoteFilePreviewEndpointEnforcesThreadPresenceAndSSRFGuardrails() async throws {
        let publicPDF = URL(string: "https://docs.example/files/summary.pdf")!
        let publicMD = URL(string: "https://docs.example/files/readme.md")!
        let unmentionedPDF = URL(string: "https://docs.example/files/other.pdf")!
        let samplePDF = Demo.samplePDF().flatMap { try? Data(contentsOf: $0) } ?? Data("%PDF-1.4\nremote".utf8)

        backend.said["t-penny"] = [
            Exchange(
                id: "e1",
                asker: .you,
                askedAt: noon,
                ask: "Check links",
                reply: "Read [Spec](file:///k/penny/outputs/Final%20Draft.tex), [Remote PDF](\(publicPDF.absoluteString)), [Remote MD](\(publicMD.absoluteString)), [Guide](https://docs.example/guide), and `outputs/schema.proto`.",
                repliedAt: noon
            ),
        ]
        backend.workspaceFiles["t-penny:outputs/Final Draft.tex"] = Data("\\section{Intro}\nBody".utf8)
        backend.workspaceFiles["t-penny:outputs/schema.proto"] = Data("syntax = \"proto3\";\n".utf8)
        backend.said["t-talk"] = [
            Exchange(id: "e2", asker: .you, askedAt: noon, ask: "Check", reply: "Link: \(publicPDF.absoluteString)", repliedAt: noon),
        ]
        backend.said["t-cat-work"] = [
            Exchange(id: "e3", asker: .you, askedAt: noon, ask: "Check", reply: "Link: \(publicPDF.absoluteString)", repliedAt: noon),
        ]

        var fetchedRemote: [URL] = []
        controller.phone?.fetchRemoteFile = { url in
            fetchedRemote.append(url)
            if url == publicPDF {
                return RemoteFilePreview.Downloaded(name: "summary.pdf", url: url, kind: .pdf, mimeType: "application/pdf", data: samplePDF)
            }
            if url == publicMD {
                return RemoteFilePreview.Downloaded(name: "readme.md", url: url, kind: .markdown, mimeType: "text/markdown", data: Data("# Remote\n\nHello".utf8))
            }
            return nil
        }

        let (key, stream) = try await pairAndHold()
        defer { stream.cancel() }

        let (unauth, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(publicPDF.absoluteString)"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(unauth.statusCode, 401)

        let (noHeader, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(publicPDF.absoluteString)"}"#, key: key)
        XCTAssertEqual(noHeader.statusCode, 400)

        for bad in ["http://docs.example/a.pdf", "https://127.0.0.1/a.pdf", "https://docs.example/guide", "file:///etc/passwd.pdf"] {
            let (resp, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(bad)"}"#, key: key, headers: ["X-Shades": "1"])
            XCTAssertEqual(resp.statusCode, 400, "must reject \(bad)")
        }

        let (talkResp, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-talk","url":"\#(publicPDF.absoluteString)"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(talkResp.statusCode, 403)

        let (catWorkResp, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-cat-work","url":"\#(publicPDF.absoluteString)"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(catWorkResp.statusCode, 403)

        let (unmentionedResp, _) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(unmentionedPDF.absoluteString)"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(unmentionedResp.statusCode, 404, "remote preview must not act as an open SSRF proxy for unmentioned URLs")
        XCTAssertTrue(fetchedRemote.isEmpty)

        let (pdfResp, pdfData) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(publicPDF.absoluteString)"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(pdfResp.statusCode, 200)
        let pdfJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pdfData) as? [String: Any])
        XCTAssertEqual(pdfJSON["kind"] as? String, "pdf")
        XCTAssertEqual(pdfJSON["name"] as? String, "summary.pdf")
        XCTAssertEqual((pdfJSON["pages"] as? [String])?.count, 1)

        let (mdResp, mdData) = try await send("POST", "/file-preview", json: #"{"source":"remote","thread":"t-penny","url":"\#(publicMD.absoluteString)"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(mdResp.statusCode, 200)
        let mdJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: mdData) as? [String: Any])
        XCTAssertEqual(mdJSON["kind"] as? String, "markdown")
        XCTAssertEqual(mdJSON["text"] as? String, "# Remote\n\nHello")

        let (protoResp, protoData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/schema.proto"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(protoResp.statusCode, 200)
        let protoJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: protoData) as? [String: Any])
        XCTAssertEqual(protoJSON["kind"] as? String, "text")
        XCTAssertEqual(protoJSON["text"] as? String, "syntax = \"proto3\";\n")

        let (texResp, texData) = try await send("POST", "/file-preview", json: #"{"source":"workspace","thread":"t-penny","path":"outputs/Final Draft.tex"}"#, key: key, headers: ["X-Shades": "1"])
        XCTAssertEqual(texResp.statusCode, 200)
        let texJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: texData) as? [String: Any])
        XCTAssertEqual(texJSON["kind"] as? String, "code")
        XCTAssertEqual(texJSON["text"] as? String, "\\section{Intro}\nBody")
    }

    func testCrossRootAuthorizationBlockedAndHubSnapshotScrubsScreenAndCapturesAndUppercaseHTTPSWorks() async throws {
        let extThread = AgentThread(id: "t-ext", title: "App work", projectTitle: "App", status: .completed, model: "m", updatedAt: noon, projectPath: "/projects/app")
        let pennyWithProject = Kitten(name: "Penny", role: "Finance", covers: "reports", folder: "/k/penny", project: "/projects/app")
        let crossExchange = Exchange(
            id: "e-ext",
            asker: .you,
            askedAt: noon,
            ask: "Check",
            reply: "Read `/k/penny/secret.md` and [Draft [v2]](outputs/My%20Report.pdf) and [Upper](HTTPS://docs.example/files/spec.pdf).",
            repliedAt: noon
        )
        let book = ChannelBook.build(
            kittens: [pennyWithProject],
            threads: [extThread],
            transcripts: ["t-ext": [crossExchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        XCTAssertNil(PhoneWorkspaceFiles.allowedRef(threadID: "t-ext", path: "secret.md", in: book), "owner.folder must not authorize unmentioned file in thread's /projects/app workspace")
        XCTAssertEqual(PhoneWorkspaceFiles.allowedRef(threadID: "t-ext", path: "outputs/My Report.pdf", in: book)?.path, "outputs/My Report.pdf")

        let place = PhonePlace(PhonePlace.key(.thread("t-ext", in: .channel(.of(pennyWithProject)))), in: book)
        let view = PhoneView(place, in: book, now: noon)
        let row = try XCTUnwrap(view.rows.first { $0.id == "e-ext:reply" })
        XCTAssertEqual(row.thread, "t-ext", "uppercase HTTPS:// link must preserve row.thread for mobile remote preview")

        let screenThread = AgentThread(id: "t-scr", title: "Monthly summary", projectTitle: "Penny", status: .completed, model: "m", updatedAt: noon, projectPath: penny.folder)
        let screenExchange = Exchange(
            id: "e-scr",
            asker: .you,
            askedAt: noon,
            ask: "Check",
            reply: "Saw this:\n<screen>Check `outputs/screen-secret.pdf`</screen>\nAnd shades/captures/shot-123.png",
            repliedAt: noon
        )
        let screenBook = ChannelBook.build(
            kittens: [penny],
            threads: [screenThread],
            transcripts: ["t-scr": [screenExchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let defaults = Settings()
        let payload = PhoneHubSnapshot.build(
            book: screenBook,
            kittens: [penny],
            priorities: Priorities(),
            config: PhoneHubSnapshot.Config(
                macEnvironmentID: nil,
                serverSendsScreen: false,
                privateFolders: nil,
                quickModel: defaults.quickModel,
                frontierModel: defaults.frontierModel,
                fallbackModel: defaults.fallbackModel,
                workMode: defaults.frontierMode,
                channelNotifications: [:],
                notifyFinished: .off,
                doNotDisturb: false,
                followUpBehavior: .steer,
                lockdown: nil,
                usageLine: nil,
                claudeFallbackResetAt: nil,
                you: nil,
                userStoppedRuns: [:],
                repositoryByPath: [:],
                now: noon
            )
        ).object
        let threadsDict = try XCTUnwrap(payload["threads"] as? [String: [String: Any]])
        let threadDict = try XCTUnwrap(threadsDict["t-scr"])
        let msgs = try XCTUnwrap(threadDict["messages"] as? [[String: Any]])
        XCTAssertNil(msgs.last?["workspaceFiles"], "PhoneHubSnapshot must not leak <screen> or shades/captures paths in workspaceFiles")
    }

    func testPhonePageOpensInlineFileLinksAndRemoteLinkSheetPreviewInApp() async throws {
        let publicMD = URL(string: "https://docs.example/files/readme.md")!
        let extra = (1...35).map { "`outputs/f\($0).md`" }.joined(separator: ", ")
        backend.said["t-penny"] = [
            Exchange(
                id: "e1",
                asker: .you,
                askedAt: noon,
                ask: "Show files",
                reply: "Open [Spec](file:///k/penny/outputs/Final%20Draft.tex), [Remote MD](\(publicMD.absoluteString)), [Guide](https://docs.example/guide), and \(extra).",
                repliedAt: noon
            ),
        ]
        backend.workspaceFiles["t-penny:outputs/Final Draft.tex"] = Data("\\section{Intro}\nBody".utf8)
        backend.workspaceFiles["t-penny:outputs/f35.md"] = Data("# File 35\n\nPast the card cap.".utf8)
        controller.phone?.fetchRemoteFile = { url in
            guard url == publicMD else { return nil }
            return RemoteFilePreview.Downloaded(name: "readme.md", url: url, kind: .markdown, mimeType: "text/markdown", data: Data("# Remote\n\nLoaded cleanly.".utf8))
        }

        let key = try await pair()
        let threadKey = PhonePlace.key(.thread("t-penny", in: .channel(.of(penny))))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: "localStorage.setItem('shades.key', '\(key)');",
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
            ((try? await web.evaluateJavaScript("document.querySelectorAll('.file-link').length >= 36")) as? Bool) == true
        }
        XCTAssertTrue(rendered)

        _ = try await web.evaluateJavaScript("document.querySelector('.file-link').click()")
        let texOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && $('filebody').textContent.includes('\\\\section{Intro}')")) as? Bool) == true
        }
        XCTAssertTrue(texOpened, "tapping inline file:// link opens in-app file sheet directly")
        _ = try await web.evaluateJavaScript("$('fileclose').click()")

        _ = try await web.evaluateJavaScript("[...document.querySelectorAll('.file-link')].find(el => el.textContent === 'outputs/f35.md').dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }))")
        let beyondCapOpened = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("$('filesheet').open && $('filebody').textContent.includes('Past the card cap.')")) as? Bool) == true
        }
        XCTAssertTrue(beyondCapOpened, "keyboard Enter on inline file link past card cap #32 opens in-app preview")
        _ = try await web.evaluateJavaScript("$('fileclose').click()")

        _ = try await web.evaluateJavaScript("[...document.querySelectorAll('.link:not(.file-link)')].find(el => el.textContent === 'Guide').click()")
        let guideSheet = await until(seconds: 4) {
            ((try? await web.evaluateJavaScript("$('linksheet').open && $('linkpreview').hidden === true")) as? Bool) == true
        }
        XCTAssertTrue(guideSheet, "HTML page link must keep #linkpreview hidden")
        _ = try await web.evaluateJavaScript("$('linkcancel').click()")

        _ = try await web.evaluateJavaScript("[...document.querySelectorAll('.link:not(.file-link)')].find(el => el.textContent === 'Remote MD').click()")
        let remoteSheet = await until(seconds: 4) {
            ((try? await web.evaluateJavaScript("$('linksheet').open && $('linkpreview').hidden === false")) as? Bool) == true
        }
        XCTAssertTrue(remoteSheet, "public HTTPS direct file link must show #linkpreview")

        _ = try await web.evaluateJavaScript("$('linkpreview').click()")
        let remotePreview = await until(seconds: 8) {
            ((try? await web.evaluateJavaScript("!$('linksheet').open && $('filesheet').open && $('filebody').textContent.includes('Loaded cleanly.')")) as? Bool) == true
        }
        XCTAssertTrue(remotePreview, "tapping #linkpreview opens remote file inside #filesheet")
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
