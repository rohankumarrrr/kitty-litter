import Foundation

public final class RuleCleaner: TextCleaning {
    public init() {}

    public func clean(_ raw: String) async -> String? { tidy(raw) }

    public func tidy(_ raw: String) -> String {
        format(correct(raw))
    }

    func correct(_ raw: String) -> String {
        var words = WordList.parse(raw)
        words = Self.removeFillers(words)
        words = Self.collapseStutters(words)
        words = Self.applyScratchThat(words)
        words = Self.applyCorrections(words)
        return Self.finish(words)
    }

    public func format(_ text: String) -> String {
        var result = SpokenFormatting.apply(to: text)
        result = Self.fixPronounI(result)
        result = SpokenFormatting.tidyListLines(result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func finish(_ words: [SpokenWord]) -> String {
        var words = words
        guard !words.isEmpty else { return "" }
        words[0].capitalize()
        return fixPronounI(addEndPunctuation(WordList.render(words)))
    }

    private static let fillers: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhhh", "uhm", "uhmm", "er", "erm", "hm", "hmm", "hmmm", "mm", "mmm", "mhm",
    ]

    private static let beforeRealYouKnow: Set<String> = [
        "do", "did", "does", "if", "as", "what", "when", "that", "how", "don't", "didn't", "would", "could", "should",
        "will", "can", "let", "then", "because", "why", "where", "who", "and", "but",
    ]

    static func isOnlyFillers(_ text: String) -> Bool {
        let words = WordList.parse(text)
        return !words.isEmpty && removeFillers(words).isEmpty
    }

    static func removeFillers(_ input: [SpokenWord]) -> [SpokenWord] {
        var output: [SpokenWord] = []
        var i = 0
        var capitalizeNext = false

        func drop(_ dropped: SpokenWord) {
            if !output.isEmpty {
                let ownEnd = dropped.trailing.filter { ".?!".contains($0) }
                if !ownEnd.isEmpty {
                    output[output.count - 1].trailing = ownEnd
                } else if dropped.trailing.contains(","), output[output.count - 1].trailing == "," {
                    output[output.count - 1].trailing = ""
                }
            }
            if dropped.isCapitalized || output.isEmpty { capitalizeNext = true }
        }

        while i < input.count {
            let word = input[i]
            var skip = 0
            if fillers.contains(word.key) {
                skip = 1
            } else if isFillerYouKnow(input, at: i) {
                skip = 2
            } else if isFillerLike(input, at: i) {
                skip = 1
            }
            if skip > 0 {
                var dropped = word
                dropped.trailing = input[i + skip - 1].trailing
                drop(dropped)
                i += skip
                continue
            }
            var kept = word
            if capitalizeNext {
                kept.capitalize()
                capitalizeNext = false
            }
            output.append(kept)
            i += 1
        }
        return output
    }

    private static func isFillerYouKnow(_ words: [SpokenWord], at i: Int) -> Bool {
        guard i + 1 < words.count, words[i].key == "you", words[i + 1].key == "know" else { return false }
        if i > 0, beforeRealYouKnow.contains(words[i - 1].key), !words[i - 1].hasPause { return false }
        return words[i + 1].hasPause || i + 2 == words.count
    }

    private static func isFillerLike(_ words: [SpokenWord], at i: Int) -> Bool {
        guard words[i].key == "like", i > 0, i + 1 < words.count else { return false }
        return words[i - 1].trailing == "," && words[i].trailing == ","
    }

    private static let realRepeats: Set<String> = [
        "that", "had", "no", "very", "really", "so", "bye", "hello", "hi", "hey", "yes", "yeah", "ha", "knock", "there",
        "pretty", "many", "much", "more", "now", "please", "wait", "go", "oh", "okay", "ok", "never", "far", "long",
        "night", "sorry", "thanks", "again", "what", "why", "cool", "nice", "right",
    ]

    static func collapseStutters(_ input: [SpokenWord]) -> [SpokenWord] {
        var words = input
        var i = 0
        while i < words.count {
            var collapsed = false
            for length in stride(from: 3, through: 1, by: -1) where i + 2 * length <= words.count {
                let first = words[i..<(i + length)].map(\.key)
                let second = words[(i + length)..<(i + 2 * length)].map(\.key)
                guard first == second, !first.contains(where: WordList.isNumber) else { continue }
                if length == 1, realRepeats.contains(first[0]) { continue }
                let capitalized = words[i].isCapitalized
                words.removeSubrange(i..<(i + length))
                if capitalized { words[i].capitalize() }
                collapsed = true
                break
            }
            if !collapsed { i += 1 }
        }
        return words
    }

    private static let scratchMarkers: [[String]] = [["scratch", "that"], ["strike", "that"]]

    private static func isScratchThat(_ words: [SpokenWord], at i: Int) -> Bool {
        guard scratchMarkers.contains([words[i].key, words[i + 1].key]), i == 0 || words[i - 1].hasPause else { return false }
        return i + 2 == words.count || words[i + 1].hasPause
    }

    static func applyScratchThat(_ input: [SpokenWord]) -> [SpokenWord] {
        var words = input
        var i = 0
        while i + 1 < words.count {
            guard isScratchThat(words, at: i) else {
                i += 1
                continue
            }
            let start = clauseStart(in: words, before: i)
            guard start < i else {
                i += 2
                continue
            }
            words.removeSubrange(start..<(i + 2))
            if start < words.count, start == 0 || words[start - 1].endsSentence { words[start].capitalize() }
            i = start
        }
        return words
    }

    private static func clauseStart(in words: [SpokenWord], before index: Int) -> Int {
        var i = index - 1
        guard i >= 0 else { return 0 }
        while i > 0 {
            if words[i - 1].endsSentence || words[i - 1].trailing.contains(",") { return i }
            i -= 1
        }
        return 0
    }

    private static let strongMarkers: [[String]] = [
        ["no", "wait", "actually"], ["no", "sorry", "i", "mean"], ["sorry", "i", "mean"], ["no", "i", "mean"],
        ["no", "wait"], ["wait", "no"], ["no", "actually"], ["no", "sorry"], ["or", "rather"],
    ]

    private static let weakMarkers: [[String]] = [["i", "mean"], ["actually"], ["sorry"], ["no"], ["rather"]]

    private static let makeThat = [["actually", "make", "that"], ["make", "that"]]

    static func applyCorrections(_ input: [SpokenWord]) -> [SpokenWord] {
        var words = input
        var i = 1
        while i < words.count {
            let makingThat = makeThat.first { matches($0, in: words, at: i) }
            guard let marker = makingThat?.count ?? markerLength(words, at: i), i + marker < words.count else {
                i += 1
                continue
            }
            let left = Array(words[..<i])
            let replacement = Array(words[(i + marker)...])
            let repair = makingThat == nil
                ? repairStart(left: left, right: replacement)
                : swapStart(left: left, right: replacement, saidActually: marker == 3)
            guard let from = repair else {
                i += makingThat?.count ?? 1
                continue
            }
            var fixed = Array(words[..<from])
            if from > 0, fixed[from - 1].trailing == "," { fixed[from - 1].trailing = "" }
            fixed.append(contentsOf: replacement)
            if from == 0 { fixed[0].capitalize() }
            words = fixed
            i = from + 1
        }
        return words
    }

    private static func matches(_ marker: [String], in words: [SpokenWord], at i: Int) -> Bool {
        guard i + marker.count <= words.count else { return false }
        return marker.indices.allSatisfy { words[i + $0].key == marker[$0] }
    }

    private static func markerLength(_ words: [SpokenWord], at i: Int) -> Int? {
        if let strong = strongMarkers.first(where: { matches($0, in: words, at: i) }) {
            return strong.count
        }
        guard words[i - 1].hasPause, let weak = weakMarkers.first(where: { matches($0, in: words, at: i) }) else { return nil }
        return weak.count
    }

    private static func swapStart(left: [SpokenWord], right: [SpokenWord], saidActually: Bool) -> Int? {
        guard let first = right.first, let last = left.last else { return nil }
        let clause = right[...(right.firstIndex(where: \.hasPause) ?? right.count - 1)]
        let window = max(0, left.count - 10)
        let reach = last.hasPause ? 3 : 1
        if WordList.isNumber(first.key), first.key != "one" || clause.count == 1 {
            return lastRun(in: left, from: window, within: reach) { WordList.isNumber($0.key) }
        }
        if WordList.isDay(first.key) { return lastRun(in: left, from: window, within: reach) { WordList.isDay($0.key) } }
        guard last.hasPause || saidActually else { return nil }
        if clause.allSatisfy(\.isCapitalized), last.isCapitalized, left.count > 1 {
            return lastRun(in: left, from: window) { $0.isCapitalized }
        }
        let start = left.count - clause.count
        guard !last.endsSentence, first.key != "the" || saidActually, clause.count >= 2, start >= 0,
              left[start].key == first.key, clause.last?.key == last.key
        else { return nil }
        return start
    }

    private static func repairStart(left: [SpokenWord], right: [SpokenWord]) -> Int? {
        guard let first = right.first, !left.isEmpty else { return nil }
        let window = max(0, left.count - 10)
        if let shared = (window..<left.count).last(where: { left[$0].key == first.key }) { return shared }
        let clauseEnd = right.firstIndex(where: \.hasPause).map { $0 + 1 } ?? right.count
        let phrase = right[..<clauseEnd]
        if phrase.count >= 2, phrase.count <= left.count, phrase.last?.key == left.last?.key {
            return left.count - phrase.count
        }
        if WordList.isNumber(first.key) { return lastRun(in: left, from: window) { WordList.isNumber($0.key) } }
        if WordList.isDay(first.key) { return lastRun(in: left, from: window) { WordList.isDay($0.key) } }
        if first.isCapitalized, let last = left.last, last.isCapitalized, left.count > 1 {
            return lastRun(in: left, from: window) { $0.isCapitalized }
        }
        return nil
    }

    private static func lastRun(
        in words: [SpokenWord], from window: Int, within reach: Int = 3, _ test: (SpokenWord) -> Bool
    ) -> Int? {
        guard let end = (window..<words.count).last(where: { test(words[$0]) }), words.count - end <= reach else { return nil }
        var start = end
        while start > window, test(words[start - 1]) { start -= 1 }
        return start
    }

    private static let questionOpeners: Set<String> = [
        "what", "why", "how", "when", "where", "who", "which", "whose", "is", "are", "am", "was", "were", "do", "does",
        "did", "can", "could", "would", "should", "will", "shall", "have", "has", "what's", "where's", "who's", "how's",
    ]

    private static func addEndPunctuation(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, last.isLetter || last.isNumber else { return trimmed }
        let opener = trimmed.split(separator: " ").first.map { $0.lowercased() } ?? ""
        return trimmed + (questionOpeners.contains(opener) ? "?" : ".")
    }

    private static func fixPronounI(_ text: String) -> String {
        text.replacingOccurrences(of: #"\bi('(?:m|d|ll|ve|re|s))?\b"#, with: "I$1", options: .regularExpression)
    }
}
