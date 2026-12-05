import Foundation

struct FoundMessage: Equatable {
    var message: ChannelMessage
    var selection: ChannelSelection
    var snippet: String
    var marks: [NSRange]
}

final class PlainWords: @unchecked Sendable {
    struct Words {
        var text: String
        var plain: String
        var folded: String
        var foldedUTF8: [UInt8]

        init(_ text: String) {
            self.text = text
            plain = MessageSearch.plain(text)
            folded = MessageSearch.fold(plain)
            foldedUTF8 = Array(folded.utf8)
        }
    }

    private struct BookStamp: Equatable {
        var channels: Int
        var looseCount: Int
        var threads: Int
        var messageCount: Int
        var latestAt: Date?

        init(_ book: ChannelBook) {
            channels = book.channels.count
            var loose = 0
            var latest: Date?
            for channel in book.channels {
                for post in channel.posts {
                    if case .message(let message) = post, message.text != nil {
                        loose += 1
                        if latest == nil || message.at > latest! { latest = message.at }
                    }
                }
            }
            looseCount = loose
            threads = book.threads.count
            var count = 0
            for thread in book.threads.values {
                count += thread.messages.count
                let at = thread.latest.at
                if latest == nil || at > latest! { latest = at }
            }
            messageCount = count
            latestAt = latest
        }
    }

    private let lock = NSLock()
    private var kept: [String: Words] = [:]
    private var cachedSaid: (stamp: BookStamp, items: [(ChannelMessage, ChannelSelection)])?
    private var _reads = 0
    private var ahead: Task<Void, Never>?

    var reads: Int { lock.withLock { _reads } }

    deinit {
        ahead?.cancel()
    }

    func readAhead(_ book: ChannelBook) {
        ahead?.cancel()
        ahead = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let said = self.said(in: book)
            self.keep(only: Set(said.map(\.0.id)))
            for (message, _) in said where !Task.isCancelled {
                guard let text = message.text, self.known(message.id, text) == nil else { continue }
                self.store(message.id, Words(text))
            }
        }
    }

    fileprivate func said(in book: ChannelBook) -> [(ChannelMessage, ChannelSelection)] {
        let stamp = BookStamp(book)
        if let cached = lock.withLock({ cachedSaid }), cached.stamp == stamp {
            return cached.items
        }
        let items = MessageSearch.said(in: book)
        lock.withLock { cachedSaid = (stamp, items) }
        return items
    }

    fileprivate func snapshot() -> [String: Words] {
        lock.withLock { kept }
    }

    fileprivate func known(_ id: String, _ text: String) -> Words? {
        lock.withLock { kept[id].flatMap { $0.text == text ? $0 : nil } }
    }

    fileprivate func read(_ id: String, _ text: String) -> Words {
        let words = Words(text)
        store(id, words)
        return words
    }

    private func store(_ id: String, _ words: Words) {
        lock.withLock {
            _reads += 1
            kept[id] = words
        }
    }

    fileprivate func keep(only ids: Set<String>) {
        lock.withLock { kept = kept.filter { ids.contains($0.key) } }
    }
}

enum MessageSearch {
    static let shortest = 2
    private static let before = 40
    private static let length = 140

