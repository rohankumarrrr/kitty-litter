import AppKit
import Foundation
import Network
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class Wave3MobilePerfBenchTests: XCTestCase {
    private func bench(_ name: String, rounds: Int = 7, _ body: () -> Int) {
        var samples: [Double] = []
        var work = 0
        for _ in 0..<rounds {
            let start = DispatchTime.now().uptimeNanoseconds
            work = body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        print(String(format: "BENCH %@ median=%.2fms min=%.2fms max=%.2fms n=%d work=%d", name, sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count, work))
        XCTAssertGreaterThan(work, 0)
    }

    private func benchAsync(_ name: String, rounds: Int = 7, _ body: () async throws -> Int) async throws {
        var samples: [Double] = []
        var work = 0
        for _ in 0..<rounds {
            let start = DispatchTime.now().uptimeNanoseconds
            work = try await body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        print(String(format: "BENCH %@ median=%.2fms min=%.2fms max=%.2fms n=%d work=%d", name, sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count, work))
        XCTAssertGreaterThan(work, 0)
    }

    private func realisticBook(now: Date) -> ChannelBook {
        let kittens = Demo.kittens
        let threads = DemoBusy.threads
        let talks = Set(threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        var schedules: [ScheduledTask] = []
        for (kIndex, kitten) in kittens.enumerated() {
            for rIndex in 0..<4 {
                schedules.append(ScheduledTask(
                    id: "w3-sched-\(kIndex)-\(rIndex)",
                    title: "\(kitten.name): Routine \(rIndex)",
                    projectID: "proj-\(kIndex)",
                    projectPath: kitten.folder,
                    enabled: true,
                    schedule: .interval(everyMs: 3_600_000),
                    threadID: nil,
                    nextRunAt: now.addingTimeInterval(1800),
                    lastRunAt: now.addingTimeInterval(-1800),
                    lastRunStatus: .succeeded
                ))
            }
        }
        let record = WorkRecord(schedules: schedules)
        var waiting = Waiting()
        waiting.approvals = (0..<4).map { index in
            let kitten = kittens[index % kittens.count]
            let threadID = threads.first(where: { $0.projectPath == kitten.folder })?.id ?? "t-\(index)"
            return ApprovalRequest(id: "w3-appr-\(index)", threadID: threadID, threadTitle: "Approval \(index)", kind: .command, summary: "swift test --filter Suite\(index)", createdAt: now.addingTimeInterval(-Double(index + 1) * 120))
        }
        waiting.reports = (0..<6).map { index in
            let kitten = kittens[index % kittens.count]
            let threadID = threads.first(where: { $0.projectPath == kitten.folder })?.id ?? "t-\(index)"
            return InboxEntry(id: "w3-rep-\(index)", kind: index < 3 ? .decision : .shipped, text: "Finished step **\(index)** and checked `swift test`.", threadID: threadID, threadTitle: "Report \(index)", at: now.addingTimeInterval(-Double(index + 1) * 300))
        }
        return ChannelBook.build(
            kittens: kittens,
            threads: threads,
            transcripts: DemoBusy.transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            withShades: talks,
            record: record,
            now: now,
            said: { $0 }
        )
    }

    func testBenchmarkServerStaticAssetsAndKeepAlive() async throws {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        let book = realisticBook(now: now)
        let keys = MemoryPhoneKeys()
        let link = PhoneLink(
            keys: keys,
            grace: 0,
            hold: { book },
            release: {},
            act: { _ in },
            sendPush: { _ in nil },
            now: { now }
        )
        let port = try await link.start(port: 0)
        defer { link.stop() }
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let paths = ["/", "/app.css", "/app.js", "/icon.png", "/manifest.json", "/sw.js"]

        let coldConfig = URLSessionConfiguration.ephemeral
        coldConfig.httpShouldSetCookies = false
        coldConfig.urlCache = nil
        coldConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: coldConfig)
        defer { session.invalidateAndCancel() }

        var etags: [String: String] = [:]
        try await benchAsync("phone_server_boot_burst_6_assets", rounds: 7) {
            var totalBytes = 0
            for path in paths {
                var request = URLRequest(url: URL(string: path, relativeTo: base)!)
                request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
                let (data, response) = try await session.data(for: request)
                let http = try XCTUnwrap(response as? HTTPURLResponse)
                XCTAssertEqual(http.statusCode, 200)
                if let tag = http.value(forHTTPHeaderField: "ETag") { etags[path] = tag }
                totalBytes += data.count
            }
            return totalBytes
        }

        if !etags.isEmpty {
            try await benchAsync("phone_server_boot_burst_304", rounds: 7) {
                var count = 0
                for path in paths {
                    var request = URLRequest(url: URL(string: path, relativeTo: base)!)
                    request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
                    if let tag = etags[path] { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
                    let (_, response) = try await session.data(for: request)
                    let http = try XCTUnwrap(response as? HTTPURLResponse)
                    if http.statusCode == 304 || http.statusCode == 200 { count += 1 }
                }
                return count
            }
        }

        let catPaths = (0..<10).map { "/cat/dark/sit/\(String(format: "%06x", 0x550000 + $0 * 0x1111)).png" }
        try await benchAsync("phone_server_10_cats_http", rounds: 5) {
            var totalBytes = 0
            for path in catPaths {
                let (data, response) = try await session.data(from: URL(string: path, relativeTo: base)!)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                totalBytes += data.count
            }
            return totalBytes
        }
    }

    func testBenchmarkGzipViewAndCat() {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        MessagesInk.picture = DemoPicture.jpeg
        defer { MessagesInk.picture = nil }

        let book = realisticBook(now: now)
        let steve = Demo.kittens[0]
        let longKey = PhonePlace.key(.thread(DemoBusy.longThread, in: .channel(.of(steve))))
        let steveKey = PhonePlace.key(.channel(.of(steve)))

        let longPlace = PhonePlace(longKey, in: book)
        let longView = PhoneView(longPlace, in: book, now: now)
        let fullParts = longView.parts()
        XCTAssertGreaterThan(longView.rows.count, 250)

        var updatedBook = book
        if var thread = updatedBook.threads[DemoBusy.longThread] {
            let reply = ChannelMessage(
                exchangeID: "w3-delta",
                kind: .reply,
                speaker: .kitten(steve.id),
                text: "Just shipped the latest optimization pass.",
                at: now.addingTimeInterval(5),
                threadID: DemoBusy.longThread,
                threadTitle: thread.title
            )
            thread.replies.append(reply)
            updatedBook.threads[DemoBusy.longThread] = thread
        }
        let nextLongView = PhoneView(PhonePlace(longKey, in: updatedBook), in: updatedBook, now: now.addingTimeInterval(5))
        let deltaView = nextLongView.since(longView)
        let deltaParts = deltaView.parts()

        var fullPackedBytes = 0
        bench("gzip_packed_300rows_full", rounds: 7) {
            let gzip = Gzip()
            let packed = gzip.packed(fullParts)
            fullPackedBytes = packed.count
            return packed.count
        }
        var deltaPackedBytes = 0
        bench("gzip_packed_300rows_delta", rounds: 7) {
            let gzip = Gzip()
            let packed = gzip.packed(deltaParts)
            deltaPackedBytes = packed.count
            return packed.count
        }
        print("BYTES full_raw=\(fullParts.reduce(0) { $0 + $1.count }) full_gzip=\(fullPackedBytes) delta_raw=\(deltaParts.reduce(0) { $0 + $1.count }) delta_gzip=\(deltaPackedBytes)")

        bench("phone_view_long_300rows_init", rounds: 7) {
            let view = PhoneView(PhonePlace(longKey, in: book), in: book, now: now)
            return view.rows.count
        }
        bench("phone_view_long_300rows_init_since_parts", rounds: 7) {
            let view = PhoneView(PhonePlace(longKey, in: updatedBook), in: updatedBook, now: now.addingTimeInterval(5))
            let parts = view.since(longView).parts()
            return parts.reduce(0) { $0 + $1.count }
        }
        bench("phone_view_screens_activity_kitten_threads", rounds: 7) {
            let a = PhoneView(PhonePlace("activity", in: book), in: book, now: now)
            let k = PhoneView(PhonePlace(steveKey, in: book), in: book, now: now)
            let t = PhoneView(PhonePlace("threads", in: book), in: book, now: now)
            return a.rows.count + k.rows.count + t.rows.count
        }

        var colorCounter = 0x100000
        bench("phone_cat_png_20_uncached", rounds: 7) {
            var bytes = 0
            for _ in 0..<20 {
                colorCounter += 1
                let hex = String(format: "%06x", colorCounter & 0xffffff)
                let data = PhoneCat.png(at: "/cat/dark/sit/\(hex).png")
                bytes += data?.count ?? 0
            }
            return bytes
        }
    }

    func testBenchmarkMobileJSRenderDeltaAndSwitching() throws {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        let book = realisticBook(now: now)
        let steve = Demo.kittens[0]
        let steveKey = PhonePlace.key(.channel(.of(steve)))
        let longKey = PhonePlace.key(.thread(DemoBusy.longThread, in: .channel(.of(steve))))

        func encode(_ view: PhoneView) -> String {
            String(decoding: (try? JSONEncoder().encode(view)) ?? Data(), as: UTF8.self)
        }
        let homeJSON = encode(PhoneView(PhonePlace(PhonePlace.home, in: book), in: book, now: now))
        let activityJSON = encode(PhoneView(PhonePlace("activity", in: book), in: book, now: now))
        let steveJSON = encode(PhoneView(PhonePlace(steveKey, in: book), in: book, now: now))
        let threadsJSON = encode(PhoneView(PhonePlace("threads", in: book), in: book, now: now))
        let longView = PhoneView(PhonePlace(longKey, in: book), in: book, now: now)
        let longJSON = encode(longView)

        var updatedBook = book
        if var thread = updatedBook.threads[DemoBusy.longThread] {
            thread.replies.append(ChannelMessage(
                exchangeID: "w3-js-delta",
                kind: .reply,
                speaker: .kitten(steve.id),
                text: "Updated delta reply for JS benchmark.",
                at: now.addingTimeInterval(5),
                threadID: DemoBusy.longThread,
                threadTitle: thread.title
            ))
            updatedBook.threads[DemoBusy.longThread] = thread
        }
        let nextLongView = PhoneView(PhonePlace(longKey, in: updatedBook), in: updatedBook, now: now.addingTimeInterval(5))
        let deltaJSON = encode(nextLongView.since(longView))

        let views: [String: String] = [
            PhonePlace.home: homeJSON,
            "activity": activityJSON,
            steveKey: steveJSON,
            "threads": threadsJSON,
            longKey: longJSON,
        ]
        let phone = PhoneScript(at: longKey)
        phone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events": return .stream(views[request.query["key"] ?? PhonePlace.home] ?? homeJSON)
            case "/act": return .json([:])
            default: return .status(404)
            }
        }
        phone.settle()
        XCTAssertEqual(phone.errors, [])

        bench("phone_js_show_300rows_initial", rounds: 5) {
            phone.run("view = null; $('rows').replaceChildren(); show(JSON.parse(\(DemoPhone.quoted(longJSON))));")
            return phone.read("document.querySelectorAll('#rows .bubble').length") as? Int ?? 0
        }

        phone.run("received = JSON.parse(\(DemoPhone.quoted(longJSON))); view = null; $('rows').replaceChildren(); show(received);")
        bench("phone_js_delta_300rows_sse_update", rounds: 7) {
            phone.run("received = JSON.parse(\(DemoPhone.quoted(longJSON))); show(whole(JSON.parse(\(DemoPhone.quoted(deltaJSON)))));")
            return phone.read("document.querySelectorAll('#rows .bubble').length") as? Int ?? 0
        }

        phone.run("window.__base = JSON.parse(\(DemoPhone.quoted(longJSON))); received = window.__base; view = null; $('rows').replaceChildren(); show(received);")
        bench("phone_js_delta_300rows_sse_incremental", rounds: 7) {
            phone.run("received = window.__base; show(whole(JSON.parse(\(DemoPhone.quoted(deltaJSON)))));")
            return phone.read("$('rows').children.length") as? Int ?? 0
        }

        bench("phone_js_switch_cycle_5_screens", rounds: 5) {
            for target in ["activity", steveKey, "threads", longKey, steveKey] {
                phone.run("go(\(DemoPhone.quoted(target)), 'push')")
                phone.settle()
            }
            return phone.read("document.querySelectorAll('#rows > *').length") as? Int ?? 0
        }
        XCTAssertEqual(phone.errors, [])
    }

    func testBenchmarkWKWebViewBuildSwitchAndPaint() async throws {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        let book = realisticBook(now: now)
        let steve = Demo.kittens[0]
        let steveKey = PhonePlace.key(.channel(.of(steve)))
        let longKey = PhonePlace.key(.thread(DemoBusy.longThread, in: .channel(.of(steve))))

        let keys = MemoryPhoneKeys()
        let link = PhoneLink(keys: keys, grace: 0, hold: { book }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { now })
        let port = try await link.start(port: 0)
        defer { link.stop() }
        let pairing = link.door.openPairing(now: now)
        let phone = DemoPhone()
        defer { phone.close() }
        phone.open(URL(string: "http://127.0.0.1:\(port)/?key=\(longKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)#pair=\(pairing.code)")!)
        let loaded = await until(seconds: 15) { await phone.run("document.querySelectorAll('#rows .bubble').length > 250") == "1" }
        XCTAssertTrue(loaded)

        let buildSummary = await phone.run("""
            (() => {
                const builds = [];
                const shown = view;
                for (let round = 0; round < 5; round++) {
                    view = null;
                    $('rows').replaceChildren();
                    document.body.offsetHeight;
                    const start = performance.now();
                    show(shown);
                    document.body.offsetHeight;
                    builds.push(performance.now() - start);
                }
                builds.sort((a, b) => a - b);
                return `median=${builds[2].toFixed(1)}ms max=${builds[4].toFixed(1)}ms bubbles=${document.querySelectorAll('#rows .bubble').length}`;
            })()
            """)
        print("BENCH phone_wk_build_300rows \(buildSummary)")

        let switchSummary = await phone.run("""
            (() => {
                const times = [];
                const shown = view;
                keepView(key, { view: shown, y: window.scrollY, drawn, dividers, you: shown.you });
                for (let round = 0; round < 5; round++) {
                    blank(\(DemoPhone.quoted(steveKey)), key, false);
                    document.body.offsetHeight;
                    const start = performance.now();
                    view = null;
                    show(shown, true);
                    document.body.offsetHeight;
                    times.push(performance.now() - start);
                }
                times.sort((a, b) => a - b);
                return `median=${times[2].toFixed(1)}ms max=${times[4].toFixed(1)}ms`;
            })()
            """)
        print("BENCH phone_wk_switch_cached_300rows \(switchSummary)")

        let height = Double(await phone.run("document.scrollingElement.scrollHeight - innerHeight")) ?? 0
        let step = max(DemoPhone.size.height * 0.8, height / 30)
        var paints: [Double] = []
        var top = 0.0
        while top <= height, paints.count < 30 {
            _ = await phone.run("document.scrollingElement.scrollTop = \(top)")
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try? await phone.view.takeSnapshot(configuration: nil)
            paints.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            top += step
        }
        let sorted = paints.sorted()
        let med = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        print(String(format: "BENCH phone_wk_paint_scroll median=%.2fms p95=%.2fms n=%d", med, p95, sorted.count))
        XCTAssertGreaterThan(sorted.count, 10)
    }

    func testWave3CorrectnessInvariants() async throws {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        let book = realisticBook(now: now)
        let keys = MemoryPhoneKeys()
        let link = PhoneLink(keys: keys, grace: 0, hold: { book }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { now })
        let port = try await link.start(port: 0)
        defer { link.stop() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var cssRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/app.css")!)
        cssRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        let (cssData, cssResp) = try await session.data(for: cssRequest)
        let cssHTTP = try XCTUnwrap(cssResp as? HTTPURLResponse)
        XCTAssertEqual(cssHTTP.statusCode, 200)
        XCTAssertFalse(cssData.isEmpty)
        let etag = try XCTUnwrap(cssHTTP.value(forHTTPHeaderField: "ETag"))
        XCTAssertEqual(cssHTTP.value(forHTTPHeaderField: "Cache-Control"), "no-cache")

        var condRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/app.css")!)
        condRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        condRequest.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (notModData, notModResp) = try await session.data(for: condRequest)
        let notModHTTP = try XCTUnwrap(notModResp as? HTTPURLResponse)
        XCTAssertEqual(notModHTTP.statusCode, 304)
        XCTAssertTrue(notModData.isEmpty)

        let (catData, catResp) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/cat/dark/sit/c4b5fd.png")!)
        let catHTTP = try XCTUnwrap(catResp as? HTTPURLResponse)
        XCTAssertEqual(catHTTP.statusCode, 200)
        XCTAssertEqual(catHTTP.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertNil(catHTTP.value(forHTTPHeaderField: "ETag"))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: catData))
        XCTAssertEqual(rep.pixelsWide, 96)
        XCTAssertEqual(rep.pixelsHigh, 96)
        XCTAssertEqual(rep.colorSpace, .sRGB)

        let rawKeepAlive = try await rawKeepAliveExchange(port: port, etag: etag)
        XCTAssertTrue(rawKeepAlive.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(rawKeepAlive.contains("Connection: keep-alive"))
        XCTAssertTrue(rawKeepAlive.contains("HTTP/1.1 304 Not Modified"))

        let dupCL = try await rawExchange(
            port: port,
            payload: "POST /hello HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\nContent-Length: 0\r\nConnection: keep-alive\r\n\r\nhello"
        )
        XCTAssertTrue(dupCL.contains("HTTP/1.1 400 Bad Request"))
        XCTAssertTrue(dupCL.contains("Connection: close"))

        let steve = Demo.kittens[0]
        let longKey = PhonePlace.key(.thread(DemoBusy.longThread, in: .channel(.of(steve))))
        let longView = PhoneView(PhonePlace(longKey, in: book), in: book, now: now)
        var updatedBook = book
        if var thread = updatedBook.threads[DemoBusy.longThread] {
            thread.replies.append(ChannelMessage(
                exchangeID: "w3-check",
                kind: .reply,
                speaker: .kitten(steve.id),
                text: "Delta check.",
                at: now.addingTimeInterval(5),
                threadID: DemoBusy.longThread,
                threadTitle: thread.title
            ))
            updatedBook.threads[DemoBusy.longThread] = thread
        }
        let nextView = PhoneView(PhonePlace(longKey, in: updatedBook), in: updatedBook, now: now.addingTimeInterval(5))
        let delta = nextView.since(longView)
        let joined = delta.parts().reduce(into: Data()) { $0.append($1) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: joined) as? [String: Any])
        let rows = try XCTUnwrap(object["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.count, delta.rows.count)
        XCTAssertEqual(rows.filter { ($0["kind"] as? String) == "same" }.count, delta.rows.filter { $0.kind == "same" }.count)
        XCTAssertTrue(rows.contains { ($0["text"] as? String) == "Delta check." })
    }

    private func rawKeepAliveExchange(port: UInt16, etag: String) async throws -> String {
        let req1 = "GET /manifest.json HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n\r\n"
        let req2 = "GET /app.css HTTP/1.1\r\nHost: 127.0.0.1\r\nIf-None-Match: \(etag)\r\nConnection: close\r\n\r\n"
        return try await rawExchange(port: port, payload: req1 + req2)
    }

    private func rawExchange(port: UInt16, payload: String) async throws -> String {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let queue = DispatchQueue(label: "shades.test.keepalive")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
        defer { connection.cancel() }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(payload.utf8), completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
        var collected = Data()
        while true {
            let chunk = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let error { continuation.resume(throwing: error) }
                    else if let data, !data.isEmpty { continuation.resume(returning: data) }
                    else if isComplete { continuation.resume(returning: nil) }
                    else { continuation.resume(returning: nil) }
                }
            }
            guard let chunk else { break }
            collected.append(chunk)
        }
        return String(decoding: collected, as: UTF8.self)
    }
}
