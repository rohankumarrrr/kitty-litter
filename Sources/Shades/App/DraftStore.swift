import CryptoKit
import Darwin
import Foundation
import Security
import ShadesCore
import ShadesT3

struct SavedDraft: Codable, Equatable, Sendable {
    var text: String
    var updatedAt: Date
    var questionID: String?
    var questionPart: Int?
    var reportID: String?

    func matchesContent(_ other: SavedDraft) -> Bool {
        text == other.text && questionID == other.questionID && questionPart == other.questionPart && reportID == other.reportID
    }
}

protocol DraftKeyStoring {
    func loadAll() -> [SymmetricKey]
    func create() -> SymmetricKey?
    var cantRead: Bool { get }
}

final class MemoryDraftKeys: DraftKeyStoring {
    var keys: [SymmetricKey]
    var cantRead = false
    var canCreate = true

    init(keys: [SymmetricKey] = []) {
        self.keys = keys
    }

    func loadAll() -> [SymmetricKey] {
        cantRead ? [] : keys
    }

    func create() -> SymmetricKey? {
        guard canCreate, !cantRead else { return nil }
        let key = SymmetricKey(size: .bits256)
        keys.insert(key, at: 0)
        return key
    }
}

protocol DraftKeychain {
    func items() -> [(account: String, data: Data?)]
    func add(account: String, data: Data, label: String) -> Bool
}

// Outside the repo: without a Team ID, a build can't read Keychain items an earlier build saved, and modifying or deleting one shows a dialog that waits. A locked Keychain takes no new item.
final class KeychainDraftKeys: DraftKeyStoring {
    private static let keyBytes = 32
    private static let label = "Shades: drafts key"

    private let keychain: DraftKeychain
    private(set) var cantRead = false

    init(keychain: DraftKeychain = LoginDraftKeychain()) {
        self.keychain = keychain
    }

    func loadAll() -> [SymmetricKey] {
        let items = keychain.items()
        let readable = items.compactMap { item -> SymmetricKey? in
            guard let data = item.data, data.count == Self.keyBytes else { return nil }
            return SymmetricKey(data: data)
        }
        cantRead = !items.isEmpty && readable.isEmpty
        return readable
    }

    func create() -> SymmetricKey? {
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        let account = "key.\(UUID().uuidString)"
        guard keychain.add(account: account, data: raw, label: Self.label) else { return nil }
        cantRead = false
        return key
    }
}

struct LoginDraftKeychain: DraftKeychain {
    static let service = "dev.shades.drafts"

