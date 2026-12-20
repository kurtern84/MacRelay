import Foundation

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected

    public var label: String {
        switch self {
        case .disconnected: "Frakoblet"
        case .connecting: "Kobler til …"
        case .connected: "Tilkoblet"
        }
    }
}

public enum ConversationKind: String, Codable, Sendable {
    case server
    case channel
    case query
}

public enum MessageKind: String, Codable, Equatable, Sendable {
    case normal
    case action
    case notice
    case event
    case error
}

public struct ChatMessage: Identifiable, Codable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sender: String?
    public let text: String
    public let kind: MessageKind
    public let isOwn: Bool
    public let isMention: Bool
    public let messageID: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sender: String? = nil,
        text: String,
        kind: MessageKind = .normal,
        isOwn: Bool = false,
        isMention: Bool = false,
        messageID: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sender = sender
        self.text = text
        self.kind = kind
        self.isOwn = isOwn
        self.isMention = isMention
        self.messageID = messageID
    }
}

public struct IRCUser: Identifiable, Hashable, Sendable {
    public let nickname: String
    public let prefix: Character?

    public init(nickname: String, prefix: Character? = nil) {
        self.nickname = nickname
        self.prefix = prefix
    }

    public var id: String { nickname.lowercased() }
    public var displayName: String { prefix.map { String($0) + nickname } ?? nickname }
}

public struct Conversation: Identifiable, Sendable {
    public let id: String
    public var name: String
    public let kind: ConversationKind
    public var topic: String?
    public var messages: [ChatMessage]
    public var users: [IRCUser]
    public var unreadCount: Int
    public var mentionCount: Int
    public var isJoined: Bool

    public init(
        id: String,
        name: String,
        kind: ConversationKind,
        topic: String? = nil,
        messages: [ChatMessage] = [],
        users: [IRCUser] = [],
        unreadCount: Int = 0,
        mentionCount: Int = 0,
        isJoined: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.topic = topic
        self.messages = messages
        self.users = users
        self.unreadCount = unreadCount
        self.mentionCount = mentionCount
        self.isJoined = isJoined
    }
}

public struct ServerConfiguration: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name = "Libera Chat"
    public var host = "irc.libera.chat"
    public var port = 6697
    public var useTLS = true
    public var nickname = "MacRelayUser"
    public var alternateNickname = "MacRelayUser_"
    public var username = "macrelay"
    public var realName = "MacRelay for macOS"
    public var autoJoinChannels = "#macrelay"
    // Decode old exceptions as a request for explicit pin confirmation.
    public var allowUntrustedCertificate = false
    public var certificateSHA256 = ""
    public func sameDestination(as other: Self) -> Bool {
        host.lowercased() == other.host.lowercased() && port == other.port && useTLS == other.useTLS
    }
    public var endpoint: String {
        "\(host.lowercased())|\(port)|\(useTLS)|\(certificateSHA256)"
    }
    public static func validPin(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    public var canConnect: Bool {
        !host.isEmpty && !host.contains(where: { $0.isWhitespace || $0 == "|" || $0 == "\0" })
            && (1...65535).contains(port) && !allowUntrustedCertificate
            && (certificateSHA256.isEmpty || (useTLS && Self.validPin(certificateSHA256)))
    }
    public var loggingEnabled = true
    public var notifyOnMention = false
    public var playNotificationSounds = true
    public var autoAwayEnabled = false
    public var startAwayOnConnect = false
    public var autoAwayMinutes = 15
    public var autoAwayMessage = "Ikke ved Mac-en"
    public var partMessage = "Forlater kanalen"
    public var quitMessage = "MacRelay avsluttes"

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, useTLS, nickname, alternateNickname
        case username, realName, autoJoinChannels, allowUntrustedCertificate, certificateSHA256
        case loggingEnabled, notifyOnMention, playNotificationSounds
        case autoAwayEnabled, startAwayOnConnect, autoAwayMinutes, autoAwayMessage
        case partMessage, quitMessage
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        host = try values.decodeIfPresent(String.self, forKey: .host) ?? "irc.libera.chat"
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? host
        port = try values.decodeIfPresent(Int.self, forKey: .port) ?? 6697
        useTLS = try values.decodeIfPresent(Bool.self, forKey: .useTLS) ?? true
        nickname = try values.decodeIfPresent(String.self, forKey: .nickname) ?? "MacRelayUser"
        alternateNickname = try values.decodeIfPresent(String.self, forKey: .alternateNickname) ?? nickname + "_"
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? "macrelay"
        realName = try values.decodeIfPresent(String.self, forKey: .realName) ?? "MacRelay for macOS"
        autoJoinChannels = try values.decodeIfPresent(String.self, forKey: .autoJoinChannels) ?? "#macrelay"
        allowUntrustedCertificate = try values.decodeIfPresent(Bool.self, forKey: .allowUntrustedCertificate) ?? false
        certificateSHA256 = try values.decodeIfPresent(String.self, forKey: .certificateSHA256) ?? ""
        loggingEnabled = try values.decodeIfPresent(Bool.self, forKey: .loggingEnabled) ?? true
        notifyOnMention = try values.decodeIfPresent(Bool.self, forKey: .notifyOnMention) ?? false
        playNotificationSounds = try values.decodeIfPresent(Bool.self, forKey: .playNotificationSounds) ?? true
        autoAwayEnabled = try values.decodeIfPresent(Bool.self, forKey: .autoAwayEnabled) ?? false
        startAwayOnConnect = try values.decodeIfPresent(Bool.self, forKey: .startAwayOnConnect) ?? false
        autoAwayMinutes = try values.decodeIfPresent(Int.self, forKey: .autoAwayMinutes) ?? 15
        autoAwayMessage = try values.decodeIfPresent(String.self, forKey: .autoAwayMessage) ?? "Ikke ved Mac-en"
        partMessage = try values.decodeIfPresent(String.self, forKey: .partMessage) ?? "Forlater kanalen"
        quitMessage = try values.decodeIfPresent(String.self, forKey: .quitMessage) ?? "MacRelay avsluttes"
    }

    public var channels: [String] {
        autoJoinChannels
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
            .map { $0.hasPrefix("#") || $0.hasPrefix("&") ? $0 : "#" + $0 }
    }
}

