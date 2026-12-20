// SoundpackLibraryStore: the installed soundpacks with their user state, for the menu bar
// and settings UI to list, search and manage.
//
// Lists packs from the Soundpacks folder (via SoundpackImporter.installedPacks, which also
// reads an import's `source`), joins them with SoundpackUserStateStore, and classifies each
// as registry, imported or custom (RegistryManifestCache keeps the registry ids offline).
// Selection still goes through SoundpackEngine, which records when a pack was last used.
// Side effects sit in `Actions` so tests can run the store without touching the app.

import AppKit
import Combine
import Foundation
import OSLog

@MainActor
final class SoundpackLibraryStore: ObservableObject {
    /// Every installed pack, hidden ones included, in no particular order
    @Published private(set) var items: [SoundpackLibraryItem] = []
    /// Search, filters and sort for `filteredItems`
    @Published var query = SoundpackLibraryQuery()
    @Published private(set) var currentKeyboardId: UUID?
    @Published private(set) var currentMouseId: UUID?
    @Published private(set) var isImporting = false
    /// How far the running import is, nil when none is running
    @Published private(set) var importProgress: ImportProgress?
    /// A localized message for the last action that failed, cleared by the UI
    @Published var lastError: String?

    struct ImportProgress: Equatable {
        /// Packs finished so far
        let completed: Int
        let total: Int
    }

    // MARK: - Side Effects

    struct Actions {
        var select: (Soundpack) -> Void
        var currentKeyboard: () -> Soundpack?
        var currentMouse: () -> Soundpack?
        /// Picks another pack of the category after the current one was deleted
        var reloadAfterRemoval: (String) -> Void
        var reveal: (URL) -> Void
        /// Moves a folder to the Trash
        var recycle: (URL) async throws -> Void
        /// Deletes a registry pack's folder; the registry can install it again
        var uninstall: (URL) throws -> Void
        var preview: (Soundpack, SoundpackConfig) -> Void
        var libraryDidChange: () -> Void

        static let live = Actions(
            select: { pack in
                if pack.category == "mouse" {
                    SettingsEngine.shared.selectMouseSoundpack(pack)
                } else {
                    SettingsEngine.shared.selectKeyboardSoundpack(pack)
                }
            },
            currentKeyboard: { SoundpackEngine.shared.getCurrentKeyboardSoundpack() },
            currentMouse: { SoundpackEngine.shared.getCurrentMouseSoundpack() },
            reloadAfterRemoval: { SoundpackEngine.shared.reloadAfterRemoval(for: $0) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
            recycle: { url in
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    NSWorkspace.shared.recycle([url]) { _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            },
            uninstall: { try FileManager.default.removeItem(at: $0) },
            preview: { SoundManager.previewInBackground($0, config: $1) },
            libraryDidChange: { NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil) }
        )
    }

    private let stateStore: SoundpackUserStateStore
    private let registryCache: RegistryManifestCache
    private let importer: SoundpackImporter
    private let actions: Actions
    private var configs: [UUID: SoundpackConfig] = [:]
    private var cancellables: Set<AnyCancellable> = []

    init(stateStore: SoundpackUserStateStore = .shared,
         registryCache: RegistryManifestCache = RegistryManifestCache(),
         importer: SoundpackImporter = SoundpackImporter(),
         actions: Actions = .live,
         observeChanges: Bool = true) {
        self.stateStore = stateStore
        self.registryCache = registryCache
        self.importer = importer
        self.actions = actions
        reload()
        if observeChanges { observe() }
    }

    // MARK: - Lists

    /// `items` with `query` applied
    var filteredItems: [SoundpackLibraryItem] { query.apply(to: items) }

    /// Packs used before, most recent first, optionally of one category
    func recentItems(limit: Int = 5, category: String? = nil) -> [SoundpackLibraryItem] {
        SoundpackLibraryQuery.recent(items.filter { category == nil || $0.category == category }, limit: limit)
    }

    func item(id: UUID) -> SoundpackLibraryItem? {
        items.first { $0.id == id }
    }

    /// The licence from the pack's config.json, nil when the pack is no longer installed
    func license(for item: SoundpackLibraryItem) -> License? {
        configs[item.id]?.license
    }

    func isCurrent(_ item: SoundpackLibraryItem) -> Bool {
        item.id == (item.category == "mouse" ? currentMouseId : currentKeyboardId)
    }

    /// Re-reads the packs on disk, the registry cache and the user state
    func reload() {
        let registryIds = registryCache.load()
        let states = stateStore.allStates()
        let installed = importer.installedPacks()
        configs = Dictionary(installed.map { ($0.config.id, $0.config) }, uniquingKeysWith: { first, _ in first })
        items = installed.map { pack in
            SoundpackLibraryItem(
                soundpack: pack.soundpack,
                folder: pack.folder,
                source: .classify(id: pack.config.id, importSource: pack.config.source, registryIds: registryIds),
                importFormat: pack.config.source?.format,
                state: states[pack.config.id] ?? SoundpackUserState()
            )
        }
        refreshCurrent()
    }

