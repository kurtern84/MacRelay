import Foundation
import XCTest
@testable import MacRelayCore

final class SafetyTests: XCTestCase {
    func testWireLimitsAndAuthentication() {
        for line in ["", "PING\rQUIT", "PING\nQUIT", "PASS \0", "PING " + String(repeating: "ø", count: 253)] {
            XCTAssertFalse(IRCWire.valid(line, tls: true))
        }
        for line in ["PASS sample", " @a=x  :p  pass sample", "AUTHENTICATE x", "PRIVMSG NickServ@local :identify sample", "NS IDENTIFY x"] {
            XCTAssertFalse(IRCWire.valid(line, tls: false))
            XCTAssertTrue(IRCWire.valid(line, tls: true))
        }
        XCTAssertTrue(IRCWire.valid("PING :" + String(repeating: "ø", count: 252), tls: false))
    }

    func testFragmentationAndOversize() {
        var b = IRCBuffer(), lines = [String]()
        for byte in "PING :ø\r\nPONG :abc\n".utf8 {
            XCTAssertTrue(b.consume(Data([byte])) { lines.append($0) })
        }
        XCTAssertEqual(lines, ["PING :ø", "PONG :abc"])
        XCTAssertFalse(b.consume(Data(repeating: 65, count: 8705)) { _ in XCTFail() })
        b = IRCBuffer()
        XCTAssertFalse(b.consume(Data("PING\rQUIT\n".utf8)) { _ in XCTFail() })
    }

