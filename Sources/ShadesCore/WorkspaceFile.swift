import Foundation

public enum WorkspaceFileKind: String, Codable, Sendable, Hashable, CaseIterable {
    case pdf
    case markdown
    case text
    case csv
    case tsv
    case json
    case yaml
    case toml
    case xml
    case html
    case css
    case javascript
    case typescript
    case python
    case swift
    case shell
    case sql
    case log

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "pdf": self = .pdf
        case "md", "markdown": self = .markdown
        case "txt": self = .text
        case "csv": self = .csv
        case "tsv": self = .tsv
        case "json": self = .json
        case "yaml", "yml": self = .yaml
        case "toml": self = .toml
        case "xml": self = .xml
        case "html": self = .html
        case "css": self = .css
        case "js", "jsx": self = .javascript
        case "ts", "tsx": self = .typescript
        case "py": self = .python
        case "swift": self = .swift
        case "sh": self = .shell
        case "sql": self = .sql
        case "log": self = .log
        default: return nil
        }
    }

    public var fileExtension: String {
        switch self {
        case .pdf: "pdf"
        case .markdown: "md"
        case .text: "txt"
        case .csv: "csv"
        case .tsv: "tsv"
        case .json: "json"
        case .yaml: "yaml"
        case .toml: "toml"
        case .xml: "xml"
        case .html: "html"
        case .css: "css"
        case .javascript: "js"
        case .typescript: "ts"
        case .python: "py"
        case .swift: "swift"
        case .shell: "sh"
        case .sql: "sql"
        case .log: "log"
        }
    }

    public var label: String {
        switch self {
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .text: "Text"
        case .csv: "CSV"
        case .tsv: "TSV"
        case .json: "JSON"
        case .yaml: "YAML"
        case .toml: "TOML"
        case .xml: "XML"
        case .html: "HTML"
        case .css: "CSS"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .python: "Python"
        case .swift: "Swift"
        case .shell: "Shell"
        case .sql: "SQL"
        case .log: "Log"
        }
    }

    public var mediaType: String {
        switch self {
        case .pdf: "application/pdf"
        case .markdown: "text/markdown"
        case .csv: "text/csv"
        case .tsv: "text/tab-separated-values"
        case .json: "application/json"
        case .text, .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql, .log:
            "text/plain"
        }
    }

    public var contentType: String {
        self == .pdf ? mediaType : "\(mediaType); charset=utf-8"
    }

    public var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .markdown: "doc.text"
        case .text, .log: "doc.plaintext"
        case .csv, .tsv: "tablecells"
        case .json: "curlybraces"
        case .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql:
            "chevron.left.forwardslash.chevron.right"
        }
    }

    public var maxBytes: Int {
        self == .pdf ? 25 * 1024 * 1024 : 5 * 1024 * 1024
    }

    public var usesAssetURL: Bool {
        self == .pdf
    }

    public var opensInTextEditorOnly: Bool {
        switch self {
        case .html, .xml, .javascript, .typescript, .python, .shell:
            return true
        case .pdf, .markdown, .text, .csv, .tsv, .json, .yaml, .toml, .css, .swift, .sql, .log:
            return false
        }
    }

    public var previewKind: FilePreviewKind {
        switch self {
        case .pdf: .pdf
        case .markdown: .markdown
        case .json: .json
        case .csv: .csv
        case .tsv: .tsv
        case .text, .log: .text
        case .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql: .code
        }
    }
}

public struct WorkspaceFileRef: Sendable, Hashable, Codable {
    public var path: String
    public var name: String
    public var kind: WorkspaceFileKind

    public init(path: String, name: String, kind: WorkspaceFileKind) {
        self.path = path
        self.name = name
        self.kind = kind
    }

    public var folder: String? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        return String(path[..<slash])
    }
}

public struct WorkspaceFileData: Sendable, Equatable {
    public var ref: WorkspaceFileRef
    public var data: Data

    public init(ref: WorkspaceFileRef, data: Data) {
        self.ref = ref
        self.data = data
    }

    public var byteCount: Int { data.count }
}

public enum WorkspaceFile {
    public static let maxPathBytes = 1024
    public static let maxPerMessage = 10
    public static let pdfHeader = Data("%PDF-".utf8)

