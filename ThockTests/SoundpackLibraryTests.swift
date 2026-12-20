// Tests for the soundpack library model: SoundpackUserStateStore (storage and migration
// defaults), SoundpackLibraryQuery (search, filters, sort), hidden packs in SoundpackCycle,
// RegistryManifestCache, SoundpackPreview and SoundpackLibraryStore with a temporary library.
// Audio is generated in code; no sound files are committed.

import Foundation
import Testing
@testable import Thock

// MARK: - Helpers

private enum LibraryFixtures {
    /// A throwaway defaults domain, removed by `cleanUp`
    static func defaults() -> (UserDefaults, String) {
        let suite = "ThockTests.SoundpackLibrary.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    static func cleanUp(_ defaults: UserDefaults, suite: String) {
        defaults.removePersistentDomain(forName: suite)
    }

    static func pack(_ name: String, brand: String = "Brand", author: String = "Author",
                     category: String = "keyboard", id: UUID = UUID()) -> Soundpack {
        Soundpack(id: id, name: name, brand: brand, author: author, category: category, path: "Soundpacks/\(id.uuidString)/")
    }

    static func item(_ name: String, brand: String = "Brand", author: String = "Author", category: String = "keyboard",
                     source: SoundpackSourceKind = .custom, state: SoundpackUserState = SoundpackUserState()) -> SoundpackLibraryItem {
        let pack = pack(name, brand: brand, author: author, category: category)
        return SoundpackLibraryItem(soundpack: pack, folder: URL(fileURLWithPath: "/tmp/\(pack.id.uuidString)"),
                                    source: source, importFormat: source == .imported ? "mechvibes" : nil, state: state)
    }

    /// Writes an installed pack with one generated key-down sample
    @discardableResult
    static func writePack(in library: URL, id: UUID = UUID(), name: String, category: String = "keyboard",
                          source: String? = nil) throws -> URL {
        let folder = library.appendingPathComponent(id.uuidString, isDirectory: true)
        let key = category == "mouse" ? "left" : "default"
        let sourceJSON = source.map { #", "source": {"format": "\#($0)", "originalName": "\#(name)"}"# } ?? ""
        let config = """
        {"id": "\(id.uuidString)",
         "metadata": {"name": "\(name)", "brand": "Brand", "author": "Author", "category": "\(category)"},
         "license": {"type": "MIT", "url": ""},
         "sounds": {"\(key)": {"down": ["down.wav"], "up": []}}\(sourceJSON)}
        """
        try ImportFixtures.write(config, to: folder.appendingPathComponent("config.json"))
        try ClickAudio.writeWAV(ClickAudio.click(seed: 7, lengthMs: 20), to: folder.appendingPathComponent("down.wav"))
        return folder
    }

    static func config(_ json: String) throws -> SoundpackConfig {
        try JSONDecoder().decode(SoundpackConfig.self, from: Data(json.utf8))
    }
}

// MARK: - User State

struct SoundpackUserStateStoreTests {
    @Test func missingStateReadsAsDefaults() {
        let (defaults, suite) = LibraryFixtures.defaults()
        defer { LibraryFixtures.cleanUp(defaults, suite: suite) }
        let store = SoundpackUserStateStore(defaults: defaults)

        let state = store.state(for: UUID())
        #expect(state == SoundpackUserState())
        #expect(!state.isFavorite && !state.isHidden && state.displayName == nil && state.lastUsed == nil)
        #expect(store.allStates().isEmpty)
    }

    @Test func partialAndMistypedEntriesFallBackToDefaults() {
        let (defaults, suite) = LibraryFixtures.defaults()
        defer { LibraryFixtures.cleanUp(defaults, suite: suite) }
        let favorite = UUID(), mistyped = UUID()
        defaults.set([
            favorite.uuidString.lowercased(): ["favorite": true],
            mistyped.uuidString: ["hidden": "yes", "displayName": 42, "lastUsed": "yesterday"],
            "not-a-uuid": ["favorite": true],
            UUID().uuidString: "not a dictionary",
        ], forKey: SoundpackUserStateStore.defaultsKey)

        let store = SoundpackUserStateStore(defaults: defaults)
        let states = store.allStates()
        #expect(states.count == 2)
        #expect(states[favorite] == SoundpackUserState(isFavorite: true))
        #expect(states[mistyped] == SoundpackUserState())
    }

