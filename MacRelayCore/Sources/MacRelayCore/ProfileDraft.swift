import Foundation

public struct ProfileDraft {
    public var profile: ServerConfiguration
    public var credentials = Credentials()
    public private(set) var original: ServerConfiguration
    public private(set) var previous: Credentials?
    public private(set) var legacy = false
    private var legacyValue = Credentials()
    public var confirmLegacy = false
    public private(set) var loadFailed = false
    public private(set) var newProfile: Bool
    public var endpointChanged: Bool { original.endpoint != profile.endpoint }

    public init(_ profile: ServerConfiguration, new: Bool = false) {
        self.init(profile, new: new, load: KeychainStore.load, readLegacy: KeychainStore.legacy)
    }

    init(_ profile: ServerConfiguration, new: Bool,
         load: (ServerConfiguration) throws -> Credentials?, readLegacy: (UUID) throws -> Credentials) {
        self.profile = profile
        self.original = profile
        self.newProfile = new
        guard !new else { return }
        do {
            previous = try load(profile)
            if let previous { credentials = previous }
            else {
                credentials = try readLegacy(profile.id)
                legacyValue = credentials
                legacy = !credentials.isEmpty
            }
        } catch { loadFailed = true }
    }

    public static func fresh(host: String = "") -> Self {
        var p = ServerConfiguration()
        p.name = "Ny server"
        p.host = host
        p.autoJoinChannels = ""
        p.nickname = ""
        p.alternateNickname = ""
        p.username = ""
        p.realName = ""
        return Self(p, new: true)
    }

    public mutating func changeDestination() {
        if !newProfile && !original.host.isEmpty {
            profile.id = UUID()
            newProfile = true
            profile.autoJoinChannels = ""
            previous = nil
        }
        profile.certificateSHA256 = ""
        profile.allowUntrustedCertificate = false
        credentials = Credentials()
        confirmLegacy = false
        legacy = false
        legacyValue = Credentials()
    }

    public mutating func setPin(_ value: String) {
        profile.certificateSHA256 = value.lowercased().filter { !$0.isWhitespace && $0 != ":" }
        profile.allowUntrustedCertificate = false
        confirmLegacy = false
    }

    public var requiresConfirmation: Bool {
        legacy || (endpointChanged && !credentials.isEmpty && !newProfile)
    }

    public var destinationChanged: Bool {
        !original.sameDestination(as: profile)
    }

    public var valid: Bool {
        !loadFailed && (!destinationChanged || newProfile || original.host.isEmpty) && profile.canConnect
        && !profile.nickname.isEmpty && !profile.username.isEmpty
        && [profile.nickname, profile.username, profile.alternateNickname].allSatisfy { !$0.contains(where: { $0.isWhitespace }) }
        && [profile.realName, profile.autoAwayMessage, profile.partMessage, profile.quitMessage].allSatisfy {
            !$0.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 })
        }
        && (!requiresConfirmation || confirmLegacy) &&
        (credentials.isEmpty || profile.useTLS) &&
        [credentials.irc, credentials.nick].allSatisfy {
            !$0.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 })
        } && credentials.irc.utf8.count <= 505 && credentials.nick.utf8.count <= 482
    }

    public func commit() throws {
        guard valid else { throw KeychainStore.Failure.invalid }
        if legacy {
            guard try KeychainStore.load(original) == nil,
                  try KeychainStore.legacy(original.id) == legacyValue else { throw KeychainStore.Failure.conflict }
        }
        try KeychainStore.save(credentials, for: profile, replacing: endpointChanged ? nil : previous)
    }
}
