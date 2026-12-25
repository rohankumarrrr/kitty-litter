import Foundation

@MainActor
final class StreamingReveal {
    static let minCharsPerSecond: Double = 90
    static let backlogDrainSeconds: TimeInterval = 0.4
    static let endFinishSeconds: TimeInterval = 0.3
    static let wordHoldbackSeconds: TimeInterval = 0.25
    static let fallbackInterval: TimeInterval = 0.1

    private(set) var fullText: String
    private(set) var shownCount: Int
    private(set) var isFinished: Bool
    private var lastGrowthAt: Date
    private var lastTickAt: Date
    private var finishedAt: Date?
    private var carry: Double = 0

    var isCaughtUp: Bool {
        shownCount >= fullText.count
    }

    var shownText: String {
        if shownCount >= fullText.count { return fullText }
        let prefix = String(fullText.prefix(shownCount))
        return Self.closeMarkdown(prefix)
    }

    init(initialText: String, isHistory: Bool, alreadyShown: Int = 0, now: Date = Date()) {
        fullText = initialText
        isFinished = false
        shownCount = (isHistory || Motion.isReduced) ? initialText.count : min(alreadyShown, initialText.count)
        lastGrowthAt = now
        lastTickAt = now
    }

    func append(fullText next: String, finished: Bool, now: Date = Date()) {
        if next != fullText {
            if !next.hasPrefix(fullText) {
                shownCount = min(shownCount, next.count)
            }
            fullText = next
            lastGrowthAt = now
        }
        if finished && !isFinished {
            isFinished = true
            finishedAt = now
        }
        if Motion.isReduced {
            shownCount = fullText.count
        }
    }

    func revealImmediately() {
        shownCount = fullText.count
        carry = 0
    }

    @discardableResult
    func tick(now: Date = Date()) -> Bool {
        let elapsed = max(now.timeIntervalSince(lastTickAt), 0)
        lastTickAt = now
        if Motion.isReduced {
            let changed = shownCount != fullText.count
            shownCount = fullText.count
            return changed
        }
        guard shownCount < fullText.count else { return false }

        let ceiling = releasableLimit(now: now)
        guard shownCount < ceiling else { return false }

        let backlog = ceiling - shownCount
        let rate: Double
        if isFinished {
            let finishStart = finishedAt ?? now
            let timeLeft = max(Self.endFinishSeconds - now.timeIntervalSince(finishStart), 0.016)
            rate = max(Self.minCharsPerSecond, Double(backlog) / timeLeft)
        } else {
            rate = max(Self.minCharsPerSecond, Double(backlog) / Self.backlogDrainSeconds)
        }

        let step = max(elapsed, 0.016)
        carry += rate * step
        let budget = Int(carry.rounded(.down))
        guard budget > 0 else { return false }
        carry -= Double(budget)

        let target = min(shownCount + budget, ceiling)
        let nextCount = wordBoundary(atOrAfter: target, limit: ceiling)
        guard nextCount > shownCount else { return false }
        shownCount = nextCount
        if shownCount >= fullText.count { carry = 0 }
        return true
    }

    private func releasableLimit(now: Date) -> Int {
        if isFinished { return fullText.count }
        if now.timeIntervalSince(lastGrowthAt) >= Self.wordHoldbackSeconds {
            return fullText.count
        }
        guard let last = fullText.last, !Self.isBoundary(last) else {
            return fullText.count
        }
        var count = fullText.count
        for character in fullText.reversed() {
            if Self.isBoundary(character) { return count }
            count -= 1
        }
        return 0
    }

    private func wordBoundary(atOrAfter target: Int, limit: Int) -> Int {
        guard target < limit else { return limit }
        let start = fullText.index(fullText.startIndex, offsetBy: target)
        let end = fullText.index(fullText.startIndex, offsetBy: limit)
        var cursor = start
        var offset = target
        while cursor < end {
            if Self.isBoundary(fullText[cursor]) {
                return offset + 1
            }
            cursor = fullText.index(after: cursor)
            offset += 1
        }
        return limit
    }

    private static func isBoundary(_ character: Character) -> Bool {
        character.isWhitespace || character.isNewline || ".,;:!?)]}".contains(character)
    }

    static func closeMarkdown(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var inFence = false
        var inInlineCode = false
        var boldCount = 0

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for line in lines {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            let chars = Array(line)
            var index = 0
            while index < chars.count {
                if chars[index] == "`" {
                    inInlineCode.toggle()
                    index += 1
                } else if !inInlineCode, index + 1 < chars.count, chars[index] == "*", chars[index + 1] == "*" {
                    boldCount += 1
                    index += 2
                } else {
                    index += 1
                }
            }
        }

        var closed = text
        if inFence {
            if !closed.hasSuffix("\n") { closed.append("\n") }
            closed.append("```")
        } else {
            if inInlineCode { closed.append("`") }
            if boldCount % 2 == 1 { closed.append("**") }
        }
        return closed
    }
}
