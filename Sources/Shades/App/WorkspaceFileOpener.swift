import AppKit
import Darwin
import Foundation
import ShadesCore

final class WorkspaceFileOpener: @unchecked Sendable {
    private static let keptFiles = 32

    private let lock = NSLock()
    private let root: URL
    private var created = false
    private var written: [URL] = []

    init(baseDirectory: URL = FileManager.default.temporaryDirectory) {
        root = baseDirectory.appendingPathComponent("shades-files-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        cleanup()
    }

    func write(_ file: WorkspaceFileData) -> URL? {
        guard let validated = WorkspaceFile.validate(file.ref.path),
              validated.kind == file.ref.kind,
              WorkspaceFile.isValidContent(file.data, for: validated.kind)
        else { return nil }
        let candidate = WorkspaceFile.safeAttachmentName(validated.name, kind: validated.kind)
        let safeName = validated.kind == .other && !FilePreviewFormat.isSafeExternalExtension(validated.fileExtension)
            ? "\(candidate).txt"
            : candidate
        return writeSanitized(file.data, safeName: safeName)
    }

    func writeAttachment(name: String, data: Data, mimeType: String?) -> URL? {
        guard !data.isEmpty, data.count <= AgentAttachment.maxFileBytes else { return nil }
        let candidate = FilePreviewFormat.safeDownloadName(name)
        let ext = URL(fileURLWithPath: candidate).pathExtension.lowercased()
        let safeName = FilePreviewFormat.isSafeExternalExtension(ext) ? candidate : "\(candidate).txt"
        return writeSanitized(data, safeName: safeName)
    }

    private func writeSanitized(_ data: Data, safeName: String) -> URL? {
        let stamped = "\(UUID().uuidString.prefix(8))-\(safeName)"
        let destination = root.appendingPathComponent(stamped, isDirectory: false)
        return lock.withLock {
            guard ensureDirectory() else { return nil }
            guard writeExclusive(data, to: destination) else { return nil }
            written.append(destination)
            while written.count > Self.keptFiles {
                let oldest = written.removeFirst()
                try? FileManager.default.removeItem(at: oldest)
            }
            return destination
        }
    }

    func cleanup() {
        lock.withLock {
            guard created else { return }
            created = false
            written.removeAll()
            try? FileManager.default.removeItem(at: root)
        }
    }

    static let openInViewer: @Sendable (URL, WorkspaceFileKind) async -> Bool = { url, kind in
        let config = NSWorkspace.OpenConfiguration()
        if kind == .pdf, let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            if (try? await NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: config)) != nil {
                return true
            }
        }
        if kind.opensInTextEditorOnly {
            guard let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { return false }
            return (try? await NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: config)) != nil
        }
        return (try? await NSWorkspace.shared.open(url, configuration: config)) != nil
    }

    static let openAttachmentInViewer: @Sendable (URL, String, String?) async -> Bool = { url, name, mimeType in
        let config = NSWorkspace.OpenConfiguration()
        let kind = FilePreviewKind.classify(name: name, mimeType: mimeType)
        if kind == .pdf {
            guard let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { return false }
            return (try? await NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: config)) != nil
        }
        let originalExt = URL(fileURLWithPath: FilePreviewFormat.safeDownloadName(name)).pathExtension.lowercased()
        let diskExt = url.pathExtension.lowercased()
        if !FilePreviewFormat.isSafeExternalExtension(originalExt) || !FilePreviewFormat.isSafeExternalExtension(diskExt) {
            guard let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { return false }
            return (try? await NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: config)) != nil
        }
        return (try? await NSWorkspace.shared.open(url, configuration: config)) != nil
    }

    private func ensureDirectory() -> Bool {
        if created { return true }
        let made = root.path.withCString { mkdir($0, S_IRWXU) == 0 }
        guard made else { return false }
        created = true
        return true
    }

    private func writeExclusive(_ data: Data, to url: URL) -> Bool {
        let fd = url.path.withCString { path in
            open(path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        }
        guard fd >= 0 else { return false }
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return data.isEmpty }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let wrote = Darwin.write(fd, base.advanced(by: offset), remaining)
                if wrote < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if wrote == 0 { return false }
                offset += wrote
                remaining -= wrote
            }
            return true
        }
        let closed = Darwin.close(fd) == 0
        if !ok || !closed {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }
}
