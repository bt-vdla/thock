import Foundation
import OSLog

/// Turns packs made for other apps (Mechvibes, WayClick, LeanType) and Thock-format packs
/// (Clackety's too) into installed Thock packs.
///
/// The input is a pack folder or a `.zip`. The pack is built in a temporary folder on the
/// library's volume, checked against every installed pack for duplicates, then moved into
/// `Soundpacks/<UUID>/` in one step, so a half-imported pack never shows up.
/// See docs/SOUNDPACKS.md, "Importing packs from other apps".
final class SoundpackImporter: @unchecked Sendable {
    /// The Soundpacks folder packs are installed into
    let libraryDirectory: URL

    /// Held from the duplicate check until the pack is in place, by every importer (Settings,
    /// the menu bar and thock-cli each make their own), so two imports running at once can't
    /// both pass the check before either has installed its pack
    private static let installLock = NSLock()

    init(libraryDirectory: URL = CustomSoundpackHelper.getCustomSoundpackDirectory()) {
        self.libraryDirectory = libraryDirectory
    }

    /// An installed pack and where it lives
    struct InstalledPack {
        let folder: URL
        let config: SoundpackConfig

        var soundpack: Soundpack {
            Soundpack(id: config.id, name: config.metadata.name, brand: config.metadata.brand,
                      author: config.metadata.author, category: config.metadata.category,
                      path: "Soundpacks/\(folder.lastPathComponent)/")
        }
    }

    /// Imports off the calling thread and posts `.soundpackLibraryDidChange` on success
    func importInBackground(from url: URL, force: Bool = false) async throws -> SoundpackImportResult {
        try await Task.detached(priority: .userInitiated) { [self] in
            try importPack(from: url, force: force)
        }.value
    }

    /// Imports a pack folder or zip. Decodes audio and fingerprints packs, so call it off the
    /// main thread. A pack that sounds like an installed one is refused with a `.duplicate`
    /// outcome unless `force` is set.
    func importPack(from url: URL, force: Bool = false) throws -> SoundpackImportResult {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw SoundpackImportError.notFound }

        try fm.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: libraryDirectory, create: true)
        defer { try? fm.removeItem(at: work) }

        let searchRoot: URL
        if isDirectory.boolValue {
            try SoundpackArchive.checkTree(at: url, removingLinks: false)
            searchRoot = url
        } else if url.pathExtension.lowercased() == "zip" {
            searchRoot = work.appendingPathComponent("source", isDirectory: true)
            try SoundpackArchive.extractZip(at: url, to: searchRoot)
        } else {
            throw SoundpackImportError.unrecognizedFormat
        }

        let folders = SoundpackArchive.packFolders(in: searchRoot)
        guard let packRoot = folders.first else { throw SoundpackImportError.unrecognizedFormat }
        var warnings: [SoundpackImportWarning] = []
        if folders.count > 1 { warnings.append(.additionalPacksIgnored(folders.count - 1)) }

        let folderName = packRoot.standardizedFileURL == searchRoot.standardizedFileURL
            ? url.deletingPathExtension().lastPathComponent
            : packRoot.lastPathComponent
        let config = Self.jsonObject(at: packRoot.appendingPathComponent("config.json"))
        let packJSON = Self.jsonObject(at: packRoot.appendingPathComponent("pack.json"))
        guard let format = SoundpackFormatReaders.detect(config: config, packJSON: packJSON) else {
            throw SoundpackImportError.unrecognizedFormat
        }

        let installed = installedPacks()
        let stage = work.appendingPathComponent("pack", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)

        let staged: StagedPack
        switch format {
        case .thock:
            staged = try stageNative(from: packRoot, config: config ?? [:], into: stage, installed: installed)
        case .mechvibes:
            let plan = SoundpackFormatReaders.readMechvibes(config ?? [:], folderName: folderName)
            staged = try stageConverted(plan, from: packRoot, searchRoot: searchRoot, into: stage)
        case .wayclick:
            let plan = SoundpackFormatReaders.readWayClick(config ?? [:], folderName: folderName)
            staged = try stageConverted(plan, from: packRoot, searchRoot: searchRoot, into: stage)
        case .leantype:
            let plan = SoundpackFormatReaders.readLeanType(packJSON ?? [:], folderName: folderName)
            staged = try stageConverted(plan, from: packRoot, searchRoot: searchRoot, into: stage)
        }
        warnings += staged.warnings

        guard let candidate = PackFingerprinter.load(packFolder: stage) else {
            throw SoundpackImportError.invalidConfig("config.json")
        }

        // The packs listed above may be out of date by now: check against the library as it
        // is while holding the lock, and keep holding it until the pack is moved in
        Self.installLock.lock()
        defer { Self.installLock.unlock() }
        if !force, let duplicate = findDuplicate(of: candidate, among: installedPacks()) {
            Logger.soundpacks.info("Refused \(candidate.config.metadata.name, privacy: .public): duplicate of \(duplicate.pack.config.metadata.name, privacy: .public)")
            return SoundpackImportResult(outcome: .duplicate(of: duplicate.pack.soundpack, similarity: duplicate.similarity),
                                         format: format, skippedFiles: staged.skipped, warnings: warnings)
        }

        let destination = libraryDirectory.appendingPathComponent(candidate.config.id.uuidString, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else {
            throw SoundpackImportError.writeFailed(destination.lastPathComponent)
        }
        do {
            try fm.moveItem(at: stage, to: destination)
        } catch {
            throw SoundpackImportError.writeFailed(error.localizedDescription)
        }

        let pack = InstalledPack(folder: destination, config: candidate.config).soundpack
        Logger.soundpacks.info("Imported \(format.rawValue, privacy: .public) pack \(pack.name, privacy: .public), \(staged.skipped.count) files skipped")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
        }
        return SoundpackImportResult(outcome: .imported(pack), format: format,
                                     skippedFiles: staged.skipped, warnings: warnings)
    }

    // MARK: - Library

    /// Every pack in the library folder with a readable config
    func installedPacks() -> [InstalledPack] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: libraryDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )) ?? []
        return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
                  let config = try? JSONDecoder().decode(SoundpackConfig.self, from: data) else { return nil }
            return InstalledPack(folder: folder, config: config)
        }
    }

    /// The installed pack of the same category (keyboard, mouse) the candidate duplicates,
    /// if any: the same audio files under any name, or a fingerprint match. Packs of other
    /// categories are never compared: a mouse click may well sound like a key.
    func findDuplicate(of candidate: (config: SoundpackConfig, fingerprint: AudioFingerprint, audioDigest: String),
                       among installed: [InstalledPack]) -> (pack: InstalledPack, similarity: Double)? {
        let correlator = SnippetCorrelator()
        let category = candidate.config.metadata.category.lowercased()
        var best: (pack: InstalledPack, similarity: Double)?
        for pack in installed where pack.config.metadata.category.lowercased() == category {
            guard let existing = PackFingerprinter.load(packFolder: pack.folder) else { continue }
            if existing.audioDigest == candidate.audioDigest,
               !PackFingerprinter.audioFiles(of: candidate.config).isEmpty {
                return (pack, 1)
            }
            let similarity = AudioFingerprint.similarity(candidate.fingerprint, existing.fingerprint, correlator: correlator)
            if similarity >= AudioFingerprint.duplicateFraction, similarity > (best?.similarity ?? 0) {
                best = (pack, similarity)
            }
        }
        return best
    }

    // MARK: - Helpers

    static func jsonObject(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