    /// Picks up favourite, hidden, rename and last-used changes without re-reading packs
    func reloadStates() {
        let states = stateStore.allStates()
        let updated = items.map { item -> SoundpackLibraryItem in
            var item = item
            item.state = states[item.id] ?? SoundpackUserState()
            return item
        }
        if updated != items { items = updated }
    }

    private func refreshCurrent() {
        let keyboard = actions.currentKeyboard()?.id
        let mouse = actions.currentMouse()?.id
        if keyboard != currentKeyboardId { currentKeyboardId = keyboard }
        if mouse != currentMouseId { currentMouseId = mouse }
    }

    private func observe() {
        let center = NotificationCenter.default
        center.publisher(for: .soundpackLibraryDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
        center.publisher(for: .soundpackUserStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadStates() }
            .store(in: &cancellables)
        // Selection changes from the menu, shortcuts and thock-cli end in a settings refresh
        center.publisher(for: .settingsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshCurrent() }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    /// Makes the pack current for its category. Hidden packs can still be selected here.
    func select(_ item: SoundpackLibraryItem) {
        actions.select(item.soundpack)
        refreshCurrent()
        reloadStates()
    }

    func toggleFavorite(_ item: SoundpackLibraryItem) {
        stateStore.setFavorite(!stateFor(item).isFavorite, for: item.id)
        reloadStates()
    }

    /// Hides a pack from the menu bar and the next/previous shortcuts. It stays current if
    /// it is in use, and stays listed (and selectable) in settings.
    func setHidden(_ hidden: Bool, for item: SoundpackLibraryItem) {
        stateStore.setHidden(hidden, for: item.id)
        reloadStates()
    }

    /// Sets the name shown for the pack. An empty name, or the pack's own, removes the
    /// override. Selection is by id, so renaming never changes the current pack.
    func rename(_ item: SoundpackLibraryItem, to name: String?) {
        let normalized = SoundpackUserState.normalizedName(name)
        stateStore.setDisplayName(normalized == item.soundpack.name ? nil : normalized, for: item.id)
        reloadStates()
    }

    func revealInFinder(_ item: SoundpackLibraryItem) {
        actions.reveal(item.folder)
    }

    /// Plays one of the pack's key-down samples without changing the current pack
    func preview(_ item: SoundpackLibraryItem) {
        guard let config = configs[item.id] else {
            Logger.soundpacks.warning("No config to preview \(item.soundpack.name, privacy: .public)")
            return
        }
        actions.preview(item.soundpack, config)
    }

    /// Uninstalls a registry pack (the registry can bring it back) and moves any other pack
    /// to the Trash. If it was current, another pack of its category takes over.
    ///
    /// A registry pack's favourite, hidden flag, rename and last-used date are cleared, so a
    /// reinstall starts fresh. A trashed pack keeps them: the removal can be undone with Put
    /// Back, and the pack then returns exactly as it was.
    @discardableResult
    func delete(_ item: SoundpackLibraryItem) async -> Bool {
        let wasCurrent = isCurrent(item)
        do {
            if item.source == .registry {
                try actions.uninstall(item.folder)
            } else {
                try await actions.recycle(item.folder)
            }
        } catch {
            Logger.soundpacks.error("Could not remove \(item.soundpack.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            lastError = L10n.soundpackRemoveFailed(item.displayName)
            return false
        }
        Logger.soundpacks.info("Removed \(item.source.rawValue, privacy: .public) pack \(item.soundpack.name, privacy: .public)")
        if item.source == .registry {
            stateStore.removeState(for: item.id)
        }
        if wasCurrent {
            actions.reloadAfterRemoval(item.category)
        }
        reload()
        actions.libraryDidChange()
        return true
    }

    /// Imports pack folders or zips off the main thread, one after another so each is checked
    /// against the ones before it for duplicates. Returns one result per URL.
    @discardableResult
    func importPacks(from urls: [URL], force: Bool = false) async -> [Result<SoundpackImportResult, Error>] {
        isImporting = true
        defer {
            isImporting = false
            importProgress = nil
        }
        var results: [Result<SoundpackImportResult, Error>] = []
        for (index, url) in urls.enumerated() {
            importProgress = ImportProgress(completed: index, total: urls.count)
            do {
                results.append(.success(try await importer.importInBackground(from: url, force: force)))
            } catch {
                Logger.soundpacks.error("Import of \(url.lastPathComponent, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                lastError = L10n.soundpackImportFailed(url.lastPathComponent)
                results.append(.failure(error))
            }
        }
        reload()
        return results
    }

    /// The stored state, which may be newer than the item the UI passed in
    private func stateFor(_ item: SoundpackLibraryItem) -> SoundpackUserState {
        stateStore.state(for: item.id)
    }
}
