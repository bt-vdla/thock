// End-to-end tests for SoundpackImporter: packs in each format are generated in a temporary
// folder (audio included) and imported into a temporary library, never the user's.

import Foundation
import Testing
@testable import Thock

struct SoundpackImporterTests {
    private let root: URL
    private let library: URL
    private let importer: SoundpackImporter

    init() throws {
        root = try ImportFixtures.temporaryFolder()
        library = root.appendingPathComponent("Soundpacks", isDirectory: true)
        importer = SoundpackImporter(libraryDirectory: library)
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func installedConfig(_ pack: Soundpack) throws -> SoundpackConfig {
        let url = library.appendingPathComponent(pack.id.uuidString).appendingPathComponent("config.json")
        return try JSONDecoder().decode(SoundpackConfig.self, from: Data(contentsOf: url))
    }

    /// A Mechvibes v2 "single" pack: a sprite with a click every 200 ms
    private func makeMechvibesPack(named folder: String, seeds: [UInt64]) throws -> URL {
        let pack = root.appendingPathComponent(folder, isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.sprite(seeds: seeds, spacingMs: 200, totalMs: Double(seeds.count) * 200),
                                to: pack.appendingPathComponent("sprite.wav"))
        let letters = ["KeyA", "KeyB", "KeyC", "KeyD", "KeyE", "KeyF", "KeyG", "KeyH"]
        var definitions = seeds.indices.map { index -> String in
            let key = index < letters.count ? letters[index] : "F\(index)"
            return #""\#(key)": {"timing": [[\#(index * 200), \#(index * 200 + 150)]]}"#
        }
        definitions.append(#""Space": {"timing": [[0, 150]]}"#)
        definitions.append(#""Enter": {"timing": [[90000, 90100]]}"#)
        try ImportFixtures.write("""
        {"config_version": "2", "name": "Test Switches", "author": "Tester", "definition_method": "single",
         "audio_file": "sprite.wav", "definitions": {\(definitions.joined(separator: ","))}}
        """, to: pack.appendingPathComponent("config.json"))
        try ImportFixtures.write("MIT License\n\nCopyright (c) 2025 Tester", to: pack.appendingPathComponent("LICENSE"))
        return pack
    }

    // MARK: - Mechvibes

    @Test func importsAMechvibesPack() throws {
        defer { cleanUp() }
        let source = try makeMechvibesPack(named: "mv", seeds: [1, 2, 3, 4])
        let result = try importer.importPack(from: source)
        let pack = try #require(result.importedPack)

        #expect(result.format == .mechvibes)
        #expect(pack.name == "Test Switches")
        #expect(pack.author == "Tester")
        #expect(pack.brand == "Mechvibes")
        let config = try installedConfig(pack)
        #expect(config.id == pack.id)
        #expect(config.license.type == "MIT")
        #expect(config.source == SoundpackSource(format: "mechvibes", originalName: "Test Switches", url: nil))
        let a = try #require(config.sounds["a"]?.down.first)
        #expect(a.hasSuffix(".wav"))
        // Space reuses KeyA's slice, so the identical WAV is written once
        #expect(config.sounds["space"]?.down == [a])
        #expect(config.sounds["default"]?.down.isEmpty == false)
        // The Enter slice lies past the end of the sprite
        #expect(config.sounds["enter"] == nil)
        #expect(result.skippedFiles.contains { $0.reason == .outOfRange })

        let folder = library.appendingPathComponent(pack.id.uuidString)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.contains("LICENSE.txt"))
        #expect(files.contains(FingerprintCache.fileName))
        #expect(files.filter { $0.hasSuffix(".wav") }.count == 4)
        #expect(!files.contains("sprite.wav"))
        #expect(ImportAudio.decode(url: folder.appendingPathComponent(a)) != nil)
    }

    @Test func refusesTheSamePackTwiceUnlessForced() throws {
        defer { cleanUp() }
        let source = try makeMechvibesPack(named: "mv", seeds: [1, 2, 3, 4])
        let first = try #require(try importer.importPack(from: source).importedPack)

        let again = try importer.importPack(from: source)
        #expect(again.importedPack == nil)
        #expect(again.duplicateOf == first)

        let forced = try importer.importPack(from: source, force: true)
        #expect(forced.importedPack != nil)
        #expect(importer.installedPacks().count == 2)
    }

    @Test func refusesTheSameSoundsUnderAnotherName() throws {
        defer { cleanUp() }
        _ = try importer.importPack(from: try makeMechvibesPack(named: "one", seeds: [1, 2, 3, 4]))
        // Same clicks, cut from a sprite in a different order
        let other = try makeMechvibesPack(named: "two", seeds: [4, 3, 2, 1])
        let result = try importer.importPack(from: other)
        #expect(result.duplicateOf != nil)
    }

    @Test func differentSoundsAreNotDuplicates() throws {
        defer { cleanUp() }
        _ = try importer.importPack(from: try makeMechvibesPack(named: "one", seeds: [1, 2, 3, 4]))
        let result = try importer.importPack(from: try makeMechvibesPack(named: "two", seeds: [21, 22, 23, 24]))
        #expect(result.importedPack != nil)
    }

    @Test func importsFromAZip() throws {
        defer { cleanUp() }
        let source = try makeMechvibesPack(named: "zipped", seeds: [5, 6, 7])
        let zip = root.appendingPathComponent("zipped.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", source.path, zip.path]
        try process.run()
        process.waitUntilExit()

        let result = try importer.importPack(from: zip)
        #expect(result.importedPack?.name == "Test Switches")
    }

    // MARK: - WayClick

    @Test func importsAWayClickPackAndReportsBrokenFiles() throws {
        defer { cleanUp() }
        let pack = root.appendingPathComponent("tealios_v2", isDirectory: true)
        for (index, name) in ["key1.wav", "space.wav", "enter.wav"].enumerated() {
            try ClickAudio.writeWAV(ClickAudio.click(seed: UInt64(40 + index), leadMs: 30), to: pack.appendingPathComponent(name))
        }
        try Data("garbage".utf8).write(to: pack.appendingPathComponent("broken.ogg"))
        try ImportFixtures.write("""
        {"defaults": ["key1.wav"], "mappings": {"30": "key1.wav", "57": "space.wav", "28": "enter.wav",
         "14": "broken.ogg", "15": "missing.wav", "272": "key1.wav"}}
        """, to: pack.appendingPathComponent("config.json"))

        let result = try importer.importPack(from: pack)
        let imported = try #require(result.importedPack)
        #expect(imported.name == "Tealios V2")
        #expect(imported.brand == "WayClick")
        #expect(result.skippedFiles.contains(.init(path: "broken.ogg", reason: .undecodable)))
        #expect(result.skippedFiles.contains(.init(path: "missing.wav", reason: .missing)))
        #expect(result.warnings.contains(.licenseUnknown))

        let config = try installedConfig(imported)
        #expect(config.license.type == "Unknown")
        #expect(config.sounds["space"]?.down.count == 1)
        #expect(config.sounds["backspace"] == nil)
        #expect(config.sounds["default"]?.down == config.sounds["a"]?.down)
    }

    // MARK: - LeanType

    @Test func importsALeanTypePack() throws {
        defer { cleanUp() }
        let pack = root.appendingPathComponent("deep", isDirectory: true)
        for (index, name) in ["k1", "k2", "space", "symbol"].enumerated() {
            try ClickAudio.writeWAV(ClickAudio.click(seed: UInt64(60 + index)), to: pack.appendingPathComponent("audio/\(name).wav"))
        }
        try ImportFixtures.write("""
        {"schemaVersion": 1, "id": "dev.test.deep", "name": "Deep", "author": "Lab", "license": "CC0-1.0",
         "sounds": {"keypress.default": {"files": ["audio/k1.wav", "audio/k2.wav"], "volume": 1.0},
                    "keypress.space": {"files": ["audio/space.wav"], "volume": 0.5},
                    "keypress.symbol": {"files": ["audio/symbol.wav"]}}}
        """, to: pack.appendingPathComponent("pack.json"))

        let result = try importer.importPack(from: pack)
        let imported = try #require(result.importedPack)
        let config = try installedConfig(imported)
        #expect(result.format == .leantype)
        #expect(config.license.type == "CC0-1.0")
        #expect(config.license.url == "https://spdx.org/licenses/CC0-1.0.html")
        #expect(config.sounds["default"]?.down.count == 2)
        #expect(config.sounds[";"]?.down == config.sounds["/"]?.down)
        #expect(config.source?.originalName == "dev.test.deep")
    }

    // MARK: - Thock format

    private func makeThockPack(named folder: String, id: UUID?, seed: UInt64) throws -> URL {
        let pack = root.appendingPathComponent(folder, isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.click(seed: seed), to: pack.appendingPathComponent("1.wav"))
        let idLine = id.map { #""id": "\#($0.uuidString)","# } ?? ""
        try ImportFixtures.write("""
        {\(idLine) "metadata": {"name": "Native \(seed)", "brand": "B", "author": "A", "category": "keyboard"},
         "license": {"type": "MIT", "url": ""}, "sounds": {"default": {"down": ["1.wav", "gone.wav"]}}}
        """, to: pack.appendingPathComponent("config.json"))
        return pack
    }

    @Test func copiesAThockPackAndGivesItAnIdWhenItHasNone() throws {
        defer { cleanUp() }
        let result = try importer.importPack(from: try makeThockPack(named: "clackety", id: nil, seed: 80))
        let imported = try #require(result.importedPack)
        #expect(result.format == .thock)
        #expect(imported.brand == "B")
        #expect(result.skippedFiles == [.init(path: "gone.wav", reason: .missing)])
        let folder = library.appendingPathComponent(imported.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("1.wav").path))
    }

    @Test func reassignsACollidingId() throws {
        defer { cleanUp() }
        let id = UUID()
        let first = try #require(try importer.importPack(from: try makeThockPack(named: "a", id: id, seed: 81)).importedPack)
        #expect(first.id == id)
        let second = try importer.importPack(from: try makeThockPack(named: "b", id: id, seed: 82))
        let imported = try #require(second.importedPack)
        #expect(imported.id != id)
        #expect(second.warnings.contains(.idReassigned(from: id.uuidString)))
    }

    // MARK: - Failures

    @Test func unknownFoldersAndFilesAreRefused() throws {
        defer { cleanUp() }
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(throws: SoundpackImportError.unrecognizedFormat) { try importer.importPack(from: empty) }
        #expect(throws: SoundpackImportError.notFound) {
            try importer.importPack(from: root.appendingPathComponent("nothing-here"))
        }
        let text = root.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        #expect(throws: SoundpackImportError.unrecognizedFormat) { try importer.importPack(from: text) }
    }

    @Test func packWithNoDecodableAudioIsRefused() throws {
        defer { cleanUp() }
        let pack = root.appendingPathComponent("silent", isDirectory: true)
        try ClickAudio.writeWAV([Float](repeating: 0, count: 4_410), to: pack.appendingPathComponent("quiet.wav"))
        try ImportFixtures.write(#"{"defaults": ["quiet.wav"], "mappings": {}}"#, to: pack.appendingPathComponent("config.json"))
        #expect(throws: SoundpackImportError.noPlayableSounds) { try importer.importPack(from: pack) }
        #expect(importer.installedPacks().isEmpty)
    }

    // MARK: - Review fixes

    @Test func packsOfAnotherCategoryAreNeverDuplicates() throws {
        defer { cleanUp() }
        _ = try #require(try importer.importPack(from: try makeThockPack(named: "keys", id: nil, seed: 90)).importedPack)
        // The same click as a mouse pack
        let mouse = root.appendingPathComponent("mouse", isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.click(seed: 90), to: mouse.appendingPathComponent("1.wav"))
        try ImportFixtures.write("""
        {"metadata": {"name": "Mouse", "brand": "B", "author": "A", "category": "mouse"},
         "license": {"type": "MIT", "url": ""}, "sounds": {"default": {"down": ["1.wav"]}}}
        """, to: mouse.appendingPathComponent("config.json"))
        let result = try importer.importPack(from: mouse)
        #expect(result.importedPack?.category == "mouse")
    }

    @Test func aMalformedSourceDoesNotStopAPackLoading() throws {
        let text = """
        {"id": "\(UUID().uuidString)", "metadata": {"name": "N", "brand": "B", "author": "A"},
         "license": {"type": "MIT", "url": ""}, "sounds": {"default": {"down": ["1.wav"]}},
         "source": "https://github.com/example/packs"}
        """
        let config = try JSONDecoder().decode(SoundpackConfig.self, from: Data(text.utf8))
        #expect(config.source == nil)
        #expect(config.metadata.name == "N")
        let partial = text.replacingOccurrences(of: #""https://github.com/example/packs""#, with: #"{"url": "x"}"#)
        #expect(try JSONDecoder().decode(SoundpackConfig.self, from: Data(partial.utf8)).source == nil)
    }

    @Test func replacedAudioIsFingerprintedAgain() throws {
        defer { cleanUp() }
        let pack = try #require(try importer.importPack(from: try makeThockPack(named: "p", id: nil, seed: 91)).importedPack)
        let folder = library.appendingPathComponent(pack.id.uuidString)
        let before = try #require(PackFingerprinter.load(packFolder: folder))

        // Same config, different recording (and a different size, so the stamp must change)
        try ClickAudio.writeWAV(ClickAudio.click(seed: 92, lengthMs: 150), to: folder.appendingPathComponent("1.wav"))
        let after = try #require(PackFingerprinter.load(packFolder: folder))
        #expect(after.audioDigest != before.audioDigest)
        #expect(AudioFingerprint.similarity(after.fingerprint, before.fingerprint) < 1)
    }

    @Test func findsALicenceAtTheRepositoryRoot() throws {
        defer { cleanUp() }
        let repo = root.appendingPathComponent("wayclick_soundpacks", isDirectory: true)
        let pack = repo.appendingPathComponent("packs/tealios", isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.click(seed: 93), to: pack.appendingPathComponent("key.wav"))
        try ImportFixtures.write(#"{"defaults": ["key.wav"], "mappings": {"30": "key.wav"}}"#,
                                 to: pack.appendingPathComponent("config.json"))
        try ImportFixtures.write("GNU GENERAL PUBLIC LICENSE\n   Version 2, June 1991\n",
                                 to: repo.appendingPathComponent("LICENSE"))

        #expect(SoundpackImporter.licenseFile(from: pack, upTo: repo)?.lastPathComponent == "LICENSE")
        #expect(SoundpackImporter.licenseFile(from: pack, upTo: pack) == nil)

        let result = try importer.importPack(from: repo)
        let imported = try #require(result.importedPack)
        #expect(!result.warnings.contains(.licenseUnknown))
        #expect(try installedConfig(imported).license.type == "GPL-2.0")
    }
}
