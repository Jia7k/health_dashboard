import Foundation
import Security

protocol KeychainStoring: Sendable {
    func data(service: String, account: String) throws -> Data?
    func set(_ data: Data, service: String, account: String) throws
    func delete(service: String, account: String) throws
}

final class MemoryKeychainStore: KeychainStoring, @unchecked Sendable {
    private struct Coordinate: Hashable {
        let service: String
        let account: String
    }

    private let lock = NSLock()
    private var values: [Coordinate: Data] = [:]

    func data(service: String, account: String) throws -> Data? {
        lock.withLock { values[Coordinate(service: service, account: account)] }
    }

    func set(_ data: Data, service: String, account: String) throws {
        lock.withLock {
            values[Coordinate(service: service, account: account)] = data
        }
    }

    func delete(service: String, account: String) throws {
        lock.withLock {
            _ = values.removeValue(forKey: Coordinate(service: service, account: account))
        }
    }
}

enum KeychainStoreError: Error, Equatable, Sendable {
    case unexpectedResult
    case unexpectedStatus(OSStatus)
}

struct KeychainStore: KeychainStoring {
    func data(service: String, account: String) throws -> Data? {
        var query = itemQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw KeychainStoreError.unexpectedResult
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    func set(_ data: Data, service: String, account: String) throws {
        let query = itemQuery(service: service, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(updateStatus)
        }

        var newItem = query
        newItem.merge(attributes) { _, replacement in replacement }
        let addStatus = SecItemAdd(newItem as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(addStatus)
        }
    }

    func delete(service: String, account: String) throws {
        let status = SecItemDelete(itemQuery(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    private func itemQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

struct MealAnalysisConfiguration: Sendable {
    static let service = "com.local.HabitHealthSync"
    static let account = "meal-proxy-token"

    let endpoint: URL
    private let keychain: any KeychainStoring

    init(endpoint: URL, keychain: any KeychainStoring = KeychainStore()) {
        self.endpoint = endpoint
        self.keychain = keychain
    }

    func token() throws -> String {
        guard
            let data = try keychain.data(service: Self.service, account: Self.account),
            let token = String(data: data, encoding: .utf8),
            !token.isEmpty,
            token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        else {
            throw MealAnalysisError.accessTokenMissing
        }
        return token
    }

    func saveToken(_ token: String) throws {
        guard
            !token.isEmpty,
            token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let data = token.data(using: .utf8)
        else {
            throw MealAnalysisError.accessTokenMissing
        }
        try keychain.set(data, service: Self.service, account: Self.account)
    }

    func deleteToken() throws {
        try keychain.delete(service: Self.service, account: Self.account)
    }
}
