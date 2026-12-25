import AppKit
import AVFoundation
import ImageIO
import PDFKit
import ShadesCore
import UniformTypeIdentifiers

public enum Drop: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case picture
        case video
        case file
        case link
    }

    case file(URL)
    case picture(Data)
    case link(URL)
    case bytes(Data, name: String)

    public static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .URL]

    public static let mostAtOnce = 10

    private static let fallbackMimeTypes: [String: String] = [
        "csv": "text/csv",
        "cts": "text/typescript",
        "json": "application/json",
        "m4v": "video/x-m4v",
        "markdown": "text/markdown",
        "md": "text/markdown",
        "mkv": "video/x-matroska",
        "mov": "video/quicktime",
        "mp4": "video/mp4",
        "mts": "text/typescript",
        "pdf": "application/pdf",
        "swift": "text/x-swift",
        "ts": "text/typescript",
        "tsx": "text/typescript",
        "txt": "text/plain",
        "webm": "video/webm",
        "yaml": "text/yaml",
        "yml": "text/yaml",
        "zip": "application/zip",
    ]

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg"]

    public init?(_ pasteboard: NSPasteboard) {
        guard let first = Self.all(pasteboard).first else { return nil }
        self = first
    }

    public static func all(_ pasteboard: NSPasteboard) -> [Drop] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return files.map(Drop.file) }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) { return [.picture(data)] }
        if let link = pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL, ["http", "https"].contains(link.scheme?.lowercased()) {
            return [.link(link)]
        }
        return []
    }

    public static func snapshot(of drops: [Drop]) -> ScreenSnapshot? {
        let read = drops.compactMap { $0.snapshot() }
        guard !read.isEmpty, read.count == drops.count else { return nil }
        if read.count == 1 { return read[0] }
        let pictures = read.flatMap(\.pictures)
        let files = read.flatMap(\.files)
        let texts = read.compactMap { part in part.pageText.map { "\(part.droppedNames.joined()):\n\($0)" } }
        return ScreenSnapshot(
            pageText: texts.isEmpty ? nil : texts.joined(separator: "\n\n"),
            screenshotJPEG: pictures.first?.data,
            droppedNames: read.flatMap(\.droppedNames),
            pictures: pictures,
            files: files
        )
    }

    public var kind: Kind {
        switch self {
        case .link:
            return .link
        case .picture:
            return .picture
        case .file(let url):
            let type = Self.contentType(for: url)
            if Self.isVideoType(type, extension: url.pathExtension) { return .video }
            if type?.conforms(to: .image) == true { return .picture }
            if url.pathExtension.isEmpty, CGImageSourceCreateWithURL(url as CFURL, nil) != nil { return .picture }
            return .file
        case .bytes(let data, let named):
            let ext = URL(fileURLWithPath: named).pathExtension
            let type = Self.contentType(of: data, extension: ext)
            if Self.isVideoType(type, extension: ext) { return .video }
            if !data.starts(with: Data("%PDF".utf8)), CGImageSourceCreateWithData(data as CFData, nil) != nil {
                return .picture
            }
            return .file
        }
    }

    public var isVideo: Bool { kind == .video }

    public var fileExtension: String {
        switch self {
        case .file(let url): return url.pathExtension.lowercased()
        case .bytes(_, let named): return URL(fileURLWithPath: named).pathExtension.lowercased()
        case .picture: return "jpg"
        case .link: return ""
        }
    }

    public var byteCount: Int? {
        switch self {
        case .bytes(let data, _), .picture(let data):
            return data.count
        case .file(let url):
            return try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        case .link:
            return nil
        }
    }

    public var mimeType: String {
        switch self {
        case .picture:
            return "image/jpeg"
        case .link:
            return "text/uri-list"
        case .file(let url):
            return Self.mimeType(forExtension: url.pathExtension, contentType: Self.contentType(for: url))
        case .bytes(let data, let named):
            if data.starts(with: Data("%PDF".utf8)) { return "application/pdf" }
            let ext = URL(fileURLWithPath: named).pathExtension
            return Self.mimeType(forExtension: ext, contentType: Self.contentType(of: data, extension: ext))
        }
    }

    public var refusalReason: String? {
        switch self {
        case .link:
            return "Only files, photos, and videos can be attached."
        case .picture(let data):
            if data.isEmpty { return "That picture is empty." }
            if data.count > AgentAttachment.maxFileBytes { return "Images can be up to 50 MB." }
            return nil
        case .bytes(let data, _):
            if data.isEmpty { return "That file is empty." }
            if data.count > AgentAttachment.maxFileBytes { return "Files can be up to 50 MB." }
            return nil
        case .file(let url):
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]),
                  FileManager.default.isReadableFile(atPath: url.path)
            else {
                return "Couldn't read that file."
            }
            if values.isDirectory == true { return "Folders can't be attached." }
            if let size = values.fileSize {
                if size == 0 { return "That file is empty." }
                if size > AgentAttachment.maxFileBytes { return "Files can be up to 50 MB." }
            }
            return nil
        }
    }

    public func snapshot() -> ScreenSnapshot? {
        switch self {
        case .link(let url):
            return ScreenSnapshot(url: url, droppedNames: [name])
        case .picture(let data):
            return Self.picture(CGImageSourceCreateWithData(data as CFData, nil), named: name)
        case .file(let url):
            guard refusalReason == nil else { return nil }
            if let pdf = PDFDocument(url: url),
               let data = try? Data(contentsOf: url),
               !data.isEmpty,
               data.count <= AgentAttachment.maxFileBytes {
                let text = pdf.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                let attachment = AgentAttachment(name: name, mimeType: "application/pdf", data: data)
                return ScreenSnapshot(
                    url: url,
                    pageText: text?.isEmpty == false ? text : nil,
                    droppedNames: [name],
                    files: [attachment]
                )
            }
            if !isVideo, var snapshot = Self.picture(CGImageSourceCreateWithURL(url as CFURL, nil), named: name) {
                snapshot.url = url
                return snapshot
            }
            guard let data = try? Data(contentsOf: url),
                  !data.isEmpty,
                  data.count <= AgentAttachment.maxFileBytes
            else { return nil }
            let attachment = AgentAttachment(name: name, mimeType: mimeType, data: data)
            return ScreenSnapshot(url: url, droppedNames: [name], files: [attachment])
        case .bytes(let data, _):
            guard !data.isEmpty, data.count <= AgentAttachment.maxFileBytes else { return nil }
            if data.starts(with: Data("%PDF".utf8)), let pdf = PDFDocument(data: data) {
                let text = pdf.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                let attachment = AgentAttachment(name: name, mimeType: "application/pdf", data: data)
                return ScreenSnapshot(
                    pageText: text?.isEmpty == false ? text : nil,
                    droppedNames: [name],
                    files: [attachment]
                )
            }
            if !isVideo, let snapshot = Self.picture(CGImageSourceCreateWithData(data as CFData, nil), named: name) {
                return snapshot
            }
            let attachment = AgentAttachment(name: name, mimeType: mimeType, data: data)
            return ScreenSnapshot(droppedNames: [name], files: [attachment])
        }
    }

    private static func picture(_ source: CGImageSource?, named name: String) -> ScreenSnapshot? {
        guard let jpeg = jpeg(source), jpeg.count <= AgentAttachment.maxImageBytes else { return nil }
        return ScreenSnapshot(screenshotJPEG: jpeg, droppedNames: [name], pictures: [AgentAttachment(name: name, mimeType: "image/jpeg", data: jpeg)])
    }

    public var isFile: Bool {
        if case .link = self { return false }
        return true
    }

    public var name: String {
        let name: String
        switch self {
        case .file(let url): name = url.lastPathComponent
        case .picture: name = "a picture"
        case .link(let url): name = url.host ?? url.absoluteString
        case .bytes(_, let named): name = named
        }
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "a file" : String(line.prefix(120))
    }

    public static func thumbnail(of data: Data, side: CGFloat) -> Data? {
        jpeg(CGImageSourceCreateWithData(data as CFData, nil), side: side)
    }

    public func thumbnail(side: CGFloat = 240) -> Data? {
        switch self {
        case .file(let url):
            if isVideo { return Self.videoThumbnail(of: url, side: side) }
            return Self.jpeg(CGImageSourceCreateWithURL(url as CFURL, nil), side: side)
        case .picture(let data), .bytes(let data, _):
            if isVideo { return nil }
            return Self.jpeg(CGImageSourceCreateWithData(data as CFData, nil), side: side)
        case .link:
            return nil
        }
    }

    private static func videoThumbnail(of url: URL, side: CGFloat) -> Data? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let times = [CMTime(seconds: 0.1, preferredTimescale: 600), .zero]
        for time in times {
            if let image = try? generator.copyCGImage(at: time, actualTime: nil),
               let jpeg = ScreenshotImage.jpeg(image) {
                return jpeg
            }
        }
        return nil
    }

    private static func contentType(for url: URL) -> UTType? {
        if sharesItsNameWithVideo(url.pathExtension) {
            let file = try? FileHandle(forReadingFrom: url)
            defer { try? file?.close() }
            let start = try? file?.read(upToCount: transportStreamStart)
            if !isTransportStream(start ?? Data()) { return nil }
        }
        if let value = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return value
        }
        return UTType(filenameExtension: url.pathExtension)
    }

    private static func contentType(of data: Data, extension ext: String) -> UTType? {
        sharesItsNameWithVideo(ext) && !isTransportStream(data.prefix(transportStreamStart)) ? nil : UTType(filenameExtension: ext)
    }

    private static func sharesItsNameWithVideo(_ ext: String) -> Bool {
        ["ts", "mts"].contains(ext.lowercased())
    }

    private static let transportStreamStart = 400

    // Outside the repo: a transport stream is packets of 188 bytes that each start with 0x47, and a camera's has 4 bytes before each one.
    private static func isTransportStream(_ start: Data) -> Bool {
        let bytes = [UInt8](start)
        return [(first: 0, length: 188), (first: 4, length: 192)].contains { packet in
            let starts = [0, 1, 2].map { packet.first + $0 * packet.length }
            return starts[2] < bytes.count && starts.allSatisfy { bytes[$0] == 0x47 }
        }
    }

    private static func isVideoType(_ type: UTType?, extension ext: String) -> Bool {
        if let type, type.conforms(to: .movie) || type.conforms(to: .video) { return true }
        return videoExtensions.contains(ext.lowercased())
    }

    private static func mimeType(forExtension ext: String, contentType: UTType?) -> String {
        let lower = ext.lowercased()
        let isTransportStream = contentType != nil && sharesItsNameWithVideo(lower)
        let raw = contentType?.preferredMIMEType
            ?? (isTransportStream ? "video/mp2t" : fallbackMimeTypes[lower])
            ?? "application/octet-stream"
        return String(raw.lowercased().prefix(AgentAttachment.maxMimeTypeLength))
    }

    private static func jpeg(_ source: CGImageSource?, side: CGFloat = ScreenshotImage.longSide) -> Data? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return ScreenshotImage.jpeg(image)
    }
}
