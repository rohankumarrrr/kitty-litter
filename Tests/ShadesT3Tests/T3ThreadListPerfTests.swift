import Foundation
import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class T3ThreadListPerfTests: XCTestCase {
    private func buildList(totalThreads: Int = 1500, subagentCount: Int = 150) throws -> T3ThreadList {
        let projectCount = 20
        var projectJSONs: [String] = [
            T3Fixtures.projectTemplate
                .replacingOccurrences(of: "__ID__", with: "project-scratch")
                .replacingOccurrences(of: "__TITLE__", with: "No project")
                .replacingOccurrences(of: "__ROOT__", with: "/tmp/t3/scratch"),
        ]
        for index in 0..<projectCount {
            projectJSONs.append(
                T3Fixtures.projectTemplate
                    .replacingOccurrences(of: "__ID__", with: "project-\(index)")
                    .replacingOccurrences(of: "__TITLE__", with: "Project \(index)")
                    .replacingOccurrences(of: "__ROOT__", with: "/code/project-\(index)")
            )
        }
        var threadJSONs: [String] = []
        threadJSONs.reserveCapacity(totalThreads)
        let topLevelCount = totalThreads - subagentCount
        for index in 0..<topLevelCount {
            let status = index % 10 == 0 ? "running" : "completed"
            let projectID = index % 15 == 0 ? "project-scratch" : "project-\(index % projectCount)"
            threadJSONs.append(
                T3Fixtures.threadTemplate
                    .replacingOccurrences(of: "__ID__", with: "t-\(index)")
                    .replacingOccurrences(of: "__PROJECT__", with: projectID)
                    .replacingOccurrences(of: "__TITLE__", with: "Thread \(index)")
                    .replacingOccurrences(of: "__STATUS__", with: status)
                    .replacingOccurrences(of: "__UPDATED__", with: "2026-11-05T04:00:00.000Z")
                    .replacingOccurrences(of: #""__PENDING__""#, with: "null")
                    .replacingOccurrences(of: #""__PARENT__""#, with: "null")
                    .replacingOccurrences(of: #""__RELATIONSHIP__""#, with: "null")
                    .replacingOccurrences(of: #""__ARCHIVED__""#, with: "null")
            )
        }
        for index in 0..<subagentCount {
            let parentID = "t-\((index * 7) % topLevelCount)"
            let status = index % 3 == 0 ? "running" : "completed"
            threadJSONs.append(
                T3Fixtures.threadTemplate
                    .replacingOccurrences(of: "__ID__", with: "sub-\(index)")
                    .replacingOccurrences(of: "__PROJECT__", with: "project-\(index % projectCount)")
                    .replacingOccurrences(of: "__TITLE__", with: "Subagent \(index)")
                    .replacingOccurrences(of: "__STATUS__", with: status)
                    .replacingOccurrences(of: "__UPDATED__", with: "2026-11-05T04:00:00.000Z")
                    .replacingOccurrences(of: #""__PENDING__""#, with: "null")
                    .replacingOccurrences(of: #""__PARENT__""#, with: #""\#(parentID)""#)
                    .replacingOccurrences(of: #""__RELATIONSHIP__""#, with: #""subagent""#)
                    .replacingOccurrences(of: #""__ARCHIVED__""#, with: "null")
            )
        }
        let json = #"{"kind":"snapshot","snapshot":{"schemaVersion":2,"snapshotSequence":1,"threads":[\#(threadJSONs.joined(separator: ","))],"archivedThreads":[],"projects":[\#(projectJSONs.joined(separator: ","))]}}"#
        let item = try T3Wire.decoder().decode(T3Wire.ShellItem.self, from: Data(json.utf8))
        var list = T3ThreadList(scratchRoot: "/tmp/t3/scratch")
        list.apply(item)
        return list
    }

    func testBenchmarkAgentThreads1500() throws {
        let small = try buildList(totalThreads: 300, subagentCount: 30)
        let list = try buildList(totalThreads: 1500, subagentCount: 150)

        var smallSamples: [Double] = []
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            _ = small.agentThreads(summaries: [:])
            smallSamples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }

        var samples: [Double] = []
        var count = 0
        var waitingWorkers = 0
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            let listed = list.agentThreads(summaries: [:])
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            samples.append(ms)
            count = listed.count
            waitingWorkers = listed.filter { if case .worker? = $0.awaiting { true } else { false } }.count
        }
        let sorted = samples.sorted()
        let smallMin = max(smallSamples.min() ?? 0.01, 0.01)
        let bigMin = sorted.first ?? 0
        print(String(format: "BENCH t3_agent_threads_1500 median=%.2fms min=%.2fms max=%.2fms n=%d count=%d waiting=%d", sorted[sorted.count / 2], bigMin, sorted.last ?? 0, sorted.count, count, waitingWorkers))
        XCTAssertEqual(count, 1350)
        XCTAssertGreaterThan(waitingWorkers, 0)
        XCTAssertLessThan(bigMin, smallMin * 12, "5x threads should scale near-linearly, not O(N^2): 300=\(smallMin)ms, 1500=\(bigMin)ms")
    }

    func testT3SocketOffloadsSlowChunkWithoutBlockingOtherSubscriptionAndPreservesFIFO() async throws {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var _order: [String] = []
            private var _fastDelivered = false
            private var _slowStarted = false
            private var _releaseSlow: CheckedContinuation<Void, Never>?
            private var _slowRequestID: String?

            var order: [String] { lock.withLock { _order } }
            var fastDelivered: Bool { lock.withLock { _fastDelivered } }
            var slowStarted: Bool { lock.withLock { _slowStarted } }
            var slowRequestID: String? {
                get { lock.withLock { _slowRequestID } }
                set { lock.withLock { _slowRequestID = newValue } }
            }

            func markFast() { lock.withLock { _fastDelivered = true } }
            func append(_ item: String) { lock.withLock { _order.append(item) } }
            func park(_ continuation: CheckedContinuation<Void, Never>) {
                lock.withLock {
                    _slowStarted = true
                    _releaseSlow = continuation
                }
            }
            func release() {
                let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                    let g = _releaseSlow
                    _releaseSlow = nil
                    return g
                }
                gate?.resume()
            }
        }

        let server = try await LocalT3 { _ in (200, [:], "") }
        defer { server.stop() }
        let state = State()

        server.reply = { frame in
            guard let data = frame.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = object["_tag"] as? String
            else { return nil }
            if tag == "Ping" { return #"{"_tag":"Pong"}"# }
            if tag == "Ack", let id = object["requestId"] as? String, id == state.slowRequestID {
                state.slowRequestID = nil
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":["second"]}"#
            }
            guard tag == "Request", let id = object["id"] as? String, let method = object["tag"] as? String else { return nil }
            if method == "slow" {
                state.slowRequestID = id
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":["first"]}"#
            }
            if method == "fast" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":["fast-one"]}"#
            }
            return nil
        }

        let wsURL = URL(string: "ws://127.0.0.1:\(server.port)/ws")!
        let socket = T3Socket { _ in URLRequest(url: wsURL) }
        try await socket.connect(isSomeoneWaiting: true)

        let slowID = await socket.subscribe("slow", payload: { _ in Data("{}".utf8) }, onEnd: { _ in }) { data in
            let text = String(decoding: data, as: UTF8.self)
            let isFirst = text.contains("first")
            if isFirst {
                await withCheckedContinuation { continuation in
                    state.park(continuation)
                }
            }
            state.append(isFirst ? "first" : "second")
        }
        let started = await until { state.slowStarted }
        XCTAssertTrue(started)

        let fastID = await socket.subscribe("fast", payload: { _ in Data("{}".utf8) }, onEnd: { _ in }) { _ in
            state.markFast()
        }
        let gotFast = await until { state.fastDelivered }
        XCTAssertTrue(gotFast, "a slow chunk handler on one subscription must not block another subscription")

        state.release()

        let gotBoth = await until { state.order.count == 2 }
        XCTAssertTrue(gotBoth)
        XCTAssertEqual(state.order, ["first", "second"])

        await socket.unsubscribe(slowID)
        await socket.unsubscribe(fastID)
        await socket.shutdown()
    }

    func testFrameHeadersFastPathMatchesJSONDecoder() throws {
        let cases = [
            #"{"_tag":"Chunk","requestId":"42","values":[{"kind":"snapshot","big":"payload"}]}"#,
            #"{"requestId":"7","_tag":"Exit","exit":{"_tag":"Success","value":{}}}"#,
            #"{"_tag":"Pong"}"#,
            #"[{"_tag":"Chunk","requestId":"1","values":[]},{"_tag":"Exit","requestId":"1","exit":{"_tag":"Success"}}]"#,
            #"{"values":[],"_tag":"Chunk","requestId":"9"}"#,
        ]
        for json in cases {
            let data = Data(json.utf8)
            let fast = try XCTUnwrap(T3Wire.frameHeaders(in: data))
            let slow = try T3Wire.frames(T3Wire.FrameHeader.self, in: data)
            XCTAssertEqual(fast.map(\._tag), slow.map(\._tag), json)
            XCTAssertEqual(fast.map(\.requestId), slow.map(\.requestId), json)
        }
    }

    func testAllThreadsCachesFullSnapshotAndMergesLiveHubUpdates() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var _everythingRequests = 0
            private var _hubRequestID: String?

            var everythingRequests: Int { lock.withLock { _everythingRequests } }
            var hubRequestID: String? { lock.withLock { _hubRequestID } }

            func recordEverything() { lock.withLock { _everythingRequests += 1 } }
            func setHub(_ id: String) { lock.withLock { _hubRequestID = id } }
        }

        let counter = Counter()
        let project = T3Fixtures.projectTemplate
            .replacingOccurrences(of: "__ID__", with: "p1")
            .replacingOccurrences(of: "__TITLE__", with: "Alpha")
            .replacingOccurrences(of: "__ROOT__", with: "/code/alpha")
        func threadJSON(id: String, title: String, settledAt: String = "null") -> String {
            T3Fixtures.threadTemplate
                .replacingOccurrences(of: "__ID__", with: id)
                .replacingOccurrences(of: "__PROJECT__", with: "p1")
                .replacingOccurrences(of: "__TITLE__", with: title)
                .replacingOccurrences(of: "__STATUS__", with: "completed")
                .replacingOccurrences(of: "__UPDATED__", with: "2026-11-05T04:00:00.000Z")
                .replacingOccurrences(of: #""__PENDING__""#, with: "null")
                .replacingOccurrences(of: #""__PARENT__""#, with: "null")
                .replacingOccurrences(of: #""__RELATIONSHIP__""#, with: "null")
                .replacingOccurrences(of: #""__ARCHIVED__""#, with: "null")
                .replacingOccurrences(of: #""settledAt":null"#, with: #""settledAt":\#(settledAt)"#)
        }
        let activeInitial = threadJSON(id: "t-active", title: "Original Title")
        let activeUpdated = threadJSON(id: "t-active", title: "Renamed Live")
        let settledOld = threadJSON(id: "t-settled", title: "Settled Work", settledAt: #""2026-11-01T00:00:00.000Z""#)

        let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","diagnostics:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.13","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shades-t3-cache-\(UUID().uuidString)")
        let userdata = home.appendingPathComponent("userdata")
        try FileManager.default.createDirectory(at: userdata, withIntermediateDirectories: true)
        try Data(#"{"origin":"\#(local.origin)"}"#.utf8).write(to: userdata.appendingPathComponent("server-runtime.json"))
        addTeardownBlock {
            local.stop()
            try? FileManager.default.removeItem(at: home)
        }

        local.reply = { frame in
            guard let object = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let tag = object["_tag"] as? String
            else { return nil }
            if tag == "Ping" { return #"{"_tag":"Pong"}"# }
            guard tag == "Request",
                  let id = object["id"] as? String,
                  object["tag"] as? String == "orchestration.subscribeShell"
            else { return nil }
            let payload = object["payload"] as? [String: Any]
            let omitOlderSettled = payload?["omitOlderSettled"] as? Bool ?? true
            if !omitOlderSettled {
                counter.recordEverything()
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"schemaVersion":2,"snapshotSequence":1,"threads":[\#(activeInitial),\#(settledOld)],"archivedThreads":[],"projects":[\#(project)]}}]}"#
            }
            counter.setHub(id)
            return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"schemaVersion":2,"snapshotSequence":1,"threads":[\#(activeInitial)],"archivedThreads":[],"projects":[\#(project)]}}]}"#
        }

        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        let backend = T3Backend(home: home, credentials: store, label: "Shades test")
        try await backend.connect()
        let hubReady = await until { counter.hubRequestID != nil }
        XCTAssertTrue(hubReady)

        let firstListed = await backend.allThreads()
        let first = try XCTUnwrap(firstListed)
        XCTAssertEqual(Set(first.map(\.id)), ["t-active", "t-settled"])
        XCTAssertEqual(counter.everythingRequests, 1)

        let hubID = try XCTUnwrap(counter.hubRequestID)
        local.push(#"{"_tag":"Chunk","requestId":"\#(hubID)","values":[{"kind":"thread.updated","location":"active","thread":\#(activeUpdated)}]}"#)

        let merged = await until {
            guard let listed = await backend.allThreads() else { return false }
            return listed.first(where: { $0.id == "t-active" })?.title == "Renamed Live"
        }
        XCTAssertTrue(merged, "live hub updates must merge into the cached catalog")

        let secondListed = await backend.allThreads()
        let second = try XCTUnwrap(secondListed)
        XCTAssertEqual(Set(second.map(\.id)), ["t-active", "t-settled"], "settled threads from the full catalog must be preserved across live merges")
        XCTAssertEqual(second.first(where: { $0.id == "t-active" })?.title, "Renamed Live")
        XCTAssertEqual(counter.everythingRequests, 1, "subsequent allThreads() calls while hub is live must reuse the cached catalog")
    }
}
