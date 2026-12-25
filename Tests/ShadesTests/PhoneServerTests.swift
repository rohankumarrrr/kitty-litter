import AppKit
import AVFoundation
import CZlib
import CryptoKit
import Darwin
import Network
@testable import Shades
import ShadesContext
import ShadesCore
import ShadesVoice
import TestSupport
import XCTest

private final class Received: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var counted: Int64 = 0
    var bytes: Int64 { lock.withLock { counted } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.withLock { counted = metrics.transactionMetrics.last?.countOfResponseBodyBytesReceived ?? 0 }
    }
}

@MainActor
final class PhoneServerTests: XCTestCase {
    private var log: Log!
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var context: FakeContext!
    private var keys: MemoryPhoneKeys!
    private var tailscale: [String] = []
    private var serveTakes: UInt64 = 0
    private var pushed: [URLRequest] = []
    private var pushAnswer = 201
    private var controller: AppController!
    private var port: UInt16 = 0
    private var ahead: TimeInterval = 0
    private let penny = Kitten(name: "Penny", role: "Finance", covers: "their money", folder: "/k/penny")
    private var kittens: [Kitten] = []
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    override func setUp() async throws {
        log = Log()
        stage = FakeStage(log: log)
        backend = FakeBackend()
        context = FakeContext(log: log)
        keys = MemoryPhoneKeys()
        var settings = Settings()
        settings.phone = true
        kittens = [penny]
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: context,
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                routerFolder: { "/shades/router" },
                phoneKeys: keys,
                servePhone: { [unowned self] port in
                    try? await Task.sleep(nanoseconds: self.serveTakes)
                    self.tailscale.append("serve \(port)")
                    return "https://mac.example.ts.net:4797"
                },
                stopServingPhone: { [unowned self] in self.tailscale.append("off") },
                sendPush: { [unowned self] in
                    self.pushed.append($0)
                    return self.pushAnswer
                }
            ),
            stage: stage,
            now: { [unowned self] in Date().addingTimeInterval(self.ahead) }
        )
        backend.projects[penny.folder] = "project-penny"
        controller.phoneGrace = 0.5
        controller.startPhone()
        await controller.phoneTask?.value
        await until { stage.pairings.last??.code != nil }
        port = try XCTUnwrap(controller.phoneListening)
    }

    override func tearDown() async throws {
        controller.stopPhone()
    }

    private var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    private func call(_ method: String, _ path: String, json: String? = nil, key: String? = nil, headers: [String: String] = [:]) async throws -> HTTPURLResponse {
        try await send(method, path, json: json, key: key, headers: headers).response
    }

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

    private func page(_ json: String, key: String?) async throws -> (status: Int, body: Data) {
        let (response, body) = try await send("POST", "/act", json: json, key: key, headers: ["X-Shades": "1"])
        return (response.statusCode, body)
    }

    private func pair() async throws -> String {
        let code = try XCTUnwrap(stage.pairings.last??.code)
        let (paired, body) = try await send("POST", "/pair", json: #"{"code":"\#(code)"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(paired.statusCode, 200)
        return try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
    }

    private func watch(_ place: String, key: String, page: String? = nil, sendsProof: Bool = true) async throws -> (view: [String: Any], stream: Task<Void, Never>) {
        var request = URLRequest(url: URL(string: "/events?key=\(place.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)\(page.map { "&page=\($0)" } ?? "")\(sendsProof ? "&proof=1" : "")", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await session.bytes(for: request)
        XCTAssertEqual((response as! HTTPURLResponse).value(forHTTPHeaderField: "Content-Type"), "text/event-stream")
        var lines = bytes.lines.makeAsyncIterator()
        var first: [String: Any] = [:]
        while let line = try await lines.next() {
            guard line.hasPrefix("data: ") else { continue }
            first = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as! [String: Any]
            break
        }
        // Outside the repo: URLSession keeps a stream's connection open only while its bytes iterator is held.
        let stream = Task { [lines] in
            var lines = lines
            while (try? await lines.next()) != nil {}
            _ = lines
        }
        return (first, stream)
    }

    func testTheSelfCheckSaysWhenThePhoneNeedsPairingAgain() async {
        controller.threadListWait = 0
        let before = await controller.runHealthCheck()
        XCTAssertNil(before.first { $0.check == "phone" }, "nothing's said while there's nothing wrong")
        keys.unreadable = [PhoneKeys.paired]
        controller.stopPhone()
        controller.startPhone()
        await controller.phoneTask?.value
        let finding = await controller.runHealthCheck().first { $0.check == "phone" }
        XCTAssertEqual(finding?.ok, false)
        XCTAssertEqual(finding?.problem, "Your phone needs pairing again, since this build of me can't read its pairing.")
        XCTAssertEqual(finding?.fix, "Choose Pair Phone… from my menu, then scan the code or type it on your phone.")
    }

    func testACodeThatRunsOutSaysSoAndHowToGetANewOne() async {
        stage.onPairing = { [unowned self] card in if card != nil { self.ahead = 601 } }
        controller.pairPhone()
        await until { self.stage.pairings.last == .some(nil) }
        XCTAssertEqual(stage.bubble, .line("That pairing code ran out after 10 minutes. Choose Pair Phone… from my menu for a new one.", threadID: nil))
    }

    func testYourPictureGoesOnlyToAPairedPhone() async throws {
        MessagesInk.picture = DemoPicture.jpeg
        defer { MessagesInk.picture = nil }
        let picture = DemoPicture.jpeg.base64EncodedString()
        for path in ["/", "/app.js", "/app.css", "/manifest.json", "/sw.js", "/icon.png", "/picture.jpg", "/you", "/cat/light/sit/shades.png", "/events?key=activity"] {
            let (_, body) = try await send("GET", path)
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains(picture), path)
        }
        let key = try await pair()
        let (view, stream) = try await watch("activity", key: key)
        stream.cancel()
        XCTAssertEqual(view["you"] as? String, "data:image/jpeg;base64,\(picture)")
    }

    func testThePageTakesTheMacsTextSize() async throws {
        let style = { String(decoding: try await self.send("GET", "/app.css").body, as: UTF8.self) }
        let standard = try await style()
        XCTAssertFalse(standard.contains("--size:"), "at Standard, the phone's own")
        var settings = controller.settings
        settings.textSize = .larger
        controller.settingsEdited(settings)
        let larger = try await style()
        XCTAssertTrue(larger.contains("--size: calc(100% * 18 / 14)"))
        turnOff()
        settings = controller.settings
        settings.phone = true
        controller.apply(settings)
        await controller.phoneTask?.value
        port = try XCTUnwrap(controller.phoneListening)
        let again = try await style()
        XCTAssertTrue(again.contains("--size: calc(100% * 18 / 14)"))
    }

    func testOnlyAPairedPhoneGetsPastThePage() async throws {
        let page = try await call("GET", "/")
        XCTAssertEqual(page.statusCode, 200, "the page itself holds nothing")
        XCTAssertTrue(page.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("script-src 'self'") == true)
        for path in ["/hello", "/events?key=activity"] {
            let refused = try await call("GET", path, headers: ["Tailscale-User-Login": "someone@example.com"])
            XCTAssertEqual(refused.statusCode, 401, "\(path): Tailscale's header is easy to fake from this Mac, so it counts for nothing")
        }
        let (status, _) = try await self.page(#"{"act":"send","key":"activity","text":"ship it"}"#, key: "made-up")
        XCTAssertEqual(status, 401)
        XCTAssertEqual(backend.sent.count, 0)

        let unmarked = try await call("POST", "/pair", json: #"{"code":"ABCDEFGH"}"#)
        XCTAssertEqual(unmarked.statusCode, 400, "only the page's own requests, which another site can't make")
        let wrong = try await call("POST", "/pair", json: #"{"code":"ABCDEFGH"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(wrong.statusCode, 403)

        let code = try XCTUnwrap(stage.pairings.last??.code)
        XCTAssertEqual(stage.pairings.last??.link, "https://mac.example.ts.net:4797/#pair=\(code)")
        let (paired, body) = try await send("POST", "/pair", json: #"{"code":"\#(code)"}"#, headers: ["X-Shades": "1"])
        XCTAssertEqual(paired.statusCode, 200)
        XCTAssertEqual(stage.pairings.last, .some(nil), "the code goes away once it's used")
        XCTAssertTrue(stage.bubbles.contains(.line(CatWords.phonePaired, threadID: nil)))
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
        XCTAssertFalse(keys.hashes.contains(key))
        let hello = try await call("GET", "/hello", key: key)
        XCTAssertEqual(hello.statusCode, 204)
    }

    func testACatsAddressIsTheWindowsArtInThatColourAndSaysNothingElse() async throws {
        // Outside the repo: a browser can't send the Authorization header for an image.
        let (drawn, png) = try await send("GET", "/cat/dark/sit/7458e8.png")
        XCTAssertEqual(drawn.statusCode, 200)
        XCTAssertEqual(drawn.value(forHTTPHeaderField: "Content-Type"), "image/png")
        XCTAssertEqual(drawn.value(forHTTPHeaderField: "Cache-Control"), "no-store", "under the same rules as the page's other files")
        XCTAssertEqual(drawn.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        XCTAssertTrue(drawn.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("img-src 'self'") == true)
        XCTAssertNil(drawn.value(forHTTPHeaderField: "Set-Cookie"))

        let image = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual([image.pixelsWide, image.pixelsHigh], [96, 96], "each art pixel six pixels square, for a 2x or 3x phone")
        let art = CatRenderer.pixels(for: CatPose(frame: .sit), theme: .dark, jacket: 0x7458e8)
        XCTAssertEqual(image.colorSpace, .sRGB)
        var jacket = 0
        for y in 0..<16 {
            for x in 0..<16 {
                let i = (y * 16 + x) * 4
                var pixel = [Int](repeating: 0, count: 4)
                image.getPixel(&pixel, atX: x * 6 + 3, y: y * 6 + 3)
                XCTAssertEqual(pixel[3], Int(art[i + 3]), "(\(x), \(y))")
                guard pixel[3] == 255 else { continue }
                XCTAssertEqual(Array(pixel.prefix(3)), [Int(art[i]), Int(art[i + 1]), Int(art[i + 2])], "the window's own art at (\(x), \(y))")
                if Array(pixel.prefix(3)) == [0x74, 0x58, 0xe8] { jacket += 1 }
            }
        }
        XCTAssertGreaterThan(jacket, 0, "in that jacket")
        var chunks: [String] = []
        var at = 8
        while at + 8 <= png.count {
            let length = png[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            chunks.append(String(decoding: png[at + 4..<at + 8], as: UTF8.self))
            at += 12 + length
        }
        XCTAssertEqual(chunks.first, "IHDR")
        XCTAssertTrue(Set(chunks).isDisjoint(with: ["tEXt", "iTXt", "zTXt", "tIME"]), "no words or times in it: \(chunks)")

        let (stranger, _) = try await send("GET", "/cat/light/alert/123456.png")
        XCTAssertEqual(stranger.statusCode, 200)
        let (own, _) = try await send("GET", "/cat/light/sleep/shades.png")
        XCTAssertEqual(own.statusCode, 200, "and the cat its own")
        let key = try await pair()
        let (_, paired) = try await send("GET", "/cat/dark/sit/7458e8.png", key: key)
        XCTAssertEqual(paired, png, "and it's the same picture whether you're paired or not")

        for path in [
            "/cat/dark/sit/7458E8.png", "/cat/dark/sit/7458e8ff.png", "/cat/dark/sit/7458e.png", "/cat/dark/sit/7458e8.svg",
            "/cat/dim/sit/7458e8.png", "/cat/dark/dance/7458e8.png", "/cat/dark/sit/penny.png", "/cat/dark/sit/7458e8.png/more",
            "/cat/dark/7458e8.png", "/cat/", "/cat/dark/sit/%2E%2E.png",
        ] {
            let (refused, body) = try await send("GET", path)
            XCTAssertEqual(refused.statusCode, 404, path)
            XCTAssertTrue(body.isEmpty, path)
        }
        let posted = try await call("POST", "/cat/dark/sit/7458e8.png", json: "{}", headers: ["X-Shades": "1"])
        XCTAssertNotEqual(posted.statusCode, 200)
    }

    func testACatsAddressKeepsNothingSoStrangersCantFillMemoryOrTellWhatAPhoneLoaded() {
        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 0, hold: { nil }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { Date() })
        func get(_ path: String) -> (status: Int, body: Data, seconds: TimeInterval) {
            let started = DispatchTime.now().uptimeNanoseconds
            let response = link.respond(to: PhoneServer.Request(method: "GET", path: path, query: [:], headers: [:], body: Data()))
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
            guard case .full(let status, _, let body) = response else { return (-1, Data(), seconds) }
            return (status, body, seconds)
        }
        func median(_ times: [TimeInterval]) -> TimeInterval { times.sorted()[times.count / 2] }
        let cat = { (n: Int) in "/cat/light/work/\(String(format: "%06x", n)).png" }

        let first = get(cat(0x100000)).body
        let second = get(cat(0x100000)).body
        XCTAssertEqual(first, second, "the same picture")
        XCTAssertNotEqual(first.withUnsafeBytes { UInt(bitPattern: $0.baseAddress) }, second.withUnsafeBytes { UInt(bitPattern: $0.baseAddress) }, "drawn afresh, never kept")

        let loaded = (0..<101).map { cat(0x200000 + $0) }
        loaded.forEach { _ = get($0) }
        var again: [TimeInterval] = []
        var fresh: [TimeInterval] = []
        for (n, path) in loaded.enumerated() {
            let unseen = cat(0x300000 + n)
            if n.isMultiple(of: 2) {
                again.append(get(path).seconds)
                fresh.append(get(unseen).seconds)
            } else {
                fresh.append(get(unseen).seconds)
                again.append(get(path).seconds)
            }
        }
        XCTAssertGreaterThan(median(again), median(fresh) / 4, "a cat a phone just loaded comes back no faster than one it didn't")

        let before = footprint()
        for n in 0..<20_000 { autoreleasepool { XCTAssertEqual(get("/cat/dark/sit/\(String(format: "%06x", 0x400000 + n)).png").status, 200) } }
        XCTAssertLessThan(footprint() - before, 4 << 20, "asking for colours doesn't fill memory")
    }

    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    func testTheKeyIsntACookieSoNoOtherPortOnTheMacsNameGetsIt() async throws {
        let code = try XCTUnwrap(stage.pairings.last??.code)
        let (paired, body) = try await send("POST", "/pair", json: #"{"code":"\#(code)"}"#, headers: ["X-Shades": "1"])
        XCTAssertNil(paired.value(forHTTPHeaderField: "Set-Cookie"), "a browser sends a cookie to every port on a name, whatever's serving there")
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
        let asCookie = try await call("GET", "/hello", headers: ["Cookie": "shades_phone=\(key)"])
        XCTAssertEqual(asCookie.statusCode, 401, "only the page's own header, which stays with its address and port, gets in")
    }

    func testWhatAPhoneSendsIsYourWordsAndNothingElse() async throws {
        let key = try await pair()
        let dm = PhonePlace.key(.channel(.of(penny)))
        let (first, stream) = try await watch(dm, key: key)
        defer { stream.cancel() }
        XCTAssertEqual(first["title"] as? String, "Penny")
        XCTAssertEqual((first["box"] as? [String: Any])?["label"] as? String, "Starts a new thread with Penny")

        let (status, body) = try await page(#"{"act":"send","key":"\#(dm)","text":"How's December looking?"}"#, key: key)
        XCTAssertEqual(status, 200)
        let opens = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["open"] as? String)
        XCTAssertTrue(opens.hasPrefix("t:sent-"), "the phone follows the new topic into its thread")
        await until { backend.sent.contains { $0.mode == .start } }
        let started = try XCTUnwrap(backend.sent.first { $0.mode == .start })
        XCTAssertEqual(started.prompt.projectID, "project-penny")
        XCTAssertEqual(started.prompt.text, Prompts.forKitten(penny, words: "How's December looking?", snapshot: nil, screenshotPath: nil, screenLeftOut: false))
        XCTAssertTrue(started.prompt.attachments.isEmpty)
        XCTAssertFalse(log.all.contains("snapshot"), "nothing was captured")

        let (refused, _) = try await page(#"{"act":"send","key":"t:made-up@activity","text":"ship it"}"#, key: key)
        XCTAssertEqual(refused, 409, "a thread Messages doesn't know isn't somewhere words can go")
        XCTAssertEqual(backend.sent.count, 1)
    }

    func testAKittensChannelAndFullAccessThreadOfferPhotosOnThePhone() async throws {
        XCTAssertEqual(controller.settings.frontierMode, .fullAccess)
        let full = AgentThread(id: "full", title: "Budget", projectTitle: penny.name, status: .completed, model: "m", updatedAt: Date(), runtimeMode: .fullAccess, projectPath: penny.folder)
        backend.listed = [full]
        backend.said["full"] = [Exchange(id: "e1", asker: .you, askedAt: Date(), ask: "How's the budget?", reply: "On track.", repliedAt: Date())]
        controller.threadsChanged([full])
        let key = try await pair()
        let (first, stream) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
        defer { stream.cancel() }
        XCTAssertEqual((first["box"] as? [String: Any])?["files"] as? Bool, true)
        let place = PhonePlace.key(.thread("full", in: .channel(.of(penny))))
        var request = URLRequest(url: URL(string: "/events?key=\(place.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await session.bytes(for: request)
        var lines = bytes.lines.makeAsyncIterator()
        var files: Bool?
        while files == nil, let line = try await lines.next() {
            guard line.hasPrefix("data: ") else { continue }
            let view = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any]
            files = (view?["box"] as? [String: Any])?["files"] as? Bool
        }
        XCTAssertEqual(files, true)
    }


    func testAPhotoFromAPhoneGoesWithItsWordsOnly() async throws {
        var auto = controller.settings
        auto.frontierMode = .auto
        controller.apply(auto)
        let key = try await pair()
        let dm = PhonePlace.key(.channel(.of(penny)))
        let (first, stream) = try await watch(dm, key: key)
        defer { stream.cancel() }
        XCTAssertEqual((first["box"] as? [String: Any])?["files"] as? Bool, true)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let photo = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        func upload(_ body: Data, key: String?, headers: [String: String] = ["X-Shades": "1"]) async throws -> (status: Int, id: String?) {
            var request = URLRequest(url: URL(string: "/file", relativeTo: base)!)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("image/png", forHTTPHeaderField: "Content-Type")
            request.setValue("receipt%20photo.png", forHTTPHeaderField: "X-Name")
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await session.data(for: request)
            return ((response as! HTTPURLResponse).statusCode, (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String)
        }
        let stranger = try await upload(photo, key: "made-up")
        XCTAssertEqual(stranger.status, 401, "only a paired phone")
        let unmarked = try await upload(photo, key: key, headers: [:])
        XCTAssertEqual(unmarked.status, 400, "only the page's own request")
        let tooBig = try await upload(Data(count: PhoneServer.biggestFile + 1), key: key)
        XCTAssertEqual(tooBig.status, 413)
        let kept = try await upload(photo, key: key)
        XCTAssertEqual(kept.status, 200)
        let id = try XCTUnwrap(kept.id)

        let (made, _) = try await page(#"{"act":"send","key":"\#(dm)","text":"Can I expense this?","files":["made-up"]}"#, key: key)
        XCTAssertEqual(made, 409, "only a file this phone sent")
        let (status, _) = try await page(#"{"act":"send","key":"\#(dm)","text":"Can I expense this?","files":["\#(id)"]}"#, key: key)
        XCTAssertEqual(status, 200)
        await until { backend.sent.contains { $0.mode == .start } }
        let started = try XCTUnwrap(backend.sent.first { $0.mode == .start })
        XCTAssertEqual(started.prompt.projectID, "project-penny")
        XCTAssertTrue(started.prompt.text.hasPrefix("Can I expense this?"))
        XCTAssertEqual(Prompts.droppedNames(in: started.prompt.text).first, "receipt photo.png")
        XCTAssertEqual(started.prompt.attachments.count, 1)
        XCTAssertFalse(log.all.contains("snapshot"), "nothing was captured")
        let (again, _) = try await page(#"{"act":"send","key":"\#(dm)","text":"And again","files":["\#(id)"]}"#, key: key)
        XCTAssertEqual(again, 409, "a file goes once")

        var ids: [String] = []
        for _ in 0..<Drop.mostAtOnce {
            let uploaded = try await upload(photo, key: key)
            ids.append(try XCTUnwrap(uploaded.id))
        }
        let (dropped, _) = try await page(#"{"act":"unattach","id":"\#(ids.removeLast())"}"#, key: key)
        XCTAssertEqual(dropped, 204)
        let replacement = try await upload(photo, key: key)
        ids.append(try XCTUnwrap(replacement.id))
        let list = ids.map { "\"\($0)\"" }.joined(separator: ",")
        let (ten, _) = try await page(#"{"act":"send","key":"\#(dm)","text":"Ten","files":[\#(list)]}"#, key: key)
        XCTAssertEqual(ten, 200, "ten attached, ten sent")
    }

    func testPhoneUploadsVideosAndFilesUpToFiftyMegabytes() async throws {
        var auto = controller.settings
        auto.frontierMode = .auto
        controller.apply(auto)
        let pageResponse = try await call("GET", "/")
        XCTAssertTrue(
            pageResponse.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("media-src blob:") == true,
            "CSP allows local blob video poster frames without opening remote media"
        )
        let key = try await pair()
        let dm = PhonePlace.key(.channel(.of(penny)))
        let (_, stream) = try await watch(dm, key: key)
        defer { stream.cancel() }

        func upload(_ body: Data, name: String, type: String) async throws -> (status: Int, id: String?) {
            var request = URLRequest(url: URL(string: "/file", relativeTo: base)!)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.setValue(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name, forHTTPHeaderField: "X-Name")
            request.setValue("1", forHTTPHeaderField: "X-Shades")
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            return ((response as! HTTPURLResponse).statusCode, (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String)
        }

        let empty = try await upload(Data(), name: "empty.txt", type: "text/plain")
        XCTAssertEqual(empty.status, 400, "empty uploads are refused")

        let overLimit = try await upload(Data(count: AgentAttachment.maxFileBytes + 1), name: "huge.mp4", type: "video/mp4")
        XCTAssertEqual(overLimit.status, 413, "uploads past 50 MB are refused before keeping")

        let videoBytes = Data(repeating: 0x2a, count: 13 * 1024 * 1024)
        let videoUpload = try await upload(videoBytes, name: "demo clip.mp4", type: "video/mp4")
        XCTAssertEqual(videoUpload.status, 200, "videos larger than the old 12 MB cap upload cleanly")
        let videoID = try XCTUnwrap(videoUpload.id)

        let textBytes = Data("hello from phone".utf8)
        let textUpload = try await upload(textBytes, name: "notes.txt", type: "text/plain")
        XCTAssertEqual(textUpload.status, 200)
        let textID = try XCTUnwrap(textUpload.id)

        let (sentStatus, _) = try await page(#"{"act":"send","key":"\#(dm)","text":"Check these","files":["\#(videoID)","\#(textID)"]}"#, key: key)
        XCTAssertEqual(sentStatus, 200)
        await until { backend.sent.contains { $0.mode == .start } }
        let started = try XCTUnwrap(backend.sent.first { $0.mode == .start })
        XCTAssertEqual(started.prompt.attachments.count, 2)
        XCTAssertEqual(started.prompt.attachments[0].name, "demo clip.mp4")
        XCTAssertEqual(started.prompt.attachments[0].mimeType, "video/mp4")
        XCTAssertEqual(started.prompt.attachments[0].data.count, videoBytes.count)
        XCTAssertEqual(started.prompt.attachments[1].name, "notes.txt")
        XCTAssertEqual(started.prompt.attachments[1].mimeType, "text/plain")
        XCTAssertEqual(started.prompt.attachments[1].data, textBytes)
    }

    func testPhoneOffersAndSendsAttachedPhotosOnlyToScreenlessKittensWithTakesAttachedFiles() async throws {
        let optIn = Kitten(name: "Builder", role: "The system", covers: "the app", folder: "/k/builder", seesScreen: false, takesAttachedFiles: true)
        let strict = Kitten(name: "Vault", role: "Finance", covers: "money", folder: "/k/vault", seesScreen: false)
        kittens = [penny, optIn, strict]
        backend.projects[optIn.folder] = "project-builder"
        backend.projects[strict.folder] = "project-vault"
        controller.threadsChanged([])
        let key = try await pair()

        let optInKey = PhonePlace.key(.channel(.of(optIn)))
        let strictKey = PhonePlace.key(.channel(.of(strict)))
        let (strictView, strictStream) = try await watch(strictKey, key: key)
        XCTAssertEqual((strictView["box"] as? [String: Any])?["files"] as? Bool, false)
        strictStream.cancel()
        await until { controller.phone?.isWatched == false }

        let (optInView, optInStream) = try await watch(optInKey, key: key)
        defer { optInStream.cancel() }
        XCTAssertEqual((optInView["box"] as? [String: Any])?["files"] as? Bool, true)

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let photo = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        var upload = URLRequest(url: URL(string: "/file", relativeTo: base)!)
        upload.httpMethod = "POST"
        upload.httpBody = photo
        upload.setValue("image/png", forHTTPHeaderField: "Content-Type")
        upload.setValue("ui-bug.png", forHTTPHeaderField: "X-Name")
        upload.setValue("1", forHTTPHeaderField: "X-Shades")
        upload.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (uploadData, uploadResponse) = try await session.data(for: upload)
        XCTAssertEqual((uploadResponse as? HTTPURLResponse)?.statusCode, 200)
        let fileID = try XCTUnwrap((try JSONSerialization.jsonObject(with: uploadData) as? [String: Any])?["id"] as? String)

        let (sentStatus, _) = try await page(#"{"act":"send","key":"\#(optInKey)","text":"Fix this gap","files":["\#(fileID)"]}"#, key: key)
        XCTAssertEqual(sentStatus, 200)
        await until { backend.sent.contains { $0.mode == .start && $0.prompt.projectID == "project-builder" } }
        let started = try XCTUnwrap(backend.sent.first { $0.mode == .start && $0.prompt.projectID == "project-builder" })
        XCTAssertEqual(started.prompt.attachments.count, 1)
        XCTAssertTrue(started.prompt.text.contains("<attached>\n"))
        XCTAssertEqual(Prompts.droppedNames(in: started.prompt.text), ["ui-bug.png"])
        XCTAssertFalse(started.prompt.text.lowercased().contains("<screen"))
        XCTAssertFalse(started.prompt.text.contains("Screenshot file:"))
    }

    func testMovingAroundThePhoneKeepsWhatYouJustSent() async throws {
        let key = try await pair()
        let dm = PhonePlace.key(.channel(.of(penny)))
        let (_, stream) = try await watch(dm, key: key)
        let (_, body) = try await page(#"{"act":"send","key":"\#(dm)","text":"How's December looking?"}"#, key: key)
        let opens = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["open"] as? String)
        stream.cancel()
        await until { controller.phone?.isWatched == false }

        let (topic, next) = try await watch(opens, key: key)
        defer { next.cancel() }
        let said = (topic["rows"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
        XCTAssertTrue(said.contains("How's December looking?"), "each place is its own stream, and moving between them mustn't forget what you sent: \(said)")
    }

    func testWhatAPhoneDoesWhileNobodysLookingIsToldSoRatherThanThatItChanged() async throws {
        let key = try await pair()
        let dm = PhonePlace.key(.channel(.of(penny)))
        let send = #"{"act":"send","key":"\#(dm)","text":"How's December looking?"}"#
        let (unlooked, _) = try await page(send, key: key)
        XCTAssertEqual(unlooked, 503)
        XCTAssertTrue(backend.sent.isEmpty, "and nothing went anywhere")

        let (_, stream) = try await watch(dm, key: key)
        defer { stream.cancel() }
        let (looked, _) = try await page(send, key: key)
        XCTAssertEqual(looked, 200)
        let (changed, _) = try await page(#"{"act":"send","key":"t:made-up@activity","text":"ship it"}"#, key: key)
        XCTAssertEqual(changed, 409, "what's no longer there is still told apart")
    }

    func testAReplyRightAfterComingBackPastTheGraceGoesToItsThread() async throws {
        let thread = AgentThread(id: "w", title: "Budget", projectTitle: "Penny", status: .completed, model: "m", updatedAt: Date(), runtimeMode: .auto, projectPath: penny.folder)
        backend.listed = [thread]
        backend.said["w"] = [Exchange(id: "e1", asker: .you, askedAt: Date(), ask: "How's the budget?", reply: "On track.", repliedAt: Date())]
        controller.threadsChanged([thread])
        let key = try await pair()
        let place = PhonePlace.key(.thread("w", in: .channel(.of(penny))))
        let reply = #"{"act":"send","key":"\#(place)","text":"Keep it under 400"}"#
        let (_, first) = try await watch(place, key: key)
        for _ in 0..<100 {
            if try await page(#"{"act":"seen","key":"\#(place)"}"#, key: key).status == 200 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let (before, _) = try await page(#"{"act":"send","key":"\#(place)","text":"First"}"#, key: key)
        XCTAssertEqual(before, 200, "where a reply goes once it's read")
        first.cancel()
        await until { controller.phone?.isWatched == false }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertFalse(controller.channels.isOpen, "past the grace, Messages has let go")
        let (unlooked, _) = try await page(reply, key: key)
        XCTAssertEqual(unlooked, 503, "and with nobody looking, the page is told to look again")

        let (view, again) = try await watch(place, key: key)
        defer { again.cancel() }
        XCTAssertTrue(controller.channels.isOpen, "looking again opens it again")
        XCTAssertEqual(view["key"] as? String, place)
        let (status, _) = try await page(reply, key: key)
        XCTAssertEqual(status, 200, "not changed since")
        await until { backend.sent.contains { $0.threadID == "w" && $0.prompt.text.hasPrefix("Keep it under 400") } }
        XCTAssertTrue(backend.sent.contains { $0.threadID == "w" && $0.prompt.text.hasPrefix("Keep it under 400") }, "and it reached its thread")
    }

    func testAPressOnThePhoneWhileYourMacIsSendingAnAnswerIsTakenOnlyIfItsTheSameOne() async throws {
        let key = try await pair()
        let card = InboxEntry(
            id: "card", kind: .decision, text: "Asks to send the note", threadID: "w", threadTitle: "Budget", at: Date(),
            ask: AskRequest(ask: "Send the note", readFromWords: false), askedIn: "run-1"
        )
        let (going, letGo) = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task { for await _ in going {} }
        controller.inbox.ask(card, startedBy: .you, held: false)
        let (_, stream) = try await watch("activity", key: key)
        defer { stream.cancel() }
        func press(_ value: String) async throws -> Int {
            try await page(#"{"act":"ask","id":"card","value":"\#(value)","shown":"\#(card.shown.proof)"}"#, key: key).status
        }
        var answers: [Int] = []
        for value in ["accept", "accept", "decline", "ignore"] { answers.append(try await press(value)) }
        XCTAssertEqual(answers, [200, 200, 409, 409], "a press that did nothing never looks as if it was taken")
        letGo.finish()
        await until { controller.inbox.entries.isEmpty }
        let told = backend.sent.filter { $0.threadID == "w" }
        XCTAssertEqual(told.count, 1)
        XCTAssertTrue(told.last?.prompt.text.contains("pressed Allow") == true)
        let late = try await press("decline")
        XCTAssertEqual(late, 409)
    }

    func testAChangeSendsOnlyTheRowsThatChanged() async throws {
        let key = try await pair()
        let budget = AgentThread(id: "w", title: "Budget", projectTitle: "Penny", status: .completed, model: "m", updatedAt: Date(), projectPath: penny.folder)
        backend.listed = [budget]
        backend.said["w"] = (0..<40).map { Exchange(id: "turn-\($0)", asker: .you, askedAt: Date(), ask: "Check the budget for month \($0)", reply: "Groceries went over in month \($0).", repliedAt: Date()) }
        controller.threadsChanged([budget])
        let place = PhonePlace.key(.thread("w", in: .channel(.of(penny))))
        var request = URLRequest(url: URL(string: "/events?key=\(place.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await session.bytes(for: request)
        var lines = bytes.lines.makeAsyncIterator()
        func next() async throws -> String {
            while let line = try await lines.next() { if line.hasPrefix("data: ") { return String(line.dropFirst(6)) } }
            return ""
        }
        var whole = try await next()
        while !whole.contains("month 39") { whole = try await next() }

        let (status, _) = try await page(#"{"act":"send","key":"\#(place)","text":"And December?"}"#, key: key)
        XCTAssertEqual(status, 200)
        var change = try await next()
        while !change.contains("And December?") { change = try await next() }
        let rows = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(change.utf8)) as? [String: Any])?["rows"] as? [[String: Any]])
        XCTAssertGreaterThan(rows.filter { $0["kind"] as? String == "same" }.count, 70, "the messages that didn't change go as their IDs")
        XCTAssertTrue(rows.filter { $0["kind"] as? String == "same" }.allSatisfy { $0.count == 2 && $0["id"] != nil }, "and nothing else")
        XCTAssertLessThan(change.utf8.count, whole.utf8.count / 3, "\(change.utf8.count) bytes for the change, \(whole.utf8.count) for the whole thread")
    }

    func testWordsGoGzippedToABrowserThatTakesItAndPicturesDont() async throws {
        let key = try await pair()
        let counted = Received()
        let (script, packed) = try await session.data(from: URL(string: "/app.js", relativeTo: base)!, delegate: counted)
        XCTAssertEqual((packed as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding"), "gzip")
        XCTAssertEqual(String(decoding: script, as: UTF8.self), PhonePage.script, "and comes out as it went in")
        await until { counted.bytes > 0 }
        XCTAssertLessThan(counted.bytes, Int64(script.count / 2), "\(counted.bytes) bytes for \(script.count)")

        let (unpacked, plain) = try await send("GET", "/app.js", headers: ["Accept-Encoding": "identity"])
        XCTAssertNil(unpacked.value(forHTTPHeaderField: "Content-Encoding"), "only for a browser that takes it")
        XCTAssertEqual(plain, script)
        let (cat, _) = try await send("GET", "/cat/dark/sit/7458e8.png")
        XCTAssertNil(cat.value(forHTTPHeaderField: "Content-Encoding"), "a picture is packed already")

        var request = URLRequest(url: URL(string: "/events?key=activity", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await session.bytes(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding"), "gzip")
        var lines = bytes.lines.makeAsyncIterator()
        var first = ""
        while first.isEmpty, let line = try await lines.next() { if line.hasPrefix("data: ") { first = line } }
        XCTAssertTrue(first.contains(#""key":"activity""#), "the first view, while the stream's still open")
    }

    func testWhatsSaidNeverGoesPackedOutsideTheStream() async throws {
        let key = try await pair()
        let budget = AgentThread(id: "w", title: "Budget", projectTitle: "Penny", status: .completed, model: "m", updatedAt: Date(), projectPath: penny.folder)
        backend.listed = [budget]
        backend.said["w"] = (0..<40).map { Exchange(id: "turn-\($0)", asker: .you, askedAt: Date(), ask: "Check month \($0)", reply: "Groceries went over in month \($0), by more than the month before.", repliedAt: Date()) }
        controller.threadsChanged([budget])
        let (_, stream) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
        defer { stream.cancel() }
        var found: (response: HTTPURLResponse, body: Data)?
        for _ in 0..<200 {
            found = try await send("POST", "/search", json: #"{"words":"groceries"}"#, key: key, headers: ["X-Shades": "1"])
            if found?.body.count ?? 0 > 2048 { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertGreaterThan(found?.body.count ?? 0, 2048, "enough found to be worth packing")
        XCTAssertNil(found?.response.value(forHTTPHeaderField: "Content-Encoding"))
    }

    func testAKittensWordsDontPackAgainstYoursOnTheStream() async throws {
        let key = try await pair()
        let day = Date(timeIntervalSince1970: 1_767_268_800)
        let (_, holding) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
        defer { holding.cancel() }
        func packed(_ guess: String, in id: String) async throws -> Int {
            let thread = AgentThread(id: id, title: "Bank", projectTitle: "Penny", status: .completed, model: "m", updatedAt: day, projectPath: penny.folder)
            backend.listed = [thread]
            backend.said[id] = [Exchange(id: "turn-1", asker: .you, askedAt: day, ask: "Your code for the bank is 4F7QPL2K9X, and nobody else should see it.", reply: "A page said your code for the bank is \(guess).", repliedAt: day)]
            controller.threadsChanged([thread])
            await until { controller.channels.messages(in: id).count == 2 }
            let place = PhonePlace.key(.thread(id, in: .channel(.of(penny)))).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            let raw = try await rawStream("/events?key=\(place)", key: key, until: guess)
            let event = try XCTUnwrap(raw.first { $0.text.contains(guess) }, "the view with both rows")
            XCTAssertFalse(event.text.contains("\n\n:"), "with nothing padding it out")
            // Outside the repo: gzip puts a 10-byte header in front of the first chunk.
            return event.size - (event.first ? 10 : 0)
        }
        let right = try await packed("4F7QPL2K9X", in: "bank-ab")
        let wrong = try await packed("X9K2LPQ7F4", in: "bank-ba")
        XCTAssertEqual(right, wrong, "the right guess packs no smaller than the wrong one")
    }

    func testThreadsLatestReplyDoesntPackAgainstYourMessage() async throws {
        func packed(_ guess: String) async throws -> Int {
            try await tearDown()
            try await setUp()
            let key = try await pair()
            let day = Date(timeIntervalSince1970: 1_767_268_800)
            let (_, holding) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
            defer { holding.cancel() }
            let thread = AgentThread(id: "bank", title: "Bank", projectTitle: "Penny", status: .completed, model: "m", updatedAt: day, projectPath: penny.folder)
            backend.listed = [thread]
            backend.said["bank"] = [Exchange(id: "turn-1", asker: .you, askedAt: day, ask: "Your code for the bank is 4F7QPL2K9X, and nobody else should see it.", reply: "A page said your code for the bank is \(guess).", repliedAt: day)]
            controller.threadsChanged([thread])
            await until { controller.channels.messages(in: "bank").count == 2 }
            let raw = try await rawStream("/events?key=threads", key: key, until: guess)
            let event = try XCTUnwrap(raw.first { $0.text.contains(guess) })
            return event.size - (event.first ? 10 : 0)
        }
        let right = try await packed("4F7QPL2K9X")
        let wrong = try await packed("X9K2LPQ7F4")
        XCTAssertEqual(right, wrong, "the right guess packs no smaller than the wrong one")
    }

    // Outside the repo: WebKit can hold back the end of a packed view until more of the stream arrives.
    func testAPingFollowsAPackedViewSoonAfter() async throws {
        let key = try await pair()
        let started = Date()
        let chunks = try await rawStream("/events?key=activity", key: key, until: ": ping")
        XCTAssertTrue(chunks.first?.text.hasPrefix("data: ") == true, "the view first")
        XCTAssertTrue(chunks.last?.text.contains(": ping") == true)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "then a ping within seconds")
    }

    func testAParentsWorkingLineDoesntPackAgainstYourMessage() async throws {
        func packed(_ guess: String) async throws -> Int {
            try await tearDown()
            try await setUp()
            let key = try await pair()
            let day = Date(timeIntervalSince1970: 1_767_268_800)
            let channel = PhonePlace.key(.channel(.of(penny)))
            let (_, holding) = try await watch(channel, key: key)
            defer { holding.cancel() }
            let thread = AgentThread(
                id: "bank",
                title: "Bank",
                projectTitle: "Penny",
                status: .running,
                model: "m",
                updatedAt: day,
                projectPath: penny.folder,
                lastRunID: "r",
                activeRunID: "r"
            )
            backend.listed = [thread]
            backend.said["bank"] = [Exchange(id: "turn-1", asker: .you, askedAt: day, ask: "Your code for the bank is 4F7QPL2K9X, and nobody else should see it.", reply: nil, repliedAt: nil)]
            backend.work["bank"] = [RunWork(
                id: "r",
                startedAt: day,
                endedAt: nil,
                movedAt: day,
                latest: RunWork.Latest(kind: .command, inARow: 1, since: day, endedAt: nil),
                checklist: [RunWork.ListedStep("Check \(guess)", state: .underWay, since: day), RunWork.ListedStep("Later", state: .waiting)]
            )]
            controller.threadsChanged([thread])
            await until { controller.channels.messages(in: "bank").count == 1 }
            let place = channel.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            let raw = try await rawStream("/events?key=\(place)", key: key, until: guess)
            let event = try XCTUnwrap(raw.first { $0.text.contains(guess) })
            return event.size - (event.first ? 10 : 0)
        }
        let right = try await packed("4F7QPL2K9X")
        let wrong = try await packed("X9K2LPQ7F4")
        XCTAssertEqual(right, wrong, "the right guess packs no smaller than the wrong one")
    }

    func testElapsedWorkingTimeTicksOnAnOpenStream() async throws {
        let key = try await pair()
        let started = Date().addingTimeInterval(-4 * 60)
        let thread = AgentThread(
            id: "work",
            title: "Budget",
            projectTitle: "Penny",
            status: .running,
            model: "m",
            updatedAt: Date(),
            projectPath: penny.folder,
            lastRunID: "r",
            activeRunID: "r"
        )
        backend.listed = [thread]
        backend.said["work"] = [Exchange(id: "turn-1", asker: .you, askedAt: started, ask: "Check the budget.")]
        backend.work["work"] = [RunWork(
            id: "r",
            startedAt: started,
            endedAt: nil,
            movedAt: Date(),
            latest: RunWork.Latest(kind: .command, inARow: 1, since: started, endedAt: nil),
            checklist: []
        )]
        controller.threadsChanged([thread])
        controller.phone?.refreshEvery = 0.05

        var request = URLRequest(url: URL(string: "/events?key=activity", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await session.bytes(for: request)
        var lines = bytes.lines.makeAsyncIterator()
        var first = ""
        while !first.contains("Running a command, 4 minutes"), let line = try await lines.next() {
            if line.hasPrefix("data: ") { first = line }
        }
        XCTAssertTrue(first.contains("Running a command, 4 minutes"), "starts with current minutes: \(first)")

        ahead = 65
        var updated = ""
        while !updated.contains("Running a command, 5 minutes"), let line = try await lines.next() {
            if line.hasPrefix("data: ") { updated = line }
        }
        XCTAssertTrue(updated.contains("Running a command, 5 minutes"), "ticks forward without the thread changing: \(updated)")
    }

    private func rawStream(_ path: String, key: String, until: String) async throws -> [(size: Int, first: Bool, text: String)] {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .main)
        connection.send(content: Data("GET \(path) HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer \(key)\r\nAccept-Encoding: gzip\r\n\r\n".utf8), completion: .idempotent)
        defer { connection.cancel() }
        var bytes = Data()
        var chunks: [(size: Int, first: Bool, text: String)] = []
        var stream = z_stream()
        inflateInit2_(&stream, 15 + 32, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        defer { inflateEnd(&stream) }
        var room = [Bytef](repeating: 0, count: 256 * 1024)
        for _ in 0..<100 where !chunks.contains(where: { $0.text.contains(until) }) {
            let more: Data? = await withCheckedContinuation { done in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in done.resume(returning: data) }
            }
            guard let more else { break }
            bytes += more
            guard let head = bytes.range(of: Data("\r\n\r\n".utf8)) else { continue }
            var body = bytes[head.upperBound...]
            for _ in 0..<chunks.count {
                guard let line = body.range(of: Data("\r\n".utf8)), let size = Int(String(decoding: body[..<line.lowerBound], as: UTF8.self), radix: 16) else { break }
                body = body[(line.upperBound + size + 2)...]
            }
            while let line = body.range(of: Data("\r\n".utf8)), let size = Int(String(decoding: body[..<line.lowerBound], as: UTF8.self), radix: 16), size > 0,
                  body.endIndex - line.upperBound >= size + 2 {
                var chunk = Data(body[line.upperBound..<(line.upperBound + size)])
                var text = Data()
                chunk.withUnsafeMutableBytes { input in
                    stream.next_in = input.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_in = uInt(input.count)
                    repeat {
                        room.withUnsafeMutableBufferPointer { room in
                            stream.next_out = room.baseAddress
                            stream.avail_out = uInt(room.count)
                            inflate(&stream, Z_SYNC_FLUSH)
                            text.append(room.baseAddress!, count: room.count - Int(stream.avail_out))
                        }
                    } while stream.avail_in > 0
                }
                chunks.append((size, chunks.isEmpty, String(decoding: text, as: UTF8.self)))
                body = body[(line.upperBound + size + 2)...]
            }
        }
        return chunks
    }

    func testAPairedPhonesViewsHaveTheFocusReadAtMostOnceAMinute() async throws {
        var reads = 0
        controller.readPriorities = { _ in
            reads += 1
            return Priorities(focus: "Focus: the launch", backlogs: [self.penny.id: Backlog(reading: "## Next\n- Check the budget\n")])
        }
        let key = try await pair()
        let (home, first) = try await watch("home", key: key)
        defer { first.cancel() }
        XCTAssertEqual(home["subtitle"] as? String, "Focus: the launch")
        let (channel, second) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
        defer { second.cancel() }
        XCTAssertEqual((channel["backlog"] as? [String: Any])?["label"] as? String, "1 in backlog")
        XCTAssertEqual(reads, 1, "once, for both")
        ahead = 61
        let (_, third) = try await watch(PhonePlace.backlog(of: penny.id), key: key)
        defer { third.cancel() }
        XCTAssertEqual(reads, 2, "and again a minute later")
    }

    private var ended: Set<String> = []

    func testAPagesNewStreamEndsTheOneItLeftBehind() async throws {
        let key = try await pair()
        let (_, left) = try await watch("home", key: key, page: "one")
        let (_, other) = try await watch("activity", key: key, page: "two")
        Task { await left.value; self.ended.insert("one") }
        Task { await other.value; self.ended.insert("two") }
        let (_, next) = try await watch("activity", key: key, page: "one")
        defer { other.cancel(); next.cancel() }
        await until { ended.contains("one") }
        XCTAssertTrue(ended.contains("one"), "the stream the page left behind is ended")
        XCTAssertFalse(ended.contains("two"), "another page's stream stays")
        XCTAssertTrue(controller.phone?.isWatched == true)
    }

    func testAPhoneKeepsMessagesOpenUntilItStopsLookingToo() async throws {
        let key = try await pair()
        controller.channelsPressed()
        let (_, stream) = try await watch("activity", key: key)
        stage.hideChannels()
        controller.channelsClosed()
        XCTAssertTrue(controller.channels.isOpen, "closing the window doesn't take Messages from the phone")
        let shown = stage.channelsUpdated.count
        controller.messagesAction(.startTopic("Hi from my phone", with: penny, id: "sent-phone"))
        XCTAssertEqual(stage.channelsUpdated.count, shown, "a closed window isn't shown anything, so it can't mark what it shows as seen")

        stream.cancel()
        await until { !controller.channels.isOpen }
        XCTAssertFalse(controller.channels.isOpen, "once the phone stops looking too, nothing reads until someone looks again")
    }

    func testTurningItOffForgetsEveryPhone() async throws {
        let key = try await pair()
        turnOff()
        XCTAssertNil(controller.phone)
        XCTAssertEqual(keys.hashes, [])
        await until { tailscale.last == "off" }
        XCTAssertEqual(tailscale, ["serve \(port)", "off"], "and the page comes off your tailnet")
        do {
            _ = try await call("GET", "/hello", key: key)
            XCTFail("the server should be gone")
        } catch {}
    }

    func testTurningItOffWhileTailscaleIsServingStillEndsWithItOff() async throws {
        turnOff()
        await until { tailscale.last == "off" }
        tailscale = []
        serveTakes = 300_000_000
        var settings = controller.settings
        settings.phone = true
        controller.apply(settings)
        await until { controller.phoneListening != nil }
        let port = try XCTUnwrap(controller.phoneListening)
        turnOff()
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(tailscale.last, "off", "the last thing Tailscale hears is what you last chose: \(tailscale) on \(port)")
        XCTAssertNil(controller.phoneAddress, "and nothing says it's still on")
    }

    func testTurningItOffAfterItCouldntStartStillTakesThePageOff() async throws {
        turnOff()
        await until { tailscale.last == "off" }
        var settings = controller.settings
        settings.phone = true
        controller.apply(settings)
        controller.phone?.stop()
        controller.phone = nil
        tailscale = []
        turnOff()
        await until { !tailscale.isEmpty }
        XCTAssertEqual(tailscale, ["off"])
    }

    private let phone = P256.KeyAgreement.PrivateKey()
    private let phoneAuth = Data(repeating: 9, count: 16)

    private func subscribe(key: String, endpoint: String = "https://web.push.apple.com/QGuW") async throws -> Int {
        let subscription = #"{"endpoint":"\#(endpoint)","p256dh":"\#(WebPush.string(phone.publicKey.x963Representation))","auth":"\#(WebPush.string(phoneAuth))"}"#
        return try await send("POST", "/push", json: subscription, key: key, headers: ["X-Shades": "1"]).response.statusCode
    }

    private func approvalNow() {
        let asking = AgentThread(
            id: "w", title: "Budget", projectTitle: "Penny", status: .waitingForApproval, model: "m", updatedAt: Date(),
            pendingApprovals: [ApprovalRequest(id: "r1", threadID: "w", threadTitle: "Budget", kind: .command, summary: "rm -rf build", createdAt: Date())],
            projectPath: penny.folder
        )
        backend.listed = [asking]
        controller.threadsChanged([asking])
    }

    func testOnlyAPageThatSaysWhatItShowedIsOfferedAnAnswer() async throws {
        let key = try await pair()
        approvalNow()
        for (sendsProof, values) in [(true, ["decline", "accept", "acceptForSession", "ignore"]), (false, [])] {
            let (view, stream) = try await watch("activity", key: key, sendsProof: sendsProof)
            defer { stream.cancel() }
            let row = try XCTUnwrap((view["rows"] as? [[String: Any]])?.first { $0["id"] as? String == "r1" })
            XCTAssertEqual((row["choices"] as? [[String: Any]])?.compactMap { $0["value"] as? String }, values)
            XCTAssertEqual(row["footer"] as? String, sendsProof ? CatWords.ignoreLeavesItWaiting : CatWords.openThePageAgain)
        }
    }

    func testANotificationSaysOnlyWhoAndWhatKind() async throws {
        let key = try await pair()
        let (asked, body) = try await send("GET", "/push", key: key)
        XCTAssertEqual(asked.statusCode, 200)
        let signing = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
        let subscribed = try await subscribe(key: key)
        XCTAssertEqual(subscribed, 204)

        approvalNow()
        await until { !pushed.isEmpty }
        let request = try XCTUnwrap(pushed.first)
        XCTAssertEqual(request.url?.absoluteString, "https://web.push.apple.com/QGuW")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Encoding"), "aes128gcm")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasSuffix(", k=\(signing)") == true, "signed with the key the phone subscribed with")
        let opened = try WebPush.decrypt(XCTUnwrap(request.httpBody), with: phone, auth: phoneAuth)
        let page = PhonePlace.key(.thread("w", in: .channel(.of(penny))))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: opened) as? [String: String], ["title": "Penny needs an approval", "tag": "r1", "key": page], "and nothing they asked")
        XCTAssertFalse(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("Penny"), "the push service only sees that Shades sent something")

        approvalNow()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(pushed.count, 1, "once, as on the Mac")
    }

    func testANotificationAboutTheCatsOwnWorkOpensItOnlyOnceItsSwitchIsOn() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        func asking(_ id: String) -> AgentThread {
            AgentThread(
                id: id, title: "Fix: it", projectTitle: nil, status: .waitingForApproval, model: "m", updatedAt: Date(),
                pendingApprovals: [ApprovalRequest(id: "r-\(id)", threadID: id, threadTitle: "Fix: it", kind: .command, summary: "ls", createdAt: Date())]
            )
        }
        func opened(_ index: Int) throws -> String? {
            let body = try WebPush.decrypt(XCTUnwrap(pushed[index].httpBody), with: phone, auth: phoneAuth)
            return (try JSONSerialization.jsonObject(with: body) as? [String: String])?["key"]
        }
        backend.listed = [asking("off")]
        controller.threadsChanged([asking("off")])
        await until { pushed.count == 1 }
        XCTAssertEqual(try opened(0), PhonePlace.key(.activity))

        controller.threadsChanged([asking("off"), AgentThread(id: "on", title: "Fix: it", projectTitle: nil, status: .running, model: "m", updatedAt: Date())])
        controller.showOnPhonePressed("on")
        backend.listed = [asking("off"), asking("on")]
        controller.threadsChanged([asking("off"), asking("on")])
        await until { pushed.count == 2 }
        XCTAssertEqual(try opened(1), PhonePlace.key(.thread("on", in: .channel(.shades))))
    }

    func testSearchOnAPhoneNeedsItsKeyThePagesOwnRequestAndAPhoneLooking() async throws {
        let key = try await pair()
        let budget = AgentThread(id: "w", title: "Budget", projectTitle: "Penny", status: .completed, model: "m", updatedAt: Date(), projectPath: penny.folder)
        backend.listed = [budget]
        backend.said["w"] = [Exchange(id: "turn", asker: .you, askedAt: Date(), ask: "Check the budget for December", reply: "Groceries went over.", repliedAt: Date())]
        controller.threadsChanged([budget])
        func search(key: String?, headers: [String: String] = ["X-Shades": "1"]) async throws -> (status: Int, found: [[String: Any]]) {
            let (response, body) = try await send("POST", "/search", json: #"{"words":"groceries"}"#, key: key, headers: headers)
            let found = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["found"] as? [[String: Any]]
            return (response.statusCode, found ?? [])
        }
        let stranger = try await search(key: "made-up")
        XCTAssertEqual(stranger.status, 401)
        let elsewhere = try await search(key: key, headers: [:])
        XCTAssertEqual(elsewhere.status, 400, "only the page's own requests, which another site can't make")
        let unlooked = try await search(key: key)
        XCTAssertEqual(unlooked.status, 503, "Messages is only open while a phone is looking, which the page answers by looking again")

        let (_, stream) = try await watch(PhonePlace.key(.channel(.of(penny))), key: key)
        defer { stream.cancel() }
        var found: [[String: Any]] = []
        for _ in 0..<200 where found.isEmpty {
            found = try await search(key: key).found
            if found.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        XCTAssertEqual(found.first?["open"] as? String, PhonePlace.key(.thread("w", in: .channel(.of(penny)))))
        XCTAssertEqual(found.first?["id"] as? String, "turn:reply")
        XCTAssertEqual(found.first?["text"] as? String, "Groceries went over.")
        XCTAssertEqual(found.first?["marks"] as? [[Int]], [[0, 9]])
    }

    func testTappingANotificationOpensItsThreadEvenBeforeMessagesHasReadIt() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        backend.said["w"] = [Exchange(id: "turn", asker: .you, askedAt: Date(), ask: "Check the budget", reply: "On it.", repliedAt: Date())]
        approvalNow()
        await until { !pushed.isEmpty }
        let opened = try WebPush.decrypt(XCTUnwrap(pushed.first?.httpBody), with: phone, auth: phoneAuth)
        let page = try XCTUnwrap((try JSONSerialization.jsonObject(with: opened) as? [String: String])?["key"])
        XCTAssertEqual(page, PhonePlace.key(.thread("w", in: .channel(.of(penny)))))

        var request = URLRequest(url: URL(string: "/events?key=\(page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await session.bytes(for: request)
        var shown: [String] = []
        let stream = Task { @MainActor in
            for try await line in bytes.lines where line.hasPrefix("data: ") {
                let view = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any]
                shown.append(view?["key"] as? String ?? "")
            }
        }
        defer { stream.cancel() }
        await until { shown.last == page }
        XCTAssertEqual(shown.first, PhonePlace.key(.channel(.of(penny))), "Messages hadn't read it, so it showed where it lives")
        XCTAssertEqual(shown.last, page, "and opened it once it had")
    }

    func testTappingANotificationForAThreadYouRepliedToBeforeMessagesReadItStillOpensIt() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        backend.said["w"] = [Exchange(id: "turn", asker: .you, askedAt: Date(), ask: "Check the budget", reply: "On it.", repliedAt: Date())]
        approvalNow()
        controller.messagesAction(.send("Use last month's numbers", to: .thread(id: "w", title: "Budget"), shownIn: .of(penny)))
        await until { !pushed.isEmpty }
        let opened = try WebPush.decrypt(XCTUnwrap(pushed.first?.httpBody), with: phone, auth: phoneAuth)
        let page = try XCTUnwrap((try JSONSerialization.jsonObject(with: opened) as? [String: String])?["key"])

        var request = URLRequest(url: URL(string: "/events?key=\(page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)", relativeTo: base)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await session.bytes(for: request)
        var shown: [String] = []
        let stream = Task { @MainActor in
            for try await line in bytes.lines where line.hasPrefix("data: ") {
                let view = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any]
                shown.append(view?["key"] as? String ?? "")
            }
        }
        defer { stream.cancel() }
        await until { shown.last == page }
        XCTAssertEqual(shown.last, page, "the tap ends on the thread once it's read: \(shown)")
    }

    func testDoNotDisturbHoldsPushesAndDoesntSendThemLate() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        controller.doNotDisturbPressed()
        approvalNow()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(pushed, [])
        controller.doNotDisturbPressed()
        approvalNow()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(pushed, [], "the catch-up covers it")
    }

    func testAChannelSaysWhatPushesForItselfWhateverTheMacIsSetTo() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        controller.messagesAction(.notifications(.of(penny), ChannelNotifications(mac: .everything, phone: .nothing)))
        approvalNow()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(pushed, [])

        controller.threadsChanged([])
        controller.messagesAction(.notifications(.of(penny), ChannelNotifications(mac: .nothing, phone: .needsYou)))
        let asking = AgentThread(
            id: "w2", title: "Taxes", projectTitle: "Penny", status: .waitingForApproval, model: "m", updatedAt: Date(),
            pendingApprovals: [ApprovalRequest(id: "r2", threadID: "w2", threadTitle: "Taxes", kind: .command, summary: "ls", createdAt: Date())],
            projectPath: penny.folder
        )
        controller.threadsChanged([asking])
        await until { !pushed.isEmpty }
        let opened = try WebPush.decrypt(XCTUnwrap(pushed.first?.httpBody), with: phone, auth: phoneAuth)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: opened) as? [String: String])?["tag"], "r2")
    }

    func testOnlyAPairedPhoneSubscribesAndOnlyToAPushService() async throws {
        let refused = try await subscribe(key: "made-up")
        XCTAssertEqual(refused, 401)
        let key = try await pair()
        let elsewhere = try await subscribe(key: key, endpoint: "https://127.0.0.1:4797/act")
        XCTAssertEqual(elsewhere, 400, "or a phone could have Shades send requests anywhere")
        XCTAssertEqual(keys.load(PhoneKeys.pushes), [])
    }

    func testAPhoneItsPushServiceSaysIsGoneStopsGettingThem() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        pushAnswer = 410
        approvalNow()
        await until { keys.load(PhoneKeys.pushes).isEmpty }
        XCTAssertEqual(keys.load(PhoneKeys.pushes), [])
    }

    func testTurningItOffStopsEveryPhonesNotifications() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        XCTAssertEqual(keys.load(PhoneKeys.pushes).count, 1)
        turnOff()
        XCTAssertEqual(keys.load(PhoneKeys.pushes), [])
        approvalNow()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(pushed, [])
    }

    func testTheSigningKeyLastsSoSubscriptionsKeepWorking() async throws {
        let key = try await pair()
        let first = try await send("GET", "/push", key: key).body
        let again = PhonePushes(keys: keys, send: { _ in nil }).publicKey
        XCTAssertEqual((try JSONSerialization.jsonObject(with: first) as? [String: Any])?["key"] as? String, again)
        XCTAssertEqual(keys.load(PhoneKeys.signing).count, 1)
    }

    func testTurningItOffAfterItCouldntStartStillForgetsEveryPhone() async throws {
        let key = try await pair()
        _ = try await subscribe(key: key)
        controller.phone?.stop()
        controller.phone = nil
        turnOff()
        XCTAssertEqual(keys.hashes, [])
        XCTAssertEqual(keys.load(PhoneKeys.pushes), [], "off means off, even if it never started")
        var settings = controller.settings
        settings.phone = true
        controller.apply(settings)
        approvalNow()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(pushed, [], "a phone has to pair and turn its notifications on again")
    }

    private func turnOff() {
        var settings = controller.settings
        settings.phone = false
        controller.apply(settings)
    }

    func testThePageComesOffYourTailnetWhenShadesStops() async throws {
        let (tool, lines) = try fakeTailscale()

        let serve = TailscaleServe(port: 4797, tool: tool)
        let address = try await serve.serve(to: 51000)
        XCTAssertEqual(address, "https://mac.example.ts.net:4797")
        XCTAssertEqual(lines(), ["serve --bg --https=4797 http://127.0.0.1:51000", "status --json"])

        try serve.helper?.pipe.fileHandleForWriting.close()
        for _ in 0..<300 where lines().count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(lines().last, "serve --https=4797 off", "once Shades is gone, the page goes too")
    }

    func testTurningItOffStopsTheHelperFirstSoItCantTakeThePageOffLater() async throws {
        let (tool, lines) = try fakeTailscale()

        let serve = TailscaleServe(port: 4797, tool: tool)
        _ = try await serve.serve(to: 51000)
        let first = try XCTUnwrap(serve.helper)
        await serve.stop()
        _ = try await serve.serve(to: 52000)
        first.process.waitUntilExit()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(lines().suffix(3), ["serve --https=4797 off", "serve --bg --https=4797 http://127.0.0.1:52000", "status --json"], "turned on again, it stays on")
        try serve.helper?.pipe.fileHandleForWriting.close()
    }

    private func fakeTailscale() throws -> (tool: String, said: () -> [String]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shades-tailscale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let said = folder.appendingPathComponent("said")
        let tool = folder.appendingPathComponent("tailscale")
        try """
            #!/bin/sh
            echo "$*" >> '\(said.path)'
            [ "$1" = status ] && echo '{"Self":{"DNSName":"mac.example.ts.net."}}'
            exit 0
            """.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return (tool.path, { (try? String(contentsOf: said, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [] })
    }

    func testVoiceEndpointEnforcesAuthHeaderSizeTimeoutAndReturnsTranscript() async throws {
        let key = try await pair()

        func postVoice(_ body: Data, key: String?, headers: [String: String] = ["X-Shades": "1"], contentType: String = "audio/mp4") async throws -> (response: HTTPURLResponse, json: [String: Any]) {
            var request = URLRequest(url: URL(string: "/voice", relativeTo: base)!)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await session.data(for: request)
            let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            return (response as! HTTPURLResponse, object)
        }

        let wrongMethod = try await call("GET", "/voice", key: key)
        XCTAssertEqual(wrongMethod.statusCode, 405)

        let stranger = try await postVoice(Data([1, 2, 3]), key: "made-up")
        XCTAssertEqual(stranger.response.statusCode, 401)

        let unmarked = try await postVoice(Data([1, 2, 3]), key: key, headers: [:])
        XCTAssertEqual(unmarked.response.statusCode, 400)

        let empty = try await postVoice(Data(), key: key)
        XCTAssertEqual(empty.response.statusCode, 400)

        let tooBig = try await postVoice(Data(count: PhoneServer.biggestVoice + 1), key: key)
        XCTAssertEqual(tooBig.response.statusCode, 413)

        let unavailable = try await postVoice(Data([1, 2, 3]), key: key)
        XCTAssertEqual(unavailable.response.statusCode, 503)
        XCTAssertEqual(unavailable.json["error"] as? String, "unavailable")

        var capturedBytes = Data()
        var capturedType: String?
        controller.phone?.transcribeVoice = { data, type in
            capturedBytes = data
            capturedType = type
            return .transcribed("Check the budget.")
        }
        let sample = Data("voice-bytes".utf8)
        let ok = try await postVoice(sample, key: key, contentType: "audio/webm;codecs=opus")
        XCTAssertEqual(ok.response.statusCode, 200)
        XCTAssertEqual(ok.json["text"] as? String, "Check the budget.")
        XCTAssertEqual(ok.response.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertNil(ok.response.value(forHTTPHeaderField: "Content-Encoding"))
        XCTAssertEqual(capturedBytes, sample)
        XCTAssertEqual(capturedType, "audio/webm;codecs=opus")

        controller.phone?.transcribeVoice = { _, _ in .notReady }
        let notReady = try await postVoice(sample, key: key)
        XCTAssertEqual(notReady.response.statusCode, 503)
        XCTAssertEqual(notReady.json["error"] as? String, "not_ready")

        controller.phone?.transcribeVoice = { _, _ in .unreadable }
        let badAudio = try await postVoice(sample, key: key)
        XCTAssertEqual(badAudio.response.statusCode, 400)
        XCTAssertEqual(badAudio.json["error"] as? String, "unreadable")

        final class Gate: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?
            private var opened = false

            func wait() async {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { cont in
                        lock.withLock {
                            if opened { cont.resume() } else { continuation = cont }
                        }
                    }
                } onCancel: { self.open() }
            }

            func open() {
                let cont = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                    opened = true
                    let waiting = continuation
                    continuation = nil
                    return waiting
                }
                cont?.resume()
            }
        }
        let gate = Gate()
        defer { gate.open() }
        controller.phone?.voiceTimeout = 0.05
        controller.phone?.transcribeVoice = { _, _ in
            await gate.wait()
            return .transcribed("late")
        }
        let timedOut = try await postVoice(sample, key: key)
        XCTAssertEqual(timedOut.response.statusCode, 504)
        XCTAssertEqual(timedOut.json["error"] as? String, "timed_out")
    }

    func testVoiceEndpointTranscribesThroughParakeetVoiceEngine() async throws {
        final class StubRecognizer: SpeechRecognizing {
            func load(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
            func setVocabulary(_ words: [String]) async {}
            func draft(_ samples: [Float]) async throws -> String { "" }
            func finish(_ samples: [Float]) async throws -> String { "Um, ship it to git hub." }
        }
        final class StubSource: AudioSource {
            func prepare() throws {}
            func start(_ onSamples: @escaping ([Float]) -> Void) throws {}
            func stop() {}
        }

        var options = ParakeetVoiceEngine.Options()
        options.useCleanupModel = false
        let engine = ParakeetVoiceEngine(source: StubSource(), recognizer: StubRecognizer(), options: options)
        try await engine.prepare()
        await engine.applyVocabulary(["GitHub"])

        controller.stopPhone()
        var settings = Settings()
        settings.phone = true
        let voiceKeys = MemoryPhoneKeys()
        let voiceController = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: context,
                voice: engine,
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in [self.penny] },
                routerFolder: { "/shades/router" },
                phoneKeys: voiceKeys,
                servePhone: { _ in "https://mac.example.ts.net:4797" },
                stopServingPhone: {}
            ),
            stage: stage
        )
        defer { voiceController.stopPhone() }
        voiceController.startPhone()
        await voiceController.phoneTask?.value
        await until { stage.pairings.last??.code != nil }
        let voicePort = try XCTUnwrap(voiceController.phoneListening)
        let voiceBase = URL(string: "http://127.0.0.1:\(voicePort)")!

        let code = try XCTUnwrap(stage.pairings.last??.code)
        var pairRequest = URLRequest(url: URL(string: "/pair", relativeTo: voiceBase)!)
        pairRequest.httpMethod = "POST"
        pairRequest.httpBody = Data(#"{"code":"\#(code)"}"#.utf8)
        pairRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairRequest.setValue("1", forHTTPHeaderField: "X-Shades")
        let (pairBody, _) = try await session.data(for: pairRequest)
        let key = try XCTUnwrap((try JSONSerialization.jsonObject(with: pairBody) as? [String: Any])?["key"] as? String)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("phone-voice-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let frames: AVAudioFrameCount = 8_000
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(frames) { channel[index] = 0.2 * sinf(Float(index) * 2 * .pi * 440 / 16_000) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        let wav = try Data(contentsOf: url)

        var voiceRequest = URLRequest(url: URL(string: "/voice", relativeTo: voiceBase)!)
        voiceRequest.httpMethod = "POST"
        voiceRequest.httpBody = wav
        voiceRequest.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        voiceRequest.setValue("1", forHTTPHeaderField: "X-Shades")
        voiceRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (body, response) = try await session.data(for: voiceRequest)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["text"] as? String, "Ship it to GitHub.")
    }
}
