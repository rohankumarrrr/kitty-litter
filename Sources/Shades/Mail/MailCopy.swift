import Foundation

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

    func search<Found>(copyingInto shelf: URL, _ look: (MailIndex) throws -> Found) throws -> Found {
        try MailIndex.search(index, copyingInto: shelf, look)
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
}
