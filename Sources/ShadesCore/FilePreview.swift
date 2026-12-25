import Foundation

public enum FilePreviewKind: String, Codable, Sendable, Hashable, CaseIterable {
    case markdown
    case json
    case csv
    case tsv
    case pdf
    case image
    case code
    case text
    case binary

    private static let codeExtensions: Set<String> = [
        "swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "c", "h", "cpp", "cc", "hpp",
        "java", "kt", "m", "mm", "sh", "zsh", "bash", "yaml", "yml", "toml", "xml", "html", "htm",
        "css", "sql", "tex", "bib", "jsonl", "ndjson", "plist", "ini", "cfg", "conf", "diff", "patch",
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp",
    ]

    public static func classify(name: String, mimeType: String? = nil) -> FilePreviewKind {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        switch ext {
        case "md", "markdown": return .markdown
        case "json": return .json
        case "csv": return .csv
        case "tsv": return .tsv
        case "pdf": return .pdf
        case "txt", "log", "rtf", "rst": return .text
        case "svg": return .binary
        default:
            if imageExtensions.contains(ext) { return .image }
            if codeExtensions.contains(ext) { return .code }
        }

        let mime = mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch mime {
        case "application/pdf": return .pdf
        case "text/markdown", "text/x-markdown": return .markdown
        case "application/json", "text/json": return .json
        case "text/csv": return .csv
        case "text/tab-separated-values": return .tsv
        case "image/svg+xml": return .binary
        case "application/xml", "text/xml", "text/html", "text/css", "application/javascript", "text/javascript", "application/x-yaml", "text/yaml":
            return .code
        default:
            if mime.hasSuffix("+json") { return .json }
            if mime.hasPrefix("image/") { return .image }
            if mime.hasPrefix("text/") { return .text }
            return .binary
        }
    }

    public var isTextBased: Bool {
        switch self {
        case .markdown, .json, .csv, .tsv, .code, .text: return true
        case .pdf, .image, .binary: return false
        }
    }

    public var maxPreviewBytes: Int {
        switch self {
        case .pdf: return 25 * 1024 * 1024
        case .image: return AgentAttachment.maxImageBytes
        case .markdown, .json, .csv, .tsv, .code, .text: return 5 * 1024 * 1024
        case .binary: return AgentAttachment.maxFileBytes
        }
    }

    public var defaultLabel: String {
        switch self {
        case .markdown: return "Markdown"
        case .json: return "JSON"
        case .csv: return "CSV"
        case .tsv: return "TSV"
        case .pdf: return "PDF"
        case .image: return "Image"
        case .code: return "Code"
        case .text: return "Text"
        case .binary: return "File"
        }
    }

    public static func displayLabel(for name: String, mimeType: String? = nil) -> String {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        if let workspaceKind = WorkspaceFileKind(fileExtension: ext) {
            return workspaceKind.label
        }
        if !ext.isEmpty {
            return ext.uppercased()
        }
        return classify(name: name, mimeType: mimeType).defaultLabel
    }
}

public struct DelimitedTable: Sendable, Equatable {
    public static let maxRows = 2_000
    public static let maxColumns = 100

    public var headers: [String]
    public var rows: [[String]]
    public var truncated: Bool

    public init(headers: [String], rows: [[String]], truncated: Bool = false) {
        self.headers = headers
        self.rows = rows
        self.truncated = truncated
    }

    public var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    public static func parse(_ text: String, delimiter: Character, maxRows: Int = Self.maxRows, maxColumns: Int = Self.maxColumns) -> DelimitedTable {
        var parsed: [[String]] = []
        var currentRow: [String] = []
        var field = ""
        var inQuotes = false
        var truncated = false
        var stopped = false

        var index = text.startIndex
        if index < text.endIndex, text[index] == "\u{FEFF}" {
            index = text.index(after: index)
        }

        func finishField() {
            if currentRow.count < maxColumns {
                currentRow.append(field)
            } else {
                truncated = true
            }
            field = ""
        }

        func finishRow() -> Bool {
            finishField()
            if parsed.count < maxRows + 1 {
                parsed.append(currentRow)
                currentRow = []
                return true
            }
            truncated = true
            stopped = true
            currentRow = []
            return false
        }

        while index < text.endIndex {
            let ch = text[index]
            if inQuotes {
                if ch == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = text.index(after: next)
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(ch)
                }
                index = text.index(after: index)
                continue
            }

            if ch == "\"" && field.isEmpty {
                inQuotes = true
                index = text.index(after: index)
            } else if ch == delimiter {
                finishField()
                index = text.index(after: index)
            } else if ch == "\r\n" || ch == "\r" || ch == "\n" {
                let next = text.index(after: index)
                if ch == "\r", next < text.endIndex, text[next] == "\n" {
                    index = text.index(after: next)
                } else {
                    index = next
                }
                if !finishRow() { break }
            } else {
                field.append(ch)
                index = text.index(after: index)
            }
        }

        if !stopped && (!field.isEmpty || !currentRow.isEmpty) {
            _ = finishRow()
        }

        while let last = parsed.last, last.count == 1, last[0].isEmpty {
            parsed.removeLast()
        }