    func items() -> [(account: String, data: Data?)] {
        KeychainPrompts.off {
            var result: CFTypeRef?
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll,
            ]
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return [] }
            return (result as? [[String: Any]] ?? [])
                .sorted { ($0[kSecAttrModificationDate as String] as? Date ?? .distantPast) > ($1[kSecAttrModificationDate as String] as? Date ?? .distantPast) }
                .compactMap { $0[kSecAttrAccount as String] as? String }
                .map { ($0, read($0)) }
        }
    }

    func add(account: String, data: Data, label: String) -> Bool {
        KeychainPrompts.off {
            var attributes = Self.item(account)
            attributes[kSecValueData as String] = data
            attributes[kSecAttrLabel as String] = label
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
    }

    private func read(_ account: String) -> Data? {
        var query = Self.item(account)
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func item(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

@MainActor
final class DraftStore {
    nonisolated static let maxAge: TimeInterval = 30 * 24 * 60 * 60
    nonisolated static let defaultDebounce: TimeInterval = 0.35
    nonisolated static let maxFileBytes = 4 * 1024 * 1024
    static var fileURL: URL { Settings.directory.appendingPathComponent("drafts.enc") }

    nonisolated private static let header = Data("SHD1".utf8)

    private struct Payload: Codable {
        var drafts: [String: SavedDraft]
    }

    private enum DiskRead {
        case missing
        case unreadable
        case data(Data)
    }

    private let fileURL: URL?
    private let keys: DraftKeyStoring
    private let now: () -> Date
    private let debounce: TimeInterval
    private var cachedKey: SymmetricKey?
    private var entries: [String: SavedDraft] = [:]
    private var hasUnopenedFile = false
    private var removedWhileLocked: Set<String> = []
    private var readBack: [URL] = []
    private var oldestSetAsideEnds: Date?
    private var isDirty = false
    private var timer: Timer?

    static func live(now: @escaping () -> Date = Date.init) -> DraftStore {
        DraftStore(fileURL: fileURL, keys: KeychainDraftKeys(), now: now)
    }

    static func memoryOnly(now: @escaping () -> Date = Date.init) -> DraftStore {
        DraftStore(fileURL: nil, keys: MemoryDraftKeys(), now: now)
    }

    init(
        fileURL: URL?,
        keys: DraftKeyStoring,
        now: @escaping () -> Date = Date.init,
        debounce: TimeInterval = defaultDebounce
    ) {
        self.fileURL = fileURL
        self.keys = keys
        self.now = now
        self.debounce = debounce
        loadFromDisk()
    }

    var count: Int { entries.count }
    var hasPendingWrite: Bool { isDirty || timer != nil }

    static func key(for box: ChannelPane.Box) -> String? {
        switch box {
        case .place(.activity), .place(.threads):
            return nil
        case .place(.channel(.shades)):
            return "place:shades"
        case .place(.channel(.kitten(let id))):
            return id.isEmpty ? nil : "place:kitten:\(id)"
        case .thread(let id):
            return id.isEmpty ? nil : "thread:\(id)"
        }
    }

    func draft(for box: ChannelPane.Box) -> SavedDraft? {
        guard let storageKey = Self.key(for: box), let saved = entries[storageKey] else { return nil }
        guard !isExpired(saved, at: now()) else {
            entries.removeValue(forKey: storageKey)
            isDirty = true
            flush()
            return nil
        }
        return saved
    }

    func set(_ draft: SavedDraft?, for box: ChannelPane.Box, flush immediately: Bool = false) {
        guard let storageKey = Self.key(for: box) else {
            if immediately { flush() }
            return
        }
        if let draft, Self.hasText(draft.text) {
            if let existing = entries[storageKey], existing.matchesContent(draft), !isExpired(existing, at: now()) {
                if immediately { flush() }
                return
            }
            entries[storageKey] = draft
            removedWhileLocked.remove(storageKey)
            isDirty = true
            if immediately || debounce <= 0 {
                flush()
            } else {
                scheduleFlush()
            }
        } else {
            let had = entries.removeValue(forKey: storageKey) != nil
            if had {
                isDirty = true
                flush()
            } else if immediately {
                flush()
            }
        }
    }

    func migrate(started: [String: String]) {
        guard !started.isEmpty else { return }
        var moved = false
        for (topic, thread) in started {
            guard let oldKey = Self.key(for: .thread(topic)),
                  let newKey = Self.key(for: .thread(thread)),
                  oldKey != newKey,
                  let saved = entries.removeValue(forKey: oldKey)
            else { continue }
            if entries[newKey] == nil {
                entries[newKey] = saved
            }
            if hasUnopenedFile {
                removedWhileLocked.insert(oldKey)
                removedWhileLocked.remove(newKey)
            }
            moved = true
        }
        if moved {
            isDirty = true
            flush()
        }
    }

    func flush() {
        timer?.invalidate()
        timer = nil
        if let oldestSetAsideEnds, now() > oldestSetAsideEnds { removeSetAsidePastItsTime() }
        guard isDirty else { return }
        writeToDisk()
    }

    private func scheduleFlush() {
        timer?.invalidate()
        let scheduled = Timer(timeInterval: debounce, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        scheduled.tolerance = debounce * 0.2
        RunLoop.main.add(scheduled, forMode: .common)
        timer = scheduled
    }

    private func loadFromDisk() {
        guard let fileURL else { return }
        removeSetAsidePastItsTime()
        let available = keys.loadAll()
        switch Self.readFile(at: fileURL) {
        case .missing, .unreadable:
            cachedKey = available.first
            hasUnopenedFile = available.isEmpty && oldestSetAsideEnds != nil
        case .data(let raw):
            if let decrypted = Self.decrypt(raw, withAnyOf: available) {
                cachedKey = available.first
                takeIn(decrypted)
                isDirty = entries.count != decrypted.drafts.count
            } else {
                hasUnopenedFile = true
            }
        }
        readBackSetAside(with: available)
        if isDirty { writeToDisk() }
    }

    private func takeIn(_ saved: Payload) {
        let cutoff = now()
        for (key, draft) in saved.drafts
        where entries[key] == nil && !removedWhileLocked.contains(key) && Self.hasText(draft.text) && !isExpired(draft, at: cutoff) {
            entries[key] = draft
        }
    }

    private func readBackSetAside(with available: [SymmetricKey]) {
        guard let fileURL, !available.isEmpty else { return }
        for old in SetAsideDrafts(file: fileURL).newestFirst() where !readBack.contains(old.file) {
            guard case .data(let raw) = Self.readFile(at: old.file), let decrypted = Self.decrypt(raw, withAnyOf: available) else { continue }
            let had = entries.count
            takeIn(decrypted)
            if entries.count == had {
                _ = Self.removeFile(at: old.file)
            } else {
                readBack.append(old.file)
                isDirty = true
            }
        }
    }

    private func removeSetAsidePastItsTime() {
        guard let fileURL else { return }
        let cutoff = now()
        let kept = SetAsideDrafts(file: fileURL).newestFirst().filter { old in
            cutoff.timeIntervalSince(old.savedAt) <= Self.maxAge || !Self.removeFile(at: old.file)
        }
        oldestSetAsideEnds = kept.last?.savedAt.addingTimeInterval(Self.maxAge)
    }

    private func savedEverything() {
        isDirty = false
        for old in readBack { _ = Self.removeFile(at: old) }
        readBack = []
    }

    private func writeToDisk() {
        guard let fileURL else {
            isDirty = false
            return
        }
        if hasUnopenedFile {
            let available = keysOnceUnlocked()
            guard !available.isEmpty else { return }
            if case .data(let raw) = Self.readFile(at: fileURL) {
                if let existing = Self.decrypt(raw, withAnyOf: available) {
                    takeIn(existing)
                    readBackSetAside(with: available)
                } else {
                    readBackSetAside(with: available)
                    guard SetAsideDrafts(file: fileURL).add() else { return }
                    removeSetAsidePastItsTime()
                }
            } else {
                readBackSetAside(with: available)
            }
            cachedKey = available.first
            hasUnopenedFile = false
            removedWhileLocked = []
        }

        if entries.isEmpty {
            if Self.removeFile(at: fileURL) {
                savedEverything()
                return
            }
        }

        guard let key = resolveKeyForWrite() else { return }
        guard let ciphertext = Self.encrypt(Payload(drafts: entries), with: key) else { return }
        do {
            try Self.writeFile(ciphertext, to: fileURL)
            savedEverything()
        } catch {
            return
        }
    }

    static func setAside(_ file: URL) -> URL { SetAsideDrafts(file: file).place(1) }

    private func keysOnceUnlocked() -> [SymmetricKey] {
        let saved = keys.loadAll()
        guard saved.isEmpty, let created = keys.create() else { return saved }
        let now = keys.loadAll()
        return now.isEmpty ? [created] : now
    }

    private func resolveKeyForWrite() -> SymmetricKey? {
        if let cachedKey { return cachedKey }
        if let loaded = keys.loadAll().first {
            cachedKey = loaded
            return loaded
        }
        let created = keys.create()
        cachedKey = created
        return created
    }

    private func isExpired(_ draft: SavedDraft, at cutoff: Date) -> Bool {
        cutoff.timeIntervalSince(draft.updatedAt) > Self.maxAge
    }

    private static func hasText(_ text: String) -> Bool {
        text.contains { !$0.isWhitespace }
    }

    private static func encrypt(_ payload: Payload, with key: SymmetricKey) -> Data? {
        guard let plaintext = try? JSONEncoder().encode(payload),
              let sealed = try? AES.GCM.seal(plaintext, using: key, authenticating: header),
              let combined = sealed.combined
        else { return nil }
        var output = Data(capacity: header.count + combined.count)
        output.append(header)
        output.append(combined)
        return output
    }

    private static func decrypt(_ data: Data, withAnyOf keys: [SymmetricKey]) -> Payload? {
        guard data.count > header.count, data.prefix(header.count) == header else { return nil }
        let body = data.dropFirst(header.count)
        guard let box = try? AES.GCM.SealedBox(combined: body) else { return nil }
        for key in keys {
            if let plaintext = try? AES.GCM.open(box, using: key, authenticating: header),
               let payload = try? JSONDecoder().decode(Payload.self, from: plaintext) {
                return payload
            }
        }
        return nil
    }

    private static func readFile(at file: URL) -> DiskRead {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            return errno == ENOENT ? .missing : .unreadable
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0,
              info.st_size <= maxFileBytes
        else { return .unreadable }
        do {
            return .data(try handle.readToEnd() ?? Data())
        } catch {
            return .unreadable
        }
    }

    private static func writeFile(_ data: Data, to file: URL) throws {
        let parent = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let temp = parent.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        var renamed = false
        defer { if !renamed { unlink(temp.path) } }
        _ = fchmod(fd, 0o600)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temp.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        renamed = true
    }

    private static func removeFile(at file: URL) -> Bool {
        unlink(file.path) == 0 || errno == ENOENT
    }
}
