import Foundation
import CryptoKit
import Security

/// The encryption key is stored in the user’s keychain
enum KeyStore {
    static let service = "local.filelock"
    static let account = "master-key"
    private static var cached: SymmetricKey?
    private static let lock = NSLock()

    static func key() throws -> SymmetricKey {
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        if let d = load(), d.count == 32 {
            let k = SymmetricKey(data: d)
            cached = k
            return k
        }
        let k = SymmetricKey(size: .bits256)
        try save(k.withUnsafeBytes { Data($0) })
        cached = k
        return k
    }

    static func exportData() throws -> Data {
        let k = try key()
        return k.withUnsafeBytes { Data($0) }
    }

    static func replace(with data: Data) throws {
        guard data.count == 32 else { throw FLError.io("The backup file is not valid.") }
        lock.lock(); defer { lock.unlock() }
        try save(data)
        cached = SymmetricKey(data: data)
    }

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func load() -> Data? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func save(_ data: Data) throws {
        SecItemDelete(base as CFDictionary)
        var q = base
        q[kSecValueData as String] = data
        q[kSecAttrLabel as String] = "File Lock – encryption key"
        let st = SecItemAdd(q as CFDictionary, nil)
        guard st == errSecSuccess else { throw FLError.io("Saving the encryption key failed (\(st)).") }
    }
}
