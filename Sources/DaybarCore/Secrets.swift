import Foundation
import Security
import CryptoKit

public protocol SecretStore: AnyObject {
    func get(_ key: String) throws -> String?
    func set(_ key: String, _ value: String) throws
    func remove(_ key: String) throws
}
public final class KeychainVault: SecretStore {
    private let service: String
    public init(service: String = "com.daybar.planner.native") { self.service = service }
    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:key]
    }
    public func get(_ key: String) throws -> String? {
        var q = query(key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else { throw DaybarError("Keychain: \(status)") }
        return value
    }
    public func set(_ key: String, _ value: String) throws {
        let q = query(key), data = Data(value.utf8)
        let updated = SecItemUpdate(q as CFDictionary, [kSecValueData as String:data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw DaybarError("Keychain: \(updated)") }
        var add = q; add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw DaybarError("Keychain: \(status)") }
    }
    public func remove(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DaybarError("Keychain: \(status)") }
    }
}
public func randomToken(bytes: Int = 32) throws -> String {
    var data = Data(count: bytes)
    let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
    guard status == errSecSuccess else { throw DaybarError("Secure random generator failed") }
    return base64URL(data)
}
public func base64URL(_ bytes: Data) -> String { bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
public func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
    let a = Array(lhs.utf8), b = Array(rhs.utf8)
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for (x,y) in zip(a,b) { diff |= x ^ y }
    return diff == 0
}
public func webhookSignature(secret: String, timestamp: String, payload: Data) -> String {
    var input = Data((timestamp + ".").utf8); input.append(payload)
    let mac = HMAC<SHA256>.authenticationCode(for: input, using: SymmetricKey(data: Data(secret.utf8)))
    return "sha256=" + mac.map { String(format: "%02x", $0) }.joined()
}
