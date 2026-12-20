// Per-pack user state for the soundpack library: favourite, hidden, a display name override
// and when the pack was last used. Kept in UserDefaults, keyed by pack UUID, separate from
// the pack folders so registry updates and re-imports never lose it.
//
// Storage (also read by thock-cli, see cli/thock-cli):
//   soundpackLibraryState = { "<UUID>": { favorite: Bool, hidden: Bool,
//                                         displayName: String, lastUsed: Date } }
// Every field is optional and a missing one means the default, so a missing key, an older
// app version or a newer one that added fields all read back safely. Unknown fields in an
// entry are kept when the entry is updated. An entry with only defaults is removed.

import Foundation
import OSLog

// MARK: - State

struct SoundpackUserState: Equatable {
    var isFavorite = false
    var isHidden = false
    /// Shown instead of the pack's own name; nil uses the name from config.json
    var displayName: String?
    var lastUsed: Date?

    var isDefault: Bool { self == SoundpackUserState() }

    init(isFavorite: Bool = false, isHidden: Bool = false, displayName: String? = nil, lastUsed: Date? = nil) {
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.displayName = Self.normalizedName(displayName)
        self.lastUsed = lastUsed
    }

    /// Reads an entry written by any app version; wrong types fall back to the default
    init(plist: [String: Any]) {
        self.init(
            isFavorite: (plist[Keys.favorite] as? NSNumber)?.boolValue ?? false,
            isHidden: (plist[Keys.hidden] as? NSNumber)?.boolValue ?? false,
            displayName: plist[Keys.displayName] as? String,
            lastUsed: plist[Keys.lastUsed] as? Date
        )
    }

    /// Writes the known fields into `entry`, removing those at their default and keeping
    /// fields this version does not know about
    func merged(into entry: [String: Any]) -> [String: Any] {
        var entry = entry
        entry.removeValue(forKey: Keys.favorite)
        entry.removeValue(forKey: Keys.hidden)
        entry.removeValue(forKey: Keys.displayName)
        entry.removeValue(forKey: Keys.lastUsed)
        if isFavorite { entry[Keys.favorite] = true }
        if isHidden { entry[Keys.hidden] = true }
        if let displayName { entry[Keys.displayName] = displayName }
        if let lastUsed { entry[Keys.lastUsed] = lastUsed }
        return entry
    }

    /// Trims a display name; an empty one means "no override"
    static func normalizedName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    enum Keys {
        static let favorite = "favorite"
        static let hidden = "hidden"
        static let displayName = "displayName"
        static let lastUsed = "lastUsed"
    }
}

// MARK: - Source

/// Where an installed pack came from
enum SoundpackSourceKind: String, CaseIterable {
    /// Listed in the Thock soundpack registry manifest
    case registry
    /// Converted by SoundpackImporter (its config.json has a `source`)
    case imported
    /// A folder the user put in the Soundpacks folder themselves
    case custom

    /// A registry id wins over an import source: the registry is where updates come from
    static func classify(id: UUID, importSource: SoundpackSource?, registryIds: Set<UUID>) -> SoundpackSourceKind {
        if registryIds.contains(id) { return .registry }
        if importSource != nil { return .imported }
        return .custom
    }
}

// MARK: - Store

/// Reads and writes `SoundpackUserState`. Safe to use from any thread; posts
/// `.soundpackUserStateDidChange` after every change.
final class SoundpackUserStateStore: @unchecked Sendable {
    static let shared = SoundpackUserStateStore()
    static let defaultsKey = "soundpackLibraryState"

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, key: String = SoundpackUserStateStore.defaultsKey) {
        self.defaults = defaults
        self.key = key
    }

    /// Every stored state. Entries with an invalid UUID or of the wrong type are skipped.
    func allStates() -> [UUID: SoundpackUserState] {
        lock.lock()
        defer { lock.unlock() }
        var result: [UUID: SoundpackUserState] = [:]
        for (key, value) in rawEntries() {
            guard let id = UUID(uuidString: key), let entry = value as? [String: Any] else { continue }
            result[id] = SoundpackUserState(plist: entry)
        }
        return result
    }

    func state(for id: UUID) -> SoundpackUserState {
        allStates()[id] ?? SoundpackUserState()
    }

    var hiddenIds: Set<UUID> {
        Set(allStates().filter { $0.value.isHidden }.keys)
    }

    var displayNames: [UUID: String] {
        allStates().compactMapValues(\.displayName)
    }

    func update(_ id: UUID, _ change: (inout SoundpackUserState) -> Void) {
        lock.lock()
        var entries = rawEntries()
        // Match the stored key whatever its case, so an entry is never duplicated
        let storedKey = entries.keys.first { UUID(uuidString: $0) == id } ?? id.uuidString
        let entry = entries[storedKey] as? [String: Any] ?? [:]
        let before = SoundpackUserState(plist: entry)
        var state = before
        change(&state)
        state.displayName = SoundpackUserState.normalizedName(state.displayName)
        guard state != before else {
            lock.unlock()
            return
        }
        let merged = state.merged(into: entry)
        if merged.isEmpty {
            entries.removeValue(forKey: storedKey)
        } else {
            entries[storedKey] = merged
        }
        defaults.set(entries, forKey: key)
        lock.unlock()
        postChange()
    }

    func setFavorite(_ favorite: Bool, for id: UUID) { update(id) { $0.isFavorite = favorite } }
    func setHidden(_ hidden: Bool, for id: UUID) { update(id) { $0.isHidden = hidden } }
    func setDisplayName(_ name: String?, for id: UUID) { update(id) { $0.displayName = name } }
    func recordUse(of id: UUID, at date: Date = Date()) { update(id) { $0.lastUsed = date } }

    /// Forgets a pack, for when it is deleted
    func removeState(for id: UUID) {
        lock.lock()
        var entries = rawEntries()
        let keys = entries.keys.filter { UUID(uuidString: $0) == id }
        guard !keys.isEmpty else {
            lock.unlock()
            return
        }
        keys.forEach { entries.removeValue(forKey: $0) }
        defaults.set(entries, forKey: key)
        lock.unlock()
        postChange()
    }

    private func rawEntries() -> [String: Any] {
        defaults.dictionary(forKey: key) ?? [:]
    }

    private func postChange() {
        NotificationCenter.default.post(name: .soundpackUserStateDidChange, object: self)
    }
}

// MARK: - Registry Manifest Cache

/// The ids in the last registry manifest fetched, saved so packs keep their "registry"
/// source while offline. thock-cli reads this file too.
struct RegistryManifestCache {
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Thock/registry-manifest-ids.json")

    private struct Contents: Codable {
        var version = 1
        var updated: Date
        var ids: [UUID]
    }

    let url: URL

    init(url: URL = RegistryManifestCache.defaultURL) {
        self.url = url
    }

    func save(ids: Set<UUID>, at date: Date = Date()) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let contents = Contents(updated: date, ids: ids.sorted { $0.uuidString < $1.uuidString })
            try encoder.encode(contents).write(to: url, options: .atomic)
        } catch {
            Logger.soundpacks.error("Could not cache the registry manifest ids: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The cached ids, empty when nothing was cached yet or the file is unreadable
    func load() -> Set<UUID> {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let contents = try? decoder.decode(Contents.self, from: data) else { return [] }
        return Set(contents.ids)
    }

    /// When the cache was last written, nil when there is none yet
    func lastUpdated() -> Date? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(Contents.self, from: data))?.updated
    }
}

extension Notification.Name {
    static let soundpackUserStateDidChange = Notification.Name("soundpackUserStateDidChange")
}
