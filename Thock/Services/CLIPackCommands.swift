import Foundation
import OSLog

// MARK: - Reports

/// A pack as thock-cli reports it
struct CLIPackRef: Encodable, Equatable {
    let id: String
    let name: String
    let author: String
    let category: String

    init(_ pack: Soundpack) {
        id = pack.id.uuidString
        name = pack.name
        author = pack.author
        category = pack.category
    }
}

/// A source file the importer left out, with its `SoundpackImportSkippedFile.Reason`
struct CLISkippedFile: Encodable, Equatable {
    let path: String
    let reason: String
}

/// What happened to one path given to `thock-cli import`
struct CLIImportEntry: Encodable, Equatable {
    enum Status: String, Encodable {
        /// Installed into the library
        case imported
        /// Refused: an installed pack sounds the same (`--force` imports it anyway)
        case duplicate
        /// Not imported: the path was refused or the import failed (see `reason`)
        case skipped
    }

    let path: String
    let status: Status
    /// Machine-readable cause of a skip (`not_found`, `outside_allowed_folders`, …)
    var reason: String?
    /// Extra detail for `reason`, such as the archive entry that was refused
    var detail: String?
    var format: String?
    var pack: CLIPackRef?
    var duplicateOf: CLIPackRef?
    var similarity: Double?
    var skippedFiles: [CLISkippedFile] = []
    var warnings: [String] = []

    init(path: String, status: Status, reason: String? = nil, detail: String? = nil) {
        self.path = path
        self.status = status
        self.reason = reason
        self.detail = detail
    }

    init(path: String, result: SoundpackImportResult) {
        switch result.outcome {
        case .imported(let pack):
            self.init(path: path, status: .imported)
            self.pack = CLIPackRef(pack)
        case .duplicate(let pack, let similarity):
            self.init(path: path, status: .duplicate)
            duplicateOf = CLIPackRef(pack)
            self.similarity = similarity
        }
        format = result.format.rawValue
        skippedFiles = result.skippedFiles.map { CLISkippedFile(path: $0.path, reason: $0.reason.rawValue) }
        warnings = result.warnings.map(Self.describe)
    }

    init(path: String, error: Error) {
        let (reason, detail) = Self.reason(for: error)
        self.init(path: path, status: .skipped, reason: reason, detail: detail)
    }

    /// A stable code for an import failure, and its detail. thock-cli turns the code into text.
    static func reason(for error: Error) -> (code: String, detail: String?) {
        guard let importError = error as? SoundpackImportError else {
            return ("error", error.localizedDescription)
        }
        switch importError {
        case .notFound: return ("not_found", nil)
        case .unrecognizedFormat: return ("unrecognized_format", nil)
        case .invalidConfig(let file): return ("invalid_config", file)
        case .archiveTooLarge: return ("archive_too_large", nil)
        case .tooManyFiles: return ("too_many_files", nil)
        case .unsafeArchiveEntry(let entry): return ("unsafe_archive_entry", entry)
        case .extractionFailed: return ("extraction_failed", nil)
        case .noPlayableSounds: return ("no_playable_sounds", nil)
        case .writeFailed(let detail): return ("write_failed", detail)
        }
    }

    static func describe(_ warning: SoundpackImportWarning) -> String {
        switch warning {
        case .unmappedKeys(let keys): return "unmapped_keys: \(keys.joined(separator: ", "))"
        case .licenseUnknown: return "license_unknown"
        case .idReassigned(let from): return "id_reassigned: \(from)"
        case .additionalPacksIgnored(let count): return "additional_packs_ignored: \(count)"
        }
    }
}

struct CLIImportReport: Encodable, Equatable {
    var command = "import"
    let requestId: String
    /// True when every path was imported or found to be a duplicate
    let ok: Bool
    let results: [CLIImportEntry]

    init(requestId: String, results: [CLIImportEntry]) {
        self.requestId = requestId
        self.results = results
        ok = !results.isEmpty && results.allSatisfy { $0.status != .skipped }
    }
}

struct CLIRemoveReport: Encodable, Equatable {
    enum Status: String, Encodable {
        /// Moved to the Trash
        case removed
        case notFound = "not_found"
        case failed
    }

