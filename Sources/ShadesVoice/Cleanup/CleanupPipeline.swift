import Foundation

public final class CleanupPipeline {
    public enum Source: String, Sendable {
        case model, rules, raw
    }

    public struct Outcome: Sendable {
        public var text: String
        public var source: Source
        public var rejection: String?
    }

    private let model: TextCleaning?
    private let rules = RuleCleaner()
    private let lock = NSLock()
    private var spelling = VocabularySpelling(words: [])

    public init(model: TextCleaning?) {
        self.model = model
    }

    public func setVocabulary(_ words: [String]) {
        let spelling = VocabularySpelling(words: words)
        lock.lock()
        self.spelling = spelling
        lock.unlock()
    }

    public func clean(_ raw: String) async -> Outcome {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return Outcome(text: "", source: .raw, rejection: nil) }
        if RuleCleaner.isOnlyFillers(raw) { return Outcome(text: "", source: .rules, rejection: nil) }

        let corrected = rules.correct(raw)

        var rejection: String?
        if let model, !corrected.isEmpty, let cleaned = await model.clean(corrected) {
            let verdict = CleanupGuard.check(raw: raw, cleaned: cleaned)
            if verdict.isAccepted {
                return finish(rules.format(cleaned), source: .model)
            }
            rejection = String(describing: verdict)
        }

        if CleanupGuard.check(raw: raw, cleaned: corrected).isAccepted {
            return finish(rules.format(corrected), source: .rules, rejection: rejection)
        }
        return finish(raw, source: .raw, rejection: rejection)
    }

    private func finish(_ text: String, source: Source, rejection: String? = nil) -> Outcome {
        lock.lock()
        let spelling = self.spelling
        lock.unlock()
        return Outcome(text: spelling.apply(to: text), source: source, rejection: rejection)
    }
}
