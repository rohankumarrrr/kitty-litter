import Foundation

public struct PrivateFolders: Codable, Sendable, Equatable {
    private enum Saved: Sendable, Equatable {
        case folders([String])
        case unreadable(SavedJSON)
    }

    public static let unreadable = PrivateFolders(saved: .unreadable(.text("unreadable")))

    private let saved: Saved

    public var folders: [String]? {
        guard case .folders(let folders) = saved else { return nil }
        return folders
    }

    private init(saved: Saved) {
        self.saved = saved
    }

    public init?(_ paths: [String]) {
        let full = paths.map { NSString(string: $0).expandingTildeInPath }
        guard full.allSatisfy({ $0.hasPrefix("/") }) else { return nil }
        saved = .folders(full.map(FolderPath.standard))
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let paths = try? value.decode([String].self), let read = Self(paths) {
            self = read
        } else {
            saved = .unreadable(try value.decode(SavedJSON.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch saved {
        case .folders(let folders): try value.encode(folders)
        case .unreadable(let kept): try value.encode(kept)
        }
    }

    static func unreadable(keepingWhatsIn settings: Data?) -> PrivateFolders {
        struct Kept: Decodable { var privateFolders: SavedJSON? }
        guard let settings, let kept = try? JSONDecoder().decode(Kept.self, from: settings) else { return unreadable }
        return PrivateFolders(saved: .unreadable(kept.privateFolders ?? .null))
    }

    public var areAllThere: Bool {
        (folders ?? []).allSatisfy { Self.isFolder($0) && access($0, R_OK | X_OK) == 0 }
    }

    public func holdsBack(_ thread: AgentThread) -> Bool {
        guard let folders else { return true }
        return !folders.isEmpty && hold(thread) != false
    }

    public func holdsBack(_ project: ProjectFolder) -> Bool {
        guard let folders else { return true }
        return !folders.isEmpty && project.isPrivate != false
    }

    public func hold(_ thread: AgentThread) -> Bool? {
        let here = holdHere(thread)
        guard folders != nil, thread.machine == .server else { return here }
        let there = thread.isPrivateOnServer
        if here == true || there == true { return true }
        return there == false && (here == false || thread.folders.isEmpty) ? false : nil
    }

    public func holdHere(_ thread: AgentThread) -> Bool? {
        guard let folders, let first = thread.folders.first else { return nil }
        let mine = folders.flatMap { Self.names($0) + (Self.gitFolder(of: $0).map(Self.names) ?? []) }
        let places = thread.folders.flatMap { folder in ([folder] + Self.upward(from: folder).compactMap(Self.gitFolder)).flatMap(Self.names) }
        if places.contains(where: { place in mine.contains { place == $0 || place.hasPrefix($0 == "/" ? $0 : $0 + "/") } }) { return true }
        return FileManager.default.fileExists(atPath: first) ? false : nil
    }

    // Outside the repo: a Mac's disk usually ignores case, and one folder can have a second path through a symbolic link.
    static func names(_ path: String) -> [String] {
        [path, resolved(path)].map { FolderPath.standard($0).lowercased() }
    }

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path
    }

    static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    static func upward(from folder: String) -> [String] {
        var folders = [FolderPath.standard(folder)]
        while let last = folders.last, last != "/", !last.isEmpty { folders.append(NSString(string: last).deletingLastPathComponent) }
        return folders
    }

    // Outside the repo: in a worktree, a submodule or a checkout kept apart from its history, .git is a file naming the folder git really uses, and a worktree's is worktrees/<name> inside its repository's.
    static func gitFolder(of folder: String) -> String? {
        guard let link = try? String(contentsOfFile: folder + "/.git", encoding: .utf8), link.hasPrefix("gitdir: ") else { return nil }
        let named = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        let path = NSString(string: named.hasPrefix("/") ? named : folder + "/" + named)
        let parent = NSString(string: path.deletingLastPathComponent)
        return parent.lastPathComponent == "worktrees" ? parent.deletingLastPathComponent : path as String
    }
}
