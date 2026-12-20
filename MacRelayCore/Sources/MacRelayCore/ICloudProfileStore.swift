import Foundation

public struct SyncedServerProfiles: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let profiles: [ServerConfiguration]
    public let selectedProfileID: UUID?
    public let updatedAt: Date

    public init(
        schemaVersion: Int = 1,
        profiles: [ServerConfiguration],
        selectedProfileID: UUID?,
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
        self.selectedProfileID = selectedProfileID
        self.updatedAt = updatedAt
    }
}

public struct ProfileSnapshot: Codable, Equatable, Sendable {
    public var profiles: [ServerConfiguration]
    public var revisions: [UUID: Date]
    public var deleted: [UUID: Date]
    public init(_ profiles: [ServerConfiguration], date: Date = .distantPast) {
        self.profiles = profiles
        self.revisions = [:]
        self.deleted = [:]
        for profile in profiles { revisions[profile.id] = date }
    }

    public mutating func merge(_ other: Self) {
        for (id, date) in other.deleted { deleted[id] = max(deleted[id] ?? .distantPast, date) }
        for p in other.profiles {
            let time = other.revisions[p.id] ?? .distantPast
            if let index = profiles.firstIndex(where: { $0.id == p.id }) {
                guard time > (revisions[p.id] ?? .distantPast),
                      profiles[index].sameDestination(as: p) else { continue }
                profiles[index] = p
            } else { profiles.append(p) }
            revisions[p.id] = time
        }
        // UUIDs are never reused. A stale device cannot resurrect a deleted profile.
        profiles.removeAll { deleted[$0.id] != nil }
    }

    public mutating func change(_ profile: ServerConfiguration, removing: Bool, date: Date = Date()) {
        guard date >= (revisions[profile.id] ?? .distantPast) else { return }
        if removing {
            deleted[profile.id] = date
            profiles.removeAll { $0.id == profile.id }
        } else if deleted[profile.id] == nil {
            if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
            else { profiles.append(profile) }
            revisions[profile.id] = date
        }
    }
}

@MainActor
public enum ICloudProfileStore {
    private static let key = "MacRelay.shared.serverProfiles.v1"
    private static let current = "MacRelay.shared.serverProfiles.v2"

    public static func synchronize() {
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    public static func load() -> SyncedServerProfiles? {
        guard let data = NSUbiquitousKeyValueStore.default.data(forKey: key),
              let payload = try? JSONDecoder().decode(SyncedServerProfiles.self, from: data),
              payload.schemaVersion == 1,
              !payload.profiles.isEmpty
        else { return nil }
        return payload
    }

    private static func read(local: [ServerConfiguration]) throws -> ProfileSnapshot {
        let store = NSUbiquitousKeyValueStore.default
        let decoder = JSONDecoder()
        var result = ProfileSnapshot(local)
        if let data = UserDefaults.standard.data(forKey: current) {
            result = try decoder.decode(ProfileSnapshot.self, from: data)
            if result.profiles.isEmpty { result.merge(ProfileSnapshot(local)) }
        } else if let old = load() {
            result.merge(ProfileSnapshot(old.profiles, date: old.updatedAt))
        }
        // Each profile has its own cloud key, so editing A never republishes stale B.
        let prefix = current + "."
        for (name, value) in store.dictionaryRepresentation where name.hasPrefix(prefix) {
            guard let data = value as? Data, let id = UUID(uuidString: String(name.dropFirst(prefix.count))) else {
                throw KeychainStore.Failure.invalid
            }
            let remote = try decoder.decode(ProfileSnapshot.self, from: data)
            guard remote.profiles.count + remote.deleted.count == 1,
                  remote.profiles.first?.id == id || remote.deleted[id] != nil else {
                throw KeychainStore.Failure.invalid
            }
            if let p = remote.profiles.first, let existing = result.profiles.first(where: { $0.id == id }),
               !existing.sameDestination(as: p) { throw KeychainStore.Failure.conflict }
            result.merge(remote)
        }
        return result
    }

    public static func snapshot(local: [ServerConfiguration]) -> ProfileSnapshot {
        guard let result = try? read(local: local) else { return ProfileSnapshot(local) }
        if !result.profiles.isEmpty, let data = try? JSONEncoder().encode(result) {
            UserDefaults.standard.set(data, forKey: current)
        }
        return result
    }

    // Only deliberate edits produce revisions. Connecting and launching are read-only.
    public static func update(_ profile: ServerConfiguration, original: ServerConfiguration?,
                              local: [ServerConfiguration], removing: Bool = false,
                              beforeSaving: () throws -> Void = {}) throws -> [ServerConfiguration] {
        var state = try read(local: local)
        let now = Date()
        guard original == nil || original?.host.isEmpty == true || original?.sameDestination(as: profile) == true,
              state.profiles.first(where: { $0.id == profile.id }) == original,
              state.deleted[profile.id] == nil, (state.revisions[profile.id] ?? .distantPast) < now else { throw KeychainStore.Failure.conflict }
        state.change(profile, removing: removing, date: now)
        var record = ProfileSnapshot([])
        record.change(profile, removing: removing, date: now)
        let remote = try JSONEncoder().encode(record)
        guard !state.profiles.isEmpty else { throw KeychainStore.Failure.conflict }
        let data = try JSONEncoder().encode(state)
        guard data.count < 1_000_000 else { throw KeychainStore.Failure.invalid }
        let target = current + "." + profile.id.uuidString
        let others = NSUbiquitousKeyValueStore.default.dictionaryRepresentation.filter { $0.key != target }
        let size = try PropertyListSerialization.data(fromPropertyList: others, format: .binary, options: 0).count
        guard others.count < 1024, size + remote.count < 1_000_000 else { throw KeychainStore.Failure.invalid }
        try beforeSaving()
        UserDefaults.standard.set(data, forKey: current)
        NSUbiquitousKeyValueStore.default.set(remote, forKey: target)
        return state.profiles
    }
}
