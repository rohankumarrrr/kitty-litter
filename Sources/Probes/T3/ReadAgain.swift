import Foundation
import ShadesCore
import ShadesT3

private let workAsk = """
This is a test of reading a thread while it works, so do exactly this and nothing more, one step at a time.
1. Write a file called again.txt in this folder with the numbers 1 to 40 in it, one a line.
2. Run these commands, each on its own: sleep 4, then wc -l again.txt, then sleep 4, then head -5 again.txt, then sleep 4, then tail -5 again.txt.
3. Read again.txt, change the last line to done with your editing tool, and read it again.
4. End with three short sentences about what you did.
"""

func probeAgain() async throws {
    let store = MemoryCredentialStore()
    let working = makeBackend(credentials: store)
    try await working.connect()
    let model = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "")
    let ask = AgentPrompt(title: "Shades test: reading again", text: workAsk, attachments: [], model: model, runtimeMode: .auto, projectID: nil)
    let threadID = try await read(working, while: working.start(ask), in: nil)
    let more = AgentPrompt(title: "Shades test: reading again", text: "Now do step 2 once more.", attachments: [], model: model, runtimeMode: .auto, projectID: nil)
    _ = try await read(working, while: working.followUp(threadID: threadID, more), in: threadID)
    try await working.archive(threadID: threadID)
    await working.signOut()
    await working.disconnect()
}

private func read(_ backend: T3Backend, while events: AsyncThrowingStream<AgentReplyEvent, Error>, in known: String?) async throws -> String {
    let started = AsyncStream<String>.makeStream()
    let turn = Task {
        defer { started.continuation.finish() }
        for try await event in events {
            switch event {
            case let .started(id): started.continuation.yield(id)
            case let .needsApproval(request): try? await backend.respond(to: request, with: .accept)
            case .finished: say("  the turn finished")
            case .failed, .usageLimited: say("  the turn failed")
            case .text: break
            }
        }
    }
    var threadID = known
    if threadID == nil { threadID = await started.stream.first { _ in true } }
    guard let threadID else {
        try await turn.value
        throw NSError(domain: "the thread never started", code: 1)
    }
    let reading = Task {
        while !Task.isCancelled {
            try await Task { try await compare(backend, threadID) }.value
            try await Task.sleep(for: .seconds(3))
        }
    }
    try await turn.value
    reading.cancel()
    _ = try? await reading.value
    try await compare(backend, threadID)
    return threadID
}

private func compare(_ backend: T3Backend, _ threadID: String) async throws {
    let before = await backend.threadReadCounts()
    let kept = await backend.transcript(threadID: threadID)
    let after = await backend.threadReadCounts()
    let fresh = makeBackend()
    try await fresh.connect()
    let whole = await fresh.transcript(threadID: threadID)
    let one = await fresh.threadReadCounts()
    let again = await backend.transcript(threadID: threadID)
    await fresh.signOut()
    await fresh.disconnect()
    let new = after.onlyWhatsNewBytes - before.onlyWhatsNewBytes
    let was = after.whole > before.whole ? "\(after.wholeBytes - before.wholeBytes) bytes, whole" : "\(new) bytes, only what's new"
    let isSame = whole != nil && (whole == kept || whole == again)
    let verdict = isSame ? "says the same" : kept == again ? "DIFFERS" : "moved on in between, so can't be compared"
    say("  read \(was), against \(one.wholeBytes) bytes for all of it: \(verdict)")
}
