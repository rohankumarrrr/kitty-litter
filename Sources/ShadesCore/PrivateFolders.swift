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
        guard let first = thread.folders.first else { return nil }
        let mine = folders.flatMap { Self.names($0) + (Self.gitFolder(of: $0).map(Self.names) ?? []) }
        let places = thread.folders.flatMap { folder in ([folder] + Self.upward(from: folder).compactMap(Self.gitFolder)).flatMap(Self.names) }
        if places.contains(where: { place in mine.contains { place == $0 || place.hasPrefix($0 == "/" ? $0 : $0 + "/") } }) { return true }
        return FileManager.default.fileExists(atPath: first) ? false : nil
    }

    // Outside the repo: a Mac's disk usually ignores case, and one folder can have a second path through a symbolic link.
    private static func names(_ path: String) -> [String] {
        [path, URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path].map { FolderPath.standard($0).lowercased() }
    }

    private static func upward(from folder: String) -> [String] {
        var folders = [FolderPath.standard(folder)]
        while let last = folders.last, last != "/", !last.isEmpty { folders.append(NSString(string: last).deletingLastPathComponent) }
        return folders
    }

    // Outside the repo: in a worktree, a submodule or a checkout kept apart from its history, .git is a file naming the folder git really uses, and a worktree's is worktrees/<name> inside its repository's.
    private static func gitFolder(of folder: String) -> String? {
        guard let link = try? String(contentsOfFile: folder + "/.git", encoding: .utf8), link.hasPrefix("gitdir: ") else { return nil }
        let named = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        let path = NSString(string: named.hasPrefix("/") ? named : folder + "/" + named)
        let parent = NSString(string: path.deletingLastPathComponent)
        return parent.lastPathComponent == "worktrees" ? parent.deletingLastPathComponent : path as String
    }
}
