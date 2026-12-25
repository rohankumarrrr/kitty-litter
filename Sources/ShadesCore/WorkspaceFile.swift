import Foundation

public enum WorkspaceFileKind: String, Codable, Sendable, Hashable, CaseIterable {
    case pdf
    case markdown
    case text
    case csv
    case tsv
    case json
    case jsonl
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
    case latex
    case bibtex
    case rtf
    case rst
    case plist
    case config
    case diff
    case c
    case cpp
    case go
    case rust
    case ruby
    case java
    case kotlin
    case objc
    case svg
    case image
    case other

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "pdf": self = .pdf
        case "md", "markdown": self = .markdown
        case "txt": self = .text
        case "csv": self = .csv
        case "tsv": self = .tsv
        case "json": self = .json
        case "jsonl", "ndjson": self = .jsonl
        case "yaml", "yml": self = .yaml
        case "toml": self = .toml
        case "xml": self = .xml
        case "html", "htm": self = .html
        case "css": self = .css
        case "js", "jsx": self = .javascript
        case "ts", "tsx": self = .typescript
        case "py": self = .python
        case "swift": self = .swift
        case "sh", "zsh", "bash": self = .shell
        case "sql": self = .sql
        case "log": self = .log
        case "tex": self = .latex
        case "bib": self = .bibtex
        case "rtf": self = .rtf
        case "rst": self = .rst
        case "plist": self = .plist
        case "ini", "cfg", "conf": self = .config
        case "diff", "patch": self = .diff
        case "c", "h": self = .c
        case "cpp", "cc", "hpp": self = .cpp
        case "go": self = .go
        case "rs": self = .rust
        case "rb": self = .ruby
        case "java": self = .java
        case "kt": self = .kotlin
        case "m", "mm": self = .objc
        case "svg": self = .svg
        case "png", "jpg", "jpeg", "gif", "webp", "heic": self = .image
        default: return nil
        }
    }

    public static func classify(fileExtension: String) -> WorkspaceFileKind? {
        let lower = fileExtension.lowercased()
        guard !lower.isEmpty, lower.count <= 16 else { return nil }
        guard lower.unicodeScalars.allSatisfy(Self.isASCIIAlphanumeric) else { return nil }
        guard !WorkspaceFile.blockedExtensions.contains(lower) else { return nil }
        return WorkspaceFileKind(fileExtension: lower) ?? .other
    }

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (value >= 0x30 && value <= 0x39) || (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
    }

    public var fileExtension: String {
        switch self {
        case .pdf: "pdf"
        case .markdown: "md"
        case .text: "txt"
        case .csv: "csv"
        case .tsv: "tsv"
        case .json: "json"
        case .jsonl: "jsonl"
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
        case .latex: "tex"
        case .bibtex: "bib"
        case .rtf: "rtf"
        case .rst: "rst"
        case .plist: "plist"
        case .config: "ini"
        case .diff: "diff"
        case .c: "c"
        case .cpp: "cpp"
        case .go: "go"
        case .rust: "rs"
        case .ruby: "rb"
        case .java: "java"
        case .kotlin: "kt"
        case .objc: "m"
        case .svg: "svg"
        case .image: "png"
        case .other: "bin"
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
        case .jsonl: "JSONL"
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
        case .latex: "LaTeX"
        case .bibtex: "BibTeX"
        case .rtf: "RTF"
        case .rst: "reST"
        case .plist: "Plist"
        case .config: "Config"
        case .diff: "Diff"
        case .c: "C"
        case .cpp: "C++"
        case .go: "Go"
        case .rust: "Rust"
        case .ruby: "Ruby"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .objc: "Objective-C"
        case .svg: "SVG"
        case .image: "Image"
        case .other: "File"
        }
    }

    public var mediaType: String {
        switch self {
        case .pdf: "application/pdf"
        case .markdown: "text/markdown"
        case .csv: "text/csv"
        case .tsv: "text/tab-separated-values"
        case .json: "application/json"
        case .image: "image/png"
        case .other: "application/octet-stream"
        case .text, .jsonl, .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql, .log,
             .latex, .bibtex, .rtf, .rst, .plist, .config, .diff, .c, .cpp, .go, .rust, .ruby, .java, .kotlin, .objc, .svg:
            "text/plain"
        }
    }

    public var contentType: String {
        switch self {
        case .pdf, .image, .other:
            return mediaType
        default:
            return "\(mediaType); charset=utf-8"
        }
    }

    public var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .markdown, .latex, .bibtex, .rtf, .rst: "doc.text"
        case .text, .log: "doc.plaintext"
        case .csv, .tsv: "tablecells"
        case .json, .jsonl: "curlybraces"
        case .image: "photo"
        case .other: "doc"
        case .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql,
             .plist, .config, .diff, .c, .cpp, .go, .rust, .ruby, .java, .kotlin, .objc, .svg:
            "chevron.left.forwardslash.chevron.right"
        }
    }

    public var maxBytes: Int {
        switch self {
        case .pdf: return 25 * 1024 * 1024
        case .image: return AgentAttachment.maxImageBytes
        case .other: return 10 * 1024 * 1024
        default: return 5 * 1024 * 1024
        }
    }

    public var usesAssetURL: Bool {
        self == .pdf || self == .image
    }

    public var opensInTextEditorOnly: Bool {
        switch self {
        case .html, .xml, .svg, .javascript, .typescript, .python, .shell, .ruby, .plist, .other:
            return true
        case .pdf, .image, .markdown, .text, .rtf, .rst, .csv, .tsv, .json, .jsonl, .yaml, .toml,
             .css, .swift, .sql, .log, .latex, .bibtex, .config, .diff, .c, .cpp, .go, .rust, .java, .kotlin, .objc:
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
        case .image: .image
        case .text, .log, .rtf, .rst: .text
        case .other: .binary
        case .jsonl, .yaml, .toml, .xml, .html, .css, .javascript, .typescript, .python, .swift, .shell, .sql,
             .latex, .bibtex, .plist, .config, .diff, .c, .cpp, .go, .rust, .ruby, .java, .kotlin, .objc, .svg:
            .code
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

    public var fileExtension: String {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }

    public var displayLabel: String {
        if kind == .other {
            let ext = fileExtension
            return ext.isEmpty ? kind.label : ext.uppercased()
        }
        return kind.label
    }

    public var mediaType: String {
        if kind == .image {
            switch fileExtension {
            case "png": return "image/png"
            case "jpg", "jpeg": return "image/jpeg"
            case "gif": return "image/gif"
            case "webp": return "image/webp"
            case "heic": return "image/heic"
            default: return "application/octet-stream"
            }
        }
        return kind.mediaType
    }

    public var contentType: String {
        switch kind {
        case .pdf, .image, .other:
            return mediaType
        default:
            return "\(mediaType); charset=utf-8"
        }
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
    public static let maxRawPathBytes = 2048
    public static let maxPerMessage = 32
    public static let pdfHeader = Data("%PDF-".utf8)

    public static let blockedExtensions: Set<String> = [
        "action", "app", "applescript", "bat", "cmd", "com", "command", "cpl",
        "desktop", "dmg", "exe", "fileloc", "hta", "img", "inetloc", "iso",
        "jar", "jnlp", "kext", "lnk", "mobileconfig", "mpkg", "msi", "pif",
        "pkg", "plugin", "prefpane", "qlgenerator", "reg", "scpt", "scptd",
        "scr", "sparsebundle", "sparseimage", "terminal", "tool", "url",
        "vbe", "vbs", "webloc", "workflow", "xip",
    ]

    private static let bareDocumentExtensions: Set<String> = [
        "pdf", "md", "markdown", "csv", "tsv", "tex", "bib", "rtf",
    ]

    static let otherFileExtensions: Set<String> = [
        "aac", "bmp", "doc", "docx", "epub", "heif", "ipynb", "m4a", "m4v",
        "mov", "mp3", "mp4", "odp", "ods", "odt", "ppt", "pptx", "tif",
        "tiff", "wav", "xls", "xlsx", "zip",
    ]

    private static let domainTLDs: Set<String> = [
        "ai", "app", "cloud", "co", "codes", "com", "dev", "edu", "gov",
        "io", "net", "org", "sh", "so", "tech", "xyz",
    ]

    private static let shellCommands: Set<String> = [
        "awk", "bash", "cat", "cd", "chmod", "chown", "code", "cp", "curl",
        "diff", "echo", "find", "git", "grep", "head", "less", "ln", "ls",
        "lualatex", "make", "mkdir", "mv", "nano", "node", "npm", "open",
        "pandoc", "pdflatex", "pip", "pip3", "pnpm", "python", "python3",
        "rg", "rm", "sed", "sh", "swift", "tail", "tar", "touch", "unzip",
        "vi", "vim", "wget", "xelatex", "yarn", "zip", "zsh",
    ]

    private struct NormalizedRoot {
        var exact: String
        var homeSuffix: String?
        var isLinuxHome: Bool
    }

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
        guard let kind = WorkspaceFileKind.classify(fileExtension: ext) else { return nil }
        return WorkspaceFileRef(path: normalized, name: name, kind: kind)
    }

    public static func normalize(_ raw: String, roots: [String] = [], isServer: Bool = false) -> WorkspaceFileRef? {
        let prepared = prepareRoots(roots)
        return normalize(raw, preparedRoots: prepared, isServer: isServer)
    }

    public static func normalizeInlineCode(_ raw: String, roots: [String] = [], isServer: Bool = false) -> WorkspaceFileRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard isLikelyInlineCodePath(trimmed),
              let ref = normalize(trimmed, roots: roots, isServer: isServer),
              isNamedLikeAFile(trimmed, ref.kind, ref.fileExtension)
        else { return nil }
        return ref
    }

    private static func isNamedLikeAFile(_ code: String, _ kind: WorkspaceFileKind, _ fileExtension: String) -> Bool {
        kind != .other || (code.contains("/") && !code.contains("..")) || otherFileExtensions.contains(fileExtension)
    }

    public static func prepareSpacedMarkdownFileLinks(in text: String, roots: [String] = [], isServer: Bool = false) -> String {
        guard text.contains("]("), text.contains(" ") else { return text }
        let preparedRoots = prepareRoots(roots)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var result: [String] = []
        result.reserveCapacity(lines.count)
        var fence: Character?
        var fenceCount = 0
        var changed = false

        for rawLine in lines {
            let line = String(rawLine)
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let open = fence {
                let run = trimmed.prefix(while: { $0 == open }).count
                if run >= fenceCount && trimmed.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" }) {
                    fence = nil
                    fenceCount = 0
                }
                result.append(line)
                continue
            }
            if let opened = openingFence(trimmed) {
                fence = opened.mark
                fenceCount = opened.count
                result.append(line)
                continue
            }
            if !line.contains("](") || !line.contains(" ") {
                result.append(line)
                continue
            }
            let rewritten = rewriteSpacedMarkdownFileLinks(inLine: line, preparedRoots: preparedRoots, isServer: isServer)
            if rewritten != line { changed = true }
            result.append(rewritten)
        }
        return changed ? result.joined(separator: "\n") : text
    }

    private static func rewriteSpacedMarkdownFileLinks(inLine line: String, preparedRoots: [NormalizedRoot], isServer: Bool) -> String {
        let codeSpans = scanInlineCodeSpans(in: line)
        var out = ""
        var index = line.startIndex
        var codeCursor = 0
        while index < line.endIndex {
            while codeCursor < codeSpans.count && codeSpans[codeCursor].range.upperBound <= index {
                codeCursor += 1
            }
            if codeCursor < codeSpans.count && codeSpans[codeCursor].range.lowerBound <= index && index < codeSpans[codeCursor].range.upperBound {
                let end = codeSpans[codeCursor].range.upperBound
                out.append(contentsOf: line[index..<end])
                index = end
                continue
            }
            guard line[index] == "[" else {
                out.append(line[index])
                index = line.index(after: index)
                continue
            }
            let isImage = index > line.startIndex && line[line.index(before: index)] == "!"
            let bracketScan = findClosingBracket(in: line, from: line.index(after: index), allowNewline: false)
            guard let closeBracket = bracketScan.match else {
                let next = bracketScan.retryAt ?? bracketScan.nextLine
                out.append(contentsOf: line[index..<next])
                index = next
                continue
            }
            let afterBracket = line.index(after: closeBracket)
            guard afterBracket < line.endIndex, line[afterBracket] == "(" else {
                out.append(contentsOf: line[index..<afterBracket])
                index = afterBracket
                continue
            }
            let parenScan = findClosingLinkParen(in: line, from: line.index(after: afterBracket))
            guard let closeParen = parenScan.match else {
                let next = parenScan.retryAt ?? parenScan.nextLine
                out.append(contentsOf: line[index..<next])
                index = next
                continue
            }
            let rangeEnd = line.index(after: closeParen)
            let rawTarget = String(line[line.index(after: afterBracket)..<closeParen]).trimmingCharacters(in: .whitespaces)
            if !isImage,
               !rawTarget.hasPrefix("<"),
               rawTarget.contains(" "),
               let pathOnly = markdownLinkPath(rawTarget),
               pathOnly.contains(" "),
               normalize(pathOnly, preparedRoots: preparedRoots, isServer: isServer) != nil
            {
                let suffix = String(rawTarget.dropFirst(pathOnly.count))
                let encodedPath = pathOnly
                    .replacingOccurrences(of: " ", with: "%20")
                    .replacingOccurrences(of: "<", with: "%3C")
                    .replacingOccurrences(of: ">", with: "%3E")
                out.append(contentsOf: line[index...afterBracket])
                out.append(encodedPath)
                out.append(suffix)
                out.append(")")
            } else {
                out.append(contentsOf: line[index..<rangeEnd])
            }
            index = rangeEnd
        }
        return out
    }

    private static func normalize(_ raw: String, preparedRoots: [NormalizedRoot], isServer: Bool) -> WorkspaceFileRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxRawPathBytes else { return nil }
        for scalar in trimmed.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || value == 0x7f || scalar == "\\" { return nil }
        }

        var working = trimmed
        if let schemeRange = working.range(of: "://") {
            let scheme = working[..<schemeRange.lowerBound].lowercased()
            guard scheme == "file" else { return nil }
            let afterScheme = working[schemeRange.upperBound...]
            if afterScheme.hasPrefix("/") {
                working = String(afterScheme)
            } else if afterScheme.lowercased().hasPrefix("localhost/") {
                working = String(afterScheme.dropFirst("localhost".count))
            } else {
                return nil
            }
        }

        if let hash = working.firstIndex(of: "#") {
            let beforeHash = String(working[..<hash])
            guard !beforeHash.isEmpty else { return nil }
            working = beforeHash
        }
        if working.contains("?") { return nil }

        working = stripLineColumnSuffix(working)
        guard let decoded = safePercentDecode(working) else { return nil }
        guard !decoded.isEmpty else { return nil }

        if decoded.hasPrefix("/") || decoded.hasPrefix("~/") {
            guard !containsTraversalOrEmptySegment(decoded, isRelative: false) else { return nil }
            guard let stripped = stripRoot(from: decoded, roots: preparedRoots, isServer: isServer) else { return nil }
            return validate(stripped)
        }
        if decoded.hasPrefix("~") { return nil }
        return validate(decoded)
    }

    public static func references(
        in reply: String,
        roots: [String] = [],
        isServer: Bool = false,
        limit: Int? = maxPerMessage
    ) -> [WorkspaceFileRef] {
        guard reply.contains(".") else { return [] }
        let stripped = (reply.contains("```") || reply.contains("~~~")) ? withoutFencedCodeBlocks(reply) : reply
        let preparedRoots = (!roots.isEmpty && (stripped.contains("/") || stripped.contains("~"))) ? prepareRoots(roots) : []
        var candidates: [(position: String.Index, ref: WorkspaceFileRef)] = []
        let codeSpans = stripped.contains("`") ? scanInlineCodeSpans(in: stripped) : []
        var linkRanges: [Range<String.Index>] = []
        if stripped.contains("](") {
            collectMarkdownLinks(in: stripped, skippingCodeSpans: codeSpans, preparedRoots: preparedRoots, isServer: isServer, into: &candidates, occupied: &linkRanges)
        }
        if stripped.contains("]:") {
            collectReferenceDefinitions(in: stripped, skippingCodeSpans: codeSpans, preparedRoots: preparedRoots, isServer: isServer, into: &candidates, occupied: &linkRanges)
            linkRanges.sort { $0.lowerBound < $1.lowerBound }
        }
        var occupied = linkRanges
        var linkCursor = 0
        for span in codeSpans {
            while linkCursor < linkRanges.count && linkRanges[linkCursor].upperBound <= span.range.lowerBound {
                linkCursor += 1
            }
            if linkCursor < linkRanges.count && linkRanges[linkCursor].lowerBound <= span.range.lowerBound && span.range.upperBound <= linkRanges[linkCursor].upperBound {
                continue
            }
            occupied.append(span.range)
            if isLikelyInlineCodePath(span.inner),
               let ref = normalize(span.inner, preparedRoots: preparedRoots, isServer: isServer),
               isNamedLikeAFile(span.inner, ref.kind, ref.fileExtension) {
                candidates.append((span.range.lowerBound, ref))
            }
        }
        collectBareProsePaths(in: stripped, preparedRoots: preparedRoots, isServer: isServer, skipping: occupied, into: &candidates)
        candidates.sort { $0.position < $1.position }
        var seen: Set<String> = []
        var result: [WorkspaceFileRef] = []
        for candidate in candidates {
            guard seen.insert(candidate.ref.path).inserted else { continue }
            result.append(candidate.ref)
            if let limit, result.count >= limit { break }
        }
        return result
    }

    public static func isValidContent(_ data: Data, for kind: WorkspaceFileKind) -> Bool {
        guard !data.isEmpty, data.count <= kind.maxBytes else { return false }
        if kind == .pdf { return data.starts(with: pdfHeader) }
        if kind == .image { return isRasterImage(data) }
        return true
    }

    public static func isRasterImage(_ data: Data) -> Bool {
        let bytes = Array(data.prefix(16))
        if bytes.count >= 8,
           bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
           bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A {
            return true
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return true
        }
        if bytes.count >= 6,
           bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38,
           (bytes[4] == 0x37 || bytes[4] == 0x39), bytes[5] == 0x61 {
            return true
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return true
        }
        if bytes.count >= 12,
           bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased() ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1", "avif"].contains(brand) {
                return true
            }
        }
        return false
    }

    public static func safeAttachmentName(_ name: String, kind: WorkspaceFileKind) -> String {
        let ext: String
        let stripped: String
        if let dot = name.lastIndex(of: "."), dot > name.startIndex {
            let suffix = String(name[name.index(after: dot)...]).lowercased()
            if kind == .other {
                if WorkspaceFileKind.classify(fileExtension: suffix) == .other {
                    ext = suffix
                    stripped = String(name[..<dot])
                } else {
                    ext = kind.fileExtension
                    stripped = name
                }
            } else if WorkspaceFileKind(fileExtension: suffix) == kind {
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
        let rawCandidate = canonicalRoot.hasSuffix("/") ? canonicalRoot + requested.path : canonicalRoot + "/" + requested.path
        guard let canonicalCandidate = realPath(rawCandidate) else { return nil }
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard canonicalCandidate.hasPrefix(rootPrefix) else { return nil }
        let canonicalRelative = String(canonicalCandidate.dropFirst(rootPrefix.count))
        guard let resolved = validate(canonicalRelative),
              resolved.kind == requested.kind,
              resolved.fileExtension == requested.fileExtension
        else { return nil }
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

    private static func prepareRoots(_ roots: [String]) -> [NormalizedRoot] {
        var seen: Set<String> = []
        var prepared: [NormalizedRoot] = []
        for raw in roots {
            var root = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
            guard root.hasPrefix("/"), root.count > 1 else { continue }
            guard !containsTraversalOrEmptySegment(root, isRelative: false) else { continue }
            guard seen.insert(root).inserted else { continue }
            if prepared.contains(where: { root.hasPrefix($0.exact + "/") }) { continue }
            let suffixInfo = homeRelativeSuffix(of: root)
            if let suffixInfo, suffixInfo.suffix.isEmpty { continue }
            prepared.append(NormalizedRoot(exact: root, homeSuffix: suffixInfo?.suffix, isLinuxHome: suffixInfo?.isLinuxHome ?? false))
        }
        return prepared
    }

    private static func homeRelativeSuffix(of absolutePath: String) -> (suffix: String, isLinuxHome: Bool)? {
        let components = absolutePath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2 else { return nil }
        let top = components[0]
        guard top == "Users" || top == "home" else { return nil }
        guard !components[1].isEmpty, !components[1].hasPrefix(".") else { return nil }
        let suffixParts = components.dropFirst(2)
        if suffixParts.isEmpty { return ("", top == "home") }
        return (suffixParts.joined(separator: "/"), top == "home")
    }

    private static func stripRoot(from path: String, roots: [NormalizedRoot], isServer: Bool) -> String? {
        guard !roots.isEmpty else { return nil }
        if path.hasPrefix("~/") {
            let afterTilde = String(path.dropFirst(2))
            let withSuffix = roots.compactMap { $0.homeSuffix }.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
            for suffix in withSuffix {
                let prefix = suffix + "/"
                if afterTilde.hasPrefix(prefix) {
                    return String(afterTilde.dropFirst(prefix.count))
                }
            }
            return nil
        }
        for root in roots {
            let prefix = root.exact + "/"
            if path.hasPrefix(prefix) {
                return String(path.dropFirst(prefix.count))
            }
        }
        if let candidateHome = homeRelativeSuffix(of: path), !candidateHome.suffix.isEmpty {
            let allowCrossHome = isServer && candidateHome.isLinuxHome && !roots.contains(where: \.isLinuxHome)
            if allowCrossHome {
                let withSuffix = roots.compactMap { $0.homeSuffix }.filter { !$0.isEmpty }
                for suffix in withSuffix {
                    let prefix = suffix + "/"
                    if candidateHome.suffix.hasPrefix(prefix) {
                        return String(candidateHome.suffix.dropFirst(prefix.count))
                    }
                }
            }
        }
        return nil
    }

    private static func containsTraversalOrEmptySegment(_ path: String, isRelative: Bool) -> Bool {
        let body: Substring
        if path.hasPrefix("~/") {
            body = path.dropFirst(2)
        } else if path.hasPrefix("/") {
            body = path.dropFirst()
        } else if isRelative && path.hasPrefix("./") {
            body = path.dropFirst(2)
        } else {
            body = path[...]
        }
        guard !body.isEmpty else { return true }
        for segment in body.split(separator: "/", omittingEmptySubsequences: false) {
            if segment.isEmpty || segment == "." || segment == ".." { return true }
        }
        return false
    }

    private static func stripLineColumnSuffix(_ path: String) -> String {
        guard let colon = path.lastIndex(of: ":") else { return path }
        let tail = path[path.index(after: colon)...]
        guard isLineRange(tail) else { return path }
        let beforeLast = path[..<colon]
        if let prevColon = beforeLast.lastIndex(of: ":") {
            let middle = beforeLast[beforeLast.index(after: prevColon)...]
            if !middle.isEmpty && middle.allSatisfy(\.isASCII) && middle.allSatisfy(\.isNumber) {
                let candidate = String(beforeLast[..<prevColon])
                if !candidate.isEmpty { return candidate }
            }
        }
        let candidate = String(beforeLast)
        return candidate.isEmpty ? path : candidate
    }

    private static func isLineRange(_ text: Substring) -> Bool {
        guard !text.isEmpty else { return false }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    private static func safePercentDecode(_ raw: String) -> String? {
        guard raw.contains("%") else { return raw }
        let bytes = Array(raw.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: "%") {
                guard i + 2 < bytes.count,
                      let hi = hexValue(bytes[i + 1]),
                      let lo = hexValue(bytes[i + 2])
                else { return nil }
                let decoded = (hi << 4) | lo
                if decoded < 0x20 || decoded == 0x7f || decoded == UInt8(ascii: "/") || decoded == UInt8(ascii: "\\") {
                    return nil
                }
                out.append(decoded)
                i += 3
            } else {
                out.append(b)
                i += 1
            }
        }
        return String(bytes: out, encoding: .utf8)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    private static func openingFence(_ line: Substring) -> (mark: Character, count: Int)? {
        guard let mark = line.first, mark == "`" || mark == "~" else { return nil }
        let rest = line.drop(while: { $0 == mark })
        let count = line.distance(from: line.startIndex, to: rest.startIndex)
        guard count >= 3, mark == "~" || !rest.contains("`") else { return nil }
        return (mark, count)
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
            if let opened = openingFence(trimmed) {
                fence = opened.mark
                fenceCount = opened.count
                kept.append("")
                continue
            }
            kept.append(String(line))
        }
        return kept.joined(separator: "\n")
    }

    private struct CodeSpan {
        var range: Range<String.Index>
        var inner: String
    }

    private static func collectMarkdownLinks(
        in text: String,
        skippingCodeSpans codeSpans: [CodeSpan],
        preparedRoots: [NormalizedRoot],
        isServer: Bool,
        into results: inout [(position: String.Index, ref: WorkspaceFileRef)],
        occupied: inout [Range<String.Index>]
    ) {
        var index = text.startIndex
        var codeCursor = 0
        while index < text.endIndex {
            while codeCursor < codeSpans.count && codeSpans[codeCursor].range.upperBound <= index {
                codeCursor += 1
            }
            if codeCursor < codeSpans.count && codeSpans[codeCursor].range.lowerBound <= index && index < codeSpans[codeCursor].range.upperBound {
                index = codeSpans[codeCursor].range.upperBound
                continue
            }
            guard text[index] == "[" else {
                index = text.index(after: index)
                continue
            }
            let isImage = index > text.startIndex && text[text.index(before: index)] == "!"
            let bracketScan = findClosingBracket(in: text, from: text.index(after: index), allowNewline: true)
            guard let closeBracket = bracketScan.match else {
                index = bracketScan.retryAt ?? bracketScan.nextLine
                continue
            }
            let afterBracket = text.index(after: closeBracket)
            guard afterBracket < text.endIndex, text[afterBracket] == "(" else {
                index = afterBracket
                continue
            }
            let parenScan = findClosingLinkParen(in: text, from: text.index(after: afterBracket))
            guard let closeParen = parenScan.match else {
                if let retry = parenScan.retryAt {
                    index = retry
                } else if let brokenEnd = brokenMultilineLinkEnd(in: text, from: parenScan.nextLine) {
                    let rangeStart = isImage ? text.index(before: index) : index
                    occupied.append(rangeStart..<brokenEnd)
                    index = brokenEnd
                } else {
                    index = parenScan.nextLine
                }
                continue
            }
            let rangeStart = isImage ? text.index(before: index) : index
            let rangeEnd = text.index(after: closeParen)
            occupied.append(rangeStart..<rangeEnd)
            if !isImage {
                let rawTarget = String(text[text.index(after: afterBracket)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if let target = markdownLinkPath(rawTarget),
                   let ref = normalize(target, preparedRoots: preparedRoots, isServer: isServer) {
                    results.append((index, ref))
                }
            }
            index = rangeEnd
        }
    }

    private static func collectReferenceDefinitions(
        in text: String,
        skippingCodeSpans codeSpans: [CodeSpan],
        preparedRoots: [NormalizedRoot],
        isServer: Bool,
        into results: inout [(position: String.Index, ref: WorkspaceFileRef)],
        occupied: inout [Range<String.Index>]
    ) {
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let nextLine = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
            var index = lineStart
            var indent = 0
            while index < lineEnd && text[index] == " " && indent < 3 {
                index = text.index(after: index)
                indent += 1
            }
            if index < lineEnd, text[index] == "[",
               !codeSpans.contains(where: { $0.range.lowerBound <= index && index < $0.range.upperBound }) {
                let bracketScan = findClosingBracket(in: text, from: text.index(after: index), allowNewline: false)
                if let closeBracket = bracketScan.match, closeBracket < lineEnd {
                    let afterBracket = text.index(after: closeBracket)
                    if afterBracket < lineEnd, text[afterBracket] == ":" {
                        let rawDest = String(text[text.index(after: afterBracket)..<lineEnd]).trimmingCharacters(in: .whitespaces)
                        if isLinkDestination(rawDest) {
                            occupied.append(lineStart..<lineEnd)
                            if let target = markdownLinkPath(rawDest),
                               let ref = normalize(target, preparedRoots: preparedRoots, isServer: isServer) {
                                results.append((lineStart, ref))
                            }
                        }
                    }
                }
            }
            lineStart = nextLine
        }
    }

    private static func isLinkDestination(_ raw: String) -> Bool {
        let alone = stripTrailingMarkdownTitle(raw)
        if alone.hasPrefix("<") { return alone.firstIndex(of: ">") == alone.indices.last }
        return !alone.isEmpty && !alone.contains(where: \.isWhitespace)
    }

    private static func markdownLinkPath(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        var target = raw
        if target.hasPrefix("<"), let end = target.firstIndex(of: ">") {
            target = String(target[target.index(after: target.startIndex)..<end])
        } else {
            target = stripTrailingMarkdownTitle(target)
        }
        if let schemeRange = target.range(of: "://") {
            let scheme = target[..<schemeRange.lowerBound].lowercased()
            guard scheme == "file" else { return nil }
        }
        return target
    }

    private static func stripTrailingMarkdownTitle(_ raw: String) -> String {
        guard let quote = raw.last, quote == "\"" || quote == "'" else { return raw }
        let beforeLast = raw.dropLast()
        guard let open = beforeLast.lastIndex(of: quote), open > raw.startIndex else { return raw }
        let beforeOpen = raw[..<open]
        guard let lastBefore = beforeOpen.last, lastBefore == " " || lastBefore == "\t" else { return raw }
        return String(beforeOpen).trimmingCharacters(in: .whitespaces)
    }

    private static func scanInlineCodeSpans(in text: String) -> [CodeSpan] {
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
        var spans: [CodeSpan] = []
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
            spans.append(CodeSpan(range: open.start..<close.end, inner: inner))
            runIndex = closeRunIndex + 1
        }
        return spans
    }

    private static func isLikelyInlineCodePath(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if text.contains("\n") || text.contains("\r") || text.contains("\t") { return false }
        guard text.contains(" ") else { return true }
        if text.contains("&&") || text.contains("||") || text.contains("|") || text.contains(";")
            || text.contains(">") || text.contains("<") || text.contains("$") || text.contains("=") {
            return false
        }
        if containsCLIFlag(text) { return false }
        if let space = text.firstIndex(of: " ") {
            let firstWord = text[..<space].lowercased()
            if shellCommands.contains(firstWord) { return false }
        }
        return true
    }

    private static func containsCLIFlag(_ text: String) -> Bool {
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == " " {
                let next = text.index(after: idx)
                if next < text.endIndex, text[next] == "-" {
                    let afterDash = text.index(after: next)
                    if afterDash < text.endIndex {
                        let ch = text[afterDash]
                        if ch == "-" || ch.isLetter || ch.isNumber {
                            return true
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return false
    }

    private static func collectBareProsePaths(
        in text: String,
        preparedRoots: [NormalizedRoot],
        isServer: Bool,
        skipping occupied: [Range<String.Index>],
        into results: inout [(position: String.Index, ref: WorkspaceFileRef)]
    ) {
        let merged = mergeRanges(occupied)
        var gapStart = text.startIndex
        for range in merged {
            if gapStart < range.lowerBound {
                scanBareProseGap(in: text, range: gapStart..<range.lowerBound, preparedRoots: preparedRoots, isServer: isServer, into: &results)
            }
            if range.upperBound > gapStart {
                gapStart = range.upperBound
            }
        }
        if gapStart < text.endIndex {
            scanBareProseGap(in: text, range: gapStart..<text.endIndex, preparedRoots: preparedRoots, isServer: isServer, into: &results)
        }
    }

    private static func mergeRanges(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        guard !ranges.isEmpty else { return [] }
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = [sorted[0]]
        for range in sorted.dropFirst() {
            let last = merged[merged.count - 1]
            if range.lowerBound <= last.upperBound {
                if range.upperBound > last.upperBound {
                    merged[merged.count - 1] = last.lowerBound..<range.upperBound
                }
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static func scanBareProseGap(
        in text: String,
        range: Range<String.Index>,
        preparedRoots: [NormalizedRoot],
        isServer: Bool,
        into results: inout [(position: String.Index, ref: WorkspaceFileRef)]
    ) {
        var index = range.lowerBound
        while index < range.upperBound {
            while index < range.upperBound && text[index].isWhitespace {
                index = text.index(after: index)
            }
            guard index < range.upperBound else { break }
            var tokenEnd = index
            while tokenEnd < range.upperBound && !text[tokenEnd].isWhitespace {
                tokenEnd = text.index(after: tokenEnd)
            }
            var tokenStart = index
            var end = tokenEnd
            while tokenStart < end && isLeadingWrapper(text[tokenStart]) {
                tokenStart = text.index(after: tokenStart)
            }
            while text[tokenStart..<end].hasPrefix("~~") {
                tokenStart = text.index(tokenStart, offsetBy: 2)
            }
            while end > tokenStart {
                let prev = text.index(before: end)
                if isTrailingPunctuation(text[prev]) {
                    end = prev
                } else {
                    break
                }
            }
            if tokenStart < end {
                let slice = text[tokenStart..<end]
                if slice.contains("."),
                   let ref = bareProseFileRef(String(slice), preparedRoots: preparedRoots, isServer: isServer) {
                    results.append((tokenStart, ref))
                }
            }
            index = tokenEnd
        }
    }

    private static func bareProseFileRef(_ token: String, preparedRoots: [NormalizedRoot], isServer: Bool) -> WorkspaceFileRef? {
        guard token.contains(".") else { return nil }
        if token.contains("@") { return nil }
        let lowered = token.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") || lowered.hasPrefix("mailto:") || lowered.hasPrefix("www.") {
            return nil
        }
        if lowered.hasPrefix("file://") || token.hasPrefix("/") || token.hasPrefix("~/") {
            return normalize(token, preparedRoots: preparedRoots, isServer: isServer)
        }
        if token.contains("://") { return nil }
        if token.contains("/") {
            let firstSegment = token.hasPrefix("./")
                ? token.dropFirst(2).split(separator: "/", maxSplits: 1).first
                : token.split(separator: "/", maxSplits: 1).first
            if let first = firstSegment, let dot = first.lastIndex(of: ".") {
                let tld = String(first[first.index(after: dot)...]).lowercased()
                if domainTLDs.contains(tld) { return nil }
            }
            guard let ref = normalize(token, preparedRoots: preparedRoots, isServer: isServer),
                  ref.kind != .other
            else { return nil }
            return ref
        }
        guard let ref = normalize(token, preparedRoots: preparedRoots, isServer: isServer),
              bareDocumentExtensions.contains(ref.fileExtension)
        else { return nil }
        return ref
    }

    private static func isLeadingWrapper(_ ch: Character) -> Bool {
        ch == "(" || ch == "[" || ch == "<" || ch == "\"" || ch == "'" || ch == "\u{201C}" || ch == "\u{2018}"
            || ch == "*" || ch == "_"
    }

    private static func isTrailingPunctuation(_ ch: Character) -> Bool {
        ch == "." || ch == "," || ch == ";" || ch == ":" || ch == "!" || ch == "?"
            || ch == ")" || ch == "]" || ch == ">" || ch == "\"" || ch == "'" || ch == "\u{201D}" || ch == "\u{2019}"
            || ch == "*" || ch == "_" || ch == "~"
    }

    private static func findClosingBracket(in text: String, from start: String.Index, allowNewline: Bool) -> (match: String.Index?, retryAt: String.Index?, nextLine: String.Index) {
        var index = start
        var depth = 0
        var sawNewline = false
        var firstInnerBracket: String.Index?
        var sawCloseBracket = false
        while index < text.endIndex {
            let ch = text[index]
            if ch == "\n" {
                let after = text.index(after: index)
                if !allowNewline || sawNewline || (after < text.endIndex && text[after] == "\n") {
                    return (nil, sawCloseBracket ? firstInnerBracket : nil, after)
                }
                sawNewline = true
                index = after
                continue
            }
            if ch == "\\" {
                let next = text.index(after: index)
                index = next < text.endIndex ? text.index(after: next) : next
                continue
            }
            if ch == "`" {
                var tickEnd = index
                var ticks = 0
                while tickEnd < text.endIndex && text[tickEnd] == "`" {
                    tickEnd = text.index(after: tickEnd)
                    ticks += 1
                }
                var scan = tickEnd
                var matchedCode: String.Index?
                while scan < text.endIndex && text[scan] != "\n" {
                    if text[scan] == "`" {
                        var closeEnd = scan
                        var closeTicks = 0
                        while closeEnd < text.endIndex && text[closeEnd] == "`" {
                            closeEnd = text.index(after: closeEnd)
                            closeTicks += 1
                        }
                        if closeTicks == ticks {
                            matchedCode = closeEnd
                            break
                        }
                        scan = closeEnd
                    } else {
                        scan = text.index(after: scan)
                    }
                }
                index = matchedCode ?? tickEnd
                continue
            }
            if ch == "[" {
                if firstInnerBracket == nil { firstInnerBracket = index }
                depth += 1
            } else if ch == "]" {
                sawCloseBracket = true
                if depth == 0 { return (index, nil, text.index(after: index)) }
                depth -= 1
            }
            index = text.index(after: index)
        }
        return (nil, sawCloseBracket ? firstInnerBracket : nil, text.endIndex)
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

    private static func brokenMultilineLinkEnd(in text: String, from nextLine: String.Index) -> String.Index? {
        var scan = nextLine
        while scan < text.endIndex {
            let ch = text[scan]
            if ch == ")" { return text.index(after: scan) }
            if ch.isWhitespace || ch == "(" { return nil }
            scan = text.index(after: scan)
        }
        return nil
    }

    private static func findClosingLinkParen(in text: String, from start: String.Index) -> (match: String.Index?, retryAt: String.Index?, nextLine: String.Index) {
        var index = start
        while index < text.endIndex && (text[index] == " " || text[index] == "\t") {
            index = text.index(after: index)
        }
        if index < text.endIndex && text[index] == "<" {
            let angle = findClosing(">", in: text, from: text.index(after: index))
            guard let closeAngle = angle.match else { return (nil, nil, angle.nextLine) }
            let closeParen = findClosing(")", in: text, from: text.index(after: closeAngle))
            return (closeParen.match, nil, closeParen.nextLine)
        }
        var depth = 0
        var scan = start
        var firstInnerBracket: String.Index?
        var sawCloseParen = false
        while scan < text.endIndex {
            let ch = text[scan]
            if ch == "\n" { return (nil, sawCloseParen ? firstInnerBracket : nil, text.index(after: scan)) }
            if ch == "\\" {
                let next = text.index(after: scan)
                scan = next < text.endIndex ? text.index(after: next) : next
                continue
            }
            if ch == "[" && firstInnerBracket == nil {
                firstInnerBracket = scan
            }
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                sawCloseParen = true
                if depth == 0 { return (scan, nil, text.index(after: scan)) }
                depth -= 1
            }
            scan = text.index(after: scan)
        }
        return (nil, sawCloseParen ? firstInnerBracket : nil, text.endIndex)
    }
}
