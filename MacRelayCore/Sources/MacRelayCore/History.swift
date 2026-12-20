import Foundation

// Bound lookup cost across long playback batches. Keep IDs scoped to one conversation.
public struct MessageWindow {
    private struct Content: Hashable {
        let date: Date
        let sender: String?
        let text: String
        let kind: MessageKind
    }
    private var all = Set<Content>()
    private var untagged = Set<Content>()
    private var identifiers = Set<String>()
    private var count = 0
    public init() {}

    public mutating func insert(_ message: ChatMessage, existing: [ChatMessage]) -> Bool {
        if count == 0 || count >= 4000 {
            self = Self()
            for old in existing.suffix(2000) { _ = record(old) }
        }
        return record(message)
    }

    private mutating func record(_ message: ChatMessage) -> Bool {
        let key = Content(date: message.timestamp, sender: message.sender?.lowercased(), text: message.text, kind: message.kind)
        if let id = message.messageID, !id.isEmpty {
            guard !untagged.contains(key), identifiers.insert(id).inserted else { return false }
        } else {
            guard !all.contains(key) else { return false }
            untagged.insert(key)
        }
        all.insert(key)
        count += 1
        return true
    }
}

public final class ProfileHistory: Sendable {
    public typealias Messages = [String: [ChatMessage]]
    private let root: URL
    private let queue = DispatchQueue(label: "no.varion.MacRelay.history", qos: .utility)
    public init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("MacRelay/History")) {
        self.root = root
    }
    private func url(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }

    public func load(_ id: UUID, legacy: Data?) throws -> Messages {
        try queue.sync {
            let file = url(id)
            let exists = FileManager.default.fileExists(atPath: file.path)
            guard exists || legacy != nil else { return [:] }
            let data = try exists ? Data(contentsOf: file) : legacy!
            let result = try JSONDecoder().decode(Messages.self, from: data)
            if !exists { try write(data, id) }
            return result
        }
    }

    private func write(_ data: Data, _ id: UUID) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if os(iOS)
        try data.write(to: url(id), options: [.atomic, .completeFileProtectionUnlessOpen])
        #else
        try data.write(to: url(id), options: .atomic)
        #endif
    }

    public func save(_ messages: Messages, id: UUID, failed: @escaping @Sendable () -> Void) {
        queue.async {
            do { try self.write(JSONEncoder().encode(messages), id) }
            catch { failed() }
        }
    }

    public func flush() { queue.sync {} }
    public func delete(_ id: UUID) throws {
        try queue.sync {
            let file = url(id)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