    func testTagsAndExtraSpaces() throws {
        let parsed = try XCTUnwrap(IRCMessage.parse(#"@a=hi\syou\:ok;b=1  :x  PRIVMSG   #a  :two  spaces"#))
        XCTAssertEqual(parsed.tags["a"], "hi you;ok")
        XCTAssertEqual(parsed.parameters, ["#a", "two  spaces"])
    }

    func testCombinedModes() {
        var modes = ChannelModes()
        var users = [IRCUser(nickname: "A"), IRCUser(nickname: "B")]
        modes.apply("+bov", arguments: ["mask","a","B"], to: &users)
        XCTAssertEqual(users.map(\.prefix), ["@", "+"])
        modes.configure(["PREFIX=(ov)@+", "CHANMODES=b,kL,l,im"])
        modes.apply("-l+Lo-v", arguments: ["value","b","a"], to: &users)
        XCTAssertEqual(users.map(\.prefix), ["@", "@"])
    }

    func testHistoryIdentity() {
        func msg(_ time: Double, _ id: String?) -> ChatMessage {
            ChatMessage(timestamp: Date(timeIntervalSince1970: time), sender: "qa", text: "hi", messageID: id)
        }
        func duplicates(_ a: ChatMessage, _ b: ChatMessage) -> Bool {
            var window = MessageWindow()
            return !window.insert(b, existing: [a])
        }
        XCTAssertFalse(duplicates(msg(100, "a"), msg(100, "b")))
        XCTAssertTrue(duplicates(msg(100, "a"), msg(200, "a")))
        XCTAssertFalse(duplicates(msg(100, nil), msg(86500, nil)))
        XCTAssertFalse(duplicates(msg(100, nil), msg(100.01, nil)))
        XCTAssertTrue(duplicates(msg(100, nil), msg(100, nil)))
    }

    func testLargePlaybackAndReload() {
        var window = MessageWindow()
        let date = Date()
        let old = ChatMessage(timestamp: date, sender: "qa", text: "x", messageID: "old")
        XCTAssertFalse(window.insert(old, existing: [old]))
        for i in 0..<3000 {
            let message = ChatMessage(timestamp: date, sender: "qa", text: "x", messageID: String(i))
            XCTAssertTrue(window.insert(message, existing: []))
            XCTAssertFalse(window.insert(message, existing: []))
        }
        XCTAssertFalse(window.insert(ChatMessage(timestamp: date, sender: "qa", text: "x"), existing: []))
    }

    func testMergeRefusesChangedServerAndClockRegression() {
        let p = ServerConfiguration()
        let now = Date()
        var state = ProfileSnapshot([p], date: now)
        var changed = p
        changed.host = "other.invalid"
        state.merge(ProfileSnapshot([changed], date: now.addingTimeInterval(60)))
        state.change(changed, removing: false, date: now.addingTimeInterval(-1))
        XCTAssertEqual(state.profiles, [p])
    }

    func testHistoryMigrationIsolationAndDeletion() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["M4_JOB"] ?? NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
        let h = ProfileHistory(root: root)
        let a = UUID(), b = UUID()
        let messages = ["#a": [ChatMessage(text: "synthetic")]]
        let data = try JSONEncoder().encode(messages)
        XCTAssertThrowsError(try h.load(a, legacy: Data()))
        XCTAssertEqual(try h.load(a, legacy: data)["#a"]?.first?.text, "synthetic")
        XCTAssertTrue(try h.load(b, legacy: nil).isEmpty)
        h.save(messages, id: b) { XCTFail() }
        try h.delete(a)
        XCTAssertTrue(try h.load(a, legacy: nil).isEmpty)
        XCTAssertEqual(try h.load(b, legacy: nil)["#a"]?.count, 1)
    }

    func testAccountBindingAndDraftCancellation() {
        let p = ServerConfiguration()
        let old = KeychainStore.account(p)
        var d = ProfileDraft(p, new: true)
        d.profile.host = p.host.uppercased()
        XCTAssertEqual(old, KeychainStore.account(d.profile))
        d.profile.port += 1
        XCTAssertNotEqual(old, KeychainStore.account(d.profile))
        d.profile = p
        d.setPin(String(repeating: "AB:", count: 32))
        XCTAssertNotEqual(old, KeychainStore.account(d.profile))
        XCTAssertTrue(d.valid)
        d.credentials.irc = "test"
        d.changeDestination()
        XCTAssertTrue(d.credentials.isEmpty)
        XCTAssertEqual(p, d.original)
        d.profile.useTLS = false
        d.credentials.nick = "test"
        XCTAssertFalse(d.valid)
    }

    func testNoWriteAfterReadErrorOrConcurrentUpdate() throws {
        let old = Credentials(irc: "first"), newer = Credentials(irc: "second")
        XCTAssertThrowsError(try KeychainStore.shouldWrite(newer, replacing: old) { throw KeychainStore.Failure.invalid })
        XCTAssertThrowsError(try KeychainStore.shouldWrite(Credentials(), replacing: old) { newer })
        XCTAssertFalse(try KeychainStore.shouldWrite(old, replacing: old) { old })
        XCTAssertTrue(try KeychainStore.shouldWrite(newer, replacing: old) { old })
    }

    func testLegacyNeedsExplicitConfirmationAndDestinationClearsCredentials() {
        let p = ServerConfiguration()
        var d = ProfileDraft(p, new: false, load: { _ in nil }, readLegacy: { _ in Credentials(irc: "test") })
        XCTAssertTrue(d.legacy)
        XCTAssertFalse(d.valid)
        d.confirmLegacy = true
        XCTAssertTrue(d.valid)
        d.changeDestination()
        d.profile.host = "new.invalid"
        XCTAssertNotEqual(p.id, d.profile.id)
        XCTAssertTrue(d.credentials.isEmpty && d.profile.channels.isEmpty)
        let blocked = ProfileDraft(p, new: false, load: { _ in throw KeychainStore.Failure.invalid },
                                   readLegacy: { _ in XCTFail(); return Credentials() })
        XCTAssertTrue(blocked.loadFailed)
        XCTAssertFalse(blocked.valid)
    }

    func testUnverifiedLegacyExceptionBlocked() throws {
        let p = try JSONDecoder().decode(ServerConfiguration.self, from: Data(#"{"allowUntrustedCertificate":true}"#.utf8))
        XCTAssertFalse(p.canConnect)
        var d = ProfileDraft(p, new: true)
        d.setPin("ff")
        XCTAssertFalse(d.valid)
        d.setPin("")
        XCTAssertTrue(d.valid)
    }

    func testMergeWithoutResurrection() throws {
        var p = ServerConfiguration()
        let old = ProfileSnapshot([p])
        var current = old
        p.name = "new"
        current.change(p, removing: false)
        current.merge(old)
        XCTAssertEqual(current.profiles, [p])
        let copy = current
        current.change(p, removing: true)
        current.merge(copy)
        XCTAssertTrue(current.profiles.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(ProfileSnapshot.self, from: JSONEncoder().encode(current)), current)
    }
}
