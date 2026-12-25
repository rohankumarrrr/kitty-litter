import Foundation

struct EmphasisMarks {
    private struct Run {
        var mark: Character
        var count: Int
        var left: Range<Int>
        var opens: Bool
        var closes: Bool

        static let marks: [Character] = ["*", "_", "~"]
        static let kinds = marks.count * 6

        var kind: Int {
            (Self.marks.firstIndex(of: mark) ?? 0) * 6 + count % 3 * 2 + (closes ? 1 : 0)
        }

        func pairs(with closer: Run) -> Bool {
            guard mark == closer.mark else { return false }
            if mark == "~" { return count == closer.count }
            guard closes || closer.opens else { return true }
            return (count + closer.count) % 3 != 0 || (count % 3 == 0 && closer.count % 3 == 0)
        }
    }

    private var runs: [Run] = []
    private var paired: [Range<Int>] = []

    static func isMark(_ character: Character) -> Bool {
        character == "*" || character == "_" || character == "~"
    }

    mutating func note(_ mark: Character, count: Int, at offset: Int, after before: Character?, before after: Character?) {
        guard mark != "~" || count <= 2 else { return }
        let spaceBefore = before?.isWhitespace ?? true, spaceAfter = after?.isWhitespace ?? true
        let pointBefore = Self.isPunctuation(before), pointAfter = Self.isPunctuation(after)
        let leads = !spaceAfter && (!pointAfter || spaceBefore || pointBefore)
        let trails = !spaceBefore && (!pointBefore || spaceAfter || pointAfter)
        let opens = mark == "_" ? leads && (!trails || pointBefore) : leads
        let closes = mark == "_" ? trails && (!leads || pointAfter) : trails
        guard opens || closes else { return }
        runs.append(Run(mark: mark, count: count, left: offset..<offset + count, opens: opens, closes: closes))
    }

    mutating func endParagraph() {
        if runs.isEmpty { return }
        var openers = [[Int]](repeating: [], count: Run.kinds)
        for index in runs.indices {
            while runs[index].closes, !runs[index].left.isEmpty,
                  let opener = openers.compactMap(\.last).filter({ runs[$0].pairs(with: runs[index]) }).max() {
                let opening = runs[opener].left, closing = runs[index].left
                let taken = min(opening.count, closing.count, 2)
                paired.append(opening.upperBound - taken..<opening.upperBound)
                paired.append(closing.lowerBound..<closing.lowerBound + taken)
                runs[opener].left = opening.lowerBound..<opening.upperBound - taken
                runs[index].left = closing.lowerBound + taken..<closing.upperBound
                let lastKept = runs[opener].left.isEmpty ? opener - 1 : opener
                for kind in openers.indices {
                    while let last = openers[kind].last, last > lastKept { openers[kind].removeLast() }
                }
            }
            if runs[index].opens, !runs[index].left.isEmpty { openers[runs[index].kind].append(index) }
        }
        runs.removeAll(keepingCapacity: true)
    }

    func removed(from text: String) -> String {
        guard !paired.isEmpty else { return text }
        let bytes = Array(text.utf8)
        var kept: [UInt8] = []
        kept.reserveCapacity(bytes.count)
        var from = 0
        for pair in paired.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            kept.append(contentsOf: bytes[from..<pair.lowerBound])
            from = pair.upperBound
        }
        kept.append(contentsOf: bytes[from...])
        return String(decoding: kept, as: UTF8.self)
    }

    private static func isPunctuation(_ character: Character?) -> Bool {
        guard let character else { return false }
        if let ascii = character.asciiValue { return ascii > 32 && ascii < 127 && !character.isLetter && !character.isNumber }
        return character.isPunctuation
    }
}
