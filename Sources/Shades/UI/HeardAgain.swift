import Foundation

struct SettledWord: Hashable {
    let heard: PlainWord
    var typed: PlainWord
    var typedThrough: PlainWord = .none

    var isEmpty: Bool { heard.isEmpty && typed.isEmpty }

    var wasFixed: Bool { !heard.isEmpty && !typed.isEmpty && typed != heard }
}

struct HeardAgain {
    static let longestRun = 3
    private static let farthestOutOfStep = 24

    static func whatFollows(_ settled: [SettledWord], then following: [PlainWord], in stream: String) -> String {
        guard !settled.isEmpty else { return stream }
        let spoken = stream.split(whereSeparator: \.isWhitespace)
        let said = spoken.map(PlainWord.init)
        let unchanged = max(0, zip(settled.dropLast(), said).prefix { Cost.ofExactly($1, as: $0) != nil }.count - longestRun)
        let next = unchanged + HeardAgain(
            settled: Array(settled.dropFirst(unchanged)), following: following, said: Array(said.dropFirst(unchanged))
        ).firstNewWord()
        guard next < spoken.count else { return "" }
        let start = spoken[next].startIndex
        let gap = stream[(next == 0 ? start : spoken[next - 1].endIndex)..<start]
        return String(stream[(gap.firstIndex(where: \.isNewline) ?? start)...])
    }

    private enum Cost {
        static let wordYouTyped = 1
        static let wordYouAdded = 2
        static let nearlyTheSame = 8
        static let nearlyTheSameRunTogether = 12
        static let newWord = 16
        static let wordNoLongerHeard = 20
        static let otherWord = 22

        static func ofExactly(_ said: PlainWord, as word: SettledWord) -> Int? {
            if said.isEmpty { return nil }
            if said == word.heard { return 0 }
            return said == word.typed ? wordYouTyped : nil
        }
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

    private struct Row {
        let columns: ClosedRange<Int>
        private(set) var places: [Place]

        init(columns: ClosedRange<Int>) {
            self.columns = columns
            places = Array(repeating: .outOfReach, count: columns.count)
        }

        var likeliest: Int { columns.min { self[$0].cost < self[$1].cost } ?? columns.lowerBound }

        subscript(column: Int) -> Place {
            get { columns.contains(column) ? places[column - columns.lowerBound] : .outOfReach }
            set { places[column - columns.lowerBound] = newValue }
        }
    }

    private struct Run {
        let whole: PlainWord
        let length: Int
        let cost: Int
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
        let typedRuns = Self.runs(in: words.map(\.typed), costing: Cost.wordYouTyped, likeOneOf: said)
        runsOfWords = zip(heardRuns, typedRuns).map { $0 + $1 }
        runsOfSaid = Self.runs(in: said, likeOneOf: words.flatMap { [$0.heard, $0.typed, $0.typedThrough] })
    }

    private func firstNewWord() -> Int {
        var rows = [Row(columns: columns(around: 0))]
        for column in rows[0].columns {
            rows[0][column] = column == 0 ? Place() : rows[0][column - 1].costing(cost(ofHearing: said[column - 1]))
        }
        for row in 1...words.count {
            var places = Row(columns: columns(around: rows[row - 1].likeliest))
            for column in places.columns { places[column] = best(row, column, rows: rows, places: places) }
            if row == lastSettled {
                for column in places.columns {
                    places[column].next = column
                    guard column > 0 else { continue }
                    places[column] = min(places[column], places[column - 1].costing(cost(ofHearing: said[column - 1])))
                }
            }
            rows.append(places)
        }
        return rows[words.count].places.min()?.next ?? 0
    }

    private func columns(around likeliest: Int) -> ClosedRange<Int> {
        max(0, likeliest - Self.farthestOutOfStep)...min(said.count, likeliest + Self.farthestOutOfStep)
    }

    private func best(_ row: Int, _ column: Int, rows: [Row], places: Row) -> Place {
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
            guard let more = cost(of: run, as: word) else { continue }
            place = min(place, rows[row - 1][column - run.length].costing(more))
        }
        return place
    }

    private func cost(ofHearing word: PlainWord) -> Int { word.isEmpty ? 0 : Cost.newWord }

    private func cost(of heard: PlainWord, as word: SettledWord) -> Int? {
        guard !heard.isEmpty else { return nil }
        if let exactly = Cost.ofExactly(heard, as: word) { return exactly }
        guard !word.heard.isEmpty else { return nil }
        for form in word.wasFixed ? [word.heard, word.typed] : [word.heard] {
            let longest = max(form.letters.count, heard.letters.count)
            if form.isNearly(heard, within: (longest - 1) / 2) { return Cost.nearlyTheSame }
            if word.wasFixed, form.sharesItsStart(with: heard) { return Cost.nearlyTheSame }
        }
        return Cost.otherWord
    }

    private func cost(of run: Run, as word: SettledWord) -> Int? {
        let asHeard = cost(of: run, as: word.heard), through = word.typedThrough
        if run.whole == through || asHeard != nil && through.starts(with: run.whole) { return 0 }
        return [asHeard, cost(of: run, as: word.typed)].compactMap { $0 }.min()
    }

    private func cost(of run: Run, as word: PlainWord) -> Int? {
        if run.whole == word { return run.cost }
        let longest = max(run.whole.letters.count, word.letters.count)
        return run.whole.isNearly(word, within: longest / 4) ? Cost.nearlyTheSameRunTogether : nil
    }

    private static func runs(in words: [PlainWord], costing cost: Int = 0, likeOneOf others: [PlainWord]) -> [[Run]] {
        let longest = (others.map(\.letters.count).max() ?? 0) * 5 / 4 + 1
        return words.indices.map { end in
            var runs: [Run] = []
            var whole = words[end]
            for start in (0..<end).reversed().prefix(longestRun) {
                guard !whole.isEmpty, !words[start].isEmpty, words[start].letters.count + whole.letters.count <= longest else { break }
                whole = words[start] + whole
                runs.append(Run(whole: whole, length: end - start + 1, cost: cost))
            }
            return runs
        }
    }
}
