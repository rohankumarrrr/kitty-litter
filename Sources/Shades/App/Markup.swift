import Foundation

struct Markup: Equatable {
    struct Span: Equatable, Encodable {
        var text: String
        var bold: Bool?
        var italic: Bool?
        var code: Bool?
        var strike: Bool?
        var link: URL?
        var pull: Pull?
    }

    struct Pull: Equatable, Encodable {
        var state: String?
    }

    struct Block: Equatable, Encodable {
        enum Kind: String, Encodable {
            case paragraph, heading, item, quote, code, table, rule
        }

        var kind: Kind
        var spans: [Span]?
        var marker: String?
        var depth: Int?
        var level: Int?
        var code: String?
        var language: String?
        var rows: [[[Span]]]?
    }

    private struct CachedMarkup {
        let blocks: [Block]
        let hasPullChips: Bool
    }

    private final class Cache: @unchecked Sendable {
        private static let capacity = 2_048
        private static let maxCachedBytes = 65_536
        private let lock = NSLock()
        private var entries: [String: CachedMarkup] = [:]
        private var order: [String] = []

        func get(_ text: String) -> CachedMarkup? {
            lock.withLock { entries[text] }
        }

        func set(_ value: CachedMarkup, for text: String) {
            guard text.utf8.count <= Self.maxCachedBytes else { return }
            lock.withLock {
                if entries[text] == nil {
                    order.append(text)
                    if order.count > Self.capacity {
                        let evictCount = Self.capacity / 4
                        for key in order.prefix(evictCount) { entries.removeValue(forKey: key) }
                        order.removeFirst(evictCount)
                    }
                }
                entries[text] = value
            }
        }
    }

    private static let cache = Cache()

    var blocks: [Block]

    init(_ text: String, pulls: [String: String] = [:]) {
        if Self.isPlainText(text) {
            blocks = [Block(kind: .paragraph, spans: [Span(text: text)])]
            return
        }
        if let cached = Self.cache.get(text) {
            blocks = cached.hasPullChips && !pulls.isEmpty ? Self.applying(pulls: pulls, to: cached.blocks) : cached.blocks
            return
        }
        let parsed = Self.parse(text)
        Self.cache.set(parsed, for: text)
        blocks = parsed.hasPullChips && !pulls.isEmpty ? Self.applying(pulls: pulls, to: parsed.blocks) : parsed.blocks
    }

