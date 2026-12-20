import Foundation
import Security
import CryptoKit

public struct Credentials: Codable, Equatable, Sendable {
    public var irc: String
    public var nick: String
    public init(irc: String = "", nick: String = "") { self.irc = irc; self.nick = nick }
    public var isEmpty: Bool { irc.isEmpty && nick.isEmpty }
}

public enum KeychainStore {
    private static let service = "no.varion.MacRelay.bound.v2"
    public enum Failure: Error { case access(OSStatus), invalid, conflict }

    public static func account(_ profile: ServerConfiguration) -> String {
        let digest = SHA256.hash(data: Data(profile.endpoint.utf8))
        return profile.id.uuidString + "." + Data(digest).base64EncodedString()
    }

    private static func identity(_ service: String, _ account: String, sync: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: sync]
    }

    private static func read(_ query: [String: Any]) throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure.access(status) }
        return data
    }

    public static func load(_ profile: ServerConfiguration) throws -> Credentials? {
        let key = identity(service, account(profile), sync: true)
        guard let data = try read(key) else { return nil }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }

    // Only offer old, UUID-only secrets in the confirmation UI. Never send them directly.
    public static func legacy(_ id: UUID) throws -> Credentials {
        func value(_ name: String) throws -> String {
            let service = "no.varion.MacRelay." + name
            for sync in [true, false] {
                if let data = try read(identity(service, id.uuidString, sync: sync)) {
                    guard let value = String(data: data, encoding: .utf8) else { throw Failure.invalid }
                    return value
                }
            }
            return ""
        }
        return try Credentials(irc: value("IRCPass"), nick: value("NickServ"))
    }

    static func shouldWrite(_ value: Credentials, replacing previous: Credentials?,
                            loadCurrent: () throws -> Credentials?) throws -> Bool {
        guard try loadCurrent() == previous else { throw Failure.conflict }
        return value != previous
    }

    // A single atomic update for both secrets. An empty pair is an explicit tombstone.
    public static func save(_ value: Credentials, for profile: ServerConfiguration, replacing previous: Credentials?) throws {
        guard try shouldWrite(value, replacing: previous, loadCurrent: { try load(profile) }) else { return }
        let query = identity(service, account(profile), sync: true)
        let data = try JSONEncoder().encode(value)
        let status: OSStatus
        if previous == nil {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        } else {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure.access(status) }
    }
}
