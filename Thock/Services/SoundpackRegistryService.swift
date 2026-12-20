import Foundation
import OSLog

private let manifestURL = "https://raw.githubusercontent.com/kamillobinski/thock-soundpacks/refs/heads/main/manifest.json"

@MainActor
final class SoundpackRegistryService: ObservableObject {
    @Published var keyboardEntries: [SoundpackRegistryEntry] = []
    @Published var mouseEntries: [SoundpackRegistryEntry] = []
    @Published var isLoading = false
    @Published var errorMessage: String? = nil
    @Published var downloadingIds: Set<UUID> = []
    @Published var installedIds: Set<UUID> = []
    @Published var customKeyboardSoundpacks: [Soundpack] = []
    @Published var customMouseSoundpacks: [Soundpack] = []
    
    init() {
        refreshInstalledIds()
    }
    
    /// Refreshes the cached registry ids in the background when they are missing or a day
    /// old, so packs installed from the registry show as such without opening Settings first.
    nonisolated static func refreshRegistryIdsIfStale(cache: RegistryManifestCache = RegistryManifestCache(),
                                                      maxAge: TimeInterval = 24 * 60 * 60) async {
        if let updated = cache.lastUpdated(), Date().timeIntervalSince(updated) < maxAge { return }
        do {
            guard let url = URL(string: manifestURL) else { return }
            let (data, _) = try await URLSession.shared.data(from: url)
            let manifest = try JSONDecoder().decode(SoundpackManifest.self, from: data)
            cache.save(ids: Set(manifest.soundpacks.keyboard.map(\.id) + manifest.soundpacks.mouse.map(\.id)))
            await MainActor.run {
                NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
            }
        } catch {
            Logger.soundpacks.notice("Registry ids not refreshed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func fetchManifest() async {
        isLoading = true
        errorMessage = nil
        
        do {
            guard let url = URL(string: manifestURL) else { throw URLError(.badURL) }
            let (data, _) = try await URLSession.shared.data(from: url)
            let manifest = try JSONDecoder().decode(SoundpackManifest.self, from: data)
            keyboardEntries = manifest.soundpacks.keyboard
            mouseEntries = manifest.soundpacks.mouse
            // Kept on disk so registry packs are still told apart from custom ones offline
            RegistryManifestCache().save(ids: Set(keyboardEntries.map(\.id) + mouseEntries.map(\.id)))
            refreshInstalledIds()
        } catch {
            errorMessage = error.localizedDescription
        }
        
        refreshCustomSoundpacks()
        isLoading = false
        NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
    }
    
    func install(_ entry: SoundpackRegistryEntry) async {
        guard !downloadingIds.contains(entry.id) else { return }
        downloadingIds.insert(entry.id)
        
        do {
            guard let downloadURL = URL(string: entry.download.url) else { throw URLError(.badURL) }
            
            let (tempURL, _) = try await URLSession.shared.download(from: downloadURL)
            
            let destination = customSoundsDirectory()
                .appendingPathComponent(entry.id.uuidString, isDirectory: true)
            
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", tempURL.path, destination.path]
            try process.run()
            process.waitUntilExit()
            
            try? FileManager.default.removeItem(at: tempURL)
            
            refreshInstalledIds()
            
            // Auto-select if this is the first soundpack of its category installed
            let db = SoundpackDatabase()
            let category = entry.category
            if db.getSoundpacks(for: category).count == 1,
               let soundpack = db.getSoundpack(by: entry.id) {
                if category == "mouse" {
                    SoundpackEngine.shared.applyMouse(soundpack: soundpack)
                } else {
                    SoundpackEngine.shared.applyKeyboard(soundpack: soundpack)
                }
            }
            
            NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
        } catch {
            Logger.soundpacks.error("Failed to install soundpack \(entry.metadata.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        
        downloadingIds.remove(entry.id)
    }
    
    func uninstall(_ entry: SoundpackRegistryEntry) {
        let folder = customSoundsDirectory().appendingPathComponent(entry.id.uuidString)
        try? FileManager.default.removeItem(at: folder)
        SoundpackUserStateStore.shared.removeState(for: entry.id)
        SoundpackEngine.shared.reloadAfterRemoval(for: entry.category)
        refreshInstalledIds()
        NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
    }
    
    func refreshInstalledIds() {
        let base = customSoundsDirectory()
        guard let subdirs = try? FileManager.default.contentsOfDirectory(
            at: base, includingPropertiesForKeys: nil
        ) else {
            installedIds = []
            return
        }
        installedIds = Set(subdirs.compactMap { UUID(uuidString: $0.lastPathComponent) })
    }
    
    func refreshCustomSoundpacks() {
        // Offline the manifest is empty: fall back to the ids of the last one fetched
        let liveIds = Set(keyboardEntries.map(\.id) + mouseEntries.map(\.id))
        let registryIds = liveIds.isEmpty ? RegistryManifestCache().load() : liveIds
        let allInstalled = SoundpackDatabase.loadInstalled()
        let custom = allInstalled.filter { !registryIds.contains($0.id) }
        customKeyboardSoundpacks = custom.filter { $0.category == "keyboard" }
        customMouseSoundpacks = custom.filter { $0.category == "mouse" }
    }
    
    /// Moves a pack the registry can't restore to the Trash, so a removal can be undone. Its
    /// user state (favourite, hidden, rename, last used) is kept for when it is put back.
    func uninstallCustom(_ soundpack: Soundpack) {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Thock")
        let folder = base.appendingPathComponent(soundpack.path)
        do {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        } catch {
            Logger.soundpacks.error("Could not move \(soundpack.name, privacy: .public) to the Trash: \(error.localizedDescription, privacy: .public)")
            return
        }
        SoundpackEngine.shared.reloadAfterRemoval(for: soundpack.category)
        refreshInstalledIds()
        refreshCustomSoundpacks()
        NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
    }
    
    private func customSoundsDirectory() -> URL {
        return CustomSoundpackHelper.getCustomSoundpackDirectory()
    }
}

extension Notification.Name {
    static let soundpackLibraryDidChange = Notification.Name("soundpackLibraryDidChange")
}