    @Test func updatesRoundTripAndKeepUnknownFields() {
        let (defaults, suite) = LibraryFixtures.defaults()
        defer { LibraryFixtures.cleanUp(defaults, suite: suite) }
        let id = UUID()
        defaults.set([id.uuidString: ["futureField": 3]], forKey: SoundpackUserStateStore.defaultsKey)
        let store = SoundpackUserStateStore(defaults: defaults)
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        store.setFavorite(true, for: id)
        store.setHidden(true, for: id)
        store.setDisplayName("  My Pack  ", for: id)
        store.recordUse(of: id, at: date)

        #expect(store.state(for: id) == SoundpackUserState(isFavorite: true, isHidden: true, displayName: "My Pack", lastUsed: date))
        let raw = defaults.dictionary(forKey: SoundpackUserStateStore.defaultsKey)?[id.uuidString] as? [String: Any]
        #expect(raw?["futureField"] as? Int == 3)
        #expect(store.hiddenIds == [id])
        #expect(store.displayNames == [id: "My Pack"])
    }

    @Test func defaultStateRemovesTheEntry() {
        let (defaults, suite) = LibraryFixtures.defaults()
        defer { LibraryFixtures.cleanUp(defaults, suite: suite) }
        let id = UUID()
        let store = SoundpackUserStateStore(defaults: defaults)

        store.setFavorite(true, for: id)
        store.setDisplayName("Name", for: id)
        store.setFavorite(false, for: id)
        store.setDisplayName("   ", for: id)

        #expect(defaults.dictionary(forKey: SoundpackUserStateStore.defaultsKey)?.isEmpty == true)

        store.setHidden(true, for: id)
        store.removeState(for: id)
        #expect(store.allStates().isEmpty)
    }

    @Test func lowercaseKeyIsUpdatedInPlace() {
        let (defaults, suite) = LibraryFixtures.defaults()
        defer { LibraryFixtures.cleanUp(defaults, suite: suite) }
        let id = UUID()
        defaults.set([id.uuidString.lowercased(): ["favorite": true]], forKey: SoundpackUserStateStore.defaultsKey)
        let store = SoundpackUserStateStore(defaults: defaults)

        store.setHidden(true, for: id)

        #expect(defaults.dictionary(forKey: SoundpackUserStateStore.defaultsKey)?.count == 1)
        #expect(store.state(for: id) == SoundpackUserState(isFavorite: true, isHidden: true))
    }
}

// MARK: - Source

struct SoundpackSourceKindTests {
    @Test func registryIdWinsThenImportSourceThenCustom() {
        let id = UUID()
        let source = SoundpackSource(format: "mechvibes", originalName: "x", url: nil)
        #expect(SoundpackSourceKind.classify(id: id, importSource: source, registryIds: [id]) == .registry)
        #expect(SoundpackSourceKind.classify(id: id, importSource: source, registryIds: []) == .imported)
        #expect(SoundpackSourceKind.classify(id: id, importSource: nil, registryIds: [UUID()]) == .custom)
    }

    @Test func registryCacheRoundTripsAndToleratesMissingFile() throws {
        let folder = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = RegistryManifestCache(url: folder.appendingPathComponent("Thock/registry-manifest-ids.json"))
        #expect(cache.load().isEmpty)

        let ids: Set<UUID> = [UUID(), UUID()]
        cache.save(ids: ids)
        #expect(cache.load() == ids)

        try Data("garbage".utf8).write(to: cache.url)
        #expect(cache.load().isEmpty)
    }
}

// MARK: - Query

struct SoundpackLibraryQueryTests {
    @Test func searchMatchesEveryWordAcrossNameBrandAndAuthorIgnoringCaseAndAccents() {
        let renamed = LibraryFixtures.item("Original", brand: "Cherry", author: "Zoë",
                                           state: SoundpackUserState(displayName: "Café Blues"))
        let other = LibraryFixtures.item("Holy Panda", brand: "Drop", author: "Max")
        var query = SoundpackLibraryQuery()

        query.searchText = "cafe"
        #expect(query.apply(to: [renamed, other]).map(\.id) == [renamed.id])
        query.searchText = "original zoe"
        #expect(query.apply(to: [renamed, other]).map(\.id) == [renamed.id])
        query.searchText = "  drop   PANDA "
        #expect(query.apply(to: [renamed, other]).map(\.id) == [other.id])
        query.searchText = "cherry max"
        #expect(query.apply(to: [renamed, other]).isEmpty)
    }

