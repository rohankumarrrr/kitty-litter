import Foundation

public struct PrivateFolders: Codable, Sendable, Equatable {
    public let folders: [String]

    public init?(_ paths: [String]) {
        let full = paths.map { NSString(string: $0).expandingTildeInPath }
        guard full.allSatisfy({ $0.hasPrefix("/") }) else { return nil }
        folders = full.map(FolderPath.standard)
    }

    public init(from decoder: Decoder) throws {
        let saved = try decoder.singleValueContainer()
        guard let read = Self(try saved.decode([String].self)) else {
            throw DecodingError.dataCorruptedError(in: saved, debugDescription: "A private folder needs its full path.")
        }
        self = read
    }

    public func encode(to encoder: Encoder) throws {
        var saved = encoder.singleValueContainer()
        try saved.encode(folders)
    }

    public func hold(_ thread: AgentThread) -> Bool? {
        if thread.folders.isEmpty { return nil }
        let mine = folders.flatMap(Self.names)
        return thread.folders.flatMap { Self.names($0) + (Self.checkout(ofWorktree: $0).map(Self.names) ?? []) }.contains { folder in
            mine.contains { folder == $0 || folder.hasPrefix($0 == "/" ? $0 : $0 + "/") }
        }
    }

    // Outside the repo: a Mac's disk usually ignores case, and one folder can have a second path through a symbolic link.
    private static func names(_ path: String) -> [String] {
        [path, URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path].map { FolderPath.standard($0).lowercased() }
    }

    // Outside the repo: a git worktree's .git is a file naming a folder inside the .git of the checkout it came from.
    private static func checkout(ofWorktree folder: String) -> String? {
        var root = FolderPath.standard(folder)
        while root != "/", !FileManager.default.fileExists(atPath: root + "/.git") { root = NSString(string: root).deletingLastPathComponent }
        guard let link = try? String(contentsOfFile: root + "/.git", encoding: .utf8), link.hasPrefix("gitdir: "),
              let end = link.range(of: "/.git/worktrees/")
        else { return nil }
        let checkout = String(link[link.index(link.startIndex, offsetBy: 8)..<end.lowerBound])
        return checkout.hasPrefix("/") ? checkout : root + "/" + checkout
    }
}
