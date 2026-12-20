import Foundation
import MacRelayCore
final class UserDefaults {
    static let standard = UserDefaults()
    var data = [String:Any]()
    func object(forKey k:String)->Any? { data[k] }
    func set(_ v:Any,forKey k:String) { data[k]=v }
    func data(forKey k:String)->Data? { data[k] as? Data }
    func string(forKey k:String)->String? { data[k] as? String }
    func bool(forKey k:String)->Bool { data[k] as? Bool ?? false }
    func stringArray(forKey k:String)->[String]? { data[k] as? [String] }
    func removeObject(forKey k:String) { data[k]=nil }
}
enum KeychainStore {
    static func load(_ p: ServerConfiguration) throws -> Credentials? { Credentials() }
    static func legacy(_ id: UUID) throws -> Credentials { Credentials() }
}
enum ICloudProfileStore {
    static func snapshot(local: [ServerConfiguration]) -> ProfileSnapshot { ProfileSnapshot(local) }
    static func synchronize() {}
    static func update(_ profile: ServerConfiguration, original: ServerConfiguration?, local: [ServerConfiguration],
                       removing: Bool, beforeSaving: () throws -> Void) throws -> [ServerConfiguration] {
        let others = local.filter { $0.id != profile.id }
        return removing ? others : others + [profile]
    }
}
final class ProfileHistory {
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["M4_JOB"]!).appendingPathComponent("history")
    let impl = MacRelayCore.ProfileHistory(root: root)
    func load(_ id: UUID, legacy: Data?) throws -> MacRelayCore.ProfileHistory.Messages { try impl.load(id, legacy: legacy) }
    func save(_ data: MacRelayCore.ProfileHistory.Messages, id: UUID, failed: @escaping @Sendable () -> Void) {
        impl.save(data, id: id, failed: failed)
    }
    func delete(_ id: UUID) throws { try impl.delete(id) }
    func flush() { impl.flush() }
}
class NSUbiquitousKeyValueStore: NSObject {
    static let `default` = NSUbiquitousKeyValueStore()
    static let didChangeExternallyNotification = Notification.Name("qaCloud")
}
class NSWorkspace {
    static let shared = NSWorkspace()
    static let willSleepNotification = Notification.Name("qaSleep")
    static let didWakeNotification = Notification.Name("qaWake")
    let notificationCenter = NotificationCenter()
}
class LogManager {
    func flush() {}
    func delete(_ id: UUID) throws {}
    func reveal(serverName:String,conversationName:String) {}
    func revealLogsFolder() {}
    func append(_ m:ChatMessage,serverName:String,conversationName:String,failed: @escaping @Sendable () -> Void) {}
    func recentMessages(serverName:String,conversationName:String)->[ChatMessage] { [] }
}
