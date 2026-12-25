import Foundation
import SQLite3

final class MailIndex {
    let lastSaved: Date?
    let seesNewestMail: Bool
    private let database: OpaquePointer

    private init(_ address: String, immutable: Bool, lastSaved: Date?, seesNewestMail: Bool) throws {
        let query = immutable ? [URLQueryItem(name: "immutable", value: "1")] : nil
        var link = URLComponents(url: URL(fileURLWithPath: address), resolvingAgainstBaseURL: false)
        link?.queryItems = query
        var opened: OpaquePointer?
        guard let uri = link?.string,
              sqlite3_open_v2(uri, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let connection = opened,
              sqlite3_exec(connection, "SELECT 1 FROM messages LIMIT 1", nil, nil, nil) == SQLITE_OK
        else {
            sqlite3_close_v2(opened)
            throw MailCopy.Unreadable()
        }
        database = connection
        self.lastSaved = lastSaved
        self.seesNewestMail = seesNewestMail
    }

    deinit { sqlite3_close_v2(database) }

    static func search<Found>(_ index: URL, copyingInto shelf: URL, _ look: (MailIndex) throws -> Found) throws -> Found {
        try PrivateFolder.use(on: shelf) { folder in
            if let folder, let copy = try? copied(index, into: folder) { return try look(copy) }
            let hasNewerMail = (size(log(of: index)) ?? 0) > 0
            return try look(MailIndex(index.path, immutable: true, lastSaved: saved(index), seesNewestMail: !hasNewerMail))
        }
    }

    private static let copyTries = 3
    private static let logHeaderBytes = 32

    private static func copied(_ index: URL, into folder: URL) throws -> MailIndex {
        let copy = folder.appendingPathComponent("index")
        for _ in 0..<copyTries {
            let lastSaved = [saved(index), saved(log(of: index))].compactMap { $0 }.max()
            let logBefore = logHeader(of: index)
            try FileManager.default.copyItem(at: index, to: copy)
            if FileManager.default.fileExists(atPath: log(of: index).path) {
                try FileManager.default.copyItem(at: log(of: index), to: log(of: copy))
            }
            if logHeader(of: copy) == logBefore {
                return try MailIndex(copy.path, immutable: false, lastSaved: lastSaved, seesNewestMail: true)
            }
            try FileManager.default.removeItem(at: copy)
            try? FileManager.default.removeItem(at: log(of: copy))
        }
        throw MailCopy.Unreadable()
    }

    private static func log(of index: URL) -> URL { URL(fileURLWithPath: index.path + "-wal") }

    // Outside the repo: SQLite writes new salts at the start of its log each time it starts the log over, and a copy of the index needs every page written since.
    private static func logHeader(of index: URL) -> Data {
        guard let file = try? FileHandle(forReadingFrom: log(of: index)) else { return Data() }
        defer { try? file.close() }
        return (try? file.read(upToCount: logHeaderBytes)) ?? Data()
    }

    private static func saved(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    private static func size(_ file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
    }

    func messages(matching words: [String], since: Date?, before: Date?, limit: Int) throws -> [MailCopy.Message] {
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

    func message(_ id: Int64) throws -> MailCopy.Message? {
        try rows(Self.selectMessages + " WHERE m.ROWID = ?", [.number(id)], read: Self.message).first
    }

    func recipients(of id: Int64) throws -> [String] {
        try rows("SELECT a.address, a.comment FROM recipients r JOIN addresses a ON a.ROWID = r.address WHERE r.message = ? ORDER BY r.type, r.position", [.number(id)]) {
            Self.person(address: Self.text($0, 0), name: Self.text($0, 1))
        }
    }

    private static func person(address: String, name: String) -> String {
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

    private static func message(_ row: OpaquePointer) -> MailCopy.Message {
        MailCopy.Message(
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
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw MailCopy.Unreadable() }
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
            default: throw MailCopy.Unreadable()
            }
        }
    }
}
