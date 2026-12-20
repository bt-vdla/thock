import Foundation

// MARK: - Formats

/// The apps whose soundpacks Thock can import. The raw value is what an imported pack's
/// `config.json` records in `source.format`.
enum SoundpackSourceFormat: String, Codable, CaseIterable {
    /// Thock's own format (also what Clackety ships)
    case thock
    /// Mechvibes v1 (`key_define_type`, numeric keycodes) and v2 (`definition_method`,
    /// browser key codes)
    case mechvibes
    /// WayClick: `defaults` and `mappings` keyed by Linux evdev keycodes
    case wayclick
    /// LeanType: `pack.json` with `schemaVersion` and `keypress.*` sounds
    case leantype

    /// Shown as the imported pack's brand, so imports group by where they came from
    var brandName: String {
        switch self {
        case .thock: return "Thock"
        case .mechvibes: return "Mechvibes"
        case .wayclick: return "WayClick"
        case .leantype: return "LeanType"
        }
    }
}

// MARK: - Plan

/// One sound a converted pack needs: a file in the source pack, optionally cut to a range
struct ImportSoundRef: Hashable {
    /// Path relative to the source pack's folder
    let file: String
    /// Slice start and end in milliseconds, nil for the whole file
    let startMs: Double?
    let endMs: Double?
    /// Linear gain the source asked for (LeanType's per-sound `volume`)
    let gain: Float

    init(file: String, startMs: Double? = nil, endMs: Double? = nil, gain: Float = 1) {
        self.file = file
        self.startMs = startMs
        self.endMs = endMs
        self.gain = gain
    }

    var isSlice: Bool { startMs != nil }
}

/// The press and release sounds one Thock key or group name gets
struct ImportKeySounds: Equatable {
    var down: [ImportSoundRef] = []
    var up: [ImportSoundRef] = []
}

/// What a format reader makes of a foreign pack, before any audio is touched
struct ImportPlan {
    var format: SoundpackSourceFormat
    var name: String
    var author: String
    var description: String?
    var icon: String?
    var license: String?
    var sourceURL: String?
    var originalName: String
    /// Keyed by KeyMapper names (`default`, `space`, `shift`, `modifiers`, …)
    var sounds: [String: ImportKeySounds]
    /// Source keys that have no Thock name, reported as a warning
    var unmappedKeys: [String] = []
}

// MARK: - Result

/// A source file or slice left out of an imported pack
struct SoundpackImportSkippedFile: Equatable {
    enum Reason: String, Equatable {
        case missing
        case undecodable
        case unsafePath
        case silent
        case outOfRange
    }

    let path: String
    let reason: Reason
}

enum SoundpackImportWarning: Equatable {
    /// Keys in the source pack Thock has no name for; they play the pack's default
    case unmappedKeys([String])
    /// The pack carried no licence, so it is recorded as Unknown
    case licenseUnknown
    /// The source's id is already taken, so the pack got a new one
    case idReassigned(from: String)
    /// The archive or folder held more than one pack; only this one was imported
    case additionalPacksIgnored(Int)
}

struct SoundpackImportResult {
    enum Outcome {
        case imported(Soundpack)
        /// Refused: an installed pack already sounds the same (`similarity` is the share of
        /// matching samples, 0…1, or 1 for an exact name, author and audio match)
        case duplicate(of: Soundpack, similarity: Double)
    }

    let outcome: Outcome
    let format: SoundpackSourceFormat
    let skippedFiles: [SoundpackImportSkippedFile]
    let warnings: [SoundpackImportWarning]

    var importedPack: Soundpack? {
        if case .imported(let pack) = outcome { return pack }
        return nil
    }

    var duplicateOf: Soundpack? {
        if case .duplicate(let pack, _) = outcome { return pack }
        return nil
    }
}

enum SoundpackImportError: Error, Equatable {
    case notFound
    case unrecognizedFormat
    case invalidConfig(String)
    case archiveTooLarge
    case tooManyFiles
    case unsafeArchiveEntry(String)
    case extractionFailed
    /// Nothing in the pack decoded to sound
    case noPlayableSounds
    case writeFailed(String)
}

// MARK: - Limits

enum SoundpackImportLimits {
    /// Most bytes an archive may expand to, or a folder may hold
    static let maxTotalBytes: Int64 = 200 * 1024 * 1024
    /// Most files an archive or folder may hold
    static let maxFileCount = 2_000
    /// Longest source audio decoded, so a sprite can't exhaust memory
    static let maxDecodedSeconds: Double = 15 * 60
}
