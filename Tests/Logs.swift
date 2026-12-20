import Foundation
import MacRelayCore

@main struct Logs {
    static func main() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["M4_JOB"]!).appendingPathComponent("logs")
        let logs = LogManager(root: root)
        let a = UUID(), b = UUID(), stamp = Date()
        for id in ["a", "a", "b"] {
            logs.append(ChatMessage(timestamp: stamp, sender: "qa", text: "hi ", messageID: id),
                        serverName: a.uuidString, conversationName: "#qa")
        }
        let result = logs.recentMessages(serverName: a.uuidString, conversationName: "#qa")
        precondition(result.map(\.messageID) == ["a","b"] && result.allSatisfy { $0.timestamp == stamp && $0.text == "hi " })
        precondition(logs.recentMessages(serverName: b.uuidString, conversationName: "#qa").isEmpty)
        try logs.delete(a)
        precondition(logs.recentMessages(serverName: a.uuidString, conversationName: "#qa").isEmpty)
        print("profile logs OK")
    }
}
