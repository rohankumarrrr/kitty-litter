import Foundation

struct PhoneHubFrames {
    private struct Sent {
        var epoch: String
        var revision: Int
        var rest: [String: Data]
        var listed: [String: PhoneHubContents.Listed]
        var threads: [String: PhoneHubContents.Thread]
    }

    private struct Rows {
        var set: [String: Any] = [:]
        var gone: [String] = []
        var isEmpty: Bool { gone.isEmpty && set.isEmpty }
        var object: [String: Any] { ["set": set, "gone": gone] }
    }

    private let makeEpoch: () -> String
    private var sent: Sent?

    var epoch: String? { sent?.epoch }

    init(makeEpoch: @escaping () -> String = { UUID().uuidString }) {
        self.makeEpoch = makeEpoch
    }

    mutating func startOver() {
        sent = nil
    }

    mutating func next(_ contents: PhoneHubContents, asDelta: Bool) -> String? {
        var rest: [String: Data] = [:]
        for (key, value) in contents.rest {
            guard let data = Self.json(["value": value]) else { return nil }
            rest[key] = data
        }
        var next = Sent(epoch: sent?.epoch ?? "", revision: 0, rest: rest, listed: contents.listed, threads: contents.threads)
        var frame: [String: Any] = ["type": "snapshot_sync"]
        if let sent {
            guard let change = Self.change(from: sent, to: next, values: contents.rest) else { return nil }
            if asDelta {
                next.revision = sent.revision + 1
                frame = change
                frame["type"] = "snapshot_delta"
                frame["base"] = sent.revision
                frame["syncedAt"] = contents.syncedAt
            }
        }
        if next.revision == 0 {
            next.epoch = makeEpoch()
            frame["snapshot"] = contents.object
        }
        frame["epoch"] = next.epoch
        frame["revision"] = next.revision
        guard let data = Self.json(frame) else { return nil }
        sent = next
        return String(decoding: data, as: UTF8.self)
    }

    private static func change(from last: Sent, to next: Sent, values: [String: Any]) -> [String: Any]? {
        let set = values.filter { next.rest[$0.key] != last.rest[$0.key] }
        let unset = last.rest.keys.filter { next.rest[$0] == nil }.sorted()
        let listed = rows(from: last.listed, to: next.listed) { held, now in
            if let held, isSame(held, now, sentAs: PhoneHubSnapshot.encodeListed) { return nil }
            return PhoneHubSnapshot.encodeListed(now)
        }
        let threads = rows(from: last.threads, to: next.threads, threadChange)
        if set.isEmpty, unset.isEmpty, listed.isEmpty, threads.isEmpty { return nil }
        return ["set": set, "unset": unset, "listed": listed.object, "threads": threads.object]
    }

    private static func rows<Row>(from held: [String: Row], to now: [String: Row], _ change: (Row?, Row) -> [String: Any]?) -> Rows {
        var rows = Rows()
        rows.gone = held.keys.filter { now[$0] == nil }.sorted()
        for (id, row) in now {
            if let changed = change(held[id], row) { rows.set[id] = changed }
        }
        return rows
    }

    private static func threadChange(from held: PhoneHubContents.Thread?, to now: PhoneHubContents.Thread) -> [String: Any]? {
        if held == now { return nil }
        let row = PhoneHubSnapshot.encodeThread(now)
        guard let held else {
            return ["row": row, "messages": ["of": 0, "parts": now.messages.map(PhoneHubSnapshot.encodeMessage)]]
        }
        if let parts = messageParts(from: held.messages, to: now.messages) {
            return ["row": row, "messages": ["of": held.messages.count, "parts": parts]]
        }
        return isSame(held, now, sentAs: PhoneHubSnapshot.encodeThread) ? nil : ["row": row]
    }

    private static func messageParts(from held: [ChannelMessage], to now: [ChannelMessage]) -> [Any]? {
        if held == now { return nil }
        let places = Dictionary(held.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var parts: [Any] = []
        var kept = 0..<0
        var next = 0
        func endRun() {
            if !kept.isEmpty { parts.append([kept.lowerBound, kept.count]) }
            kept = 0..<0
        }
        for message in now {
            if let place = places[message.id], place >= next, isSame(held[place], message, sentAs: PhoneHubSnapshot.encodeMessage) {
                if kept.isEmpty || kept.upperBound != place {
                    endRun()
                    kept = place..<place
                }
                kept = kept.lowerBound..<(place + 1)
                next = kept.upperBound
            } else {
                endRun()
                parts.append(PhoneHubSnapshot.encodeMessage(message))
            }
        }
        if parts.isEmpty, kept == held.indices { return nil }
        endRun()
        return parts
    }

    private static func isSame<Row: Equatable>(_ held: Row, _ now: Row, sentAs encode: (Row) -> [String: Any]) -> Bool {
        if held == now { return true }
        guard let before = json(encode(held)), let after = json(encode(now)) else { return false }
        return before == after
    }

    private static func json(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}
