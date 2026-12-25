import Foundation

struct DictationDraft: Hashable {
    private(set) var before: String
    private(set) var heard = ""
    private(set) var after = ""
    private var settled: [SettledWord] = []
    private var following: [PlainWord] = []

    init(typed: String) {
        before = typed
    }

    var text: String { heard.isEmpty ? typed : throughHeard + after }

    var typed: String { before + after }

    var throughHeard: String {
        guard let last = before.last, !last.isWhitespace, let first = heard.first, !first.isWhitespace else { return before + heard }
        return "\(before) \(heard)"
    }

    mutating func hear(_ stream: String) {
        let latest = stream.trimmingCharacters(in: .whitespacesAndNewlines)
        var now = HeardAgain.whatFollows(settled, then: following, in: latest)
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
            before = String(new.dropLast(after.count))
        } else if new.hasPrefix(throughHeard) {
            after = String(new.dropFirst(throughHeard.count))
        } else if new.hasSuffix(heard + after) {
            before = String(new.dropLast((heard + after).count))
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
        settled += Self.settled(was, as: PlainWord.all(in: now), from: PlainWord.all(in: before).count)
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

    private static func settled(_ was: [PlainWord], as now: [PlainWord], from start: Int) -> [SettledWord] {
        let kept = zip(was, now).prefix { $0 == $1 }.count
        let same = was.prefix(kept).dropFirst(start).map { SettledWord(heard: $0, typed: $0) }
        let changed = (max(start, kept)..<max(start, was.count, now.count)).map { index in
            SettledWord(
                heard: index < was.count ? was[index] : .none,
                typed: index < now.count ? now[index] : .none
            )
        }
        return (same + changed).filter { !$0.isEmpty }
    }
}
