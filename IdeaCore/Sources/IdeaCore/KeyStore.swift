import Foundation
import Security

/// A safe place for the API key.
public protocol KeyStore: Sendable {
    func read() throws -> String?
    /// Saving an empty key removes it.
    func save(_ key: String) throws
    func delete() throws
}

/// Keeps the key in the Keychain of this phone. It isn't synced or restored to another device,
/// and can be read while the phone is locked, so an idea captured with the Action Button can be tidied too.
public struct KeychainKeyStore: KeyStore {
    public struct Failure: LocalizedError, Equatable {
        public let status: OSStatus

        public var errorDescription: String? {
            "The API key couldn't be read from or saved to the Keychain (error \(status)). Restart the phone and try again."
        }
    }

    private let service: String
    private let account: String

    public init(service: String = "IdeaCapture", account: String = "claude-api-key") {
        self.service = service
        self.account = account
    }

    public func read() throws -> String? {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return try delete() }
        let secret = secret(key)
        var status = SecItemUpdate(item as CFDictionary, secret as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(secret) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    /// Which entry in the Keychain is ours.
    var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    /// The key itself, and when it can be read.
    func secret(_ key: String) -> [CFString: Any] {
        [
            kSecValueData: Data(key.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
    }
}
