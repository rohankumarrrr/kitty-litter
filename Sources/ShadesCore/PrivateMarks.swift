import Foundation

public struct PrivateMarks: Sendable, Equatable {
    public static let mostToLookAt = 200_000

    let folderNames: Set<String>
    let repositories: Set<String>
    let places: Set<String>
    let isWhole: Bool

    public init(_ privateFolders: PrivateFolders, lookingAtMost limit: Int = mostToLookAt, home: String = NSHomeDirectory()) {
        var folderNames: Set<String> = []
        var repositories: Set<String> = []
        var places: Set<String> = []
        var isWhole = privateFolders.folders != nil
        var left = limit
        for folder in privateFolders.folders ?? [] {
            places.formUnion(PrivateFolders.names(folder))
            folderNames.formUnion(PrivateFolders.names(folder).map(Self.lastPart))
            let real = PrivateFolders.resolved(folder)
            guard PrivateFolders.isFolder(real) else {
                isWhole = false
                continue
            }
            let around = PrivateFolders.upward(from: real).filter { FileManager.default.fileExists(atPath: $0 + "/.git") }
            let inside = Self.isPartOfTheHomeFolder(real, home: home) ? nil : Self.repositories(inside: real, left: &left)
            isWhole = isWhole && inside != nil
            for config in Set(around.map(Self.config) + (inside ?? [])) {
                guard let text = try? String(contentsOfFile: config, encoding: .utf8), let names = GitRemotes.repositoryNames(inConfig: text) else {
                    isWhole = false
                    continue
                }
                repositories.formUnion(names)
            }
        }
        self.folderNames = folderNames.subtracting(["/", ""])
        self.repositories = repositories
        self.places = places
        self.isWhole = isWhole
    }

    public func isPrivate(_ project: ProjectFolder?, folders: [String], on mac: String?) -> Bool? {
        let shared = project?.repositories.compactMap(GitRemotes.repositoryName) ?? []
        if shared.contains(where: { repositories.contains($0) || folderNames.contains($0) }) { return true }
        if let mac, !hasOneInside(mac) { return false }
        if folders.flatMap(Self.partsBelowHome).contains(where: folderNames.contains) { return true }
        guard isWhole, let project, !project.repositories.isEmpty, project.otherFolders == [] else { return nil }
        return false
    }

    private func hasOneInside(_ folder: String) -> Bool {
        let outer = PrivateFolders.names(folder).map { $0 == "/" ? $0 : $0 + "/" }
        return places.contains { place in outer.contains(where: place.hasPrefix) }
    }

    // Outside the repo: an account's home folder is /home/<name> on Linux, /root for root, and /Users/<name> on a Mac.
    private static func partsBelowHome(_ path: String) -> [String] {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        switch parts.first {
        case "home", "users": return Array(parts.dropFirst(2))
        case "root": return Array(parts.dropFirst())
        default: return parts
        }
    }

    private static func lastPart(_ path: String) -> String { NSString(string: path).lastPathComponent }

    private static func config(ofRepositoryAt folder: String) -> String {
        (PrivateFolders.gitFolder(of: folder) ?? folder + "/.git") + "/config"
    }

    // Outside the repo: macOS asks you before an app looks inside parts of the home folder, such as Desktop, Documents and what's in Library.
    private static func isPartOfTheHomeFolder(_ folder: String, home: String) -> Bool {
        let (folder, home) = (folder.lowercased(), PrivateFolders.resolved(home).lowercased())
        return folder == "/" || home == folder || home.hasPrefix(folder + "/") || (folder + "/").hasPrefix(home + "/library/")
    }

    private static func repositories(inside folder: String, left: inout Int) -> [String]? {
        var configs: [String] = []
        var waiting = [folder]
        while let next = waiting.popLast() {
            guard let found = entries(of: next) else { return nil }
            left -= found.count
            guard left >= 0 else { return nil }
            let names = Set(found.map(\.name))
            if names.contains(".git") { configs.append(config(ofRepositoryAt: next)) }
            if names.isSuperset(of: ["HEAD", "objects", "refs"]) {
                configs.append(next + "/config")
            } else {
                waiting += found.filter { $0.mayBeFolder && $0.name != ".git" }.map { next + "/" + $0.name }
            }
        }
        return configs
    }

    private static func entries(of folder: String) -> [(name: String, mayBeFolder: Bool)]? {
        guard let open = opendir(folder) else { return errno == ENOENT || errno == ENOTDIR ? [] : nil }
        defer { closedir(open) }
        var found: [(name: String, mayBeFolder: Bool)] = []
        while let entry = readdir(open) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { characters in
                characters.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            guard name != ".", name != ".." else { continue }
            found.append((name, Int32(entry.pointee.d_type) == DT_DIR || Int32(entry.pointee.d_type) == DT_UNKNOWN))
        }
        return found
    }
}
