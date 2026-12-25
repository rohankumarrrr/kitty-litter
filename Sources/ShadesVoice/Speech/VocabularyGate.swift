import CoreServices
import Foundation

enum EverydayWords {
    static func contains(_ word: String) -> Bool {
        let lowered = word.lowercased() as CFString
        return DCSCopyTextDefinition(nil, lowered, CFRange(location: 0, length: CFStringGetLength(lowered))) != nil
    }
}

enum VocabularyGate {
    static func allows(heard: String, term: String, isEveryday: (String) -> Bool = EverydayWords.contains) -> Bool {
        let heardLetters = compact(heard)
        let termLetters = compact(term)
        guard !heardLetters.isEmpty, !termLetters.isEmpty else { return false }

        let longest = max(heardLetters.count, termLetters.count)
        let similarity = 1 - Double(CleanupGuard.editDistance(heardLetters, termLetters)) / Double(longest)
        if similarity >= 0.75 { return true }

        let words = heard.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
        return !words.contains { word in
            word.allSatisfy(\.isNumber) || (word.allSatisfy(\.isLetter) && isEveryday(word))
        }
    }

    static func apply(
        replacements: [(heard: String, term: String)],
        to base: String,
        allowed: (String, String) -> Bool = { allows(heard: $0, term: $1) }
    ) -> String {
        var result = base
        for replacement in replacements where allowed(replacement.heard, replacement.term) {
            if let range = wholeWords(replacement.heard, in: result) {
                result.replaceSubrange(range, with: replacement.term)
            }
        }
        return result
    }

    private static func wholeWords(_ words: String, in text: String) -> Range<String.Index>? {
        func isInAWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        var from = text.startIndex
        while let range = text.range(of: words, options: .caseInsensitive, range: from..<text.endIndex) {
            let isWhole = !isInAWord(text[..<range.lowerBound].last) && !isInAWord(text[range.upperBound...].first)
            if isWhole { return range }
            from = text.index(after: range.lowerBound)
        }
        return nil
    }

    private static func compact(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