    @Test func filtersByCategorySourceFavouritesAndHidden() {
        let keyboard = LibraryFixtures.item("K", source: .registry, state: SoundpackUserState(isFavorite: true))
        let mouse = LibraryFixtures.item("M", category: "mouse", source: .imported)
        let hidden = LibraryFixtures.item("H", source: .custom, state: SoundpackUserState(isHidden: true))
        let all = [keyboard, mouse, hidden]
        var query = SoundpackLibraryQuery()
        #expect(!query.isFiltering)
        #expect(query.apply(to: all).count == 3)

        query.category = .mouse
        #expect(query.apply(to: all).map(\.id) == [mouse.id])
        query.category = .keyboard
        #expect(Set(query.apply(to: all).map(\.id)) == [keyboard.id, hidden.id])

        query = SoundpackLibraryQuery(source: .imported)
        #expect(query.apply(to: all).map(\.id) == [mouse.id])

        query = SoundpackLibraryQuery(favoritesOnly: true)
        #expect(query.apply(to: all).map(\.id) == [keyboard.id])

        query = SoundpackLibraryQuery(includeHidden: false)
        #expect(query.isFiltering)
        #expect(!query.apply(to: all).contains { $0.id == hidden.id })
    }

    @Test func sortsByDisplayNameNaturally() {
        let b = LibraryFixtures.item("b pack")
        let a10 = LibraryFixtures.item("Pack 10")
        let a2 = LibraryFixtures.item("Pack 2")
        let renamed = LibraryFixtures.item("Zed", state: SoundpackUserState(displayName: "Alpha"))
        let sorted = SoundpackLibraryQuery(sort: .name).apply(to: [a10, b, renamed, a2])
        #expect(sorted.map(\.displayName) == ["Alpha", "b pack", "Pack 2", "Pack 10"])
    }

    @Test func sortsByRecentUseWithNeverUsedLastByName() {
        let old = LibraryFixtures.item("Old", state: SoundpackUserState(lastUsed: Date(timeIntervalSince1970: 100)))
        let new = LibraryFixtures.item("New", state: SoundpackUserState(lastUsed: Date(timeIntervalSince1970: 200)))
        let neverB = LibraryFixtures.item("B never")
        let neverA = LibraryFixtures.item("A never")
        let sorted = SoundpackLibraryQuery(sort: .recentlyUsed).apply(to: [neverB, old, neverA, new])
        #expect(sorted.map(\.displayName) == ["New", "Old", "A never", "B never"])
        #expect(SoundpackLibraryQuery.recent([neverB, old, new], limit: 1).map(\.displayName) == ["New"])
    }

    @Test func sortsByBrandThenAuthorThenName() {
        let z = LibraryFixtures.item("Z", brand: "Akko", author: "b")
        let y = LibraryFixtures.item("Y", brand: "Akko", author: "a")
        let x = LibraryFixtures.item("X", brand: "Zeal", author: "a")
        let w = LibraryFixtures.item("W", brand: "akko", author: "a")
        let sorted = SoundpackLibraryQuery(sort: .brand).apply(to: [x, z, y, w])
        #expect(sorted.map(\.displayName) == ["W", "Y", "Z", "X"])
    }
}

// MARK: - Cycle

struct SoundpackCycleHiddenTests {
    private let a = LibraryFixtures.pack("A", brand: "1")
    private let b = LibraryFixtures.pack("B", brand: "2")
    private let c = LibraryFixtures.pack("C", brand: "3")

    @Test func stepSkipsHiddenPacksBothWays() {
        let packs = [a, b, c]
        #expect(SoundpackCycle.step(from: a, in: packs, direction: .next, hidden: [b.id]) == c)
        #expect(SoundpackCycle.step(from: c, in: packs, direction: .previous, hidden: [b.id]) == a)
        #expect(SoundpackCycle.step(from: c, in: packs, direction: .next, hidden: [a.id]) == b)
    }

    @Test func hiddenCurrentPackMovesOnFromItsPlace() {
        #expect(SoundpackCycle.step(from: b, in: [a, b, c], direction: .next, hidden: [b.id]) == c)
        #expect(SoundpackCycle.step(from: b, in: [a, b, c], direction: .previous, hidden: [b.id]) == a)
    }

    @Test func onlyVisiblePackStaysPut() {
        #expect(SoundpackCycle.step(from: a, in: [a, b], direction: .next, hidden: [b.id]) == a)
    }

    @Test func allHiddenGivesNothingAndMissingCurrentGivesFirstVisible() {
        #expect(SoundpackCycle.step(from: a, in: [a, b], direction: .next, hidden: [a.id, b.id]) == nil)
        #expect(SoundpackCycle.step(from: nil, in: [a, b, c], direction: .next, hidden: [a.id]) == b)
    }