    public static func validate(_ raw: String) -> WorkspaceFileRef? {
        guard !raw.isEmpty, raw.utf8.count <= maxPathBytes else { return nil }
        guard raw == raw.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !raw.hasPrefix("/"), !raw.hasPrefix("~") else { return nil }
        for scalar in raw.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || value == 0x7f { return nil }
            if scalar == "\\" || scalar == ":" || scalar == "%" || scalar == "?" || scalar == "#" { return nil }
        }
        let normalized = raw.hasPrefix("./") ? String(raw.dropFirst(2)) : raw
        guard !normalized.isEmpty else { return nil }
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return nil }
        for segment in segments {
            guard !segment.isEmpty, segment != ".", segment != "..", segment != "~" else { return nil }
            guard !segment.hasPrefix(".") else { return nil }
            guard segment == segment.trimmingCharacters(in: .whitespaces) else { return nil }
        }
        let name = String(segments[segments.count - 1])
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return nil }
        let ext = String(name[name.index(after: dot)...])
        guard let kind = WorkspaceFileKind(fileExtension: ext) else { return nil }
        return WorkspaceFileRef(path: normalized, name: name, kind: kind)
    }

    public static func references(in reply: String) -> [WorkspaceFileRef] {
        let stripped = withoutFencedCodeBlocks(reply)
        var candidates: [(position: String.Index, ref: WorkspaceFileRef)] = []
        collectMarkdownLinks(in: stripped, into: &candidates)
        collectInlineCode(in: stripped, into: &candidates)
        candidates.sort { $0.position < $1.position }
        var seen: Set<String> = []
        var result: [WorkspaceFileRef] = []
        for candidate in candidates {
            guard seen.insert(candidate.ref.path).inserted else { continue }
            result.append(candidate.ref)
            if result.count >= maxPerMessage { break }
        }
        return result
    }

    public static func isValidContent(_ data: Data, for kind: WorkspaceFileKind) -> Bool {
        guard !data.isEmpty, data.count <= kind.maxBytes else { return false }
        if kind == .pdf { return data.starts(with: pdfHeader) }
        return true
    }

    public static func safeAttachmentName(_ name: String, kind: WorkspaceFileKind) -> String {
        let ext: String
        let stripped: String
        if let dot = name.lastIndex(of: "."), dot > name.startIndex {
            let suffix = String(name[name.index(after: dot)...]).lowercased()
            if WorkspaceFileKind(fileExtension: suffix) == kind {
                ext = suffix
                stripped = String(name[..<dot])
            } else {
                ext = kind.fileExtension
                stripped = name
            }
        } else {
            ext = kind.fileExtension
            stripped = name
        }
        let filtered = stripped.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if v >= 0x20 && v < 0x7f && scalar != "\"" && scalar != "\\" && scalar != "/" && scalar != ";" {
                return Character(scalar)
            }
            return "_"
        }
        var stem = String(filtered).trimmingCharacters(in: .whitespaces)
        while stem.hasPrefix(".") { stem.removeFirst() }
        let maxStem = max(1, 180 - 1 - ext.count)
        if stem.count > maxStem { stem = String(stem.prefix(maxStem)) }
        stem = stem.trimmingCharacters(in: .whitespaces)
        if stem.isEmpty { stem = "file" }
        return "\(stem).\(ext)"
    }

    public static func resolveOnDisk(relativePath: String, within root: String) -> URL? {
        guard let requested = validate(relativePath), !root.isEmpty else { return nil }
        guard let canonicalRoot = realPath(root) else { return nil }
        var rootIsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalRoot, isDirectory: &rootIsDir), rootIsDir.boolValue else { return nil }
        let rawCandidate = canonicalRoot.hasSuffix("/") ? canonicalRoot + relativePath : canonicalRoot + "/" + relativePath
        guard let canonicalCandidate = realPath(rawCandidate) else { return nil }
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard canonicalCandidate.hasPrefix(rootPrefix) else { return nil }
        let canonicalRelative = String(canonicalCandidate.dropFirst(rootPrefix.count))
        guard let resolved = validate(canonicalRelative), resolved.kind == requested.kind else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalCandidate, isDirectory: &isDir), !isDir.boolValue else { return nil }
        let candidateURL = URL(fileURLWithPath: canonicalCandidate)
        guard let values = try? candidateURL.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true else { return nil }
        return candidateURL
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    public static func formattedBytes(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB]
        return formatter.string(fromByteCount: Int64(max(count, 0)))
    }

    private static func withoutFencedCodeBlocks(_ text: String) -> String {
        var kept: [String] = []
        var fence: Character?
        var fenceCount = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let open = fence {
                let run = trimmed.prefix(while: { $0 == open }).count
                if run >= fenceCount && trimmed.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" }) {
                    fence = nil
                    fenceCount = 0
                }
                kept.append("")
                continue
            }
            if let first = trimmed.first, first == "`" || first == "~" {
                let run = trimmed.prefix(while: { $0 == first }).count
                if run >= 3 {
                    fence = first
                    fenceCount = run
                    kept.append("")
                    continue
                }
            }
            kept.append(String(line))
        }
        return kept.joined(separator: "\n")
    }

    private static func collectMarkdownLinks(in text: String, into results: inout [(position: String.Index, ref: WorkspaceFileRef)]) {
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index] == "[" else {
                index = text.index(after: index)
                continue
            }
            let isImage = index > text.startIndex && text[text.index(before: index)] == "!"
            let bracketScan = findClosing("]", in: text, from: text.index(after: index))
            guard let closeBracket = bracketScan.match else {
                index = bracketScan.nextLine
                continue
            }
            let afterBracket = text.index(after: closeBracket)
            guard afterBracket < text.endIndex, text[afterBracket] == "(" else {
                index = afterBracket
                continue
            }
            let parenScan = findClosing(")", in: text, from: text.index(after: afterBracket))
            guard let closeParen = parenScan.match else {
                index = parenScan.nextLine
                continue
            }
            if !isImage {
                let rawTarget = String(text[text.index(after: afterBracket)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if let decoded = markdownLinkPath(rawTarget), let ref = validate(decoded) {
                    results.append((index, ref))
                }
            }
            index = text.index(after: closeParen)
        }
    }

    private static func markdownLinkPath(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        var target = raw
        if target.hasPrefix("<"), let end = target.firstIndex(of: ">") {
            target = String(target[target.index(after: target.startIndex)..<end])
        } else if let space = target.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            let rest = target[space...].trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("\"") || rest.hasPrefix("'") {
                target = String(target[..<space])
            }
        }
        guard !target.contains("://") else { return nil }
        return target.replacingOccurrences(of: "%20", with: " ")
    }

    private static func collectInlineCode(in text: String, into results: inout [(position: String.Index, ref: WorkspaceFileRef)]) {
        struct Run {
            var start: String.Index
            var end: String.Index
            var count: Int
        }
        var runs: [Run] = []
        var byCount: [Int: [Int]] = [:]
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "`" {
                var end = index
                var count = 0
                while end < text.endIndex && text[end] == "`" {
                    end = text.index(after: end)
                    count += 1
                }
                let runIndex = runs.count
                runs.append(Run(start: index, end: end, count: count))
                byCount[count, default: []].append(runIndex)
                index = end
            } else {
                index = text.index(after: index)
            }
        }
        var cursor: [Int: Int] = [:]
        var runIndex = 0
        while runIndex < runs.count {
            let open = runs[runIndex]
            let list = byCount[open.count] ?? []
            var pos = cursor[open.count] ?? 0
            while pos < list.count && list[pos] <= runIndex {
                pos += 1
            }
            cursor[open.count] = pos
            guard pos < list.count else {
                runIndex += 1
                continue
            }
            let closeRunIndex = list[pos]
            let close = runs[closeRunIndex]
            let inner = String(text[open.end..<close.start]).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty,
               !inner.contains(where: \.isWhitespace),
               let ref = validate(inner) {
                results.append((open.start, ref))
            }
            runIndex = closeRunIndex + 1
        }
    }

    private static func findClosing(_ closing: Character, in text: String, from start: String.Index) -> (match: String.Index?, nextLine: String.Index) {
        var index = start
        while index < text.endIndex {
            let ch = text[index]
            if ch == "\n" { return (nil, text.index(after: index)) }
            if ch == "\\" {
                let next = text.index(after: index)
                index = next < text.endIndex ? text.index(after: next) : next
                continue
            }
            if ch == closing { return (index, text.index(after: index)) }
            index = text.index(after: index)
        }
        return (nil, text.endIndex)
    }
}
