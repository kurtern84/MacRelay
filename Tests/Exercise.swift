import Foundation
import MacRelayCore
@main @MainActor struct Check {
 static func tryCheck(_ ok: Bool, line: Int = #line) {
   if !ok { print("FAILED",line); exit(1) }
 }
 static func wait(_ ms:Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
 static func main() async {
   setbuf(stdout, nil)
   var c=ServerConfiguration()
   c.host="127.0.0.1"; c.port=Int(CommandLine.arguments[1])!; c.useTLS=false
   c.nickname="qaMac"; c.autoJoinChannels="#qa"; c.playNotificationSounds=false; c.loggingEnabled=false
   UserDefaults.standard.set(try! JSONEncoder().encode([c]),forKey:"MacRelay.serverProfiles.v1")
   c.id=UUID(); c.nickname="qaPhone"; UserDefaults.standard.set(try! JSONEncoder().encode([c]),forKey:"MacRelay.iOS.serverProfiles.v1")
   let m=IRCStore(), i=IOSIRCStore()
   m.connect(); i.connect()
   for _ in 0..<50 {if m.connectionState == .connected && i.connectionState == .connected {break}; await wait(100)}
   await wait(350)
   print("ready",m.connectionState,i.connectionState,"znc",m.isConnectedViaZNC,i.isConnectedViaZNC)
   print("joined",m.selectedConversation?.isJoined == true,i.selectedConversation?.isJoined == true)
   m.selectConversation(m.conversations.first { $0.name == "#qa" }!.id)
   i.selectConversation(i.conversations.first { $0.name == "#qa" }!.id)
   m.inputText="mac-to-ios"; m.sendInput(); i.inputText="ios-to-mac"; i.sendInput()
   await wait(400)
   for list in [m.conversations,i.conversations] {
      let users=list.first{$0.name=="#qa"}?.users ?? []
      tryCheck(users.first{$0.nickname == "qaMac"}?.prefix == "@")
      tryCheck(users.first{$0.nickname == "qaPhone"}?.prefix == "+")
      let msgs=list.first{$0.name=="#qa"}?.messages ?? []
      print("channel counts mac/ios/day-pair",["mac-to-ios","ios-to-mac","repeat"].map{t in msgs.filter{$0.text==t}.count})
      tryCheck(["mac-to-ios","ios-to-mac","repeat"].map{t in msgs.filter{$0.text==t}.count} == [1,1,2])
   }
   tryCheck(!FileManager.default.fileExists(atPath: ProfileHistory.root.appendingPathComponent(c.id.uuidString + ".json").path))
   tryCheck(!UserDefaults.standard.data.keys.contains { $0.hasPrefix("MacRelay.iOS.history") })
   print("iOS history despite logging=false",UserDefaults.standard.data.keys.contains{$0.hasPrefix("MacRelay.iOS.history")})
   m.inputText="/quote QAEOF";m.sendInput(); i.inputText="/quote QAEOF";i.sendInput()
   await wait(400)
   tryCheck(m.connectionState != .connected && i.connectionState != .connected)
   print("EOF",m.connectionState,i.connectionState)
   await wait(2700)
   tryCheck(m.connectionState == .connected && i.connectionState == .connected)
   print("reconnect",m.connectionState,i.connectionState)
   NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.willSleepNotification,object:nil)
   i.handleAppBecameActive(false); await wait(200)
   tryCheck(i.connectionState == .disconnected)
   print("background",i.connectionState)
   NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.didWakeNotification,object:nil)
   i.handleAppBecameActive(true); await wait(2850)
   tryCheck(m.connectionState == .connected && i.connectionState == .connected)
   print("wake/foreground",m.connectionState,i.connectionState)
   m.prepareForTermination(); i.handleAppBecameActive(false)
   let saved=UserDefaults.standard.data
   m.disconnect()
   UserDefaults.standard.data=saved
   let m2=IRCStore(), i2=IOSIRCStore()
   await wait(850)
   print("recreated stores",m2.connectionState,i2.connectionState,m2.selectedConversation?.isJoined == true,i2.selectedConversation?.isJoined == true)
   tryCheck(m2.connectionState == .connected && i2.connectionState == .connected)
   m2.inputText="/server ::1"
   m2.sendInput()
   tryCheck(m2.pendingServerHost == "::1" && m2.configuration.host == "127.0.0.1")
   m2.disconnect()
   var fresh = ProfileDraft.fresh(host:"127.0.0.1")
   fresh.profile.port = c.port
   fresh.profile.username = "qa"
   fresh.profile.nickname = "fresh"
   fresh.profile.useTLS = false
   fresh.profile.loggingEnabled = false
   try! i2.apply(fresh)
   try! m2.apply(fresh)
   tryCheck(!m2.conversations.contains { $0.name == "#qa" })
   i2.connect()
   await wait(450)
   tryCheck(i2.connectionState == .connected && !i2.conversations.contains { $0.name == "#qa" })
   i2.disconnect()
   let socket = IRCConnection()
   var delivered = [String]()
   socket.onStateChange = { state in
       if case .ready = state { socket.send("QASTALE") }
   }
   socket.onLine = { line in
       delivered.append(line)
       socket.disconnect()
   }
   socket.connect(host: c.host, port: c.port, useTLS: false)
   await wait(400)
   tryCheck(delivered == ["FIRST"])
   print("cancel during receive OK")
   let bad=IRCConnection()
   bad.onStateChange={ s in if case .failed = s {print("invalid port rejected")} }
   bad.connect(host:"127.0.0.1",port:65536,useTLS:true)
   print("parser spaces",IRCMessage.parse(":qa  PRIVMSG #qa :hello")?.parameters ?? [])
   print("tag",IRCMessage.parse("@tag=hello\\sworld PING :hi")?.tags["tag"] ?? "")
   print("end")
 }
}
