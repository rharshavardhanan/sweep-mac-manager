import Foundation
import Security

/// One secret the user typed into Sweep (the VirusTotal key), kept in their login Keychain, never in preferences.
public struct KeychainSecret: Sendable {
    public let service: String
    private let account = "api-key"

    public static let virusTotal = KeychainSecret(service: "io.github.rharshavardhanan.Sweep.virustotal")

    public init(service: String) { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read() -> String? {
        var query = self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves or replaces the secret. An empty value forgets it.
    public func save(_ value: String) throws {
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
