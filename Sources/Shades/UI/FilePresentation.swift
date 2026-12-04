import AppKit

enum FilePresentation {
    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg"]
    private static let spreadsheetExtensions: Set<String> = ["csv", "tsv", "xls", "xlsx", "numbers"]
    private static let codeExtensions: Set<String> = [
        "swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "c", "h", "cpp", "cc",
        "java", "kt", "sh", "zsh", "bash", "json", "yaml", "yml", "toml", "xml", "html", "css", "sql",
    ]
    private static let textExtensions: Set<String> = ["pdf", "txt", "md", "markdown", "rtf", "doc", "docx", "pages"]
    private static let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz", "7z", "rar"]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "flac", "ogg"]

    static func symbol(for name: String, mimeType: String? = nil, isVideo: Bool = false) -> String {
        if isVideo { return "film" }
        let mime = mimeType?.lowercased() ?? ""
        if mime.hasPrefix("video/") { return "film" }
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("audio/") { return "waveform" }
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        if videoExtensions.contains(ext) { return "film" }
        if imageExtensions.contains(ext) { return "photo" }
        if spreadsheetExtensions.contains(ext) { return "tablecells" }
        if codeExtensions.contains(ext) { return "chevron.left.forwardslash.chevron.right" }
        if textExtensions.contains(ext) { return "doc.text" }
        if archiveExtensions.contains(ext) { return "doc.zipper" }
        if audioExtensions.contains(ext) { return "waveform" }
        return "doc"
    }

    static func subtitle(for name: String, byteCount: Int?) -> String {
        let ext = URL(fileURLWithPath: name).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let size = byteCount.flatMap { $0 > 0 ? sizeFormatter.string(fromByteCount: Int64($0)) : nil }
        switch (ext.isEmpty ? nil : ext, size) {
        case let (kind?, bytes?): return "\(kind) \u{00B7} \(bytes)"
        case let (kind?, nil): return kind
        case let (nil, bytes?): return bytes
        case (nil, nil): return ""
        }
    }

    static func drawPlayBadge(in bounds: NSRect) {
        let side = Opal.Space.row
        let badge = NSRect(
            x: ((bounds.width - side) / 2).rounded(),
            y: ((bounds.height - side) / 2).rounded(),
            width: side,
            height: side
        )
        let circle = NSBezierPath(capsule: badge)
        Ink.hex(Opal.chrome).withAlphaComponent(0.76).setFill()
        circle.fill()
        circle.lineWidth = Opal.line
        MessagesInk.line.setStroke()
        circle.stroke()
        let iconSide = Icon.tiny.rawValue
        let iconRect = NSRect(
            x: badge.minX + ((side - iconSide) / 2).rounded() + Opal.line,
            y: badge.minY + ((side - iconSide) / 2).rounded(),
            width: iconSide,
            height: iconSide
        )
        Icon.tiny.draw("play.fill", MessagesInk.strong, in: iconRect)
    }
}
