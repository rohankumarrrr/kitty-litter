import Foundation
import ShadesCore

final class RefusedAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var tries: [String: Int] = [:]

    subscript(id: String) -> Int {
        get { lock.withLock { tries[id] ?? 0 } }
        set { lock.withLock { tries[id] = newValue } }
    }
}

extension T3Backend {
    public func answer(request id: String, in threadID: String, text: String, behavior: FollowUpBehavior) async throws -> Bool {
        try await connect()
        guard let before = await reader.readWhole(threadID) else { throw T3Error.notRunning }
        if let held = T3Wire.answer(to: id, in: before) { return held.text == text }
        try await dispatchAnswer(id, to: threadID, text: text, steers: behavior == .steer)
        guard let after = await reader.readWhole(threadID), let held = T3Wire.answer(to: id, in: after) else { return true }
        return held.text == text
    }

    // Outside the repo: T3 runs a command ID once, forgets some refusals and keeps the rest for good, so an ID is only given up once it's refused without a steer too.
    private func dispatchAnswer(_ id: String, to threadID: String, text: String, steers: Bool) async throws {
        let first = refusedAnswers[id] + 1
        var refusal: Error?
        let tries: [(number: Int, intent: String?)] = [(first, steers ? "steer" : nil), (first, nil), (first + 1, nil)]
        for (number, intent) in tries {
            let message = T3Wire.DispatchMessage(
                commandId: number == 1 ? id : "\(id):\(number)",
                threadId: threadID,
                messageId: id,
                text: text,
                attachments: [],
                modelSelection: nil,
                deliveryIntent: intent
            )
            do {
                let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, message)
                return
            } catch T3Error.rejected(let reason) {
                refusal = T3Error.rejected(reason)
                if intent == nil { refusedAnswers[id] = number }
            }
        }
        if let refusal { throw refusal }
    }
}

extension T3Wire {
    struct HeldAnswer: Equatable {
        let text: String?
    }

    struct SentMessage {
        let id: String
        let run: String?
        let text: String?
    }

    static func sentMessages(in projection: Projection) -> [SentMessage] {
        let kept = (projection.messages ?? []).compactMap(\.value).map { SentMessage(id: $0.id, run: $0.runId, text: $0.text) }
        let shown = projection.turnItems.compactMap(\.value).filter(\.isUserMessage).compactMap { item in
            item.messageId.map { SentMessage(id: $0, run: item.runId, text: item.text) }
        }
        let started = projection.runs.compactMap(\.value).map { SentMessage(id: $0.userMessageId, run: $0.id, text: nil) }
        return kept + shown + started
    }

    static func answer(to request: String, in projection: Projection) -> HeldAnswer? {
        guard let asked = AnswerID.parts(of: request) else { return nil }
        let runs = projection.runs.compactMap(\.value)
        let turns = Dictionary(runs.enumerated().map { ($1.id, $1.ordinal ?? $0 + 1) }, uniquingKeysWith: { first, _ in first })
        let turnAsked = turns[asked.run] ?? 0
        let answers = sentMessages(in: projection).filter { AnswerID.parts(of: $0.id)?.mark == asked.mark }
        let later = answers.first { ($0.run.flatMap { turns[$0] } ?? .max) > turnAsked }
        guard let held = answers.contains(where: { $0.id == request }) ? request : later?.id else { return nil }
        return HeldAnswer(text: answers.first { $0.id == held && $0.text != nil }?.text)
    }
}
