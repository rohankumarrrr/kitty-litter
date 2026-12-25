import CryptoKit
import Foundation

public enum AnswerID {
    private static let prefix = "shades-answer:"

    static func mark(in threadID: String, _ kind: String, _ words: [String?]) -> String {
        var hash = SHA256()
        for part in [threadID, kind] + words.map({ $0 ?? "" }) {
            var tight = String.UnicodeScalarView()
            tight.append(contentsOf: part.unicodeScalars.filter { !isSpace($0) })
            let bytes = Data(String(tight).utf8)
            hash.update(data: Data("\(bytes.count):".utf8))
            hash.update(data: bytes)
        }
        return hash.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func of(run: String, mark: String) -> String { "\(prefix)\(run):\(mark)" }

    public static func parts(of id: String) -> (run: String, mark: String)? {
        guard id.hasPrefix(prefix), let end = id.lastIndex(of: ":") else { return nil }
        let start = id.index(id.startIndex, offsetBy: prefix.count)
        return start < end ? (String(id[start..<end]), String(id[id.index(after: end)...])) : nil
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }
}

public extension InboxEntry {
    var request: String? {
        asked(in: threadID).map { AnswerID.of(run: askedIn ?? "card-\(id)", mark: $0) }
    }

    func request(sharedBy thread: String) -> String? {
        thread == threadID ? request : asked(in: thread).map { AnswerID.of(run: "card-\(id)", mark: $0) }
    }

    private func asked(in thread: String) -> String? {
        if let change { return AnswerID.mark(in: thread, "change", [change.file, change.replace, change.with]) }
        if let choice { return AnswerID.mark(in: thread, "choose", [choice.choose]) }
        return ask.map { AnswerID.mark(in: thread, $0.readFromWords ? "read" : "ask", [$0.ask]) }
    }
}

public extension IdeaEntry {
    var request: String {
        AnswerID.of(run: askedIn ?? "card-\(id)", mark: AnswerID.mark(in: threadID, "idea", [idea.idea]))
    }
}
