import Foundation

public struct Priorities: Equatable, Sendable {
    public var focus: String?
    public var backlogs: [String: Backlog]

    public init(focus: String? = nil, backlogs: [String: Backlog] = [:]) {
        self.focus = focus
        self.backlogs = backlogs
    }

    private final class FileCache: @unchecked Sendable {
        private static let limit = 128
        private let lock = NSLock()
        private var backlogs: [String: (stamp: FileStamp, value: Backlog?)] = [:]
        private var focuses: [String: (stamp: FileStamp, value: String?)] = [:]
        private var diskReads = 0

        var diskReadCount: Int { lock.withLock { diskReads } }

        func resetDiskReadCount() {
            lock.withLock { diskReads = 0 }
        }

        func backlog(at url: URL) -> Backlog? {
            let path = url.path
            let stamp = FileStamp.of(path: path)
            if let cached = lock.withLock({ backlogs[path] }), cached.stamp == stamp {
                return cached.value
            }
            let parsed: Backlog?
            if stamp.exists {
                lock.withLock { diskReads += 1 }
                parsed = (try? String(contentsOf: url, encoding: .utf8)).map(Backlog.init(reading:))
            } else {
                parsed = nil
            }
            lock.withLock {
                if backlogs.count >= Self.limit, backlogs[path] == nil {
                    backlogs.removeAll(keepingCapacity: true)
                }
                backlogs[path] = (stamp, parsed)
            }
            return parsed
        }

        func focus(at url: URL) -> String? {
            let path = url.path
            let stamp = FileStamp.of(path: path)
            if let cached = lock.withLock({ focuses[path] }), cached.stamp == stamp {
                return cached.value
            }
            let parsed: String?
            if stamp.exists {
                lock.withLock { diskReads += 1 }
                parsed = (try? String(contentsOf: url, encoding: .utf8)).flatMap(Priorities.focus(in:))
            } else {
                parsed = nil
            }
            lock.withLock {
                if focuses.count >= Self.limit, focuses[path] == nil {
                    focuses.removeAll(keepingCapacity: true)
                }
                focuses[path] = (stamp, parsed)
            }
            return parsed
        }
    }

    private static let cache = FileCache()

    public static var diskReadCount: Int { cache.diskReadCount }

    public static func resetDiskReadCount() {
        cache.resetDiskReadCount()
    }

    public static func read(for kittens: [Kitten], in folder: URL = Kittens.defaultFolder) -> Priorities {
        var backlogs: [String: Backlog] = [:]
        for kitten in kittens where !kitten.folder.isEmpty {
            backlogs[kitten.id] = cache.backlog(at: URL(fileURLWithPath: kitten.folder).appendingPathComponent("backlog.md"))
        }
        return Priorities(focus: cache.focus(at: folder.appendingPathComponent("FOCUS.md")), backlogs: backlogs)
    }

    public static func focus(in text: String) -> String? {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let heading = lines.firstIndex(where: { $0.lowercased() == "## right now" }),
              let line = lines[(heading + 1)...].first(where: { !$0.isEmpty }), !line.hasPrefix("#")
        else { return nil }
        let shown = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        return shown.isEmpty || shown.lowercased().hasPrefix("no focus") ? nil : shown
    }
}

public struct Backlog: Equatable, Sendable {
    public enum Level: String, CaseIterable, Sendable {
        case doing = "Doing"
        case next = "Next"
        case later = "Later"
    }

    public struct Item: Equatable, Sendable {
        public var level: Level
        public var date: String?
        public var what: String
        public var words: String?
        public var thread: String?

        public init(level: Level, date: String? = nil, what: String, words: String? = nil, thread: String? = nil) {
            self.level = level
            self.date = date
            self.what = what
            self.words = words
            self.thread = thread
        }

        init?(level: Level, line: String) {
            var parts = line.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1, let last = parts.last, last.hasPrefix("thread ") {
                thread = String(last.dropFirst("thread ".count)).trimmingCharacters(in: .whitespaces)
                parts.removeLast()
            }
            if parts.count > 1, parts[0].count == 10, parts[0].allSatisfy({ $0.isNumber || $0 == "-" }) {
                date = parts.removeFirst()
            }
            guard let first = parts.first, !first.isEmpty else { return nil }
            self.level = level
            what = first
            let rest = parts.dropFirst().joined(separator: " · ")
            words = rest.isEmpty ? nil : Self.unquoted(rest)
        }

        private static func unquoted(_ text: String) -> String {
            let quotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}"]
            guard text.count > 1, let first = text.first, let last = text.last, quotes.contains(first), quotes.contains(last) else { return text }
            return String(text.dropFirst().dropLast())
        }
    }

    public var items: [Item]
    public var doing: [String] { items.filter { $0.level == .doing }.compactMap(\.thread) }

    public init(items: [Item] = []) {
        self.items = items
    }

    public init(reading text: String) {
        var level: Level?
        var items: [Item] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased()
                level = Level.allCases.first { heading.hasPrefix($0.rawValue.lowercased()) }
            } else if let level, line.hasPrefix("- "), let item = Item(level: level, line: String(line.dropFirst(2))) {
                items.append(item)
            }
        }
        self.items = Level.allCases.flatMap { level in items.filter { $0.level == level } }
    }
}
