import Foundation
import ShadesCore

struct T3TurnTracker {
    let threadID: String
    let messageID: String
    private(set) var threadTitle: String
    private(set) var runID: String?
    private(set) var isFinished = false

    private var provider: String
    private var messages: [(id: String, text: String)] = []
    private var askedRequests: Set<String> = []
    private var commandsAndFileChanges: [String: T3Wire.TurnItem] = [:]
    private var lastError: String?
    private var lastErrorClass: String?
    private var lastUsageLimitResetAt: Date?

    init(threadID: String, messageID: String, threadTitle: String, runID: String? = nil, provider: String = "") {
        self.threadID = threadID
        self.messageID = messageID
        self.threadTitle = threadTitle
        self.runID = runID
        self.provider = provider
    }

    mutating func apply(_ item: T3Wire.ThreadItem) -> [AgentReplyEvent] {
        guard !isFinished else { return [] }
        switch item {
        case let .snapshot(projection, _):
            threadTitle = projection.thread.title
            provider = projection.thread.modelSelection?.instanceId ?? provider
            var events: [AgentReplyEvent] = []
            let runs = projection.runs.compactMap(\.value)
            if let run = runs.first(where: { $0.userMessageId == messageID }) { runID = run.id }
            for turnItem in projection.turnItems.compactMap(\.value) { events += apply(turnItem) }
            if let run = runs.first(where: { $0.id == runID }) { events += apply(run) }
            return events
        case let .event(.run(run), _):
            return apply(run)
        case let .event(.turnItem(turnItem), _):
            return apply(turnItem)
        case let .event(.renamed(title), _):
            threadTitle = title
            return []
        case .event(.other, _), .other:
            return []
        }
    }

    private mutating func apply(_ run: T3Wire.Run) -> [AgentReplyEvent] {
        guard run.userMessageId == messageID || run.id == runID else { return [] }
        runID = run.id
        switch run.outcome {
        case .completed:
            isFinished = true
            return [.finished(fullText: fullText)]
        case .failed:
            isFinished = true
            let message = lastError ?? "The agent ran into a problem."
            if let detected = ClaudeUsageLimit.detect(errorClass: lastErrorClass, message: lastError, resetAt: lastUsageLimitResetAt) {
                return [.usageLimited(message: message, resetAt: detected.resetAt)]
            }
            return [.failed(message: message)]
        case .stopped:
            isFinished = true
            return [.failed(message: lastError ?? "The agent was stopped.")]
        case nil:
            return []
        }
    }

    private mutating func apply(_ item: T3Wire.TurnItem) -> [AgentReplyEvent] {
        if runID == nil, item.isUserMessage, item.messageId == messageID, let run = item.runId {
            runID = run
            return []
        }
        guard let runID, item.runId == runID else { return [] }

        if item.isAssistantMessage, item.parentItemId == nil, let id = item.messageId, let text = item.text {
            return applyMessage(id: id, text: text)
        }
        if item.isError {
            lastError = item.failure?.message ?? lastError
            lastErrorClass = item.failure?.errorClass
            lastUsageLimitResetAt = item.failure?.resetAt
            return []
        }
        if item.isCommandOrFileChange, let nativeID = item.nativeItemRef?.nativeId {
            commandsAndFileChanges[nativeID] = item
            return []
        }
        if item.isOpenApproval, let requestID = item.requestId,
           let kind = T3Wire.approvalKind(item.requestKind), askedRequests.insert(requestID).inserted {
            return [.needsApproval(ApprovalRequest(
                id: requestID,
                threadID: threadID,
                threadTitle: threadTitle,
                kind: kind,
                summary: T3Wire.approvalSummary(
                    kind: kind,
                    item: item,
                    related: item.nativeItemRef.flatMap { commandsAndFileChanges[$0.nativeId] },
                    provider: provider
                ),
                createdAt: item.startedAt ?? item.updatedAt ?? Date()
            ))]
        }
        return []
    }

    private mutating func applyMessage(id: String, text: String) -> [AgentReplyEvent] {
        guard let index = messages.firstIndex(where: { $0.id == id }) else {
            guard !text.isEmpty else { return [] }
            let separator = messages.isEmpty ? "" : Self.messageSeparator
            messages.append((id, text))
            return [.text(delta: separator + text)]
        }
        let known = messages[index].text
        guard !known.hasPrefix(text) else { return [] }
        messages[index].text = text
        guard text.hasPrefix(known) else { return [] }
        return [.text(delta: String(text.dropFirst(known.count)))]
    }

    private var fullText: String {
        messages.map(\.text).joined(separator: Self.messageSeparator)
    }

    private static let messageSeparator = "\n\n"
}
