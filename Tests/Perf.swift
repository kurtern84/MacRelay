import Foundation
import MacRelayCore
import Network

// Only the performance executable substitutes the socket. The loopback suite uses NWConnection.
@MainActor final class IRCConnection {
    var onLine: ((String) -> Void)?
    var onRejected: (() -> Void)?
    var onStateChange: ((NWConnection.State) -> Void)?
    var onUnexpectedClose: (() -> Void)?
    func connect(host: String, port: Int, useTLS: Bool, fingerprint: String?) { fatalError() }
    func disconnect(reason: String) {}
    @discardableResult func send(_ line: String) -> Bool { IRCWire.valid(line, tls: true) }
}
@main @MainActor struct Perf {
 static func main() {
   let repeatCount = CommandLine.arguments.contains("--profile") ? 100 : 1
   if repeatCount > 1 { Thread.sleep(forTimeInterval: 2.5) }
   for _ in 0..<repeatCount { measure() }
   checkOptOut()
 }
 static func checkOptOut() {
   UserDefaults.standard.data = [:]
   var profile = ServerConfiguration()
   profile.loggingEnabled = false
   UserDefaults.standard.set(try! JSONEncoder().encode([profile]), forKey: "MacRelay.iOS.serverProfiles.v1")
   let i = IOSIRCStore()
   i.connectionState = .connected
   i.openQuery("qa")
   i.inputText = "off"
   i.sendInput()
   profile.loggingEnabled = true
   try! i.apply(ProfileDraft(profile, new: true))
   i.inputText = "on"
   i.sendInput()
   i.handleAppBecameActive(false)
   let history = ProfileHistory()
   let saved = try! history.load(profile.id, legacy: nil)
   precondition(saved.values.flatMap { $0 }.map(\.text) == ["on"])
   var extra = ProfileDraft.fresh(host: "test.invalid")
   extra.profile.nickname = "qa"
   extra.profile.username = "qa"
   try! i.apply(extra)
   try! i.apply(ProfileDraft(profile, new: true), deleting: true)
   let remaining = try! history.load(profile.id, legacy: nil)
   precondition(remaining.isEmpty)
   print("opt-out and explicit history deletion OK")
 }
 static func measure() {
   UserDefaults.standard.data = [:]
   let i=IOSIRCStore()
   i.configuration.notifyOnMention=false
   i.connectionState = .connected
   let t=ContinuousClock()
   for n in 1...4 {
    i.openQuery("qa\(n)")
    let elapsed=t.measure {
       for _ in 0..<250 {i.inputText=String(repeating:"z",count:90);i.sendInput()}
    }
    precondition(i.selectedConversation?.messages.count == 250)
    print("iOS logic, loaded conversations, s/250",n,elapsed)
   }
   let write = t.measure { i.handleAppBecameActive(false) }
   let file = ProfileHistory.root.appendingPathComponent(i.configuration.id.uuidString + ".json")
   let data = try! Data(contentsOf: file)
   let saved = try! JSONDecoder().decode(MacRelayCore.ProfileHistory.Messages.self, from: data)
   precondition(saved.values.reduce(0) { $0 + $1.count } == 1000)
   print("flush",write,"bytes",data.count)
 }
}
