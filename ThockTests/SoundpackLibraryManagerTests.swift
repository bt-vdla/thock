// Tests for the logic behind Settings → Soundpacks: the library filter menu, which dropped
// URLs are importable, the import summary (imported, duplicates with "Import anyway",
// failures, skipped files) and the store's import progress and licence lookup.
// Audio is generated in code; no sound files are committed.

import Foundation
import Testing
@testable import Thock

// MARK: - Helpers

private enum ManagerFixtures {
    static func item(_ name: String, category: String = "keyboard", source: SoundpackSourceKind = .custom,
                     favorite: Bool = false, hidden: Bool = false) -> SoundpackLibraryItem {
        let id = UUID()
        let pack = Soundpack(id: id, name: name, brand: "Brand", author: "Author", category: category,
                             path: "Soundpacks/\(id.uuidString)/")
        return SoundpackLibraryItem(soundpack: pack, folder: URL(fileURLWithPath: "/tmp/\(id.uuidString)"),
                                    source: source, importFormat: source == .imported ? "wayclick" : nil,
                                    state: SoundpackUserState(isFavorite: favorite, isHidden: hidden))
    }

    static func pack(_ name: String) -> Soundpack {
        let id = UUID()
        return Soundpack(id: id, name: name, brand: "Brand", author: "Author", category: "keyboard",
                         path: "Soundpacks/\(id.uuidString)/")
    }

    /// A Mechvibes v2 pack cut from a generated sprite; its Enter slice lies past the end,
    /// so importing it always skips one slice
    static func writeMechvibesPack(in root: URL, folder: String, seeds: [UInt64]) throws -> URL {
        let pack = root.appendingPathComponent(folder, isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.sprite(seeds: seeds, spacingMs: 200, totalMs: Double(seeds.count) * 200),
                                to: pack.appendingPathComponent("sprite.wav"))
        let keys = ["KeyA", "KeyB", "KeyC", "KeyD"]
        var definitions = seeds.indices.map { index in
            #""\#(keys[index % keys.count])": {"timing": [[\#(index * 200), \#(index * 200 + 150)]]}"#
        }
        definitions.append(#""Enter": {"timing": [[90000, 90100]]}"#)
        try ImportFixtures.write("""
        {"config_version": "2", "name": "Manager Switches", "author": "Tester", "definition_method": "single",
         "audio_file": "sprite.wav", "definitions": {\(definitions.joined(separator: ","))}}
        """, to: pack.appendingPathComponent("config.json"))
        try ImportFixtures.write("MIT License\n\nCopyright (c) 2025 Tester", to: pack.appendingPathComponent("LICENSE"))
        return pack
    }
}

// MARK: - Filter

struct SoundpackLibraryFilterTests {
    private let items = [
        ManagerFixtures.item("Registry", source: .registry),
        ManagerFixtures.item("Imported", source: .imported, favorite: true),
        ManagerFixtures.item("Folder", source: .custom, hidden: true),
        ManagerFixtures.item("Mouse", category: "mouse", source: .custom),
    ]

    private func names(_ filter: SoundpackLibraryFilter, category: SoundpackLibraryQuery.CategoryFilter = .keyboard) -> [String] {
        filter.applied(to: SoundpackLibraryQuery(category: category)).apply(to: items).map(\.displayName)
    }

    @Test func eachFilterPicksItsPacksWithinTheCategory() {
        #expect(names(.all) == ["Folder", "Imported", "Registry"])
        #expect(names(.favorites) == ["Imported"])
        #expect(names(.registry) == ["Registry"])
        #expect(names(.imported) == ["Imported"])
        #expect(names(.folder) == ["Folder"])
        #expect(names(.hidden) == ["Folder"])
        #expect(names(.folder, category: .mouse) == ["Mouse"])
        #expect(names(.hidden, category: .mouse).isEmpty)
    }