    static func isPlainText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            guard let first = bytes.first, let last = bytes.last, first > 0x20, last > 0x20 else { return false }
            if first == UInt8(ascii: "-") || first == UInt8(ascii: "+") || (first >= UInt8(ascii: "0") && first <= UInt8(ascii: "9")) {
                return false
            }
            var prevSpace = false
            var prevW = 0
            for byte in bytes {
                switch byte {
                case 0x09, 0x0A, 0x0D,
                     UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "`"), UInt8(ascii: "~"),
                     UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "<"), UInt8(ascii: ">"),
                     UInt8(ascii: "\\"), UInt8(ascii: "&"), UInt8(ascii: "!"), UInt8(ascii: "#"),
                     UInt8(ascii: "|"), UInt8(ascii: ":"), UInt8(ascii: "@"), UInt8(ascii: "="),
                     UInt8(ascii: "^"):
                    return false
                case 0x20:
                    if prevSpace { return false }
                    prevSpace = true
                    prevW = 0
                case UInt8(ascii: "w"), UInt8(ascii: "W"):
                    prevSpace = false
                    prevW += 1
                case UInt8(ascii: "."):
                    if prevW >= 3 { return false }
                    prevSpace = false
                    prevW = 0
                default:
                    prevSpace = false
                    prevW = 0
                }
            }
            return true
        } ?? false
    }

    private static func applying(pulls: [String: String], to blocks: [Block]) -> [Block] {
        func update(_ spans: [Span]) -> [Span] {
            spans.map { span in
                guard span.pull != nil, let link = span.link, let info = pull(link) else { return span }
                var updated = span
                updated.pull = Pull(state: pulls[info.key])
                return updated
            }
        }
        return blocks.map { block in
            var updated = block
            if let spans = block.spans { updated.spans = update(spans) }
            if let rows = block.rows { updated.rows = rows.map { $0.map(update) } }
            return updated
        }
    }

    private static func parse(_ text: String) -> CachedMarkup {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return CachedMarkup(blocks: [Block(kind: .paragraph, spans: [Span(text: text)])], hasPullChips: false)
        }
        var blocks: [Block] = []
        var hasPullChips = false
        var inner: Int?
        var item: Int?
        var table: Int?
        var row: Int?
        var rows: [[[Span]]] = []
        func endTable() {
            guard !rows.isEmpty else { return }
            blocks.append(Block(kind: .table, rows: rows))
            rows = []
        }
        for run in parsed.runs {
            let span = Self.span(run, String(parsed[run.range].characters))
            if span.pull != nil { hasPullChips = true }
            let intents = run.presentationIntent?.components ?? []
            if let tableIntent = intents.first(where: { if case .table = $0.kind { true } else { false } }) {
                if table != tableIntent.identity { endTable() }
                table = tableIntent.identity
                guard case .table(let columns) = tableIntent.kind else { continue }
                let rowIntent = intents.first { if case .tableRow = $0.kind { true } else { $0.kind == .tableHeaderRow } }
                var column = 0
                for intent in intents { if case .tableCell(let index) = intent.kind { column = index } }
                if rows.isEmpty || row != rowIntent?.identity { rows.append(Array(repeating: [], count: columns.count)) }
                row = rowIntent?.identity
                while rows[rows.count - 1].count <= column { rows[rows.count - 1].append([]) }
                rows[rows.count - 1][column].append(span)
                inner = nil
                continue
            }
            endTable()
            table = nil
            if let current = intents.first?.identity, current == inner, !blocks.isEmpty {
                if blocks[blocks.count - 1].kind == .code {
                    blocks[blocks.count - 1].code? += span.text
                } else {
                    blocks[blocks.count - 1].spans?.append(span)
                }
                continue
            }
            inner = intents.first?.identity
            switch intents.first?.kind {
            case .codeBlock(let languageHint):
                let language = languageHint?.trimmingCharacters(in: .whitespacesAndNewlines)
                blocks.append(Block(kind: .code, code: span.text, language: language?.isEmpty == false ? language : nil))
            case .thematicBreak:
                blocks.append(Block(kind: .rule))
            case .header(let level):
                blocks.append(Block(kind: .heading, spans: [span], level: level))
            default:
                if let itemIndex = intents.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }) {
                    let depth = intents.filter { $0.kind == .orderedList || $0.kind == .unorderedList }.count
                    var marker = "•"
                    if case .listItem(let ordinal) = intents[itemIndex].kind, intents.dropFirst(itemIndex + 1).first?.kind == .orderedList {
                        marker = "\(ordinal)."
                    }
                    if item == intents[itemIndex].identity { marker = "" }
                    item = intents[itemIndex].identity
                    blocks.append(Block(kind: .item, spans: [span], marker: marker, depth: depth))
                } else {
                    let quoted = intents.contains { $0.kind == .blockQuote }
                    blocks.append(Block(kind: quoted ? .quote : .paragraph, spans: [span]))
                }
            }
        }
        endTable()
        let cleaned = blocks.map { block in
            var block = block
            // Outside the repo: Foundation's markdown parser keeps the newline that ends a code block.
            if block.kind == .code, block.code?.hasSuffix("\n") == true { block.code?.removeLast() }
            return block
        }
        return CachedMarkup(blocks: cleaned, hasPullChips: hasPullChips)
    }

    struct Picture: Equatable {
        var name: String
        var url: URL
    }

    static func pictures(in text: String) -> [Picture] {
        guard text.withCString({ strstr($0, "![") }) != nil, let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else { return [] }
        let pictures = parsed.runs.compactMap { run in
            run.imageURL.map { url in
                let said = String(parsed[run.range].characters).replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return Picture(name: said.isEmpty ? (url.lastPathComponent.isEmpty ? url.host ?? "" : url.lastPathComponent) : said, url: url)
            }
        }
        return Array(pictures.prefix(10))
    }

    private static func span(_ run: AttributedString.Runs.Run, _ text: String) -> Span {
        let intent = run.inlinePresentationIntent ?? []
        // Outside the repo: Foundation's markdown parser gives a picture with no description the text U+FFFC.
        let text = run.imageURL != nil ? text.replacingOccurrences(of: "\u{FFFC}", with: "") : text
        var span = Span(text: intent.contains(.softBreak) || intent.contains(.lineBreak) ? "\n" : text)
        if intent.contains(.stronglyEmphasized) { span.bold = true }
        if intent.contains(.emphasized) { span.italic = true }
        if intent.contains(.code) { span.code = true }
        if intent.contains(.strikethrough) { span.strike = true }
        guard let link = run.link, opens(link) else { return span }
        span.link = link
        if text == link.absoluteString, let pull = pull(link) {
            span.pull = Pull(state: nil)
            span.text = pull.label
        }
        return span
    }

    static func opens(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    static func pull(_ url: URL) -> (key: String, label: String)? {
        guard url.host?.lowercased() == "github.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 4, parts[2] == "pull", let number = Int(parts[3]),
              isGitHubSlug(parts[0]), isGitHubSlug(parts[1])
        else { return nil }
        return ("\(parts[0])/\(parts[1])#\(number)".lowercased(), "\(parts[0])/\(parts[1]) #\(number)")
    }

    private static func isGitHubSlug(_ part: String) -> Bool {
        guard !part.isEmpty, part != ".", part != ".." else { return false }
        return part.utf8.allSatisfy { byte in
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 95 || byte == 46 || byte == 45
        }
    }
}
