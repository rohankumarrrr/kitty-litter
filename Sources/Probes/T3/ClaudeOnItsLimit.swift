import Foundation
import Network
import ShadesCore
import ShadesT3

final class ClaudeOnItsLimit: @unchecked Sendable {
    // Outside the repo: Claude Code only tells T3 when a limit resets if it's signed in with a subscription, so it needs a token here and not an API key.
    static let signedIn = ["CLAUDE_CODE_OAUTH_TOKEN": "not-a-real-token", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_MAX_RETRIES": "0"]

    private let listener: NWListener
    private let resetAt: Date

    init(port: UInt16, resetAt: Date) throws {
        self.resetAt = resetAt
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        listener.start(queue: .global())
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ had: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 22) { [weak self] data, _, isComplete, _ in
            guard let self else { return connection.cancel() }
            let all = had + (data ?? Data())
            let end = all.range(of: Data("\r\n\r\n".utf8))
            let head = end.map { String(decoding: all[..<$0.lowerBound], as: UTF8.self).lowercased() } ?? ""
            let length = head.split(separator: "\r\n").first { $0.hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            guard isComplete || end.map({ all.count - $0.upperBound >= length }) == true else { return read(connection, all) }
            let answer = answer(head: head, body: end.map { String(decoding: all[$0.upperBound...], as: UTF8.self) } ?? "")
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func answer(head: String, body: String) -> String {
        guard head.contains("/v1/messages") else { return Self.reply("200 OK", "application/json", "{}") }
        guard Date() >= resetAt else {
            return Self.reply("429 Too Many Requests", "application/json", #"{"type":"error","error":{"type":"rate_limit_error","message":"This is the probe's stand-in for a usage limit."}}"#, [
                "x-should-retry: false", "anthropic-ratelimit-unified-status: rejected", "anthropic-ratelimit-unified-representative-claim: five_hour",
                "anthropic-ratelimit-unified-reset: \(Int(resetAt.timeIntervalSince1970))",
            ])
        }
        let words = body.contains("The Kitty Litter wrote this") && body.contains("meow") ? "meow, back at work" : "meow, with nothing to carry on"
        let start = #""id":"msg_probe","type":"message","role":"assistant","model":"claude-haiku-5-5","stop_sequence":null,"usage":{"input_tokens":1,"output_tokens":1}"#
        guard body.contains(#""stream":true"#) else {
            return Self.reply("200 OK", "application/json", #"{\#(start),"stop_reason":"end_turn","content":[{"type":"text","text":"\#(words)"}]}"#)
        }
        let events = [
            #"{"type":"message_start","message":{\#(start),"stop_reason":null,"content":[]}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(words)"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":1}}"#,
            #"{"type":"message_stop"}"#,
        ]
        return Self.reply("200 OK", "text/event-stream", events.map { "event: \($0.split(separator: "\"")[3])\ndata: \($0)\n\n" }.joined())
    }

    private static func reply(_ status: String, _ type: String, _ body: String, _ extra: [String] = []) -> String {
        (["HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(body.utf8.count)", "Connection: close"] + extra + ["", body]).joined(separator: "\r\n")
    }
}

func probeLimit() async throws {
    let resetAt = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 60).rounded())
    let stub = try ClaudeOnItsLimit(port: 39874, resetAt: resetAt)
    defer { stub.stop() }
    let server = try ThrowawayServer()
    defer { server.remove() }
    let claudesHome = ["ANTHROPIC_BASE_URL": "http://127.0.0.1:39874", "CLAUDE_CONFIG_DIR": server.home.appendingPathComponent("claude").path]
    try await server.start(port: 39873, environment: claudesHome.merging(ClaudeOnItsLimit.signedIn) { $1 })
    say("throwaway server up, with a Claude that's on its limit for a minute")
    let backend = T3Backend(home: server.home, credentials: MemoryCredentialStore(), label: "Shades probe", sessionTTL: "1h", renewBefore: 0)
    try await backend.connect()

    func listed(_ id: String) async -> AgentThread? { await backend.allThreads()?.first { $0.id == id } }
    func stopped(_ name: String) async throws -> (thread: AgentThread, run: String)? {
        let claude = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "low")
        var threadID = ""
        for try await event in backend.start(AgentPrompt(title: "Shades test: limit", text: "Reply with only the word meow.", model: claude, runtimeMode: .auto)) {
            switch event {
            case let .started(id): threadID = id
            case let .usageLimited(message, reset): say("\(name) limited: \(message), back \(reset.map { "in \(Int($0.timeIntervalSinceNow)) s" } ?? "at no time given")")
            case let .failed(message): say("\(name) failed, but not on a limit: \(message)")
            case let .finished(text): say("\(name) finished: \(text)")
            case .text, .needsApproval: break
            }
        }
        guard let thread = await listed(threadID), let run = thread.lastRunID else { return nil }
        return (thread, run)
    }
    func settled(_ id: String, after run: String) async throws -> AgentThread? {
        for _ in 0..<240 {
            if let thread = await listed(id), !thread.status.isActive, thread.lastRunID != run { return thread }
            try await Task.sleep(for: .milliseconds(500))
        }
        return await listed(id)
    }

    guard let leaves = try await stopped("one thread"), let waits = try await stopped("another") else { return say("a thread never started") }
    var limit = ClaudeUsageLimit()
    limit.noteThreads([leaves.thread], now: Date())
    say("the list says \(leaves.thread.status.rawValue), stopped by its limit: \(leaves.thread.stoppedByUsageLimit), and the app would carry it on: \(!limit.takeStoppedWork(in: [leaves.thread], at: Date()).isEmpty)")

    let note = "---\nThis is a test. Do what you were asked."
    say("carrying the first on, on \(sol.model)")
    say("  T3 took it: \(try await backend.carryOn(threadID: leaves.thread.id, after: leaves.run, text: note, on: sol))")
    let next = try await settled(leaves.thread.id, after: leaves.run)
    say("  \(next?.status.rawValue ?? "gone"), on \(next?.provider ?? "-"), reply: \(await backend.finalReport(threadID: leaves.thread.id) ?? "none")")
    say("  asked again after that run, T3 took it: \(try await backend.carryOn(threadID: leaves.thread.id, after: next?.lastRunID ?? "", text: note, on: sol))")

    say("the other waits for Claude, \(max(0, Int(resetAt.timeIntervalSinceNow))) s")
    try await Task.sleep(for: .seconds(max(0, resetAt.timeIntervalSinceNow) + 15))
    let left = await listed(waits.thread.id)
    say("  15 s after the reset, T3 left it alone: \(left?.lastRunID == waits.run)")
    limit.clearIfReset(at: Date())
    say("  the app would resume it: \(!limit.takeWorkToResume(in: [left ?? waits.thread], at: Date()).isEmpty)")
    async let once = backend.carryOn(threadID: waits.thread.id, after: waits.run, text: Prompts.claudesBack, on: nil)
    async let twice = backend.carryOn(threadID: waits.thread.id, after: waits.run, text: Prompts.claudesBack, on: nil)
    say("  resumed twice at once, T3 took it: \(try await [once, twice])")
    let back = try await settled(waits.thread.id, after: waits.run)
    say("  \(back?.status.rawValue ?? "gone"), on \(back?.model ?? "-"), run \(back?.lastRunID?.components(separatedBy: ":").last ?? "-"), reply: \(await backend.finalReport(threadID: waits.thread.id) ?? "none")")
    await backend.signOut()
    await backend.disconnect()
}
