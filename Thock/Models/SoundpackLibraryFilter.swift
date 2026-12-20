// SoundpackLibraryFilter and SoundpackImportSummary: what Settings → Soundpacks filters the
// library by, and what it reports after an import.
//
// Pure values (no file system beyond checking what a dropped URL is, no singletons) so
// ThockTests can cover them. The views map them to localized text.

import Foundation

// MARK: - Filter

/// The settings library's filter menu. Each case sets the source, favourite and hidden parts
/// of a `SoundpackLibraryQuery`; search, category and sort are left alone.
enum SoundpackLibraryFilter: String, CaseIterable, Identifiable {
    case all
    case favorites
    case registry
    case imported
    /// Packs the user put in the Soundpacks folder themselves (`SoundpackSourceKind.custom`)
    case folder
    case hidden

    var id: String { rawValue }

    /// `query` with this filter applied. Every filter but `hidden` lists hidden packs too,
    /// so they can be found and shown in the menu again.
    func applied(to query: SoundpackLibraryQuery) -> SoundpackLibraryQuery {
        var query = query
        query.source = nil
        query.favoritesOnly = false
        query.hiddenOnly = false
        query.includeHidden = true
        switch self {
        case .all: break
        case .favorites: query.favoritesOnly = true
        case .registry: query.source = .registry
        case .imported: query.source = .imported
        case .folder: query.source = .custom
        case .hidden: query.hiddenOnly = true
        }
        return query
    }
}

// MARK: - Import Candidates

/// Splits dropped or chosen URLs into what the importer accepts (folders and `.zip` files)
/// and what it does not, so unsupported files are reported instead of failing one by one.
struct SoundpackImportCandidates: Equatable {
    let accepted: [URL]
    let rejected: [URL]

    init(_ urls: [URL]) {
        var accepted: [URL] = []
        var rejected: [URL] = []
        var seen = Set<URL>()
        for url in urls where seen.insert(url.standardizedFileURL).inserted {
            if Self.isImportable(url) {
                accepted.append(url)
            } else {
                rejected.append(url)
            }
        }
        self.accepted = accepted
        self.rejected = rejected
    }

    static func isImportable(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        return isDirectory.boolValue || url.pathExtension.lowercased() == "zip"
    }
}

// MARK: - Import Summary

/// What an import of several folders or zips did, for the result banner
struct SoundpackImportSummary: Equatable {
    struct Imported: Equatable, Identifiable {
        let id: UUID
        let name: String
        let file: String
    }

    struct Duplicate: Equatable, Identifiable {
        /// What was imported, so "Import anyway" can run it again with force
        let url: URL
        let existingId: UUID
        let existingName: String
        /// Share of matching samples, 0…1
        let similarity: Double

        var id: URL { url }
        var file: String { url.lastPathComponent }
    }

    struct Skipped: Equatable, Identifiable {
        /// The imported pack the file was left out of
        let packName: String
        let file: SoundpackImportSkippedFile

        var id: String { "\(packName)/\(file.path)" }
    }

    var imported: [Imported] = []
    var duplicates: [Duplicate] = []
    /// Names of files that could not be imported at all
    var failed: [String] = []
    /// Names of files that are neither a folder nor a zip
    var unsupported: [String] = []
    var skipped: [Skipped] = []

    init() {}

    /// Pairs `results` with the `urls` they came from (same order, as
    /// `SoundpackLibraryStore.importPacks` returns them)
    init(urls: [URL], results: [Result<SoundpackImportResult, Error>], rejected: [URL] = []) {
        for (url, result) in zip(urls, results) {
            switch result {
            case .failure:
                failed.append(url.lastPathComponent)
            case .success(let result):
                switch result.outcome {
                case .imported(let pack):
                    imported.append(Imported(id: pack.id, name: pack.name, file: url.lastPathComponent))
                    skipped += result.skippedFiles.map { Skipped(packName: pack.name, file: $0) }
                case .duplicate(let existing, let similarity):
                    duplicates.append(Duplicate(url: url, existingId: existing.id,
                                                existingName: existing.name, similarity: similarity))
                }
            }
        }
        unsupported = rejected.map(\.lastPathComponent)
    }

    var isEmpty: Bool {
        imported.isEmpty && duplicates.isEmpty && failed.isEmpty && unsupported.isEmpty && skipped.isEmpty
    }

    /// Whether anything went wrong or needs a decision, so the banner stays until dismissed
    var needsAttention: Bool {
        !duplicates.isEmpty || !failed.isEmpty || !unsupported.isEmpty || !skipped.isEmpty
    }

    /// This summary after its duplicates were imported again with force: the duplicates are
    /// replaced by what that run did, everything else is kept
    func resolvingDuplicates(with forced: SoundpackImportSummary) -> SoundpackImportSummary {
        var summary = self
        summary.imported += forced.imported
        summary.duplicates = forced.duplicates
        summary.failed += forced.failed
        summary.unsupported += forced.unsupported
        summary.skipped += forced.skipped
        return summary
    }
}
