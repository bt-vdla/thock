import Foundation

/// The written `config.json` of an imported pack
struct ImportedPackConfig: Encodable {
    struct Metadata: Encodable {
        let name: String
        let brand: String
        let author: String
        let category: String
        let supportsKeyUp: Bool
        let description: String?
        let icon: String?
    }

    struct LicenseInfo: Encodable {
        let type: String
        let url: String
    }

    /// `up` is left out of the JSON when empty
    struct Sounds: Encodable {
        let down: [String]
        let up: [String]

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(down, forKey: .down)
            if !up.isEmpty { try container.encode(up, forKey: .up) }
        }

        private enum CodingKeys: String, CodingKey { case down, up }
    }

    let id: UUID
    let metadata: Metadata
    let license: LicenseInfo
    let sounds: [String: Sounds]
    let source: SoundpackSource

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// A pack built in the staging folder, before the duplicate check
struct StagedPack {
    var skipped: [SoundpackImportSkippedFile] = []
    var warnings: [SoundpackImportWarning] = []
}

extension SoundpackImporter {

    /// Licence files looked for in a pack's folder, compared case-insensitively
    static let licenseFileNames: Set<String> = ["license", "license.txt", "license.md", "licence", "licence.txt", "copying"]

    // MARK: - Thock format

    /// Copies a Thock-format pack as it is, giving it a new id when it has none or its id is
    /// already installed
    func stageNative(from root: URL, config: [String: Any], into stage: URL,
                     installed: [InstalledPack]) throws -> StagedPack {
        var result = StagedPack()
        try copyTree(from: root, to: stage)

        var json = config
        let original = SoundpackFormatReaders.string(json["id"])
        let takenIds = Set(installed.map(\.config.id))
        let takenFolders = Set(installed.map { $0.folder.lastPathComponent.lowercased() })
        let existingId = original.flatMap(UUID.init(uuidString:))
        if existingId == nil || takenIds.contains(existingId!)
            || takenFolders.contains(existingId!.uuidString.lowercased())
            || FileManager.default.fileExists(atPath: libraryDirectory.appendingPathComponent(existingId!.uuidString).path) {
            json["id"] = UUID().uuidString
            if let original { result.warnings.append(.idReassigned(from: original)) }
            let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: stage.appendingPathComponent("config.json"), options: .atomic)
        }

        let data = try Data(contentsOf: stage.appendingPathComponent("config.json"))
        let decoded: SoundpackConfig
        do {
            decoded = try JSONDecoder().decode(SoundpackConfig.self, from: data)
        } catch {
            throw SoundpackImportError.invalidConfig(error.localizedDescription)
        }

