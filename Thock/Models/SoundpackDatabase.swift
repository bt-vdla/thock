import Foundation
import OSLog

struct SoundpackDatabase {
    let soundpacks: [Soundpack]
    /// Packs whose config.json has an import `source`
    let importedIds: Set<UUID>
    
    init() {
        let loaded = SoundpackDatabase.loadInstalledWithSources()
        self.soundpacks = loaded.packs
        self.importedIds = loaded.importedIds
    }
    
    /// Where each pack came from, as the menu groups them (`SoundpackSourceKind.classify`)
    func sourceKinds(registryIds: Set<UUID> = RegistryManifestCache().load()) -> [UUID: SoundpackSourceKind] {
        Dictionary(soundpacks.map { pack in
            let kind: SoundpackSourceKind = registryIds.contains(pack.id)
                ? .registry : (importedIds.contains(pack.id) ? .imported : .custom)
            return (pack.id, kind)
        }, uniquingKeysWith: { first, _ in first })
    }
    
    func getSoundpack(by id: UUID) -> Soundpack? {
        soundpacks.first { $0.id == id }
    }
    
    func getSoundpacks(for category: String) -> [Soundpack] {
        soundpacks.filter { $0.category == category }
    }
    
    func getBrands(for category: String) -> [String] {
        Array(Set(soundpacks.filter { $0.category == category }.map { $0.brand })).sorted()
    }
    
    func getSoundpacks(for brand: String, category: String) -> [Soundpack] {
        soundpacks
            .filter { $0.brand == brand && $0.category == category }
            .sorted { $0.name < $1.name }
    }
    
    static func loadInstalled() -> [Soundpack] {
        loadInstalledWithSources().packs
    }
    
    private static func loadInstalledWithSources() -> (packs: [Soundpack], importedIds: Set<UUID>) {
        let basePath = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Thock/Soundpacks", isDirectory: true)
        
        guard FileManager.default.fileExists(atPath: basePath.path) else { return ([], []) }
        
        var result: [Soundpack] = []
        var imported: Set<UUID> = []
        
        do {
            let subdirs = try FileManager.default.contentsOfDirectory(
                at: basePath,
                includingPropertiesForKeys: nil
            ).filter { $0.hasDirectoryPath }
            
            for folderURL in subdirs {
                let configURL = folderURL.appendingPathComponent("config.json")
                guard let data = try? Data(contentsOf: configURL),
                      let config = try? JSONDecoder().decode(SoundpackConfig.self, from: data)
                else { continue }
                
                if config.source != nil { imported.insert(config.id) }
                result.append(Soundpack(
                    id: config.id,
                    name: config.metadata.name,
                    brand: config.metadata.brand,
                    author: config.metadata.author,
                    category: config.metadata.category,
                    path: "Soundpacks/\(folderURL.lastPathComponent)/"
                ))
            }
        } catch {
            Logger.engine.error("Failed to load soundpacks: \(error)")
        }
        
        return (result, imported)
    }
}