public struct DCCOffer: Identifiable, Sendable {
    public let id = UUID()
    public let sender: String
    public let filename: String
    public let size: Int64?
    public let address: String
    public let port: UInt16

    public init(sender: String, filename: String, size: Int64?, address: String, port: UInt16) {
        self.sender = sender
        self.filename = filename
        self.size = size
        self.address = address
        self.port = port
    }
}

public struct IRCMessage: Sendable {
    public let tags: [String: String]
    public let prefix: String?
    public let command: String
    public let parameters: [String]

    public init(tags: [String: String], prefix: String?, command: String, parameters: [String]) {
        self.tags = tags
        self.prefix = prefix
        self.command = command
        self.parameters = parameters
    }

    public var nickname: String? {
        guard let prefix else { return nil }
        return String(prefix.split(separator: "!", maxSplits: 1).first ?? Substring(prefix))
    }

    private static let dates = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    public var serverTimestamp: Date? {
        guard let value = tags["time"] else { return nil }
        return (try? Self.dates.parse(value)) ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    private static func unescape(_ value: Substring) -> String {
        var escaped = false
        var result = ""
        for c in value {
            if escaped {
                switch c {
                case ":": result.append(";")
                case "s": result.append(" ")
                case "r": result.append("\r")
                case "n": result.append("\n")
                default: result.append(c)
                }
                escaped = false
            } else if c == "\\" { escaped = true }
            else { result.append(c) }
        }
        return result
    }

    public static func parse(_ rawLine: String) -> IRCMessage? {
        var line = String(rawLine.drop(while: { $0 == " " }))
        var tags: [String: String] = [:]
        var prefix: String?

        if line.hasPrefix("@"), let space = line.firstIndex(of: " ") {
            let tagText = line[line.index(after: line.startIndex)..<space]
            for tag in tagText.split(separator: ";") {
                let pair = tag.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                tags[String(pair[0])] = pair.count > 1 ? unescape(pair[1]) : ""
            }
            line = String(line[line.index(after: space)...].drop(while: { $0 == " " }))
        }
        if line.hasPrefix(":"), let space = line.firstIndex(of: " ") {
            prefix = String(line[line.index(after: line.startIndex)..<space])
            line = String(line[line.index(after: space)...].drop(while: { $0 == " " }))
        }

        let command: String
        if let space = line.firstIndex(of: " ") {
            command = String(line[..<space]).uppercased()
            line = String(line[line.index(after: space)...].drop(while: { $0 == " " }))
        } else {
            command = line.uppercased()
            line = ""
        }

        var parameters: [String] = []
        while !line.isEmpty {
            if line.hasPrefix(":") {
                parameters.append(String(line.dropFirst()))
                break
            }
            if let space = line.firstIndex(of: " ") {
                parameters.append(String(line[..<space]))
                line = String(line[line.index(after: space)...].drop(while: { $0 == " " }))
                while line.first == " " { line.removeFirst() }
            } else {
                parameters.append(line)
                break
            }
        }
        guard !command.isEmpty else { return nil }
        return IRCMessage(tags: tags, prefix: prefix, command: command, parameters: parameters)
    }
}
