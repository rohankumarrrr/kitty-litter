import Foundation
import Security
import ShadesT3

protocol PhoneHubTokenStoring: Sendable {
    func load() -> String?
    func save(_ token: String) -> Bool
    func delete()
    var cantRead: Bool { get }
}

final class MemoryPhoneHubTokens: PhoneHubTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var unreadable: Bool

    init(token: String? = nil, unreadable: Bool = false) {
        self.token = token
        self.unreadable = unreadable
    }

    var cantRead: Bool {
        lock.withLock { token == nil && unreadable }
    }

    func load() -> String? {
        lock.withLock { token }
    }

    func save(_ token: String) -> Bool {
        lock.withLock {
            self.token = token
            self.unreadable = false
            return true
        }
    }

    func delete() {
        lock.withLock {
            token = nil
        }
    }
}

// Outside the repo: without a Team ID, a build can't read Keychain items an earlier build saved, and changing or deleting one shows a dialog that waits.
final class KeychainPhoneHubTokens: PhoneHubTokenStoring, @unchecked Sendable {
    static let defaultService = "dev.shades.phone-hub"

    private let keychain: PhoneKeychain
    private let lock = NSLock()
    private var unreadable = false

    init(service: String = KeychainPhoneHubTokens.defaultService) {
        keychain = LoginPhoneHubKeychain(service: service)
    }

    init(keychain: PhoneKeychain) {
        self.keychain = keychain
    }

    var cantRead: Bool {
        lock.withLock { unreadable }
    }

    func load() -> String? {
        let items = keychain.items()
        let readable = items.first { $0.data != nil }
        lock.withLock {
            unreadable = !items.isEmpty && readable == nil
        }
        guard let data = readable?.data else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func save(_ token: String) -> Bool {
        let existing = keychain.items().filter { $0.data != nil }.map(\.account)
        let account = "token.\(UUID().uuidString)"
        guard keychain.add(account: account, data: Data(token.utf8), label: "Shades: phone hub bridge token") else {
            return false
        }
        for old in existing {
            keychain.delete(account: old)
        }
        lock.withLock { unreadable = false }
        return true
    }

    func delete() {
        let existing = keychain.items().filter { $0.data != nil }.map(\.account)
        for account in existing {
            keychain.delete(account: account)
        }
    }
}

struct LoginPhoneHubKeychain: PhoneKeychain {
    let service: String

    func items() -> [(account: String, data: Data?)] {
        KeychainPrompts.off {
            var result: CFTypeRef?
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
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
            var attributes = item(account)
            attributes[kSecValueData as String] = data
            attributes[kSecAttrLabel as String] = label
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
    }

    func delete(account: String) {
        _ = KeychainPrompts.off { SecItemDelete(item(account) as CFDictionary) }
    }

    private func read(_ account: String) -> Data? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func item(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