    @Test func orderFollowsDisplayNames() {
        let first = LibraryFixtures.pack("Zulu", brand: "Same", author: "x")
        let second = LibraryFixtures.pack("Alpha", brand: "Same", author: "x")
        let names = [first.id: "Aardvark"]
        #expect(SoundpackCycle.menuOrder([second, first], displayNames: names) == [first, second])
        #expect(SoundpackCycle.step(from: first, in: [first, second], direction: .next, displayNames: names) == second)
    }

    @Test func fallbackPrefersVisiblePacks() {
        #expect(SoundpackCycle.fallback(in: [c, a, b], hidden: [a.id]) == b)
        #expect(SoundpackCycle.fallback(in: [b, a], hidden: [a.id, b.id]) == a)
        #expect(SoundpackCycle.fallback(in: []) == nil)
    }
}

// MARK: - Preview

struct SoundpackPreviewTests {
    @Test func picksDefaultThenLeftThenFirstKeyByName() throws {
        let withDefault = try LibraryFixtures.config("""
        {"id": "\(UUID().uuidString)", "metadata": {"name": "n", "brand": "b", "author": "a"},
         "license": {"type": "MIT", "url": ""},
         "sounds": {"a": {"down": ["a.wav"]}, "default": {"down": ["", "d.wav"]}}}
        """)
        #expect(SoundpackPreview.sampleName(in: withDefault) == "d.wav")

        let mouse = try LibraryFixtures.config("""
        {"id": "\(UUID().uuidString)", "metadata": {"name": "n", "brand": "b", "author": "a", "category": "mouse"},
         "license": {"type": "MIT", "url": ""},
         "sounds": {"right": {"down": ["r.wav"]}, "left": {"down": ["l.wav"]}}}
        """)
        #expect(SoundpackPreview.sampleName(in: mouse) == "l.wav")

        let keysOnly = try LibraryFixtures.config("""
        {"id": "\(UUID().uuidString)", "metadata": {"name": "n", "brand": "b", "author": "a"},
         "license": {"type": "MIT", "url": ""},
         "sounds": {"space": {"down": ["s.wav"]}, "enter": {"down": []}, "backspace": {"up": ["u.wav"]}}}
        """)
        #expect(SoundpackPreview.sampleName(in: keysOnly) == "s.wav")
    }

    @Test func refusesSamplesOutsideThePack() throws {
        let config = try LibraryFixtures.config("""
        {"id": "\(UUID().uuidString)", "metadata": {"name": "n", "brand": "b", "author": "a"},
         "license": {"type": "MIT", "url": ""},
         "sounds": {"default": {"down": ["../../escape.wav"]}}}
        """)
        let pack = LibraryFixtures.pack("n")
        #expect(SoundpackPreview.sampleURL(for: pack, config: config) == nil)
    }
}

// MARK: - Store

@MainActor
struct SoundpackLibraryStoreTests {
    private final class Recorder {
        var selected: [UUID] = []
        var removedCategories: [String] = []
        var recycled: [URL] = []
        var uninstalled: [URL] = []
        var previewed: [UUID] = []
        var current: Soundpack?
    }

    private struct Setup {
        let library: URL
        let defaults: UserDefaults
        let suite: String
        let states: SoundpackUserStateStore
        let cache: RegistryManifestCache
        let recorder = Recorder()

        @MainActor func store() -> SoundpackLibraryStore {
            let recorder = recorder
            let actions = SoundpackLibraryStore.Actions(
                select: { recorder.selected.append($0.id); recorder.current = $0 },
                currentKeyboard: { recorder.current },
                currentMouse: { nil },
                reloadAfterRemoval: { recorder.removedCategories.append($0) },
                reveal: { _ in },
                recycle: { url in
                    recorder.recycled.append(url)
                    try FileManager.default.removeItem(at: url)
                },
                uninstall: { url in
                    recorder.uninstalled.append(url)
                    try FileManager.default.removeItem(at: url)
                },
                preview: { pack, _ in recorder.previewed.append(pack.id) },
                libraryDidChange: {}
            )
            return SoundpackLibraryStore(stateStore: states, registryCache: cache,
                                         importer: SoundpackImporter(libraryDirectory: library),
                                         actions: actions, observeChanges: false)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: library.deletingLastPathComponent())
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func setup() throws -> Setup {
        let root = try ImportFixtures.temporaryFolder()
        let (defaults, suite) = LibraryFixtures.defaults()
        return Setup(library: root.appendingPathComponent("Soundpacks", isDirectory: true),
                     defaults: defaults, suite: suite,
                     states: SoundpackUserStateStore(defaults: defaults),
                     cache: RegistryManifestCache(url: root.appendingPathComponent("registry-manifest-ids.json")))
    }

