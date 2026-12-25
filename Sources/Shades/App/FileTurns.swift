import Foundation

struct FileTurns {
    struct Turn {
        fileprivate let before: Task<Void, Never>?
        fileprivate let over: AsyncStream<Void>.Continuation

        func comes() async { await before?.value }
        func isOver() { over.finish() }
    }

    private var last: [String: Task<Void, Never>] = [:]

    mutating func next(in threadID: String) -> Turn {
        let (going, over) = AsyncStream.makeStream(of: Void.self)
        let turn = Turn(before: last[threadID], over: over)
        last[threadID] = Task { for await _ in going {} }
        return turn
    }
}