    var command = "remove"
    let requestId: String
    let ok: Bool
    let status: Status
    var pack: CLIPackRef?
    var detail: String?

    init(requestId: String, status: Status, pack: CLIPackRef? = nil, detail: String? = nil) {
        self.requestId = requestId
        self.status = status
        self.pack = pack
        self.detail = detail
        ok = status == .removed
    }
}

// MARK: - Result Store

/// The folder thock-cli reads command results from: one `<request-id>.json` per request,
/// written atomically so the CLI never reads half a file. The CLI deletes a result once
/// read; results it never collected are pruned after a day.
struct CLIResultStore {
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Thock/cli-results", isDirectory: true)

    static let staleAge: TimeInterval = 24 * 60 * 60

    struct InvalidRequestID: Error {}

    let directory: URL

    init(directory: URL = CLIResultStore.defaultDirectory) {
        self.directory = directory
    }

    func url(for requestID: String) -> URL {
        directory.appendingPathComponent("\(requestID).json")
    }

    @discardableResult
    func write<Report: Encodable>(_ report: Report, requestID: String) throws -> URL {
        guard PipeCommandParser.isValidRequestID(requestID) else { throw InvalidRequestID() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        pruneStale()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let destination = url(for: requestID)
        try encoder.encode(report).write(to: destination, options: .atomic)
        return destination
    }

    /// Removes result files older than `age` that no CLI came back for
    func pruneStale(olderThan age: TimeInterval = CLIResultStore.staleAge, now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        )) ?? []
        for file in files where file.pathExtension == "json" {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(modified) > age else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

// MARK: - Commands

/// The pack commands thock-cli sends over the pipe: `import` and `remove`. They touch the
/// disk and, for imports, decode audio, so run them off the main thread. Neither reloads the
/// sound engine; the caller does that on the main thread.
struct CLIPackCommands {
    let importer: SoundpackImporter
    /// Folders `import` may read from (see `PipeCommandParser.allowedImportURL`)
    let importRoots: [URL]
    /// How `remove` disposes of a pack folder. The app moves it to the Trash.
    let discard: (URL) throws -> Void

    init(importer: SoundpackImporter = SoundpackImporter(),
         importRoots: [URL] = PipeCommandParser.defaultImportRoots,
         discard: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.importer = importer
        self.importRoots = importRoots
        self.discard = discard
    }

    /// Imports each path in turn, so a pack imported earlier in the list counts when later
    /// ones are checked for duplicates
    func importPacks(paths: [String], force: Bool, requestID: String) -> CLIImportReport {
        let results = paths.map { path -> CLIImportEntry in
            guard let url = PipeCommandParser.allowedImportURL(path, roots: importRoots) else {
                Logger.cli.error("Refused import outside the home folder and /Volumes: \(path, privacy: .private)")
                return CLIImportEntry(path: path, status: .skipped, reason: "outside_allowed_folders")
            }
            do {
                return CLIImportEntry(path: path, result: try importer.importPack(from: url, force: force))
            } catch {
                Logger.cli.error("Import of \(path, privacy: .private) failed: \(String(describing: error), privacy: .public)")
                return CLIImportEntry(path: path, error: error)
            }
        }
        return CLIImportReport(requestId: requestID, results: results)
    }

    /// Removes the installed pack with this id. Returns the removed pack, so the caller can
    /// reload its category, with the report.
    func removePack(id: UUID, requestID: String) -> (report: CLIRemoveReport, removed: Soundpack?) {
        guard let installed = importer.installedPacks().first(where: { $0.config.id == id }) else {
            return (CLIRemoveReport(requestId: requestID, status: .notFound), nil)
        }
        let pack = installed.soundpack
        do {
            try discard(installed.folder)
        } catch {
            Logger.cli.error("Could not remove \(pack.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return (CLIRemoveReport(requestId: requestID, status: .failed, pack: CLIPackRef(pack),
                                    detail: error.localizedDescription), nil)
        }
        Logger.cli.info("Removed pack \(pack.name, privacy: .public)")
        return (CLIRemoveReport(requestId: requestID, status: .removed, pack: CLIPackRef(pack)), pack)
    }
}
