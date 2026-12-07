import Foundation

public enum Machine: String, Codable, Sendable, CaseIterable {
    case mac, server
}

public struct Kitten: Sendable, Equatable, Identifiable {
    public var name: String
    public var role: String
    public var covers: String
    public var folder: String
    public var project: String
    public var planned: Bool
    public var color: UInt32?
    public var seesScreen: Bool
    public var usesInbox: Bool
    public var runsOn: Machine
    public var usesFallback: Bool
    public var takesAttachedFiles: Bool
    public var seesAppWindow: Bool

    public var id: String { folder }

    public var workspace: String { seesScreen ? project : folder }
    public var waitsForClaude: Bool { !seesScreen && !usesFallback }
    public var refusesAttachedFiles: Bool { !seesScreen && !takesAttachedFiles }
    public var refusesAppWindow: Bool { !seesScreen && !seesAppWindow }

    public init(
        name: String,
        role: String,
        covers: String,
        folder: String,
        project: String? = nil,
        planned: Bool = false,
        color: UInt32? = nil,
        seesScreen: Bool = true,
        usesInbox: Bool = false,
        runsOn: Machine = .mac,
        usesFallback: Bool = false,
        takesAttachedFiles: Bool = false,
        seesAppWindow: Bool = false
    ) {
        self.name = name
        self.role = role
        self.covers = covers
        self.folder = folder
        self.project = project ?? folder
        self.planned = planned
        self.color = color
        self.seesScreen = seesScreen
        self.usesInbox = usesInbox
        self.runsOn = runsOn
        self.usesFallback = usesFallback
        self.takesAttachedFiles = takesAttachedFiles
        self.seesAppWindow = seesAppWindow
    }
}

public enum Kittens {
    private struct FileStamp: Equatable {
        let exists: Bool
        let dev: Int32
        let ino: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
        let ctimeSec: Int
        let ctimeNsec: Int

        static let missing = FileStamp(exists: false, dev: 0, ino: 0, size: 0, mtimeSec: 0, mtimeNsec: 0, ctimeSec: 0, ctimeNsec: 0)

        static func of(path: String) -> FileStamp {
            var info = stat()
            guard stat(path, &info) == 0 else { return .missing }
            return FileStamp(
                exists: true,
                dev: info.st_dev,
                ino: info.st_ino,
                size: info.st_size,
                mtimeSec: info.st_mtimespec.tv_sec,
                mtimeNsec: info.st_mtimespec.tv_nsec,
                ctimeSec: info.st_ctimespec.tv_sec,
                ctimeNsec: info.st_ctimespec.tv_nsec
            )
        }
    }

    private struct CachedFolder {
        let rootStamp: FileStamp
        let entries: [(path: String, stamp: FileStamp)]
        let kittens: [Kitten]
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [String: CachedFolder] = [:]

        func entry(for path: String) -> CachedFolder? {
            lock.withLock { folders[path] }
        }

        func store(_ entry: CachedFolder, for path: String) {
            lock.withLock {
                if folders.count >= 16, folders[path] == nil {
                    folders.removeAll(keepingCapacity: true)
                }
                folders[path] = entry
            }
        }

        func remove(for path: String) {
            lock.withLock { _ = folders.removeValue(forKey: path) }
        }
    }

    private static let cache = Cache()

    private struct Flag: Decodable {
        let isOn: Bool?

        init(from decoder: Decoder) throws {
            isOn = try? decoder.singleValueContainer().decode(Bool.self)
        }
    }

    private struct Profile: Decodable {
        let name: String
        let role: String
        let covers: String
        var project: String?
        var planned: Flag?
        var color: String?
        var seesScreen: Flag?
        var inbox: Flag?
        var runsOn: String?
        var usesFallback: Flag?
        var takesAttachedFiles: Flag?
        var seesAppWindow: Flag?
    }

    struct ProfileSummary: Equatable {
        var name: String
        var project: String?
        var seesScreen: Bool
    }

    static func profileSummary(in data: Data) -> ProfileSummary? {
        guard let profile = try? JSONDecoder().decode(Profile.self, from: data) else { return nil }
        return ProfileSummary(
            name: profile.name,
            project: profile.project,
            seesScreen: profile.seesScreen.map { $0.isOn ?? false } ?? true
        )
    }

    static func isValidProfile(_ data: Data) -> Bool {
        profileSummary(in: data) != nil
    }

    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("kittens", isDirectory: true)
    }

    public static func load(from folder: URL = defaultFolder) -> [Kitten] {
        let folderPath = folder.standardizedFileURL.path
        let rootStamp = FileStamp.of(path: folderPath)
        guard rootStamp.exists else {
            cache.remove(for: folderPath)
            return []
        }
        if let cached = cache.entry(for: folderPath),
           cached.rootStamp == rootStamp,
           cached.entries.allSatisfy({ FileStamp.of(path: $0.path) == $0.stamp })
        {
            return cached.kittens
        }
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var entries: [(path: String, stamp: FileStamp)] = []
        entries.reserveCapacity(folders.count)
        var loaded: [Kitten] = []
        for home in folders {
            let file = home.appendingPathComponent("kitten.json")
            let filePath = file.path
            let stamp = FileStamp.of(path: filePath)
            entries.append((filePath, stamp))
            guard stamp.exists,
                  let data = try? Data(contentsOf: file),
                  let profile = try? decoder.decode(Profile.self, from: data)
            else { continue }
            loaded.append(Kitten(
                name: profile.name,
                role: profile.role,
                covers: profile.covers,
                folder: home.standardizedFileURL.path,
                project: profile.project.map {
                    // Outside the repo: Foundation resolves a relative path from the base's parent unless the base ends in a slash, which a linked folder's URL lacks.
                    URL(
                        fileURLWithPath: NSString(string: $0).expandingTildeInPath,
                        relativeTo: URL(fileURLWithPath: home.path, isDirectory: true)
                    ).standardizedFileURL.path
                },
                planned: profile.planned?.isOn ?? false,
                color: profile.color.flatMap { UInt32($0.replacingOccurrences(of: "#", with: ""), radix: 16) },
                seesScreen: profile.seesScreen.map { $0.isOn ?? false } ?? true,
                usesInbox: profile.inbox?.isOn ?? false,
                runsOn: profile.runsOn.flatMap(Machine.init) ?? .mac,
                usesFallback: profile.usesFallback?.isOn ?? false,
                takesAttachedFiles: profile.takesAttachedFiles?.isOn ?? false,
                seesAppWindow: profile.seesAppWindow?.isOn ?? false
            ))
        }
        loaded.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        cache.store(CachedFolder(rootStamp: rootStamp, entries: entries, kittens: loaded), for: folderPath)
        return loaded
    }
}
