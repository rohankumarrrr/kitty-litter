import Foundation
import Network
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class Wave3MobilePerfBenchTests: XCTestCase {
    func testWave3CorrectnessInvariants() async throws {
        let now = Date(timeIntervalSince1970: 1_767_268_800)
        let book = ChannelBook.build(
            kittens: Demo.kittens,
            threads: DemoBusy.threads,
            transcripts: DemoBusy.transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let keys = MemoryPhoneKeys()
        let link = PhoneLink(keys: keys, grace: 0, hold: { book }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { now })
        let port = try await link.start(port: 0)
        defer { link.stop() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for path in ["/", "/app.css", "/app.js", "/icon.png", "/manifest.json", "/sw.js"] {
            let (data, response) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, path)
            XCTAssertFalse(data.isEmpty, path)
        }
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
