import Foundation

enum SpokenFormatting {
    static func apply(to text: String) -> String {
        let words = breakLines(applyEndMarks(text))
        return bulletList(words) ?? numberedList(words) ?? ordinalList(words) ?? WordList.render(words)
    }

    static func lines(in text: String) -> [[SpokenWord]] {
        breakLines(text).reduce(into: []) { lines, word in
            if lines.isEmpty || !word.lineBreak.isEmpty { lines.append([]) }
            lines[lines.count - 1].append(word)
        }
    }

    static func tidyListLines(_ text: String) -> String {
        guard text.contains("\n") else { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let isItem = line.hasPrefix("- ") || line.range(of: #"^\d+\. "#, options: .regularExpression) != nil
            return isItem && line.hasSuffix(".") ? String(line.dropLast()) : String(line)
        }.joined(separator: "\n")
    }

    private static func applyEndMarks(_ text: String) -> String {
        guard let earlier = text.lastIndex(of: "\n") else { return applyEndMark(text) }
        return text[...earlier] + applyEndMark(String(text[text.index(after: earlier)...]))
    }

    private static func applyEndMark(_ text: String) -> String {
        var words = WordList.parse(text)
        guard words.count >= 3 else { return text }
        let tail = words.suffix(2).map(\.key)
        let mark: String
        switch tail {
        case ["question", "mark"]: mark = "?"
        case ["exclamation", "point"], ["exclamation", "mark"]: mark = "!"
        case ["full", "stop"]: mark = "."
        default: return text
        }
        words.removeLast(2)
        words[words.count - 1].trailing = mark
        return WordList.render(words)
    }

    private static let beforeRealPhrase: Set<String> = [
        "a", "an", "the", "this", "that", "each", "every", "one", "another", "any", "per", "my", "your", "our", "their",
        "add", "insert", "start", "for", "with", "and", "or", "of", "to",
    ]

    private static func breakLines(_ text: String) -> [SpokenWord] {
        let words = WordList.parse(text)
        var laidOut: [SpokenWord] = []
        var said = ""
        var i = 0
        while i < words.count {
            if let lineBreak = spokenLineBreak(in: words, at: i) {
                said += lineBreak
                i += 2
                continue
            }
            var word = words[i]
            if !said.isEmpty {
                word.lineBreak = said
                word.capitalize()
                said = ""
            }
            laidOut.append(word)
            i += 1
        }
        return laidOut
    }

    private static func spokenLineBreak(in words: [SpokenWord], at i: Int) -> String? {
        guard i > 0, i + 2 < words.count, words[i].key == "new",
              words[i...(i + 2)].allSatisfy(\.lineBreak.isEmpty),
              !beforeRealPhrase.contains(words[i - 1].key),
              words[i - 1].hasPause || words[i + 1].hasPause
        else { return nil }
        switch words[i + 1].key {
        case "line": return "\n"
        case "paragraph": return "\n\n"
        default: return nil
        }
    }

    private static let minimumItems = 2

    private static func bulletList(_ words: [SpokenWord]) -> String? {
        var marks: [Int] = []
        var i = 0
        while i + 1 < words.count {
            let isMark = words[i].key == "bullet" && words[i + 1].key == "point"
            if isMark { marks.append(i) }
            i += isMark ? 2 : 1
        }
        guard marks.count >= minimumItems else { return nil }
        return list(words: words, marks: marks, markLength: 2) { "- \($1)" }
    }

    private static func numberedList(_ words: [SpokenWord]) -> String? {
        let names = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        var marks: [Int] = []
        var expected = 0
        var i = 0
        while i + 1 < words.count, expected < names.count {
            let isMark = words[i].key == "number"
                && (words[i + 1].key == names[expected] || words[i + 1].key == String(expected + 1))
            if isMark {
                marks.append(i)
                expected += 1
                i += 2
            } else {
                i += 1
            }
        }
        guard marks.count >= minimumItems else { return nil }
        return list(words: words, marks: marks, markLength: 2) { "\($0 + 1). \($1)" }
    }

    private static func ordinalList(_ words: [SpokenWord]) -> String? {
        let order = [["first", "firstly"], ["second", "secondly"], ["third", "thirdly"], ["fourth", "fourthly"], ["fifth", "fifthly"]]
        let lastWords = ["finally", "lastly", "last"]
        var marks: [Int] = []
        for i in words.indices {
            let opens = i == 0 || words[i - 1].hasPause
            guard opens, words[i].trailing == "," || i == 0 || words[i - 1].endsSentence else { continue }
            if marks.count < order.count, order[marks.count].contains(words[i].key) {
                marks.append(i)
            } else if marks.count >= 2, lastWords.contains(words[i].key) {
                marks.append(i)
                break
            }
        }
        guard marks.count >= 3 else { return nil }
        return list(words: words, marks: marks, markLength: 1) { "\($0 + 1). \($1)" }
    }

    private static func list(
        words: [SpokenWord],
        marks: [Int],
        markLength: Int,
        line: (Int, String) -> String
    ) -> String? {
        var text = lead(Array(words[..<marks[0]]))
        for (index, mark) in marks.enumerated() {
            let start = mark + markLength
            let end = index + 1 < marks.count ? marks[index + 1] : words.count
            guard start < end else { return nil }
            let itemEnd = words[start..<end].dropFirst().firstIndex { !$0.lineBreak.isEmpty } ?? end
            if !text.isEmpty { text += words[mark].lineBreak.isEmpty ? "\n" : words[mark].lineBreak }
            text += line(index, item(Array(words[start..<itemEnd])))
            if itemEnd < end { text += words[itemEnd].lineBreak + WordList.render(Array(words[itemEnd..<end])) }
        }
        return text
    }

    private static func item(_ words: [SpokenWord]) -> String {
        var words = words
        words[0].capitalize()
        words[words.count - 1].trailing.removeAll { !"?!".contains($0) }
        return WordList.render(words)
    }

    private static func lead(_ words: [SpokenWord]) -> String {
        guard !words.isEmpty else { return "" }
        var words = words
        words[words.count - 1].trailing = ":"
        words[0].capitalize()
        return WordList.render(words)
    }
}
