import Foundation

struct DictationDraft: Hashable {
    private(set) var before: String
    private(set) var heard = ""
    private(set) var after = ""
    private var latest = ""
    private var settled = ""

    init(typed: String) {
        before = typed
    }

    var text: String { heard.isEmpty ? typed : throughHeard + after }

    var typed: String { before + after }

    var throughHeard: String {
        guard let last = before.last, !last.isWhitespace, !heard.isEmpty else { return before + heard }
        return "\(before) \(heard)"
    }

    mutating func hear(_ stream: String) {
        latest = stream.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Self.whatFollows(settled, in: latest)
        guard now != heard else { return }
        heard = now
        if let first = after.first, first.isLetter || first.isNumber { after = " \(after)" }
    }

    mutating func edited(to new: String) {
        guard new != text else { return }
        if heard.isEmpty {
            before = new
            after = ""
        } else if new.hasPrefix(throughHeard) {
            after = String(new.dropFirst(throughHeard.count))
        } else if new.hasSuffix(heard + after) {
            before = String(new.dropLast((heard + after).count))
        } else {
            settled = latest
            before = new
            heard = ""
            after = ""
        }
    }

    private static func whatFollows(_ settled: String, in stream: String) -> String {
        guard !settled.isEmpty else { return stream }
        let spoken = stream.split(whereSeparator: \.isWhitespace)
        var had = settled.split(whereSeparator: \.isWhitespace).map(plain)
        let said = spoken.map(plain)
        let same = zip(had, said).prefix { $0 == $1 }.count
        had.removeFirst(same)
        let next = same + shortestStart(of: said.dropFirst(same), sharingMostWith: had)
        return next < spoken.count ? String(stream[spoken[next].startIndex...]) : ""
    }

    private static func shortestStart(of said: ArraySlice<String>, sharingMostWith had: [String]) -> Int {
        guard !had.isEmpty else { return 0 }
        var shared = Array(repeating: 0, count: had.count + 1)
        var best = (shared: 0, length: 0)
        for (length, word) in zip(1..., said) {
            var diagonal = 0
            for (index, other) in had.enumerated() {
                let above = shared[index + 1]
                shared[index + 1] = word == other ? diagonal + 1 : max(above, shared[index])
                diagonal = above
            }
            if shared[had.count] > best.shared { best = (shared[had.count], length) }
        }
        return best.length
    }

    private static func plain(_ word: Substring) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
