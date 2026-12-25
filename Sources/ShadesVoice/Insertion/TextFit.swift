import Foundation

enum TextFit {
    static func fit(_ text: String, before: String?, after: String?) -> String {
        var result = text
        guard !result.isEmpty else { return result }

        if let before, !before.isEmpty {
            if !startsASentence(after: before), !startsWithKeptCapital(result) {
                result = result.prefix(1).lowercased() + result.dropFirst()
            }
            if let last = before.last, !last.isWhitespace, !"([{\"'“‘/-".contains(last), !isPunctuationStart(result) {
                result = " " + result
            }
        }

        if let after, let next = after.first, !next.isNewline {
            if result.hasSuffix("."), !result.hasSuffix(".."), !hasListShape(result), carriesOn(after, from: before) {
                result.removeLast()
            }
            if !next.isWhitespace, !".,;:!?)]}\"'”’".contains(next) {
                result += " "
            }
        }
        return result
    }

    static func inPlace(of original: String, _ text: String) -> String {
        let leading = String(original.prefix(while: \.isWhitespace))
        let trailing = String(original.reversed().prefix(while: \.isWhitespace).reversed())
        return leading + text.trimmingCharacters(in: .whitespacesAndNewlines) + trailing
    }

    private static func startsASentence(after before: some StringProtocol) -> Bool {
        if hasNewlineTail(before) { return true }
        guard let last = before.lastIndex(where: { !$0.isWhitespace }) else { return true }
        if ".!?:".contains(before[last]) { return true }
        let said = before[..<last]
        guard let stop = said.last(where: { !closers.contains($0) }), ".!?".contains(stop) else { return false }
        switch before[last] {
        case "\"", "”", "'", "’": return true
        case ")": return said.lastIndex(of: "(").map { startsASentence(after: said[..<$0]) } ?? true
        case "]": return said.lastIndex(of: "[").map { startsASentence(after: said[..<$0]) } ?? true
        default: return false
        }
    }

    private static let closers: Set<Character> = ["\"", "”", "'", "’", ")", "]"]

    private static func carriesOn(_ after: String, from before: String?) -> Bool {
        let rest = after.drop(while: { $0.isWhitespace && !$0.isNewline })
        guard let next = rest.first, !next.isNewline else { return false }
        guard next.isUppercase else { return true }
        return startsWithKeptCapital(String(rest)) && !startsASentence(after: before ?? "")
    }

    private static func hasNewlineTail(_ text: some StringProtocol) -> Bool {
        text.last(where: { !($0 == " " || $0 == "\t") })?.isNewline ?? true
    }

    private static func isPunctuationStart(_ text: String) -> Bool {
        text.first.map { ".,;:!?)]}".contains($0) } ?? false
    }

    private static func hasListShape(_ text: String) -> Bool { text.contains("\n") }

    private static func startsWithKeptCapital(_ text: String) -> Bool {
        guard let word = text.split(whereSeparator: { $0.isWhitespace }).first else { return true }
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        if core == "I" || core.hasPrefix("I'") || core.hasPrefix("I’") { return true }
        if core.dropFirst().contains(where: \.isUppercase) || core.contains(where: \.isNumber) { return true }
        return !everydayStarters.contains(core.lowercased())
    }

    private static let everydayStarters: Set<String> = [
        "a", "an", "the", "and", "but", "or", "so", "if", "then", "when", "while", "because", "that", "this", "these",
        "those", "it", "it's", "we", "we're", "you", "you're", "they", "they're", "he", "she", "there", "here", "to",
        "for", "of", "in", "on", "at", "with", "by", "from", "as", "not", "also", "maybe", "just", "can", "could",
        "should", "would", "will", "what", "why", "how", "which", "who", "where", "let's", "please", "okay", "yes", "no",
        "my", "our", "your", "their", "his", "her", "its", "one", "some", "all", "any", "each", "every", "have", "has",
        "had", "do", "does", "did", "is", "are", "was", "were", "be", "been", "actually", "really", "still", "now",
    ]
}
