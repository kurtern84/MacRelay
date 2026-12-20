import AppKit
import Foundation
import MacRelayCore
import CryptoKit

final class LogManager: @unchecked Sendable {
    private let queue = DispatchQueue(label: "no.varion.MacRelay.logs", qos: .utility)
    func flush() { queue.sync {} }

    func delete(_ id: UUID) throws {
        try queue.sync {
            let folder = root.appendingPathComponent(id.uuidString)
            if fileManager.fileExists(atPath: folder.path) { try fileManager.removeItem(at: folder) }
        }
    }
    private let fileManager = FileManager.default
    private let root: URL
    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("MacRelay/ProfileLogs")) {
        self.root = root
    }
    private static let day: DateFormatter = formatter("yyyy-MM-dd")
    private static let time: DateFormatter = formatter("HH:mm:ss.SSS")
    private static func formatter(_ pattern: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter
    }

    func append(_ message: ChatMessage, serverName: String, conversationName: String,
                failed: @escaping @Sendable () -> Void = {}) {
        queue.async {
            do {
                guard let url = self.logURL(serverName: serverName, conversationName: conversationName,
                                            date: message.timestamp, createDirectories: true) else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                let data = Data((self.format(message) + "\n").utf8)
                if !self.fileManager.fileExists(atPath: url.path) {
                    guard self.fileManager.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
                    else { throw CocoaError(.fileWriteUnknown) }
                    return
                }
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch { failed() }
        }
    }

    func reveal(serverName: String, conversationName: String) {
        flush()
        guard let url = logURL(serverName: serverName, conversationName: conversationName, createDirectories: true) else { return }
        if !fileManager.fileExists(atPath: url.path) { fileManager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealLogsFolder() {
        let directory = root.deletingLastPathComponent()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(directory)
    }

    func recentMessages(serverName: String, conversationName: String, limit: Int = 250) -> [ChatMessage] {
        flush()
        guard limit > 0,
              let directory = logDirectory(serverName: serverName, conversationName: conversationName),
              let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }

        let logFiles = files
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        let candidateLimit = limit * 4
        var messages: [ChatMessage] = []
        var remainingBytes = 512 * 1_024

        for file in logFiles where messages.count < candidateLimit && remainingBytes > 0 {
            let maximumBytes = min(remainingBytes, 128 * 1_024)
            guard let tail = readTail(of: file, maximumBytes: maximumBytes),
                  !tail.data.isEmpty else { continue }
            let contents = String(decoding: tail.data, as: UTF8.self)
            remainingBytes -= tail.data.count

            var lines = contents.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if tail.wasTruncated, !lines.isEmpty { lines.removeFirst() }
            let available = candidateLimit - messages.count
            let parsed = lines.suffix(available).compactMap { parse($0) }
            messages.insert(contentsOf: parsed, at: 0)
        }

        let sortedMessages = messages.enumerated().sorted {
            if $0.element.timestamp == $1.element.timestamp { return $0.offset < $1.offset }
            return $0.element.timestamp < $1.element.timestamp
        }.map(\.element)
        var seen = Set<HistoryMessageKey>()
        let uniqueMessages = sortedMessages.filter { message in
            seen.insert(HistoryMessageKey(message)).inserted
        }
        return Array(uniqueMessages.suffix(limit))
    }

    private func logURL(
        serverName: String,
        conversationName: String,
        date: Date = Date(),
        createDirectories: Bool
    ) -> URL? {
        guard let directory = logDirectory(serverName: serverName, conversationName: conversationName) else { return nil }
        if createDirectories { try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        return directory.appendingPathComponent(Self.day.string(from: date) + ".log")
    }

    private func logDirectory(serverName: String, conversationName: String) -> URL? {
        guard UUID(uuidString: serverName) != nil else { return nil }
        let digest = SHA256.hash(data: Data(conversationName.lowercased().utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(serverName, isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }

    private func readTail(of url: URL, maximumBytes: Int) -> (data: Data, wasTruncated: Bool)? {
        guard maximumBytes > 0,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let fileSize = values.fileSize,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let byteCount = min(fileSize, maximumBytes)
        let offset = max(0, fileSize - byteCount)
        do {
            try handle.seek(toOffset: UInt64(offset))
            return (try handle.read(upToCount: byteCount) ?? Data(), offset > 0)
        } catch {
            return nil
        }
    }

    private func parse(_ line: String) -> ChatMessage? {
        guard line.hasPrefix("["), line.count >= 11,
              let closingBracket = line.firstIndex(of: "]") else { return nil }
        let header = line.dropFirst().prefix(while: { $0 != "]" }).split(separator: "|", omittingEmptySubsequences: false)
        guard header.count == 5, let seconds = Double(header[1]), seconds.isFinite,
              let kind = MessageKind(rawValue: String(header[2])),
              let sender = Data(base64Encoded: String(header[3])),
              let identifier = Data(base64Encoded: String(header[4])) else { return nil }
        let nick = String(decoding: sender, as: UTF8.self)
        let prefix = marker(nick, kind)
        let body = line[line.index(after: closingBracket)...]
        guard body.hasPrefix(prefix) else { return nil }
        return ChatMessage(timestamp: Date(timeIntervalSinceReferenceDate: seconds),
                           sender: nick.isEmpty ? nil : nick, text: String(body.dropFirst(prefix.count)),
                           kind: kind, messageID: identifier.isEmpty ? nil : String(decoding: identifier, as: UTF8.self))
    }

    private func marker(_ nick: String, _ kind: MessageKind) -> String {
        if nick.isEmpty { return " * " }
        return kind == .action ? " * \(nick) " : " <\(nick)> "
    }

    private func format(_ message: ChatMessage) -> String {
        let time = Self.time.string(from: message.timestamp)
        let nick = message.sender ?? ""
        let sender = Data(nick.utf8).base64EncodedString()
        let identifier = Data((message.messageID ?? "").utf8).base64EncodedString()
        let header = "[\(time)|\(message.timestamp.timeIntervalSinceReferenceDate)|\(message.kind.rawValue)|\(sender)|\(identifier)]"
        return header + marker(nick, message.kind) + message.text
    }

    private enum HistoryMessageKey: Hashable {
        case server(String)
        case content(Date, String?, String, MessageKind)
        init(_ message: ChatMessage) {
            if let id = message.messageID, !id.isEmpty { self = .server(id) }
            else { self = .content(message.timestamp, message.sender?.lowercased(), message.text, message.kind) }
        }
    }
}
