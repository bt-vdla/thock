import Foundation

struct SoundpackConfig: Decodable {
    let id: UUID
    let metadata: SoundpackConfigMetadata
    let license: License
    let sounds: [String: KeySound]
    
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
