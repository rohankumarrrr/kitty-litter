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
            let plain = MessageSearch.plain(text)
            self.plain = plain
            if let ascii = MessageSearch.foldedASCIIBytes(plain) {
                foldedUTF8 = ascii
                folded = String(decoding: ascii, as: UTF8.self)
            } else {
                let folded = MessageSearch.fold(plain)
                self.folded = folded
                foldedUTF8 = Array(folded.utf8)
            }
        }
    }

    fileprivate struct BookStamp: Equatable {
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
    private var inFlightStamp: BookStamp?
    private var completedStamp: BookStamp?
    private var activeGeneration = 0
    private var _reads = 0
    private var ahead: Task<Void, Never>?

    var reads: Int { lock.withLock { _reads } }

    deinit {
        ahead?.cancel()
    }

    func readAhead(_ book: ChannelBook) {
        let task = Task.detached(priority: .utility) { [weak self] in
            let stamp = BookStamp(book)
            guard let self else { return }
            let generation: Int? = self.lock.withLock {
                if self.completedStamp == stamp || self.inFlightStamp == stamp { return nil }
                self.activeGeneration += 1
                self.inFlightStamp = stamp
                return self.activeGeneration
            }
            guard let generation else { return }
            let said = self.said(in: book, stamp: stamp)
            guard self.isCurrent(generation) else { return }
            self.keep(only: Set(said.map(\.0.id)))
            var batch: [(String, Words)] = []
            batch.reserveCapacity(64)
            for (message, _) in said where !Task.isCancelled && self.isCurrent(generation) {
                guard let text = message.text, self.known(message.id, text) == nil else { continue }
                batch.append((message.id, Words(text)))
                if batch.count >= 64 {
                    self.storeBatch(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
            if !batch.isEmpty, !Task.isCancelled, self.isCurrent(generation) {
                self.storeBatch(batch)
            }
            if !Task.isCancelled {
                self.lock.withLock {
                    if self.activeGeneration == generation {
                        self.completedStamp = stamp
                        self.inFlightStamp = nil
                    }
                }
            }
        }
        lock.withLock { ahead = task }
    }

    private func isCurrent(_ generation: Int) -> Bool {
        lock.withLock { activeGeneration == generation }
    }

    fileprivate func said(in book: ChannelBook, stamp: BookStamp? = nil) -> [(ChannelMessage, ChannelSelection)] {
        let stamp = stamp ?? BookStamp(book)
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

    private func storeBatch(_ items: [(String, Words)]) {
        lock.withLock {
            _reads += items.count
            for (id, words) in items {
                kept[id] = words
            }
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
        if let ascii = foldedASCIIBytes(text) {
            return String(decoding: ascii, as: UTF8.self)
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    fileprivate static func foldedASCIIBytes(_ text: String) -> [UInt8]? {
        text.utf8.withContiguousStorageIfAvailable { buffer -> [UInt8]? in
            for byte in buffer where byte >= 128 { return nil }
            var out = [UInt8](repeating: 0, count: buffer.count)
            for index in 0..<buffer.count {
                let byte = buffer[index]
                out[index] = (byte >= 65 && byte <= 90) ? byte + 32 : byte
            }
            return out
        } ?? nil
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
        if Markup.isPlainText(text) { return text }
        var output = ""
        output.reserveCapacity(text.utf8.count)
        var marks = EmphasisMarks()
        var inFence: (char: Character, count: Int)?
        var lineStart = text.startIndex
        let end = text.endIndex

        func appendSpace() {
            if !output.isEmpty, output.last != " " { output.append(" ") }
        }

        while lineStart < end {
            let lineEnd = text[lineStart..<end].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? end
            let line = text[lineStart..<lineEnd]
            var nextStart = lineEnd
            if nextStart < end {
                if text[nextStart] == "\r" {
                    let afterCR = text.index(after: nextStart)
                    nextStart = (afterCR < end && text[afterCR] == "\n") ? text.index(after: afterCR) : afterCR
                } else {
                    nextStart = text.index(after: nextStart)
                }
            }
            lineStart = nextStart

            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let fence = inFence {
                if isClosingFence(trimmed, char: fence.char, minCount: fence.count) {
                    inFence = nil
                } else {
                    appendCollapsed(line, into: &output)
                }
                continue
            }
            if let opened = openingFence(trimmed) {
                marks.endParagraph()
                inFence = opened
                continue
            }
            if trimmed.isEmpty || isThematicBreak(trimmed) || isTableDivider(trimmed) {
                marks.endParagraph()
                appendSpace()
                continue
            }
            let content = stripLinePrefix(trimmed)
            if content.startIndex != trimmed.startIndex { marks.endParagraph() }
            stripInline(content, into: &output, marks: &marks)
            appendSpace()
        }
        marks.endParagraph()
        if output.last == " " { output.removeLast() }
        return marks.removed(from: output)
    }

    private static func openingFence(_ line: Substring) -> (char: Character, count: Int)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        var count = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == first {
            count += 1
            index = line.index(after: index)
        }
        guard count >= 3 else { return nil }
        if first == "`", line[index...].contains("`") { return nil }
        return (first, count)
    }

    private static func isClosingFence(_ line: Substring, char: Character, minCount: Int) -> Bool {
        var count = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == char {
            count += 1
            index = line.index(after: index)
        }
        guard count >= minCount else { return false }
        return line[index...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isThematicBreak(_ line: Substring) -> Bool {
        var marker: Character?
        var count = 0
        for ch in line {
            if ch == " " || ch == "\t" { continue }
            guard ch == "-" || ch == "*" || ch == "_" else { return false }
            if let marker {
                guard ch == marker else { return false }
            } else {
                marker = ch
            }
            count += 1
        }
        return count >= 3
    }

    private static func isTableDivider(_ line: Substring) -> Bool {
        var hasDash = false
        var hasPipe = false
        for ch in line {
            switch ch {
            case "-": hasDash = true
            case "|": hasPipe = true
            case ":", " ", "\t": break
            default: return false
            }
        }
        return hasDash && hasPipe
    }

    private static func stripLinePrefix(_ line: Substring) -> Substring {
        var rest = line
        while rest.first == ">" {
            rest = rest.dropFirst()
            if rest.first == " " || rest.first == "\t" { rest = rest.dropFirst() }
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
        }
        if rest.first == "#" {
            let afterHashes = rest.drop(while: { $0 == "#" })
            let count = rest.distance(from: rest.startIndex, to: afterHashes.startIndex)
            if count <= 6, afterHashes.isEmpty || afterHashes.first == " " || afterHashes.first == "\t" {
                return afterHashes.drop(while: { $0 == " " || $0 == "\t" })
            }
        }
        if let first = rest.first, first == "-" || first == "*" || first == "+" {
            let after = rest.dropFirst()
            if after.first == " " || after.first == "\t" {
                return after.drop(while: { $0 == " " || $0 == "\t" })
            }
        }
        let afterDigits = rest.drop(while: { $0 >= "0" && $0 <= "9" })
        if afterDigits.startIndex > rest.startIndex,
           let delim = afterDigits.first, delim == "." || delim == ")"
        {
            let afterDelim = afterDigits.dropFirst()
            if afterDelim.first == " " || afterDelim.first == "\t" {
                return afterDelim.drop(while: { $0 == " " || $0 == "\t" })
            }
        }
        return rest
    }

    private static func appendCollapsed(_ text: Substring, into output: inout String) {
        for ch in text {
            if ch.isWhitespace {
                if !output.isEmpty, output.last != " " { output.append(" ") }
            } else {
                output.append(ch)
            }
        }
        if !output.isEmpty, output.last != " " { output.append(" ") }
    }

    private static func stripInline(_ slice: Substring, into output: inout String, marks: inout EmphasisMarks) {
        var index = slice.startIndex
        let end = slice.endIndex

        func appendSpace() {
            if !output.isEmpty, output.last != " " { output.append(" ") }
        }

        while index < end {
            let ch = slice[index]
            if ch.isWhitespace {
                appendSpace()
                index = slice.index(after: index)
                continue
            }
            if ch == "\\" {
                let next = slice.index(after: index)
                if next < end, isASCIIPunctuation(slice[next]) {
                    output.append(slice[next])
                    index = slice.index(after: next)
                    continue
                }
                output.append(ch)
                index = next
                continue
            }
            if ch == "`" {
                var ticks = 0
                var scan = index
                while scan < end, slice[scan] == "`" {
                    ticks += 1
                    scan = slice.index(after: scan)
                }
                if let closeRange = findClosingTicks(slice, from: scan, count: ticks) {
                    let code = slice[scan..<closeRange.lowerBound]
                    let stripped = code.trimmingCharacters(in: .whitespaces)
                    for codeChar in stripped {
                        if codeChar.isWhitespace { appendSpace() } else { output.append(codeChar) }
                    }
                    index = closeRange.upperBound
                    continue
                }
                output.append(contentsOf: slice[index..<scan])
                index = scan
                continue
            }
            if ch == "!" || ch == "[" {
                let isImage = ch == "!"
                let openBracket = isImage ? slice.index(after: index) : index
                if openBracket < end, slice[openBracket] == "[",
                   let (label, afterLink) = parseLink(slice, openBracket: openBracket)
                {
                    stripInline(label, into: &output, marks: &marks)
                    index = afterLink
                    continue
                }
            }
            if ch == "<", let close = slice[slice.index(after: index)..<end].firstIndex(of: ">") {
                let inner = slice[slice.index(after: index)..<close]
                if !inner.contains(where: \.isWhitespace) {
                    let raw = String(inner)
                    if let url = URL(string: raw), Markup.opens(url) {
                        if let pull = Markup.pull(url) {
                            output.append(pull.label)
                        } else {
                            output.append(raw)
                        }
                        index = slice.index(after: close)
                        continue
                    } else if raw.lowercased().hasPrefix("mailto:") {
                        output.append(String(raw.dropFirst("mailto:".count)))
                        index = slice.index(after: close)
                        continue
                    }
                }
            }
            if ch == "h" || ch == "H",
               let (replacement, afterURL) = parseBareURL(slice, from: index)
            {
                output.append(replacement)
                index = afterURL
                continue
            }
            if ch == "|" {
                appendSpace()
                index = slice.index(after: index)
                continue
            }
            if EmphasisMarks.isMark(ch) {
                let run = slice[index...].prefix { $0 == ch }
                let before = index > slice.startIndex ? slice[slice.index(before: index)] : nil
                let after = run.endIndex < end ? slice[run.endIndex] : nil
                marks.note(ch, count: run.count, at: output.utf8.count, after: before, before: after)
                output.append(contentsOf: run)
                index = run.endIndex
                continue
            }
            output.append(ch)
            index = slice.index(after: index)
        }
    }

    private static func findClosingTicks(_ slice: Substring, from start: Substring.Index, count: Int) -> Range<Substring.Index>? {
        var index = start
        let end = slice.endIndex
        while index < end {
            if slice[index] == "`" {
                var run = 0
                var scan = index
                while scan < end, slice[scan] == "`" {
                    run += 1
                    scan = slice.index(after: scan)
                }
                if run == count { return index..<scan }
                index = scan
            } else {
                index = slice.index(after: index)
            }
        }
        return nil
    }

    private static func parseLink(_ slice: Substring, openBracket: Substring.Index) -> (label: Substring, next: Substring.Index)? {
        let end = slice.endIndex
        var depth = 0
        var index = openBracket
        var closeBracket: Substring.Index?
        while index < end {
            let ch = slice[index]
            if ch == "\\" {
                index = slice.index(after: index)
                if index < end { index = slice.index(after: index) }
                continue
            }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    closeBracket = index
                    break
                }
            }
            index = slice.index(after: index)
        }
        guard let closeBracket else { return nil }
        let afterBracket = slice.index(after: closeBracket)
        guard afterBracket < end, slice[afterBracket] == "(" else { return nil }
        var parenDepth = 0
        var scan = afterBracket
        while scan < end {
            let ch = slice[scan]
            if ch == "\\" {
                scan = slice.index(after: scan)
                if scan < end { scan = slice.index(after: scan) }
                continue
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    let label = slice[slice.index(after: openBracket)..<closeBracket]
                    return (label, slice.index(after: scan))
                }
            }
            scan = slice.index(after: scan)
        }
        return nil
    }

    private static func parseBareURL(_ slice: Substring, from start: Substring.Index) -> (String, Substring.Index)? {
        let rest = slice[start...]
        guard rest.hasPrefix("https://") || rest.hasPrefix("http://") || rest.hasPrefix("HTTPS://") || rest.hasPrefix("HTTP://") else {
            return nil
        }
        var end = start
        while end < slice.endIndex {
            let ch = slice[end]
            if ch.isWhitespace || ch == "<" || ch == ">" || ch == "\"" || ch == "'" { break }
            end = slice.index(after: end)
        }
        while end > start {
            let last = slice[slice.index(before: end)]
            if ".,;:!?)]*_~".contains(last) {
                end = slice.index(before: end)
            } else {
                break
            }
        }
        let raw = String(slice[start..<end])
        guard let url = URL(string: raw), Markup.opens(url) else { return nil }
        if let pull = Markup.pull(url) { return (pull.label, end) }
        return (raw, end)
    }

    private static func isASCIIPunctuation(_ ch: Character) -> Bool {
        guard let ascii = ch.asciiValue else { return false }
        return (ascii >= 33 && ascii <= 47) || (ascii >= 58 && ascii <= 64) || (ascii >= 91 && ascii <= 96) || (ascii >= 123 && ascii <= 126)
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
