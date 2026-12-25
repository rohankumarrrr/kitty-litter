import Foundation

struct DictationDraft: Hashable {
    private struct TakenOut: Hashable {
        private(set) var at = 0
        private(set) var places: [Int] = []

        init(_ places: [Int] = [], at: Int = 0) {
            guard !places.isEmpty else { return }
            self.places = places
            self.at = at
        }
    }

    private(set) var before: String
    private(set) var heard = ""
    private(set) var after = ""
    private var settled: [SettledWord] = []
    private var settledPlaces: [Int?]
    private var justTakenOut = TakenOut()
    private var following: [PlainWord] = []

    init(typed: String) {
        before = typed
        settledPlaces = Self.words(typed).map { _ in nil }
    }

    var text: String { heard.isEmpty ? typed : throughHeard + after }

    var typed: String { before + after }

    var throughHeard: String {
        guard let last = before.last, !last.isWhitespace, let first = heard.first, !first.isWhitespace else { return before + heard }
        return "\(before) \(heard)"
    }

    mutating func hear(_ stream: String) {
        let latest = stream.trimmingCharacters(in: .whitespacesAndNewlines)
        var now = HeardAgain.whatFollows(settledAsTyped, then: following, in: latest)
        if now.first?.isNewline == true {
            while before.last == " " { before.removeLast() }
            if before.last?.isNewline == true { now = String(now.drop(while: \.isNewline)) }
        }
        guard now != heard else { return }
        heard = now
        if let first = after.first, first.isLetter || first.isNumber { after = " \(after)" }
    }

    func finished(with words: String) -> String {
        guard words.contains(where: { !$0.isWhitespace }) else { return text }
        var draft = self
        draft.hear(words)
        return draft.text
    }

    mutating func edited(to new: String) {
        guard new != text else { return }
        if heard.isEmpty, new.hasPrefix(before), !new.hasSuffix(after) {
            after = String(new.dropFirst(before.count))
        } else if heard.isEmpty {
            after = new.hasSuffix(after) ? after : ""
            retype(String(new.dropLast(after.count)))
        } else if new.hasPrefix(throughHeard) {
            after = String(new.dropFirst(throughHeard.count))
        } else if new.hasSuffix(heard + after) {
            retype(String(new.dropLast((heard + after).count)))
        } else {
            settle(text, as: new)
        }
    }

    private mutating func settle(_ old: String, as new: String) {
        let untouched = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let live = untouched < after.count ? "" : wholeWords(atTheEndOf: old, and: new, in: min(untouched - after.count, heard.count))
        let rest = untouched < after.count ? "" : after
        let was = PlainWord.all(in: old.dropLast(live.count + after.count))
        let now = new.dropLast(live.count + rest.count)
        settle(was, as: PlainWord.all(in: now))
        following = Array(PlainWord.all(in: live).filter { !$0.isEmpty }.prefix(8))
        before = String(now)
        heard = live
        after = rest
    }

    private func wholeWords(atTheEndOf old: String, and new: String, in room: Int) -> String {
        let startsAWord = [old, new].allSatisfy { $0.dropLast(room + after.count).last?.isWhitespace ?? true }
        let tail = heard.suffix(room).drop { !startsAWord && !$0.isWhitespace }
        return String(tail.drop(while: \.isWhitespace))
    }

    private mutating func settle(_ was: [PlainWord], as now: [PlainWord]) {
        var takenOut: [Int] = []
        for (index, place) in settledPlaces.enumerated() {
            guard let place else { continue }
            settled[place].typed = index < now.count ? now[index] : .none
            if index >= now.count { takenOut.append(place) }
        }
        let start = settledPlaces.count
        settledPlaces = Array(settledPlaces.prefix(now.count))
        for index in start..<max(start, was.count, now.count) {
            let word = SettledWord(
                heard: index < was.count ? was[index] : .none,
                typed: index < now.count ? now[index] : .none
            )
            if index < now.count {
                settledPlaces.append(word.isEmpty ? nil : settled.count)
            } else if !word.isEmpty {
                takenOut.append(settled.count)
            }
            if !word.isEmpty { settled.append(word) }
        }
        justTakenOut = TakenOut(takenOut, at: now.count)
    }

    private mutating func retype(_ new: String) {
        let was = Self.words(before), now = Self.words(new)
        before = new
        guard was != now else { return }
        let start = zip(was, now).prefix { $0 == $1 }.count
        let end = zip(was.dropFirst(start).reversed(), now.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        let gone = start..<(was.count - end)
        let typed = now[start..<(now.count - end)]
        let isRightBefore = justTakenOut.at == gone.upperBound
        let fixed = gone.isEmpty ? (isRightBefore ? justTakenOut.places : []) : settledPlaces[gone].compactMap { $0 }
        for place in fixed { settled[place].typed = .none }
        for (word, place) in zip(typed, fixed) { settled[place].typed = PlainWord(word) }
        settledPlaces.replaceSubrange(gone, with: typed.indices.map { index in
            fixed.indices.contains(index - start) ? fixed[index - start] : nil
        })
        let isStillThere = isRightBefore && Self.isOneLetter(from: was[gone], to: typed)
        justTakenOut = TakenOut(fixed.dropFirst(typed.count) + (isStillThere ? justTakenOut.places : []), at: start + typed.count)
    }

    private static func isOneLetter(from old: ArraySlice<Substring>, to new: ArraySlice<Substring>) -> Bool {
        guard old.count == 1, new.count <= 1, let old = old.first else { return false }
        let new = new.first ?? ""
        return abs(old.count - new.count) == 1 && (old.hasPrefix(new) || new.hasPrefix(old))
    }

    private var settledAsTyped: [SettledWord] {
        guard settled.contains(where: \.wasFixed) else { return settled }
        let shown = PlainWord.all(in: before)
        var words = settled
        for (index, place) in settledPlaces.enumerated() {
            guard let place, words[place].wasFixed else { continue }
            let byHand = settledPlaces[(index + 1)...].prefix(HeardAgain.longestRun).prefix { $0.map { settled[$0].heard.isEmpty } ?? true }
            words[place].typedThrough = shown[index...(index + byHand.count)].reduce(.none, +)
        }
        return words
    }

    private static func words(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace)
    }
}