    static func words(in query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= shortest else { return [] }
        return trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func find(
        _ query: String,
        in book: ChannelBook,
        limit: Int,
        reading plainWords: PlainWords = PlainWords(),
        opening: (ChannelMessage, ChannelSelection) -> ChannelSelection? = { $1 }
    ) -> (found: [FoundMessage], more: Bool) {
        let typed = words(in: query)
        guard !typed.isEmpty, limit > 0 else { return ([], false) }
        let folded = typed.map(fold)
        let foldedBytes = folded.map { Array($0.utf8) }
        let cores = typed.map { $0.split { !($0.isLetter || $0.isNumber) }.map(String.init) }
        let coreBytes = cores.map { $0.map { word -> [UInt8]? in
            let utf8 = Array(word.utf8)
            guard utf8.allSatisfy({ $0 < 128 }) else { return nil }
            return utf8.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
        } }
        let said = plainWords.said(in: book)
        let knownMap = plainWords.snapshot()
        var found: [FoundMessage] = []
        var foundIDs: Set<String> = []
        for (message, selection) in said {
            guard let text = message.text, !foundIDs.contains(message.id) else { continue }
            let shown: PlainWords.Words
            if let known = knownMap[message.id], known.text == text {
                shown = known
            } else {
                var matchedAll = true
                for (groupIndex, group) in cores.enumerated() {
                    for (wordIndex, word) in group.enumerated() {
                        if !has(text, word, lowerASCII: coreBytes[groupIndex][wordIndex]) {
                            matchedAll = false
                            break
                        }
                    }
                    if !matchedAll { break }
                }
                guard matchedAll else { continue }
                shown = plainWords.read(message.id, text)
            }
            guard foldedBytes.allSatisfy({ containsBytes(shown.foldedUTF8, $0) }), let opens = opening(message, selection) else { continue }
            guard found.count < limit else { return (found, true) }
            let snippet = snippet(of: shown.plain, around: typed)
            foundIDs.insert(message.id)
            found.append(FoundMessage(message: message, selection: opens, snippet: snippet, marks: marks(of: typed, in: snippet)))
        }
        return (found, false)
    }

    private static func containsBytes(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        return haystack.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in
                guard let hBase = h.baseAddress, let nBase = n.baseAddress else { return false }
                return memmem(hBase, h.count, nBase, n.count) != nil
            }
        }
    }

    private static func has(_ text: String, _ word: String, lowerASCII: [UInt8]?) -> Bool {
        if let lowerNeedle = lowerASCII, !lowerNeedle.isEmpty {
            let result = text.utf8.withContiguousStorageIfAvailable { buffer -> Bool? in
                for byte in buffer where byte >= 128 { return nil }
                guard lowerNeedle.count <= buffer.count else { return false }
                let first = lowerNeedle[0]
                let limit = buffer.count - lowerNeedle.count
                var i = 0
                while i <= limit {
                    let b0 = buffer[i]
                    let lb0 = (b0 >= 65 && b0 <= 90) ? b0 + 32 : b0
                    if lb0 == first {
                        var j = 1
                        while j < lowerNeedle.count {
                            let b = buffer[i + j]
                            let lb = (b >= 65 && b <= 90) ? b + 32 : b
                            if lb != lowerNeedle[j] { break }
                            j += 1
                        }
                        if j == lowerNeedle.count { return true }
                    }
                    i += 1
                }
                return false
            }
            if let decided = result ?? nil { return decided }
        }
        return text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    fileprivate static func said(in book: ChannelBook) -> [(ChannelMessage, ChannelSelection)] {
        let loose = book.channels.flatMap { channel in
            channel.posts.compactMap { post -> (ChannelMessage, ChannelSelection)? in
                guard case .message(let message) = post else { return nil }
                return (message, .channel(channel.id))
            }
        }
        let threaded = book.threads.values.flatMap { thread in
            let place: ChannelPlace = book.home(ofThread: thread.id).map(ChannelPlace.channel) ?? .activity
            return thread.messages.map { ($0, ChannelSelection.thread(thread.id, in: place)) }
        }
        let all = (loose + threaded).enumerated().filter { $0.element.0.text != nil }
        return all.sorted { a, b in
            if a.element.0.at != b.element.0.at { return a.element.0.at > b.element.0.at }
            return a.offset < b.offset
        }.map(\.element)
    }

    private static func has(_ text: String, _ word: String) -> Bool {
        text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func plain(_ text: String) -> String {
        let blocks = Markup(text).blocks.map { block -> String in
            let spans = block.spans.map { $0.map(\.text).joined() } ?? ""
            let cells = block.rows.map { $0.flatMap { $0.map { $0.map(\.text).joined() } }.joined(separator: " ") } ?? ""
            return [spans, block.code ?? "", cells].joined(separator: " ")
        }
        return blocks.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func snippet(of plain: String, around words: [String]) -> String {
        let first = words.compactMap { plain.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive])?.lowerBound }.min() ?? plain.startIndex
        var start = plain.index(first, offsetBy: -before, limitedBy: plain.startIndex) ?? plain.startIndex
        if start > plain.startIndex, let space = plain[start..<first].firstIndex(of: " ") { start = plain.index(after: space) }
        let end = plain.index(start, offsetBy: length, limitedBy: plain.endIndex) ?? plain.endIndex
        return (start > plain.startIndex ? "…" : "") + plain[start..<end] + (end < plain.endIndex ? "…" : "")
    }

    private static func marks(of words: [String], in snippet: String) -> [NSRange] {
        var marks: [NSRange] = []
        for word in words {
            var from = snippet.startIndex
            while let range = snippet.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<snippet.endIndex) {
                marks.append(NSRange(range, in: snippet))
                from = range.upperBound
            }
        }
        return marks.sorted { $0.location < $1.location }.reduce(into: []) { merged, mark in
            if let last = merged.last, mark.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, mark)
            } else {
                merged.append(mark)
            }
        }
    }
}