    @Test func switchingFilterClearsThePreviousOneAndKeepsSearchAndSort() {
        var query = SoundpackLibraryQuery(searchText: "reg", category: .keyboard, sort: .brand)
        query = SoundpackLibraryFilter.hidden.applied(to: query)
        query = SoundpackLibraryFilter.registry.applied(to: query)
        #expect(!query.hiddenOnly && !query.favoritesOnly && query.includeHidden)
        #expect(query.source == .registry)
        #expect(query.searchText == "reg" && query.sort == .brand && query.category == .keyboard)
        #expect(query.apply(to: items).map(\.displayName) == ["Registry"])

        let all = SoundpackLibraryFilter.all.applied(to: SoundpackLibraryQuery(category: .all))
        #expect(!all.isFiltering)
        #expect(SoundpackLibraryFilter.hidden.applied(to: SoundpackLibraryQuery()).isFiltering)
    }
}

// MARK: - Import Candidates

struct SoundpackImportCandidatesTests {
    @Test func acceptsFoldersAndZipsOnceAndRejectsTheRest() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Pack", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = root.appendingPathComponent("Pack.ZIP")
        let text = root.appendingPathComponent("notes.txt")
        try ImportFixtures.write("zip", to: zip)
        try ImportFixtures.write("text", to: text)
        let missing = root.appendingPathComponent("gone.zip")
        let web = try #require(URL(string: "https://example.com/pack.zip"))

        let candidates = SoundpackImportCandidates([folder, zip, text, folder, missing, web])
        #expect(candidates.accepted == [folder, zip])
        #expect(candidates.rejected == [text, missing, web])
        #expect(SoundpackImportCandidates([]).accepted.isEmpty)
    }
}

// MARK: - Import Summary

struct SoundpackImportSummaryTests {
    private struct Failure: Error {}

    @Test func sortsResultsIntoImportedDuplicatesFailedSkippedAndUnsupported() {
        let imported = ManagerFixtures.pack("New Pack")
        let existing = ManagerFixtures.pack("Old Pack")
        let skippedFile = SoundpackImportSkippedFile(path: "enter.wav", reason: .outOfRange)
        let urls = ["a.zip", "b", "c.zip"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        let results: [Result<SoundpackImportResult, Error>] = [
            .success(SoundpackImportResult(outcome: .imported(imported), format: .mechvibes,
                                           skippedFiles: [skippedFile], warnings: [])),
            .success(SoundpackImportResult(outcome: .duplicate(of: existing, similarity: 0.9), format: .thock,
                                           skippedFiles: [], warnings: [])),
            .failure(Failure()),
        ]

        let summary = SoundpackImportSummary(urls: urls, results: results,
                                             rejected: [URL(fileURLWithPath: "/tmp/readme.txt")])
        #expect(summary.imported == [.init(id: imported.id, name: "New Pack", file: "a.zip")])
        #expect(summary.duplicates.map(\.file) == ["b"])
        #expect(summary.duplicates.first?.existingId == existing.id)
        #expect(summary.duplicates.first?.existingName == "Old Pack")
        #expect(summary.duplicates.first?.similarity == 0.9)
        #expect(summary.failed == ["c.zip"])
        #expect(summary.unsupported == ["readme.txt"])
        #expect(summary.skipped == [.init(packName: "New Pack", file: skippedFile)])
        #expect(!summary.isEmpty && summary.needsAttention)
    }

    @Test func cleanImportNeedsNoAttentionAndEmptyIsEmpty() {
        let pack = ManagerFixtures.pack("Clean")
        let summary = SoundpackImportSummary(
            urls: [URL(fileURLWithPath: "/tmp/clean")],
            results: [.success(SoundpackImportResult(outcome: .imported(pack), format: .thock, skippedFiles: [], warnings: []))]
        )
        #expect(!summary.isEmpty && !summary.needsAttention)
        #expect(SoundpackImportSummary().isEmpty)
        #expect(SoundpackImportSummary(urls: [], results: []).isEmpty)
    }

    @Test func importAnywayReplacesDuplicatesWithTheForcedRun() {
        let first = ManagerFixtures.pack("First")
        let forcedPack = ManagerFixtures.pack("Forced")
        var original = SoundpackImportSummary()
        original.imported = [.init(id: first.id, name: "First", file: "first")]
        original.duplicates = [.init(url: URL(fileURLWithPath: "/tmp/dupe"), existingId: UUID(),
                                     existingName: "Existing", similarity: 1)]
        original.unsupported = ["notes.txt"]
        var forced = SoundpackImportSummary()
        forced.imported = [.init(id: forcedPack.id, name: "Forced", file: "dupe")]

        let resolved = original.resolvingDuplicates(with: forced)
        #expect(resolved.imported.map(\.name) == ["First", "Forced"])
        #expect(resolved.duplicates.isEmpty)
        #expect(resolved.unsupported == ["notes.txt"])
    }
}

// MARK: - Store

@MainActor
struct SoundpackLibraryManagerStoreTests {
    private func makeStore(library: URL, root: URL, defaults: UserDefaults) -> SoundpackLibraryStore {
        let actions = SoundpackLibraryStore.Actions(
            select: { _ in }, currentKeyboard: { nil }, currentMouse: { nil },
            reloadAfterRemoval: { _ in }, reveal: { _ in }, recycle: { _ in }, uninstall: { _ in },
            preview: { _, _ in }, libraryDidChange: {}
        )
        return SoundpackLibraryStore(
            stateStore: SoundpackUserStateStore(defaults: defaults),
            registryCache: RegistryManifestCache(url: root.appendingPathComponent("registry-manifest-ids.json")),
            importer: SoundpackImporter(libraryDirectory: library),
            actions: actions,
            observeChanges: false
        )
    }

