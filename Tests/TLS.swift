import Foundation
import MacRelayCore
import Network
@main @MainActor struct TLSCheck {
    static func main() async {
        let c = IRCConnection()
        var result: String?
        c.onStateChange = { state in
            switch state {
            case .ready: result = "ready"
            case .failed, .waiting: result = "rejected"
            default: break
            }
        }
        let args = CommandLine.arguments
        c.connect(host: "127.0.0.1", port: Int(args[1])!, useTLS: true, fingerprint: args[2].isEmpty ? nil : args[2])
        for _ in 0..<60 {
            if result != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        print(result ?? "timeout")
        c.disconnect()
    }
}
