import Foundation

struct SettledWord: Hashable {
    let heard: PlainWord
    var typed: PlainWord

    var isEmpty: Bool { heard.isEmpty && typed.isEmpty }

    func isExactly(_ said: PlainWord) -> Bool {
        !said.isEmpty && (said == heard || said == typed)
    }
}

struct HeardAgain {
    private static let longestRun = 3
    private static let farthestOutOfStep = 24

    static func whatFollows(_ settled: [SettledWord], then following: [PlainWord], in stream: String) -> String {
        guard !settled.isEmpty else { return stream }
        let spoken = stream.split(whereSeparator: \.isWhitespace)
        let said = spoken.map(PlainWord.init)
        let unchanged = max(0, zip(settled.dropLast(), said).prefix { $0.isExactly($1) }.count - longestRun)
        let next = unchanged + HeardAgain(
            settled: Array(settled.dropFirst(unchanged)), following: following, said: Array(said.dropFirst(unchanged))
        ).firstNewWord()
        guard next < spoken.count else { return "" }
        let start = spoken[next].startIndex
        let gap = stream[(next == 0 ? start : spoken[next - 1].endIndex)..<start]
        return String(stream[(gap.firstIndex(where: \.isNewline) ?? start)...])
    }

    private enum Cost {
        static let wordYouAdded = 1
        static let nearlyTheSame = 4
        static let nearlyTheSameRunTogether = 6
        static let newWord = 8
        static let wordNoLongerHeard = 10
        static let otherWord = 11
    }

    private struct Place: Comparable {
        static let outOfReach = Place(cost: .max / 2)

        var cost = 0
        var next = 0

        static func < (one: Place, other: Place) -> Bool {
            (one.cost, one.next) < (other.cost, other.next)
        }

        func costing(_ more: Int) -> Place { Place(cost: cost + more, next: next) }
    }

    private struct Run {
        let whole: PlainWord
        let length: Int
    }

    private let words: [SettledWord]
    private let lastSettled: Int
    private let said: [PlainWord]
    private let runsOfWords: [[Run]]
    private let runsOfSaid: [[Run]]

    private init(settled: [SettledWord], following: [PlainWord], said: [PlainWord]) {
        words = settled + following.map { SettledWord(heard: $0, typed: $0) }
        lastSettled = settled.count
        self.said = said
        let heardRuns = Self.runs(in: words.map(\.heard), likeOneOf: said)
        let typedRuns = Self.runs(in: words.map(\.typed), likeOneOf: said)
        runsOfWords = zip(heardRuns, typedRuns).map { $0 + $1 }
        runsOfSaid = Self.runs(in: said, likeOneOf: words.flatMap { [$0.heard, $0.typed] })
    }

    private func firstNewWord() -> Int {
        var rows = [said.reduce(into: [Place()]) { $0.append($0[$0.count - 1].costing(cost(ofHearing: $1))) }]
        for row in 1...words.count {
            let likeliest = rows[row - 1].indices.min { rows[row - 1][$0].cost < rows[row - 1][$1].cost } ?? 0
            var places = Array(repeating: Place.outOfReach, count: said.count + 1)
            for column in max(0, likeliest - Self.farthestOutOfStep)...min(said.count, likeliest + Self.farthestOutOfStep) {
                places[column] = best(row, column, rows: rows, places: places)
            }
            if row == lastSettled {
                for column in places.indices {
                    places[column].next = column
                    guard column > 0 else { continue }
                    places[column] = min(places[column], places[column - 1].costing(cost(ofHearing: said[column - 1])))
                }
            }
            rows.append(places)
        }
        return rows[words.count].min()?.next ?? 0
    }

    private func best(_ row: Int, _ column: Int, rows: [[Place]], places: [Place]) -> Place {
        let word = words[row - 1]
        var place = rows[row - 1][column].costing(word.heard.isEmpty ? Cost.wordYouAdded : Cost.wordNoLongerHeard)
        guard column > 0 else { return place }
        let heard = said[column - 1]
        place = min(place, places[column - 1].costing(cost(ofHearing: heard)))
        if let more = cost(of: heard, as: word) {
            place = min(place, rows[row - 1][column - 1].costing(more))
        }
        for run in runsOfWords[row - 1] where row <= lastSettled || row - run.length >= lastSettled {
            guard let more = cost(of: run, as: heard) else { continue }
            place = min(place, rows[row - run.length][column - 1].costing(more))
        }
        for run in runsOfSaid[column - 1] {
            guard let more = [word.heard, word.typed].compactMap({ cost(of: run, as: $0) }).min() else { continue }
            place = min(place, rows[row - 1][column - run.length].costing(more))
        }
        return place
    }

    private func cost(ofHearing word: PlainWord) -> Int { word.isEmpty ? 0 : Cost.newWord }

    private func cost(of heard: PlainWord, as word: SettledWord) -> Int? {
        guard !heard.isEmpty else { return nil }
        if word.isExactly(heard) { return 0 }
        guard !word.heard.isEmpty else { return nil }
        let wasFixed = !word.typed.isEmpty && word.typed != word.heard
        for form in wasFixed ? [word.heard, word.typed] : [word.heard] {
            let longest = max(form.letters.count, heard.letters.count)
            if form.isNearly(heard, within: (longest - 1) / 2) { return Cost.nearlyTheSame }
            if wasFixed, form.sharesItsStart(with: heard) { return Cost.nearlyTheSame }
        }
        return Cost.otherWord
    }

    private func cost(of run: Run, as word: PlainWord) -> Int? {
        if run.whole == word { return 0 }
        let longest = max(run.whole.letters.count, word.letters.count)
        return run.whole.isNearly(word, within: longest / 4) ? Cost.nearlyTheSameRunTogether : nil
    }

    private static func runs(in words: [PlainWord], likeOneOf others: [PlainWord]) -> [[Run]] {
        let longest = (others.map(\.letters.count).max() ?? 0) * 5 / 4 + 1
        return words.indices.map { end in
            var runs: [Run] = []
            var whole = words[end]
            for start in (0..<end).reversed().prefix(longestRun) {
                guard !whole.isEmpty, !words[start].isEmpty, words[start].letters.count + whole.letters.count <= longest else { break }
                whole = words[start] + whole
                runs.append(Run(whole: whole, length: end - start + 1))
            }
            return runs
        }
    }
}