    @Test func importSummaryFollowsDuplicatesAndImportAnyway() async throws {
        let root = try ImportFixtures.temporaryFolder()
        let suite = "ThockTests.SoundpackLibraryManager.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let library = root.appendingPathComponent("Soundpacks", isDirectory: true)
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        let source = try ManagerFixtures.writeMechvibesPack(in: sources, folder: "mv", seeds: [1, 2, 3, 4])
        let store = makeStore(library: library, root: root, defaults: defaults)

        let firstResults = await store.importPacks(from: [source])
        let first = SoundpackImportSummary(urls: [source], results: firstResults)
        #expect(first.imported.map(\.name) == ["Manager Switches"])
        #expect(first.skipped.contains { $0.file.reason == .outOfRange })
        #expect(store.importProgress == nil && !store.isImporting)

        let item = try #require(store.items.first)
        #expect(store.license(for: item)?.type.isEmpty == false)

        let secondResults = await store.importPacks(from: [source])
        let second = SoundpackImportSummary(urls: [source], results: secondResults)
        #expect(second.imported.isEmpty)
        #expect(second.duplicates.map(\.existingId) == [item.id])

        let forcedResults = await store.importPacks(from: second.duplicates.map(\.url), force: true)
        let resolved = second.resolvingDuplicates(with: SoundpackImportSummary(urls: [source], results: forcedResults))
        #expect(resolved.duplicates.isEmpty)
        #expect(resolved.imported.count == 1)
        #expect(store.items.count == 2)
    }

    @Test func failedImportIsReportedAndProgressCleared() async throws {
        let root = try ImportFixtures.temporaryFolder()
        let suite = "ThockTests.SoundpackLibraryManager.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let notAPack = root.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: notAPack, withIntermediateDirectories: true)
        let store = makeStore(library: root.appendingPathComponent("Soundpacks", isDirectory: true),
                              root: root, defaults: defaults)

        let results = await store.importPacks(from: [notAPack])
        let summary = SoundpackImportSummary(urls: [notAPack], results: results)
        #expect(summary.failed == ["Empty"])
        #expect(summary.needsAttention)
        #expect(store.importProgress == nil && !store.isImporting)
        #expect(store.items.isEmpty)
    }
}
