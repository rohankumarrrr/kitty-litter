import Foundation
import ShadesCore

enum RemoteFilePreview {
    struct Downloaded: Sendable, Equatable {
        var name: String
        var url: URL
        var kind: FilePreviewKind
        var mimeType: String?
        var data: Data
    }

    static let redirectsFollowed = 5
    static let timeout: TimeInterval = 20

    private static let directExtensions: [String: FilePreviewKind] = [
        "pdf": .pdf,
        "md": .markdown,
        "markdown": .markdown,
        "json": .json,
        "txt": .text,
        "csv": .csv,
        "tsv": .tsv,
        "png": .image,
        "jpg": .image,
        "jpeg": .image,
        "webp": .image,
        "gif": .image,
    ]

    static func isPublicHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && WebPicture.isPublic(url)
    }

    static func previewableKind(for url: URL) -> FilePreviewKind? {
        guard isPublicHTTPS(url) else { return nil }
        let ext = URL(fileURLWithPath: url.path).pathExtension.lowercased()
        return directExtensions[ext]
    }

    static func displayName(for url: URL) -> String {
        let last = url.lastPathComponent
        let fallback = URL(fileURLWithPath: url.path).pathExtension.lowercased()
        return FilePreviewFormat.safeDownloadName(last.isEmpty ? "file" : last, fallbackExtension: fallback.isEmpty ? nil : fallback)
    }

    static func fetch(_ url: URL) async -> Downloaded? {
        guard let expectedKind = previewableKind(for: url) else { return nil }
        let limit = expectedKind.maxPreviewBytes
        return await fetch(
            url,
            expectedKind: expectedKind,
            redirectsLeft: redirectsFollowed,
            resolve: { host in await Task.detached { WebPicture.addresses(of: host) }.value },
            get: { await PinnedHTTP.get($0, biggest: limit, accept: "*/*", timeout: timeout) }
        )
    }

    static func fetch(
        _ url: URL,
        expectedKind: FilePreviewKind? = nil,
        redirectsLeft: Int = redirectsFollowed,
        resolve: (String) async -> [[UInt8]]?,
        get: (PictureRequest) async -> PictureResponse?
    ) async -> Downloaded? {
        let kind: FilePreviewKind
        if let expectedKind {
            guard isPublicHTTPS(url) else { return nil }
            kind = expectedKind
        } else {
            guard let detected = previewableKind(for: url) else { return nil }
            kind = detected
        }
        guard let address = await checkedAddress(of: url, resolve: resolve),
              let response = await get(PictureRequest(url: url, address: address))
        else { return nil }
        if [301, 302, 303, 307, 308].contains(response.status) {
            guard redirectsLeft > 0,
                  let location = response.headers["location"],
                  let next = URL(string: location, relativeTo: url)?.absoluteURL,
                  isPublicHTTPS(next)
            else { return nil }
            return await fetch(next, expectedKind: kind, redirectsLeft: redirectsLeft - 1, resolve: resolve, get: get)
        }
        guard (200..<300).contains(response.status),
              !response.body.isEmpty,
              response.body.count <= kind.maxPreviewBytes,
              isSafeBody(response.body, mediaType: response.mediaType, for: kind)
        else { return nil }
        return Downloaded(
            name: displayName(for: url),
            url: url,
            kind: kind,
            mimeType: response.mediaType,
            data: response.body
        )
    }

    static func checkedAddress(of url: URL, resolve: (String) async -> [[UInt8]]?) async -> [UInt8]? {
        guard isPublicHTTPS(url),
              let host = url.host,
              let addresses = await resolve(host),
              let first = addresses.first,
              addresses.allSatisfy(WebPicture.isPublic(address:))
        else { return nil }
        return first
    }

    private static func isSafeBody(_ data: Data, mediaType: String?, for kind: FilePreviewKind) -> Bool {
        let mime = mediaType?.lowercased() ?? ""
        if mime == "image/svg+xml" || mime == "text/html" || mime == "application/xhtml+xml" {
            return false
        }
        switch kind {
        case .pdf:
            return data.starts(with: WorkspaceFile.pdfHeader)
        case .image:
            return mime.hasPrefix("image/") && mime != "image/svg+xml" && WorkspaceFile.isRasterImage(data)
        case .markdown, .json, .csv, .tsv, .text, .code:
            return !data.contains(0)
        case .binary:
            return false
        }
    }
}
