import Foundation

struct SoundpackConfig: Decodable {
    let id: UUID
    let metadata: SoundpackConfigMetadata
    let license: License
    let sounds: [String: KeySound]
    /// Where an imported pack came from; absent on packs made for Thock
    let source: SoundpackSource?

    /// `source` is read leniently: packs made elsewhere may use the key for something else
    /// (a URL string, say), and that must not stop the pack from loading.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        metadata = try container.decode(SoundpackConfigMetadata.self, forKey: .metadata)
        license = try container.decode(License.self, forKey: .license)
        sounds = try container.decode([String: KeySound].self, forKey: .sounds)
        source = try? container.decodeIfPresent(SoundpackSource.self, forKey: .source)
    }

    private enum CodingKeys: String, CodingKey {
        case id, metadata, license, sounds, source
    }
    
    /// Sounds for a key press, from the first name in `keys` (most specific first, see
    /// `KeyMapper.soundKeys(for:)`) that has any. An entry with an empty or missing `down`
    /// falls through to the next name, so every pack keeps sounding through `default`.
    func keyDownSounds(for keys: [String]) -> [String] {
        for key in keys {
            if let down = sounds[key]?.down, !down.isEmpty { return down }
        }
        return []
    }
    
    /// Sounds for a key release, resolved like `keyDownSounds(for:)` but per direction:
    /// a key can have its own press sample and still release with the `default` one.
    func keyUpSounds(for keys: [String]) -> [String] {
        for key in keys {
            if let up = sounds[key]?.up, !up.isEmpty { return up }
        }
        return []
    }
}

struct SoundpackConfigMetadata: Decodable {
    let name: String
    let brand: String
    let author: String
    let category: String
    let supportsKeyUp: Bool
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        brand = try container.decode(String.self, forKey: .brand)
        author = try container.decode(String.self, forKey: .author)
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? "keyboard"
        supportsKeyUp = try container.decodeIfPresent(Bool.self, forKey: .supportsKeyUp) ?? false
    }
    
    private enum CodingKeys: String, CodingKey {
        case name, brand, author, category, supportsKeyUp
    }
}

/// The app a pack was imported from (see SoundpackImporter), kept so the pack can say
/// where it came from. Optional in `config.json`, so packs without it still load.
struct SoundpackSource: Codable, Equatable {
    /// `thock`, `mechvibes`, `wayclick` or `leantype`
    let format: String
    let originalName: String
    let url: String?
}

struct License: Decodable {
    let type: String
    let url: String
}

struct KeySound: Decodable {
    let down: [String]
    let up: [String]
    
    init(down: [String], up: [String]) {
        self.down = down
        self.up = up
    }
    
    /// Either list may be left out of a pack's JSON; a missing one is empty.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        down = try container.decodeIfPresent([String].self, forKey: .down) ?? []
        up = try container.decodeIfPresent([String].self, forKey: .up) ?? []
    }
    
    private enum CodingKeys: String, CodingKey {
        case down, up
    }
}
