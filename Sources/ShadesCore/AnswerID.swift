import CryptoKit
import Foundation

public enum AnswerID {
    private static let prefix = "shades-answer:"

    static func hash(of parts: [String]) -> String {
        var hash = SHA256()
        for part in parts {
            let bytes = Data(part.utf8)
            hash.update(data: Data("\(bytes.count):".utf8))
            hash.update(data: bytes)
        }
        return hash.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func mark(in threadID: String, _ kind: String, _ words: [String?]) -> String {
        hash(of: ([threadID, kind] + words.map { $0 ?? "" }).map(onOneLine))
    }

    public static func wordsMark(of words: [String?]) -> String {
        hash(of: words.map { $0.map { "+\($0)" } ?? "-" })
    }

    static func of(run: String, mark: String) -> String { "\(prefix)\(run):\(mark)" }

    public static func parts(of id: String) -> (run: String, mark: String)? {
        guard id.hasPrefix(prefix), let end = id.lastIndex(of: ":") else { return nil }
        let start = id.index(id.startIndex, offsetBy: prefix.count)
        return start < end ? (String(id[start..<end]), String(id[id.index(after: end)...])) : nil
    }

    static func sameText(_ one: String, _ other: String) -> Bool {
        onOneLine(one).precomposedStringWithCanonicalMapping == onOneLine(other).precomposedStringWithCanonicalMapping
    }

    private static func onOneLine(_ text: String) -> String {
        var line = String.UnicodeScalarView()
        for word in text.unicodeScalars.split(whereSeparator: isSpace) {
            if !line.isEmpty { line.append(" ") }
            line.append(contentsOf: word)
        }
        return String(line)
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }
}

public extension InboxEntry {
    var request: String? { request(sharedBy: threadID) }

    func request(sharedBy thread: String) -> String? {
        let run = thread == threadID ? askedIn : sharesAskedIn?[thread]
        return mark(in: thread).map { AnswerID.of(run: run ?? "card-\(id)", mark: $0) }
    }

    internal func mark(in thread: String) -> String? {
        change?.mark(in: thread) ?? choice?.mark(in: thread) ?? ask?.mark(in: thread)
    }

    var wordsMark: String? {
        (change?.words ?? choice?.words ?? ask?.words).map(AnswerID.wordsMark(of:))
    }
}

public extension IdeaEntry {
    var request: String { AnswerID.of(run: askedIn ?? "card-\(id)", mark: idea.mark(in: threadID)) }

    var wordsMark: String { AnswerID.wordsMark(of: idea.words) }
}

extension ChangeRequest {
    var words: [String?] { ["change", file, replace, with, why] }

    func mark(in thread: String) -> String { AnswerID.mark(in: thread, "change", [file, replace, with]) }
}

extension ChoiceRequest {
    var words: [String?] { ["choose", choose, why] + options.flatMap { [$0.label, $0.does] } }

    func mark(in thread: String) -> String { AnswerID.mark(in: thread, "choose", [choose]) }
}

extension AskRequest {
    var words: [String?] { [readFromWords ? "read" : "ask", ask, why] }

    func mark(in thread: String) -> String { AnswerID.mark(in: thread, readFromWords ? "read" : "ask", [ask]) }
}

extension IdeaRequest {
    var words: [String?] { ["idea", idea, why, size] }

    func mark(in thread: String) -> String { AnswerID.mark(in: thread, "idea", [idea]) }
}

extension ChangeRequests.Request {
    var words: [String?]? { change?.words ?? choice?.words ?? ask?.words ?? idea?.words }

    func mark(in thread: String) -> String? {
        change?.mark(in: thread) ?? choice?.mark(in: thread) ?? ask?.mark(in: thread) ?? idea?.mark(in: thread)
    }
}
