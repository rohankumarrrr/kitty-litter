import Foundation
import ShadesCore

extension T3Backend {
    public func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken {
        try await connect()
        var refusal: Error?
        for (number, intent) in Self.tries(after: refused, steers: behavior == .steer) {
            let unread = refusal == nil ? T3Error.notRunning : T3Error.connectionLost
            guard let read = await reader.readWhole(answer.threadID) else { throw unread }
            if Self.isIncomplete(read) {
                if let exact = T3Wire.sentMessages(in: read).filter({ $0.id == answer.request }).compactMap(\.text).first {
                    return exact == answer.text ? .yours : .another(exact)
                }
                let isLegacyCard = AnswerID.parts(of: answer.request)?.run.hasPrefix("card-") == true
                if !read.hasIncompleteRunsOrSpoken, !isLegacyCard,
                   case .answered(let text?) = ThreadRequests(T3Wire.turns(in: read)).standing(of: answer)
                {
                    return text == answer.text ? .yours : .another(text)
                }
                guard answer.isCarriedOut else { return .cantTell }
                throw unread
            }
            switch Self.standing(of: answer, in: read) {
            case .asks: break
            case .answered(let held?): return held == answer.text ? .yours : .another(held)
            case .answered(nil):
                guard answer.isCarriedOut else { return .cantTell }
                throw unread
            case .changed: return .changed
            case .cantTell:
                let isLegacyCard = AnswerID.parts(of: answer.request)?.run.hasPrefix("card-") == true
                guard answer.isCarriedOut, !isLegacyCard else { return .cantTell }
                throw unread
            }
            if await listsARun(missingFrom: read, of: answer.threadID) {
                guard answer.isCarriedOut else { return .cantTell }
                throw unread
            }
            guard await isShown() else { return .changed }
            do {
                try await dispatch(answer, number: number, intent: intent)
                refusal = nil
                break
            } catch T3Error.rejected(let reason) {
                refusal = T3Error.rejected(reason)
                if intent == nil { await refused.note(number) }
            }
        }
        guard let after = await reader.readWhole(answer.threadID), !Self.isIncomplete(after) else { throw T3Error.connectionLost }
        switch Self.standing(of: answer, in: after) {
        case .answered(let text?): return text == answer.text ? .yours : .another(text)
        case .answered(nil): throw T3Error.connectionLost
        case .asks, .changed, .cantTell: break
        }
        if let refusal { throw refusal }
        throw T3Error.connectionLost
    }

    private static func isIncomplete(_ read: T3Wire.Projection) -> Bool {
        read.hasDroppedItems || read.hasIncompleteRunsOrSpoken
    }

    private static func standing(of answer: CardAnswer, in read: T3Wire.Projection) -> ThreadRequests.Standing {
        guard !isIncomplete(read) else { return .cantTell }
        return ThreadRequests(T3Wire.turns(in: read)).standing(of: answer)
    }

    // Outside the repo: T3 runs a command ID once, forgets some refusals and keeps the rest for good, so an ID is only given up once it's refused without a steer too.
    private static func tries(after refused: RefusedTries, steers: Bool) -> [(number: Int, intent: String?)] {
        let first = refused.last + 1
        return (steers ? [(first, "steer")] : []) + [(first, nil), (first + 1, nil)]
    }

    private func dispatch(_ answer: CardAnswer, number: Int, intent: String?) async throws {
        let message = T3Wire.DispatchMessage(
            commandId: number == 1 ? answer.request : "\(answer.request):\(number)",
            threadId: answer.threadID,
            messageId: answer.request,
            text: answer.text,
            attachments: [],
            modelSelection: nil,
            deliveryIntent: intent
        )
        let _: T3Wire.DispatchResult = try await socket.call(T3Wire.Method.dispatchCommand, message)
    }
}

extension T3Wire {
    struct SentMessage {
        let id: String
        let run: String?
        let text: String?
    }

    private static func answerText(_ text: String?, omitted: Bool?) -> String? {
        guard omitted != true, let text, !text.isEmpty else { return nil }
        return text
    }

    static func sentMessages(in projection: Projection) -> [SentMessage] {
        let kept = (projection.messages ?? []).compactMap(\.value).map { SentMessage(id: $0.id, run: $0.runId, text: answerText($0.text, omitted: $0.textOmitted)) }
        let shown = projection.turnItems.compactMap(\.value).filter(\.isUserMessage).compactMap { item in
            item.messageId.map { SentMessage(id: $0, run: item.runId, text: answerText(item.text, omitted: item.textOmitted)) }
        }
        let started = projection.runs.compactMap(\.value).map { SentMessage(id: $0.userMessageId, run: $0.id, text: nil) }
        return kept + shown + started
    }

    static func turns(in projection: Projection) -> [ThreadTurn] {
        let runs = projection.runs.compactMap(\.value).sorted { ($0.ordinal ?? .max) < ($1.ordinal ?? .max) }
        let spoken = ownItems(projection.turnItems.compactMap(\.value)).filter(\.isSpoken)
        let spokenByRun = Dictionary(grouping: spoken.compactMap { item in
            item.runId.flatMap { run in item.text.map { (run, $0) } }
        }, by: \.0).mapValues { $0.map(\.1) }
        let answers = heldAnswers(in: projection, among: Set(runs.map(\.id)))
        let asked = runs.map { run in
            let words = run.status == "rolled_back" ? [] : (spokenByRun[run.id] ?? [])
            return ThreadTurn(
                run: run.id,
                report: run.outcome == .completed ? words.last : nil,
                answers: answers[run.id] ?? [],
                spoken: words,
                isActive: run.outcome == nil,
                isCompleted: run.outcome == .completed
            )
        }
        return asked + (answers[nil].map { [ThreadTurn(run: nil, report: nil, answers: $0)] } ?? [])
    }

    private static func heldAnswers(in projection: Projection, among runs: Set<String>) -> [String?: [HeldAnswer]] {
        let sent = Dictionary(grouping: sentMessages(in: projection).filter { AnswerID.parts(of: $0.id) != nil }, by: \.id)
        let held = sent.sorted { $0.key < $1.key }.map { id, messages in
            (run: messages.lazy.compactMap(\.run).first(where: runs.contains), answer: HeldAnswer(id: id, text: messages.lazy.compactMap(\.text).first))
        }
        return Dictionary(grouping: held, by: \.run).mapValues { $0.map(\.answer) }
    }
}