        var playable = 0
        for file in PackFingerprinter.audioFiles(of: decoded) {
            guard let url = PackFingerprinter.resolve(file, in: stage) else {
                result.skipped.append(.init(path: file, reason: .unsafePath))
                continue
            }
            if FileManager.default.fileExists(atPath: url.path) {
                playable += 1
            } else {
                result.skipped.append(.init(path: file, reason: .missing))
            }
        }
        guard playable > 0 else { throw SoundpackImportError.noPlayableSounds }
        return result
    }

    /// Copies regular files only: links, hidden files, resource forks and stale fingerprint
    /// caches are left behind
    private func copyTree(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        guard let enumerator = fm.enumerator(at: source, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else {
            throw SoundpackImportError.notFound
        }
        let base = source.standardizedFileURL.resolvingSymlinksInPath().path
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            if url.lastPathComponent == "__MACOSX" { enumerator.skipDescendants(); continue }
            guard values.isSymbolicLink != true, values.isRegularFile == true,
                  url.lastPathComponent != FingerprintCache.fileName else { continue }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(base + "/") else { continue }
            let relative = String(path.dropFirst(base.count + 1))
            let target = destination.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: target)
        }
    }

    // MARK: - Converted formats

    /// Renders every sound the plan names to WAV, deduplicated by content, and writes the
    /// Thock config, licence and icon. `searchRoot` is the extracted archive or chosen folder
    /// the pack was found in, where a repository's shared licence may sit.
    func stageConverted(_ plan: ImportPlan, from root: URL, searchRoot: URL? = nil, into stage: URL) throws -> StagedPack {
        var result = StagedPack()
        var decoded: [String: DecodedAudio] = [:]
        var failed: Set<String> = []
        var rendered: [ImportSoundRef: String] = [:]
        var dropped: Set<ImportSoundRef> = []
        var byDigest: [String: String] = [:]

        func skip(_ path: String, _ reason: SoundpackImportSkippedFile.Reason) {
            let entry = SoundpackImportSkippedFile(path: path, reason: reason)
            if !result.skipped.contains(entry) { result.skipped.append(entry) }
        }

        func output(for ref: ImportSoundRef) throws -> String? {
            if let name = rendered[ref] { return name }
            if dropped.contains(ref) || failed.contains(ref.file) { return nil }
            guard let url = PackFingerprinter.resolve(ref.file, in: root) else {
                failed.insert(ref.file); skip(ref.file, .unsafePath); return nil
            }
            guard FileManager.default.fileExists(atPath: url.path) else {
                failed.insert(ref.file); skip(ref.file, .missing); return nil
            }
            if decoded[ref.file] == nil {
                guard let audio = ImportAudio.decode(url: url) else {
                    failed.insert(ref.file); skip(ref.file, .undecodable); return nil
                }
                decoded[ref.file] = audio
            }
            let (audio, reason) = ImportAudio.render(ref, from: decoded[ref.file]!)
            guard let audio else {
                dropped.insert(ref)
                let label = ref.startMs.map { "\(ref.file)@\(Int($0))-\(Int(ref.endMs ?? $0))ms" } ?? ref.file
                skip(label, reason ?? .silent)
                return nil
            }
            let data = ImportAudio.wavData(audio)
            let digest = PackFingerprinter.hexDigest(data)
            if let existing = byDigest[digest] {
                rendered[ref] = existing
                return existing
            }
            let name = "sound-\(digest.prefix(12)).wav"
            try data.write(to: stage.appendingPathComponent(name), options: .atomic)
            byDigest[digest] = name
            rendered[ref] = name
            return name
        }

        var sounds: [String: ImportedPackConfig.Sounds] = [:]
        for key in plan.sounds.keys.sorted() {
            guard let entry = plan.sounds[key] else { continue }
            let down = try unique(entry.down.compactMap(output))
            let up = try unique(entry.up.compactMap(output))
            if !down.isEmpty || !up.isEmpty { sounds[key] = .init(down: down, up: up) }
        }
        if sounds[KeyMapper.keyCodeNotFound]?.down.isEmpty ?? true {
            let anyDown = sounds.keys.sorted().compactMap { sounds[$0]?.down.first }
            guard let first = anyDown.first else { throw SoundpackImportError.noPlayableSounds }
            sounds[KeyMapper.keyCodeNotFound] = .init(down: [first], up: sounds[KeyMapper.keyCodeNotFound]?.up ?? [])
        }

        if !plan.unmappedKeys.isEmpty { result.warnings.append(.unmappedKeys(plan.unmappedKeys)) }

        let licenseType = try stageLicense(plan, from: root, searchRoot: searchRoot ?? root, into: stage) ?? "Unknown"
        if licenseType == "Unknown" { result.warnings.append(.licenseUnknown) }
        let icon = stageIcon(plan.icon, from: root, into: stage)

        let config = ImportedPackConfig(
            id: UUID(),
            metadata: .init(name: plan.name, brand: plan.format.brandName, author: plan.author,
                            category: "keyboard", supportsKeyUp: sounds.values.contains { !$0.up.isEmpty },
                            description: plan.description, icon: icon),
            license: .init(type: licenseType, url: SoundpackFormatReaders.licenseURL(for: licenseType)),
            sounds: sounds,
            source: SoundpackSource(format: plan.format.rawValue, originalName: plan.originalName, url: plan.sourceURL)
        )
        try config.encoded().write(to: stage.appendingPathComponent("config.json"), options: .atomic)
        return result
    }

    private func unique(_ names: [String]) -> [String] {
        var seen: [String] = []
        for name in names where !seen.contains(name) { seen.append(name) }
        return seen
    }

    /// Copies the pack's licence file and returns the licence's name: the one the source
    /// declares, else one read from the file
    private func stageLicense(_ plan: ImportPlan, from root: URL, searchRoot: URL, into stage: URL) throws -> String? {
        var fromText: String?
        if let url = Self.licenseFile(from: root, upTo: searchRoot),
           let data = try? Data(contentsOf: url), data.count < 1_000_000 {
            try data.write(to: stage.appendingPathComponent("LICENSE.txt"), options: .atomic)
            fromText = SoundpackFormatReaders.licenseType(fromText: String(decoding: data, as: UTF8.self))
        }
        return plan.license ?? fromText
    }

    /// The nearest licence file: in the pack's folder, else in each folder above it up to
    /// and including `searchRoot`. Pack repositories often keep one licence at their root.
    /// Never looks above `searchRoot`, and never follows a link out of it.
    static func licenseFile(from packRoot: URL, upTo searchRoot: URL) -> URL? {
        let top = searchRoot.standardizedFileURL.resolvingSymlinksInPath()
        let topPath = top.path.hasSuffix("/") ? top.path : top.path + "/"
        var folder = packRoot.standardizedFileURL.resolvingSymlinksInPath()
        while true {
            let isTop = folder.path == top.path
            guard isTop || folder.path.hasPrefix(topPath) else { return nil }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let match = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
                .first { licenseFileNames.contains($0.lastPathComponent.lowercased()) }
            if let match, let url = PackFingerprinter.resolve(match.lastPathComponent, in: folder),
               url.path.hasPrefix(topPath) {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
                if values?.isRegularFile == true { return url }
            }
            if isTop { return nil }
            folder = folder.deletingLastPathComponent()
        }
    }

    /// Copies the pack's icon next to its config, returning the name it was copied as
    private func stageIcon(_ icon: String?, from root: URL, into stage: URL) -> String? {
        guard let icon, let url = PackFingerprinter.resolve(icon, in: root),
              let data = try? Data(contentsOf: url), data.count < 5_000_000 else { return nil }
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "webp", "icns"].contains(ext) else { return nil }
        let name = "icon.\(ext)"
        return (try? data.write(to: stage.appendingPathComponent(name), options: .atomic)).map { name }
    }
}
