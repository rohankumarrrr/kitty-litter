import Foundation

public struct PhonePushAlert: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case approval, question, decision, finished
    }

    public var id: String
    public var key: String
    public var kind: Kind
    public var who: String?
    public var threadID: String
    public var opening: String

    public init(id: String, key: String? = nil, kind: Kind, who: String? = nil, threadID: String, opening: String) {
        self.id = id
        self.key = key ?? id
        self.kind = kind
        self.who = who
        self.threadID = threadID
        self.opening = opening
    }
}

public struct PhonePushHold: Codable, Sendable, Hashable {
    public static let defaultDelay: TimeInterval = 60
    public static let sentKeptFor: TimeInterval = 24 * 60 * 60

    public struct Waiting: Codable, Sendable, Hashable {
        public var alert: PhonePushAlert
        public var queuedAt: Date
        public var sendAt: Date
        public var onlyWhenAway: Bool
        public var needsRevalidate: Bool

        public init(alert: PhonePushAlert, queuedAt: Date, sendAt: Date, onlyWhenAway: Bool = false, needsRevalidate: Bool = false) {
            self.alert = alert
            self.queuedAt = queuedAt
            self.sendAt = sendAt
            self.onlyWhenAway = onlyWhenAway
            self.needsRevalidate = needsRevalidate
        }

        private enum CodingKeys: String, CodingKey {
            case alert, queuedAt, sendAt, onlyWhenAway
        }

        public init(from decoder: Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            alert = try saved.decode(PhonePushAlert.self, forKey: .alert)
            queuedAt = try saved.decode(Date.self, forKey: .queuedAt)
            sendAt = try saved.decode(Date.self, forKey: .sendAt)
            onlyWhenAway = try saved.decodeIfPresent(Bool.self, forKey: .onlyWhenAway) ?? false
            needsRevalidate = false
        }
    }

    public var waiting: [Waiting]
    public var sent: [String: Date]

    public init(waiting: [Waiting] = [], sent: [String: Date] = [:]) {
        self.waiting = waiting
        self.sent = sent
    }

    private enum CodingKeys: String, CodingKey {
        case waiting, sent
    }

    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        waiting = try saved.decodeIfPresent([Waiting].self, forKey: .waiting) ?? []
        sent = try saved.decodeIfPresent([String: Date].self, forKey: .sent) ?? [:]
    }

    public var kept: PhonePushHold {
        var copy = self
        for index in copy.waiting.indices {
            copy.waiting[index].needsRevalidate = false
        }
        return copy
    }

    public var nextSendAt: Date? {
        waiting.filter { !$0.needsRevalidate }.map(\.sendAt).min()
    }

    public mutating func markRestarted() {
        for index in waiting.indices {
            waiting[index].needsRevalidate = true
        }
    }

    @discardableResult
    public mutating func enqueue(
        _ alert: PhonePushAlert,
        atMac: Bool,
        onlyWhenAway: Bool = false,
        delay: TimeInterval = defaultDelay,
        at now: Date
    ) -> PhonePushAlert? {
        pruneSent(at: now)
        guard sent[alert.key] == nil else { return nil }
        guard !waiting.contains(where: { $0.alert.key == alert.key }) else { return nil }
        if onlyWhenAway, waiting.contains(where: { $0.alert.threadID == alert.threadID && !$0.onlyWhenAway }) {
            return nil
        }
        waiting.removeAll { $0.alert.threadID == alert.threadID }
        if !atMac {
            sent[alert.key] = now
            return alert
        }
        waiting.append(Waiting(
            alert: alert,
            queuedAt: now,
            sendAt: now.addingTimeInterval(max(delay, 0)),
            onlyWhenAway: onlyWhenAway
        ))
        return nil
    }

    public mutating func flush(at now: Date, atMac: Bool) -> [PhonePushAlert] {
        pruneSent(at: now)
        var kept: [Waiting] = []
        var due: [PhonePushAlert] = []
        for item in waiting {
            if item.needsRevalidate {
                kept.append(item)
                continue
            }
            if !atMac {
                if sent[item.alert.key] == nil {
                    sent[item.alert.key] = now
                    due.append(item.alert)
                }
            } else if now >= item.sendAt {
                if !item.onlyWhenAway, sent[item.alert.key] == nil {
                    sent[item.alert.key] = now
                    due.append(item.alert)
                }
            } else {
                kept.append(item)
            }
        }
        waiting = kept
        return due
    }

    public mutating func macLeft(at now: Date) -> [PhonePushAlert] {
        flush(at: now, atMac: false)
    }

    @discardableResult
    public mutating func reconcile(keep: (Waiting) -> Bool) -> Bool {
        var changed = false
        var next: [Waiting] = []
        for var item in waiting {
            if keep(item) {
                if item.needsRevalidate {
                    item.needsRevalidate = false
                    changed = true
                }
                next.append(item)
            } else {
                changed = true
            }
        }
        waiting = next
        return changed
    }

    @discardableResult
    public mutating func drop(alertID: String) -> Bool {
        let before = waiting.count
        waiting.removeAll { $0.alert.id == alertID }
        return waiting.count != before
    }

    @discardableResult
    public mutating func drop(threadID: String) -> Bool {
        let before = waiting.count
        waiting.removeAll { $0.alert.threadID == threadID }
        return waiting.count != before
    }

    @discardableResult
    public mutating func drop(where shouldDrop: (Waiting) -> Bool) -> [Waiting] {
        var dropped: [Waiting] = []
        var kept: [Waiting] = []
        for item in waiting {
            if shouldDrop(item) {
                dropped.append(item)
            } else {
                kept.append(item)
            }
        }
        waiting = kept
        return dropped
    }

    @discardableResult
    public mutating func dropAll() -> [Waiting] {
        let dropped = waiting
        waiting = []
        return dropped
    }

    private mutating func pruneSent(at now: Date) {
        let cutoff = now.addingTimeInterval(-Self.sentKeptFor)
        sent = sent.filter { $0.value >= cutoff }
    }

    public static var fileURL: URL {
        Settings.directory.appendingPathComponent("phone-pushes.json")
    }

    public static func load(from file: URL = fileURL) -> PhonePushHold {
        guard let data = try? Data(contentsOf: file),
              var hold = try? JSONDecoder().decode(PhonePushHold.self, from: data)
        else { return PhonePushHold() }
        hold.markRestarted()
        return hold
    }

    public func save(to file: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}