        guard let headerRow = parsed.first else {
            return DelimitedTable(headers: [], rows: [], truncated: truncated)
        }
        let bodyRows = Array(parsed.dropFirst())
        let columns = max(headerRow.count, bodyRows.map(\.count).max() ?? 0)
        let paddedHeader = headerRow.count < columns ? headerRow + Array(repeating: "", count: columns - headerRow.count) : headerRow
        let paddedRows = bodyRows.map { row in
            row.count < columns ? row + Array(repeating: "", count: columns - row.count) : row
        }
        return DelimitedTable(headers: paddedHeader, rows: paddedRows, truncated: truncated)
    }
}

public enum FilePreviewFormat {
    public static let maxTextCharacters = 500_000
    public static let maxPrettyJSONCharacters = 200_000

    private static let safeExternalExtensions: Set<String> = [
        "pdf",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp",
        "mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac",
        "txt", "md", "markdown", "csv", "tsv", "json", "log", "rtf",
    ]

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    public static func decodeText(_ data: Data, maxCharacters: Int = maxTextCharacters) -> (text: String, truncated: Bool)? {
        if data.contains(0) { return nil }
        guard let decoded = String(data: data, encoding: .utf8) else { return nil }
        if decoded.count > maxCharacters {
            return (String(decoded.prefix(maxCharacters)), true)
        }
        return (decoded, false)
    }

    public enum JSONReading: Equatable, Sendable {
        case pretty(String)
        case nothingToFormat
        case tooLargeToFormat
        case invalid
    }

    public static func readJSON(_ data: Data, maxCharacters: Int = maxPrettyJSONCharacters) -> JSONReading {
        let trimmed = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        guard let object = try? JSONSerialization.jsonObject(with: trimmed, options: [.fragmentsAllowed]) else { return .invalid }
        guard data.count <= maxCharacters else { return .tooLargeToFormat }
        guard JSONSerialization.isValidJSONObject(object),
              let formatted = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: formatted, encoding: .utf8)
        else { return .nothingToFormat }
        return formatted.count <= maxCharacters ? .pretty(text) : .tooLargeToFormat
    }

    public static func prettyJSON(from data: Data, maxCharacters: Int = maxPrettyJSONCharacters) -> String? {
        guard data.count <= maxCharacters, case .pretty(let text) = readJSON(data, maxCharacters: maxCharacters) else { return nil }
        return text
    }

    public static func safeDownloadName(_ name: String, fallbackExtension: String? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        let rawLast = components.last.map(String.init) ?? ""
        let base = (rawLast.isEmpty || rawLast == "." || rawLast == "..") ? "" : rawLast
        let cleanFallback = fallbackExtension.flatMap { ext -> String? in
            let lower = ext.lowercased()
            guard !lower.isEmpty, lower.count <= 16, lower.unicodeScalars.allSatisfy(isASCIIAlphanumeric) else { return nil }
            return lower
        } ?? ""
        let rawExt: String
        let rawStem: String
        if let dot = base.lastIndex(of: "."), dot > base.startIndex {
            let suffix = String(base[base.index(after: dot)...])
            if !suffix.isEmpty, suffix.count <= 16, suffix.unicodeScalars.allSatisfy(isASCIIAlphanumeric) {
                rawExt = suffix.lowercased()
                rawStem = String(base[..<dot])
            } else {
                rawExt = cleanFallback
                rawStem = base
            }
        } else {
            rawExt = cleanFallback
            rawStem = base
        }

        let filtered = rawStem.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if v >= 0x20 && v < 0x7f && scalar != "\"" && scalar != "\\" && scalar != "/" && scalar != ";" {
                return Character(scalar)
            }
            return "_"
        }
        var stem = String(filtered).trimmingCharacters(in: .whitespaces)
        while stem.hasPrefix(".") { stem.removeFirst() }
        let suffixPart = rawExt.isEmpty ? "" : ".\(rawExt)"
        let maxStem = max(1, 180 - suffixPart.count)
        if stem.count > maxStem { stem = String(stem.prefix(maxStem)) }
        stem = stem.trimmingCharacters(in: .whitespaces)
        if stem.isEmpty { stem = "file" }
        return "\(stem)\(suffixPart)"
    }

    public static func isSafeExternalExtension(_ ext: String) -> Bool {
        safeExternalExtensions.contains(ext.lowercased())
    }

    public static func isUnsafeExternalExtension(_ ext: String) -> Bool {
        !isSafeExternalExtension(ext)
    }

    public static func safeDownloadContentType(for name: String, mimeType: String?, kind: FilePreviewKind) -> String {
        switch kind {
        case .pdf: return "application/pdf"
        case .markdown: return "text/markdown; charset=utf-8"
        case .json: return "application/json; charset=utf-8"
        case .csv: return "text/csv; charset=utf-8"
        case .tsv: return "text/tab-separated-values; charset=utf-8"
        case .code, .text: return "text/plain; charset=utf-8"
        case .image:
            let mime = mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if AgentAttachment.imageTypes.contains(mime) { return mime }
            let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
            switch ext {
            case "png": return "image/png"
            case "jpg", "jpeg": return "image/jpeg"
            case "gif": return "image/gif"
            case "webp": return "image/webp"
            default: return "application/octet-stream"
            }
        case .binary:
            return "application/octet-stream"
        }
    }
}
