import Foundation
import SQLite3

struct MailCopy {
    struct Message: Equatable {
        let id: Int64
        let received: Date
        let sender: String
        let subject: String
        let mailboxURL: String

        var mailbox: String { MailCopy.mailboxParts(mailboxURL)?.names.joined(separator: "/") ?? mailboxURL }
    }

    struct Unreadable: Error {}

    static let staleAfter: TimeInterval = 6 * 3600

    let folder: URL

    var index: URL { folder.appendingPathComponent("MailData/Envelope Index") }

    static func newest(in library: URL) -> MailCopy? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
        let versions = names.compactMap { name -> (Int, MailCopy)? in
            guard name.first == "V", let number = Int(name.dropFirst()) else { return nil }
            let copy = MailCopy(folder: library.appendingPathComponent(name, isDirectory: true))
            return FileManager.default.fileExists(atPath: copy.index.path) ? (number, copy) : nil
        }
        return versions.max { $0.0 < $1.0 }?.1
    }

    var lastSaved: Date? {
        [index.path, index.path + "-wal"]
            .compactMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
            .max()
    }

    func messages(matching words: [String], since: Date?, before: Date?, limit: Int) throws -> [Message] {
        var conditions = ["m.deleted = 0"]
        var values: [Value] = []
        if let since {
            conditions.append("m.date_received >= ?")
            values.append(.number(Int64(since.timeIntervalSince1970)))
        }
        if let before {
            conditions.append("m.date_received < ?")
            values.append(.number(Int64(before.timeIntervalSince1970)))
        }
        for word in words {
            conditions.append("(a.address LIKE ? ESCAPE '\\' OR a.comment LIKE ? ESCAPE '\\' OR s.subject LIKE ? ESCAPE '\\')")
            let pattern = "%" + word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
            values += Array(repeating: .text(pattern), count: 3)
        }
        values.append(.number(Int64(limit)))
        return try rows(Self.selectMessages + " WHERE \(conditions.joined(separator: " AND ")) ORDER BY m.date_received DESC LIMIT ?", values, read: Self.message)
    }

    func message(_ id: Int64) throws -> Message? {
        try rows(Self.selectMessages + " WHERE m.ROWID = ?", [.number(id)], read: Self.message).first
    }

    func recipients(of id: Int64) throws -> [String] {
        try rows("SELECT a.address, a.comment FROM recipients r JOIN addresses a ON a.ROWID = r.address WHERE r.message = ? ORDER BY r.type, r.position", [.number(id)]) {
            Self.person(address: Self.text($0, 0), name: Self.text($0, 1))
        }
    }

    func file(of message: Message) -> URL? {
        guard let parts = Self.mailboxParts(message.mailboxURL) else { return nil }
        let mailbox = parts.names.reduce(folder.appendingPathComponent(parts.account)) { $0.appendingPathComponent($1 + ".mbox") }
        let shelves = message.id < 1000 ? [] : String(message.id / 1000).reversed().map(String.init)
        let stores = (try? FileManager.default.contentsOfDirectory(atPath: mailbox.path)) ?? []
        for store in stores.sorted() {
            let messages = shelves.reduce(mailbox.appendingPathComponent(store).appendingPathComponent("Data")) { $0.appendingPathComponent($1) }
                .appendingPathComponent("Messages")
            for name in ["\(message.id).emlx", "\(message.id).partial.emlx"] {
                let file = messages.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: file.path) { return file }
            }
        }
        return nil
    }

    static func mailboxParts(_ url: String) -> (account: String, names: [String])? {
        guard let start = url.range(of: "://") else { return nil }
        let parts = url[start.upperBound...].split(separator: "/")
        guard let account = parts.first else { return nil }
        return (String(account), parts.dropFirst().map { $0.removingPercentEncoding ?? String($0) })
    }

    static func person(address: String, name: String) -> String {
        name.isEmpty || name == address ? address : "\(name) <\(address)>"
    }

    private enum Value {
        case text(String)
        case number(Int64)
    }

    private static let selectMessages = """
    SELECT m.ROWID, m.date_received, a.address, a.comment, m.subject_prefix, s.subject, b.url
    FROM messages m
    JOIN mailboxes b ON b.ROWID = m.mailbox
    LEFT JOIN addresses a ON a.ROWID = m.sender
    LEFT JOIN subjects s ON s.ROWID = m.subject
    """

    private static func message(_ row: OpaquePointer) -> Message {
        Message(
            id: sqlite3_column_int64(row, 0),
            received: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(row, 1))),
            sender: person(address: text(row, 2), name: text(row, 3)),
            subject: text(row, 4) + text(row, 5),
            mailboxURL: text(row, 6)
        )
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private func rows<Row>(_ sql: String, _ values: [Value], read: (OpaquePointer) -> Row) throws -> [Row] {
        guard var address = URLComponents(url: index, resolvingAgainstBaseURL: false) else { throw Unreadable() }
        address.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }
        guard let uri = address.string,
              sqlite3_open_v2(uri, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { throw Unreadable() }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Unreadable() }
        for (position, value) in values.enumerated() {
            let slot = Int32(position + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, slot, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .number(let number): sqlite3_bind_int64(statement, slot, number)
            }
        }
        var found: [Row] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: found.append(read(statement))
            case SQLITE_DONE: return found
            default: throw Unreadable()
            }
        }
    }
}
