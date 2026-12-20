import Foundation

// 005 ISUPPORT advertises which letters consume an argument. A and B always
// consume one, C only on addition. PREFIX modes always name a user.
public struct ChannelModes {
    private var always = Set("beIk")
    private var whenAdded = Set("l")
    private var prefixes: [Character: Character] = ["q": "~", "a": "&", "o": "@", "h": "%", "v": "+"]
    public init() {}

    public mutating func configure(_ tokens: [String]) {
        for token in tokens {
            if token.hasPrefix("CHANMODES=") {
                let groups = token.dropFirst(10).split(separator: ",", omittingEmptySubsequences: false)
                if groups.count == 4 {
                    always = Set(groups[0]).union(groups[1])
                    whenAdded = Set(groups[2])
                }
            } else if token.hasPrefix("PREFIX=("), let end = token.firstIndex(of: ")") {
                let modes = token.dropFirst(8).prefix(while: { $0 != ")" })
                let symbols = token[token.index(after: end)...]
                if modes.count == symbols.count && !modes.isEmpty {
                    prefixes = Dictionary(zip(modes, symbols), uniquingKeysWith: { first, _ in first })
                }
            }
        }
    }

    public func apply(_ modes: String, arguments: [String], to users: inout [IRCUser]) {
        var adding = true
        var values = arguments.makeIterator()
        for mode in modes {
            if mode == "+" { adding = true; continue }
            if mode == "-" { adding = false; continue }
            guard let prefix = prefixes[mode] else {
                if always.contains(mode) || (adding && whenAdded.contains(mode)) { _ = values.next() }
                continue
            }
            guard let nickname = values.next() else { break }
            guard let index = users.firstIndex(where: { $0.id == nickname.lowercased() }) else { continue }
            let user = users[index]
            let newPrefix = adding ? prefix : (user.prefix == prefix ? nil : user.prefix)
            users[index] = IRCUser(nickname: user.nickname, prefix: newPrefix)
        }
    }
}
