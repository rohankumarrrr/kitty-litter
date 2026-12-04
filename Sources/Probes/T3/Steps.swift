import Foundation
import ShadesCore
import ShadesT3

private let stepsAsk = """
This is a test of how your steps show up, so do exactly this and nothing more. If you have a tool for keeping a to-do list or plan, use it for these three steps and keep each one's state up to date as you go: "make the file", "wait a bit", "change the file".
1. Write a file called steps.txt in this folder with the word one in it.
2. Run the command: sleep 25
3. Read steps.txt, then change the word one to two with your editing tool.
End by saying whether you had a to-do tool, and its name.
"""

func probeSteps() async throws {
    let words = Array(CommandLine.arguments.dropFirst(2))
    if words.first == "real" { return try await countRealSteps(inNewest: words.dropFirst().first.flatMap(Int.init) ?? 60) }
    // Outside the repo: Claude Code keeps its to-do tools for models up to Haiku 4.5, Sonnet 4.6 and Opus 4.7, unless CLAUDE_CODE_ENABLE_TODO_TOOLS is set.
    let places: [(name: String, model: ModelChoice, server: Server?)] = [
        ("claude", ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: ""), nil),
        ("checklist", ModelChoice(provider: "claudeAgent", model: "claude-haiku-4-5", effort: ""), nil),
        ("fallback", .fallback, nil),
        ("server", ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: ""), Settings.load().server),
    ]
    for place in places where words.isEmpty || words.contains(place.name) {
        if place.name == "server", place.server == nil { say("server: none in settings.json"); continue }
        let store = MemoryCredentialStore()
        let backend = place.server.map { T3Backend(server: $0, credentials: store, label: "Shades probe", sessionTTL: "1h", renewBefore: 0) } ?? makeBackend(credentials: store)
        say("\(place.name): \(place.model.provider) \(place.model.model)")
        do {
            try await backend.connect()
            try await followSteps(on: backend, place.model, at: place.server?.address, credentials: store)
        } catch {
            say("  stopped: \(error.localizedDescription)")
        }
        await backend.signOut()
        await backend.disconnect()
    }
}

private func followSteps(on backend: T3Backend, _ model: ModelChoice, at address: URL?, credentials: MemoryCredentialStore) async throws {
    let ask = AgentPrompt(title: "Shades test: steps", text: stepsAsk, attachments: [], model: model, runtimeMode: RuntimeMode.auto.held(on: model.provider), projectID: nil)
    let started = AsyncStream<String>.makeStream()
    let turn = Task {
        defer { started.continuation.finish() }
        for try await event in backend.start(ask) {
            switch event {
            case let .started(id): started.continuation.yield(id)
            case let .needsApproval(request): try? await backend.respond(to: request, with: .accept)
            case let .finished(text): say("  it said: …\(text.suffix(140).replacingOccurrences(of: "\n", with: " "))")
            case let .failed(message), let .usageLimited(message, _): say("  failed: \(message)")
            case .text: break
            }
        }
    }
    guard let threadID = await started.stream.first(where: { _ in true }) else { return try await turn.value }
    let sampling = Task {
        let began = Date()
        var last = ""
        while true {
            let isLast = Task.isCancelled
            if let run = await backend.transcript(threadID: threadID)?.runs.last, read(run) != last {
                last = read(run)
                say(String(format: "  %5.1fs ", Date().timeIntervalSince(began)) + last)
            }
            if isLast { return }
            try? await Task.sleep(for: .milliseconds(700))
        }
    }
    _ = try? await turn.value
    sampling.cancel()
    await sampling.value
    let id = threadID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? threadID
    let thread = await serverJSON("/api/orchestration/threads/\(id)", at: address, credentials: credentials)?["projection"] as? [String: Any]
    let types = (thread?["turnItems"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String }
    say("  T3 sent \(counted(Dictionary(types.map { ($0, 1) }, uniquingKeysWith: +)))")
    try await backend.archive(threadID: threadID)
}

private func read(_ run: RunWork) -> String {
    let latest = run.latest.map { "\($0.kind.rawValue) ×\($0.inARow)\($0.isUnderWay ? " under way" : "")" } ?? "nothing yet"
    let list = run.checklist.enumerated().map { "\($0 + 1) \($1.state): \($1.words)" }
    return ([latest, "taken " + counted(Dictionary(uniqueKeysWithValues: run.taken.map { ($0.rawValue, $1) }))] + list).joined(separator: " | ") + (run.endedAt == nil ? "" : " | over")
}

private func counted(_ counts: [String: Int]) -> String {
    counts.isEmpty ? "none" : counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
}

private func countRealSteps(inNewest count: Int) async throws {
    let backend = makeBackend()
    try await backend.connect()
    var runs: [String: [RunWork]] = [:]
    for thread in (await backend.allThreads() ?? []).sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(count) {
        runs[thread.provider ?? "unknown", default: []] += await backend.transcript(threadID: thread.id)?.runs ?? []
    }
    for (provider, runs) in runs.sorted(by: { $0.key < $1.key }) {
        let taken = runs.reduce(into: [String: Int]()) { counts, run in run.taken.forEach { counts[$0.rawValue, default: 0] += $1 } }
        say("\(provider): \(runs.count) runs, \(runs.filter { !$0.checklist.isEmpty }.count) with a checklist, steps: \(counted(taken))")
    }
    await backend.signOut()
    await backend.disconnect()
}
