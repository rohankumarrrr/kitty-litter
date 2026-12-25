import Foundation

struct PlainWord: Hashable {
    static let none = PlainWord(letters: [])

    let letters: [UInt8]

    var isEmpty: Bool { letters.isEmpty }

    private init(letters: [UInt8]) {
        self.letters = letters
    }

    init(_ word: Substring) {
        letters = Array(Self.spokenForm(of: word).utf8)
    }

    static func all(in text: some StringProtocol) -> [PlainWord] {
        text.split(whereSeparator: \.isWhitespace).map { PlainWord(Substring($0)) }
    }

    static func + (first: PlainWord, second: PlainWord) -> PlainWord {
        PlainWord(letters: first.letters + second.letters)
    }

    func isNearly(_ other: PlainWord, within changes: Int) -> Bool {
        guard min(letters.count, other.letters.count) >= 3, abs(letters.count - other.letters.count) <= changes else { return false }
        var row = Array(0...other.letters.count)
        for (index, letter) in letters.enumerated() {
            var diagonal = row[0]
            row[0] = index + 1
            for (column, otherLetter) in other.letters.enumerated() {
                let above = row[column + 1]
                row[column + 1] = min(above + 1, row[column] + 1, diagonal + (letter == otherLetter ? 0 : 1))
                diagonal = above
            }
        }
        return row[other.letters.count] <= changes
    }

    func starts(with other: PlainWord) -> Bool { letters.starts(with: other.letters) }

    func sharesItsStart(with other: PlainWord) -> Bool {
        let shorter = min(letters.count, other.letters.count)
        return shorter >= 3 && letters.prefix(shorter) == other.letters.prefix(shorter)
    }

    private static let numbers: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        return formatter
    }()

    private static func spokenForm(of word: Substring) -> String {
        let characters = Array(word.lowercased())
        var spoken = ""
        var digits = ""
        var money = ""

        func isDigit(_ index: Int) -> Bool {
            characters.indices.contains(index) && ("0"..."9").contains(characters[index])
        }
        func isInAWord(_ index: Int) -> Bool {
            characters.indices.contains(index) && (characters[index].isLetter || isDigit(index))
        }
        func sayDigits() {
            let said = Int(digits).flatMap { numbers.string(from: NSNumber(value: $0)) } ?? digits
            spoken += said.filter { $0.isLetter || $0.isNumber }
            digits = ""
        }

        for (index, character) in characters.enumerated() {
            if isDigit(index) {
                digits.append(character)
                continue
            }
            if character == ",", isDigit(index - 1), isDigit(index + 1) { continue }
            sayDigits()
            switch character {
            case "$": money = "dollars"
            case "%": spoken += "percent"
            case "@": spoken += "at"
            case "." where isDigit(index - 1) && isDigit(index + 1): spoken += "point"
            case "." where [-2, -1, 1, 2].allSatisfy({ isInAWord(index + $0) }): spoken += "dot"
            default:
                if character.isLetter { spoken.append(character) }
            }
        }
        sayDigits()
        return spoken + money
    }
}
