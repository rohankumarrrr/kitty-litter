import Foundation

enum PrivateFolder {
    static let prefix = "shades-mail-"
    private static let endings = [SIGHUP, SIGINT, SIGTERM]

    static func use<Found>(on shelf: URL, _ work: (URL?) throws -> Found) rethrows -> Found {
        removeLeftovers(on: shelf)
        var held = sigset_t()
        var before = sigset_t()
        sigemptyset(&held)
        endings.forEach { sigaddset(&held, $0) }
        pthread_sigmask(SIG_BLOCK, &held, &before)
        defer { pthread_sigmask(SIG_SETMASK, &before, nil) }
        let folder = make(on: shelf)
        defer { if let folder { try? FileManager.default.removeItem(at: folder) } }
        return try work(folder)
    }

    // Outside the repo: mkdtemp makes a new folder that only its owner can open.
    private static func make(on shelf: URL) -> URL? {
        var path = Array(shelf.appendingPathComponent("\(prefix)\(getpid())-XXXXXX").path.utf8CString)
        return mkdtemp(&path).map { URL(fileURLWithPath: String(cString: $0), isDirectory: true) }
    }

    private static func removeLeftovers(on shelf: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? [] where name.hasPrefix(prefix) {
            guard let owner = pid_t(name.dropFirst(prefix.count).prefix { $0 != "-" }), hasEnded(owner) else { continue }
            try? FileManager.default.removeItem(at: shelf.appendingPathComponent(name))
        }
    }

    private static func hasEnded(_ process: pid_t) -> Bool {
        process > 0 && kill(process, 0) != 0 && errno == ESRCH
    }
}
