import Foundation
import ShadesCore

extension T3Backend {
    public func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken {
        try await connect()
        var refusal: Error?
        for (number, intent) in Self.tries(after: refused, steers: behavior == .steer) {
            let unread = refusal == nil ? T3Error.notRunning : T3Error.connectionLost
            guard let read = await reader.readWhole(answer.threadID) else { throw unread }
            if read.isIncomplete(for: answer.threadID) {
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
            case .unknownLegacy: return .cantTell
            case .cantTell:
                guard answer.isCarriedOut else { return .cantTell }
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
        guard let after = await reader.readWhole(answer.threadID), !after.isIncomplete(for: answer.threadID) else { throw T3Error.connectionLost }
        switch Self.standing(of: answer, in: after) {
        case .answered(let text?): return text == answer.text ? .yours : .another(text)
        case .answered(nil): throw T3Error.connectionLost
        case .asks, .changed, .cantTell, .unknownLegacy: break
        }
        if let refusal { throw refusal }
        throw T3Error.connectionLost
    }

    private static func standing(of answer: CardAnswer, in read: T3Wire.Projection) -> ThreadRequests.Standing {
        guard !read.isIncomplete(for: answer.threadID) else { return .cantTell }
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
        let isTainted: Bool
    }

    private static func answerText(_ text: String?, omitted: Bool?) -> String? {
        guard omitted != true, let text, !text.isEmpty else { return nil }
        return text
    }

    static func sentMessages(in projection: Projection) -> [SentMessage] {
        let knownRuns = Set(projection.runs.compactMap(\.value).map(\.id))
        let hasMessagesList = projection.messages != nil
        let decodedMessages = (projection.messages ?? []).compactMap(\.value)
        let messageCounts = Dictionary(decodedMessages.map { ($0.id, 1) }, uniquingKeysWith: +)
        var validUserMessageIDs: Set<String> = []
        let kept = decodedMessages.compactMap { message -> SentMessage? in
            let validRole = message.role == nil || message.role == "user"
            let knownRun = message.runId.map(knownRuns.contains) ?? true
            let text = answerText(message.text, omitted: message.textOmitted)
            let validMessage = validRole
                && knownRun
                && message.streaming != true
                && message.textOmitted != true
                && (messageCounts[message.id] ?? 0) == 1
                && text != nil
            if validMessage { validUserMessageIDs.insert(message.id) }
            guard AnswerID.parts(of: message.id) != nil else { return nil }
            let tainted = !validMessage
            return SentMessage(id: message.id, run: message.runId, text: tainted ? nil : text, isTainted: tainted)
        }
        let decodedItems = projection.turnItems.compactMap(\.value)
        let itemCounts = Dictionary(
            decodedItems
                .filter { $0.isUserMessage || $0.isAssistantMessage }
                .compactMap(\.messageId)
                .map { ($0, 1) },
            uniquingKeysWith: +
        )
        let shown = decodedItems.compactMap { item -> SentMessage? in
            guard let messageID = item.messageId, AnswerID.parts(of: messageID) != nil else { return nil }
            if item.isUserMessage {
                let text = answerText(item.text, omitted: item.textOmitted)
                let hasKnownRun = item.runId.map(knownRuns.contains) == true
                let backedByMessage = !hasMessagesList || validUserMessageIDs.contains(messageID)
                let tainted = item.parentItemId != nil
                    || item.streaming == true
                    || item.textOmitted == true
                    || (itemCounts[messageID] ?? 0) > 1
                    || !hasKnownRun
                    || !backedByMessage
                    || text == nil
                return SentMessage(id: messageID, run: item.runId, text: tainted ? nil : text, isTainted: tainted)
            }
            if item.isAssistantMessage {
                return SentMessage(id: messageID, run: item.runId, text: nil, isTainted: true)
            }
            return nil
        }
        let started = projection.runs.compactMap(\.value).compactMap { run -> SentMessage? in
            guard AnswerID.parts(of: run.userMessageId) != nil else { return nil }
            return SentMessage(id: run.userMessageId, run: run.id, text: nil, isTainted: false)
        }
        return kept + shown + started
    }

    private static func resolvedAnswer(id: String, in messages: [SentMessage]) -> HeldAnswer {
        let texts = Set(messages.compactMap(\.text))
        let nonNilRuns = Set(messages.compactMap(\.run))
        let isTainted = messages.contains(where: \.isTainted) || texts.count > 1 || nonNilRuns.count > 1
        return HeldAnswer(id: id, text: isTainted ? nil : texts.first)
    }

    static func turns(in projection: Projection) -> [ThreadTurn] {
        let runs = projection.runs.compactMap(\.value).sorted { ($0.ordinal ?? .max) < ($1.ordinal ?? .max) }
        let decodedItems = projection.turnItems.compactMap(\.value)
        let decodedMessages = (projection.messages ?? []).compactMap(\.value)
        let streamingRuns = Set(
            decodedItems
                .filter { $0.isAssistantMessage && $0.streaming == true }
                .compactMap(\.runId)
            + decodedMessages
                .filter { $0.role == "assistant" && $0.streaming == true }
                .compactMap(\.runId)
        )
        let spoken = ownItems(decodedItems).filter(\.isSpoken)
        let spokenByRun = Dictionary(grouping: spoken.compactMap { item in
            item.runId.flatMap { run in item.text.map { (run, $0) } }
        }, by: \.0).mapValues { $0.map(\.1) }
        let answers = heldAnswers(in: projection, among: Set(runs.map(\.id)))
        let asked = runs.map { run in
            let words = run.status == "rolled_back" ? [] : (spokenByRun[run.id] ?? [])
            let isStreaming = streamingRuns.contains(run.id)
            return ThreadTurn(
                run: run.id,
                report: run.outcome == .completed && !isStreaming ? words.last : nil,
                answers: answers[run.id] ?? [],
                spoken: words,
                isActive: run.outcome == nil || isStreaming,
                isCompleted: run.outcome == .completed && !isStreaming
            )
        }
        return asked + (answers[nil].map { [ThreadTurn(run: nil, report: nil, answers: $0)] } ?? [])
    }

    private static func heldAnswers(in projection: Projection, among runs: Set<String>) -> [String?: [HeldAnswer]] {
        let sent = Dictionary(grouping: sentMessages(in: projection), by: \.id)
        let held = sent.sorted { $0.key < $1.key }.map { id, messages -> (run: String?, answer: HeldAnswer) in
            let nonNilRuns = Set(messages.compactMap(\.run))
            let run = nonNilRuns.count == 1 ? nonNilRuns.first.flatMap { runs.contains($0) ? $0 : nil } : nil
            return (run: run, answer: resolvedAnswer(id: id, in: messages))
        }
        return Dictionary(grouping: held, by: \.run).mapValues { $0.map(\.answer) }
    }
}