    @Test func listsPacksWithSourceAndState() throws {
        let setup = try setup()
        defer { setup.cleanUp() }
        let registryId = UUID(), importedId = UUID(), customId = UUID()
        try LibraryFixtures.writePack(in: setup.library, id: registryId, name: "Registry")
        try LibraryFixtures.writePack(in: setup.library, id: importedId, name: "Imported", source: "wayclick")
        try LibraryFixtures.writePack(in: setup.library, id: customId, name: "Custom", category: "mouse")
        setup.cache.save(ids: [registryId])
        setup.states.setFavorite(true, for: customId)

        let store = setup.store()
        #expect(store.items.count == 3)
        #expect(store.item(id: registryId)?.source == .registry)
        #expect(store.item(id: importedId)?.source == .imported)
        #expect(store.item(id: importedId)?.importFormat == "wayclick")
        #expect(store.item(id: customId)?.source == .custom)
        #expect(store.item(id: customId)?.isFavorite == true)

        store.query = SoundpackLibraryQuery(category: .keyboard, sort: .name)
        #expect(store.filteredItems.map(\.displayName) == ["Imported", "Registry"])
    }

    @Test func renameHideAndFavouriteKeepTheSelection() throws {
        let setup = try setup()
        defer { setup.cleanUp() }
        let id = UUID()
        try LibraryFixtures.writePack(in: setup.library, id: id, name: "Pack")
        let store = setup.store()
        let item = try #require(store.item(id: id))

        store.select(item)
        store.rename(item, to: "Renamed")
        store.setHidden(true, for: item)
        store.toggleFavorite(item)

        let updated = try #require(store.item(id: id))
        #expect(updated.displayName == "Renamed" && updated.isHidden && updated.isFavorite)
        #expect(store.currentKeyboardId == id)
        #expect(store.isCurrent(updated))

        store.rename(updated, to: "Pack")
        #expect(store.item(id: id)?.isRenamed == false)
    }

    @Test func deleteTrashesNonRegistryPacksAndUninstallsRegistryOnes() async throws {
        let setup = try setup()
        defer { setup.cleanUp() }
        let registryId = UUID(), customId = UUID()
        try LibraryFixtures.writePack(in: setup.library, id: registryId, name: "Registry")
        try LibraryFixtures.writePack(in: setup.library, id: customId, name: "Custom")
        setup.cache.save(ids: [registryId])
        setup.states.setFavorite(true, for: customId)
        setup.states.setHidden(true, for: registryId)
        let store = setup.store()
        store.select(try #require(store.item(id: customId)))

        let custom = try #require(store.item(id: customId))
        let removedCustom = await store.delete(custom)
        #expect(removedCustom)
        #expect(setup.recorder.recycled.map(\.lastPathComponent) == [customId.uuidString])
        #expect(setup.recorder.removedCategories == ["keyboard"])
        // Trashed packs keep their state, so Put Back restores them as they were
        #expect(setup.states.allStates()[customId]?.isFavorite == true)
        #expect(store.item(id: customId) == nil)

        let registry = try #require(store.item(id: registryId))
        let removedRegistry = await store.delete(registry)
        #expect(removedRegistry)
        #expect(setup.recorder.uninstalled.map(\.lastPathComponent) == [registryId.uuidString])
        // An uninstalled registry pack starts fresh when it is installed again
        #expect(setup.states.allStates()[registryId] == nil)
        // It was not the current pack, so the selection is left alone
        #expect(setup.recorder.removedCategories == ["keyboard"])
        #expect(store.items.isEmpty)
    }

    @Test func previewDoesNotSelectAndRecentListFollowsUse() throws {
        let setup = try setup()
        defer { setup.cleanUp() }
        let first = UUID(), second = UUID()
        try LibraryFixtures.writePack(in: setup.library, id: first, name: "First")
        try LibraryFixtures.writePack(in: setup.library, id: second, name: "Second")
        let store = setup.store()

        store.preview(try #require(store.item(id: second)))
        #expect(setup.recorder.previewed == [second])
        #expect(setup.recorder.selected.isEmpty)

        setup.states.recordUse(of: first, at: Date(timeIntervalSince1970: 10))
        setup.states.recordUse(of: second, at: Date(timeIntervalSince1970: 20))
        store.reloadStates()
        #expect(store.recentItems().map(\.id) == [second, first])
    }
}
