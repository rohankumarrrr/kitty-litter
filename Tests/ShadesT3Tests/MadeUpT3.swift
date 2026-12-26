import Foundation
import ShadesCore
@testable import ShadesT3
import TestSupport

final class MadeUpT3: @unchecked Sendable {
    struct Read: Equatable {
        var after: Int?
        var bytes: Int
    }

    private struct State {
        var thread: MadeUpThread
        var reads: [Read] = []
        var ending: Set<String> = []
        var marksTheEnd = true
        var answersThreads = true
        var insteadOfEvents: (([[String: Any]]) -> [[String: Any]])?
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#

    private let lock = NSLock()
    private var state: State
    let local: LocalT3

    init(_ thread: MadeUpThread) async throws {
        state = State(thread: thread)
        local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"0.1.13","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], MadeUpT3.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { [weak self] in self?.reply(to: $0) }
    }

    var reads: [Read] { lock.withLock { state.reads } }
    var thread: MadeUpThread {
        get { lock.withLock { state.thread } }
        set { lock.withLock { state.thread = newValue } }
    }
    var marksTheEnd: Bool {
        get { lock.withLock { state.marksTheEnd } }
        set { lock.withLock { state.marksTheEnd = newValue } }
    }
    var answersThreads: Bool {
        get { lock.withLock { state.answersThreads } }
        set { lock.withLock { state.answersThreads = newValue } }
    }
    var insteadOfEvents: (([[String: Any]]) -> [[String: Any]])? {
        get { lock.withLock { state.insteadOfEvents } }
        set { lock.withLock { state.insteadOfEvents = newValue } }
    }

    func forgetReads() { lock.withLock { state.reads = [] } }

    func socket() -> T3Socket {
        let url = URL(string: "ws://127.0.0.1:\(local.port)/ws")!
        return T3Socket(quickestRetry: 0.01, slowestRetry: 0.05) { _ in URLRequest(url: url) }
    }

    func backend() -> T3Backend {
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine.probeTimeout = 5
        return T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in })
    }

    private func reply(to frame: String) -> String? {
        guard let asked = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any], let kind = asked["_tag"] as? String else { return nil }
        switch kind {
        case "Ping": return #"{"_tag":"Pong"}"#
        case "Ack":
            guard let id = asked["requestId"] as? String, lock.withLock({ state.ending.remove(id) != nil }) else { return nil }
            return add(Self.chunk([["kind": "synchronized"]], to: id))
        case "Request":
            guard let id = asked["id"] as? String, let method = asked["tag"] as? String else { return nil }
            let payload = asked["payload"] as? [String: Any] ?? [:]
            switch method {
            case "orchestration.subscribeThread": return threadReply(to: id, payload)
            case "orchestration.subscribeShell": return Self.chunk([["kind": "snapshot", "snapshot": ["threads": [Any](), "projects": [Any]()]]], to: id)
            default: return nil
            }
        default: return nil
        }
    }

    private func threadReply(to id: String, _ payload: [String: Any]) -> String? {
        let (thread, marksTheEnd, answers, instead) = lock.withLock { (state.thread, state.marksTheEnd, state.answersThreads, state.insteadOfEvents) }
        let after = payload["afterSequence"] as? Int
        lock.withLock { state.reads.append(Read(after: after, bytes: 0)) }
        guard answers else { return nil }
        // Outside the repo: these are T3 0.1.13's own limits on what it replays.
        guard let after, after <= thread.sequence else { return add(Self.chunk([thread.snapshot()], to: id)) }
        let since = thread.events.filter { $0.sequence > after }.map(thread.news)
        let isTooMuch = since.count > 128 || Self.chunk(since, to: id).utf8.count > 1_048_576
        guard !isTooMuch else { return add(Self.chunk([thread.snapshot()], to: id)) }
        let sent = instead.map { $0(since) } ?? since
        let marks = marksTheEnd && payload["requestCompletionMarker"] as? Bool == true
        if sent.isEmpty { return marks ? add(Self.chunk([["kind": "synchronized"]], to: id)) : nil }
        if marks { lock.withLock { _ = state.ending.insert(id) } }
        return add(Self.chunk(sent, to: id))
    }

    private func add(_ text: String) -> String {
        lock.withLock {
            if !state.reads.isEmpty { state.reads[state.reads.count - 1].bytes += text.utf8.count }
        }
        return text
    }

    private static func chunk(_ values: [[String: Any]], to id: String) -> String {
        let list = (try? JSONSerialization.data(withJSONObject: values)) ?? Data("[]".utf8)
        return #"{"_tag":"Chunk","requestId":"\#(id)","values":\#(String(decoding: list, as: UTF8.self))}"#
    }
}
