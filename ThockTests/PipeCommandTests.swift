// Tests for the thock-cli pipe: the token format, the command allowlist, the checks on
// request ids and import paths, and the import/remove commands with their result files.
// Packs are generated in a temporary folder (audio included) and imported into a temporary
// library, never the user's.

import Foundation
import Testing
@testable import Thock

struct PipeCommandParserTests {
    // MARK: - Tokens

    @Test func readsQuotedAndBareTokens() {
        #expect(PipeCommandParser.tokenize(#""set-enabled" "true""#) == ["set-enabled", "true"])
        #expect(PipeCommandParser.tokenize("set-enabled   true ") == ["set-enabled", "true"])
        #expect(PipeCommandParser.tokenize(#""import" "id" "/Users/me/My Packs/a b.zip""#)
                == ["import", "id", "/Users/me/My Packs/a b.zip"])
        #expect(PipeCommandParser.tokenize(#""a" "" "b""#) == ["a", "", "b"])
        #expect(PipeCommandParser.tokenize("") == [])
    }

    @Test func readsEscapesInsideQuotes() {
        #expect(PipeCommandParser.tokenize(#""say \"hi\"""#) == [#"say "hi""#])
        #expect(PipeCommandParser.tokenize(#""back\\slash""#) == [#"back\slash"#])
        #expect(PipeCommandParser.tokenize(#""two\nlines""#) == ["two\nlines"])
        // Outside quotes a backslash is just a character
        #expect(PipeCommandParser.tokenize(#"C:\path"#) == [#"C:\path"#])
    }

    @Test func refusesAnOpenQuote() {
        #expect(PipeCommandParser.tokenize(#""import" "/Users/me/pack"#) == nil)
        #expect(PipeCommandParser.tokenize(#""ends in \"#) == nil)
    }

    @Test func quotedTokensRoundTrip() {
        let tokens = ["import", #"/Users/me/"odd" name\ "#, "line\nbreak", "", "plain"]
        let line = tokens.map(PipeCommandParser.quote).joined(separator: " ")
        #expect(PipeCommandParser.tokenize(line) == tokens)
        #expect(PipeCommandParser.lines(in: line + "\n") == [line])
    }

    @Test func splitsCommandsByLine() {
        #expect(PipeCommandParser.lines(in: "\"a\"\n\n  \"b\" \"c\"  \r\n") == [#""a""#, #""b" "c""#])
    }

    @Test func onlyLineFeedsEndACommand() {
        // A carriage return, form feed or Unicode separator inside a token never splits it
        let raw = "\"import\" \"a\rb\u{2028}c\u{0C}d\u{85}e\"\n\"set-enabled\" \"true\"\n"
        let lines = PipeCommandParser.lines(in: Data(raw.utf8))
        #expect(lines.count == 2)
        #expect(PipeCommandParser.tokenize(lines[0]) == ["import", "a\rb\u{2028}c\u{0C}d\u{85}e"])
        // A line that isn't UTF-8 is dropped alone
        var data = Data("\"a\"\n".utf8)
        data.append(contentsOf: [0xFF, 0xFE, 0x0A])
        data.append(Data("\"b\"\n".utf8))
        #expect(PipeCommandParser.lines(in: data) == [#""a""#, #""b""#])
    }

    @Test func controlAndSeparatorCharactersAreEscapedAndRoundTrip() {
        let tokens = ["/Users/me/odd\rname.zip", "Icon\r", "tab\there", "sep\u{2028}\u{2029}", "nel\u{85}", "bell\u{07}",
                      "e\u{301}\\\u{301}", "emoji 🎹"]
        for token in tokens {
            let quoted = PipeCommandParser.quote(token)
            #expect(!quoted.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x85 || $0.value == 0x2028 || $0.value == 0x2029 })
        }
        let line = tokens.map(PipeCommandParser.quote).joined(separator: " ")
        #expect(PipeCommandParser.lines(in: Data((line + "\n").utf8)) == [line])
        #expect(PipeCommandParser.tokenize(line) == tokens)
        #expect(PipeCommandParser.quote("a\rb") == #""a\rb""#)
        #expect(PipeCommandParser.quote("\u{2028}") == #""\u2028""#)
        #expect(PipeCommandParser.tokenize(#""\u00e9""#) == ["é"])
        #expect(PipeCommandParser.tokenize(#""\u00g9""#) == nil)
    }

    // MARK: - Allowlist

    @Test func onlyKnownCommandsAreAllowed() {
        for command in ["set-soundpack", "set-enabled", "show-settings", "set-menu-bar-icon", "import", "remove"] {
            #expect(PipeCommandParser.allowedCommands.contains(command))
        }
        for command in ["rm", "Import", "IMPORT", "open", "", "import ", "sh"] {
            #expect(!PipeCommandParser.allowedCommands.contains(command))
        }
    }

    // MARK: - Request ids

    @Test func requestIdsMustBePlainUUIDs() {
        #expect(PipeCommandParser.isValidRequestID("0B7C6B8E-8F0E-4D43-9C0E-0A6F3C1D2E4F"))
        #expect(PipeCommandParser.isValidRequestID("0b7c6b8e-8f0e-4d43-9c0e-0a6f3c1d2e4f"))
        #expect(!PipeCommandParser.isValidRequestID("../../../../tmp/evil"))
        #expect(!PipeCommandParser.isValidRequestID("0B7C6B8E-8F0E-4D43-9C0E-0A6F3C1D2E4"))
        #expect(!PipeCommandParser.isValidRequestID("0B7C6B8E/8F0E-4D43-9C0E-0A6F3C1D2E4F"))
        #expect(!PipeCommandParser.isValidRequestID(""))
    }

    // MARK: - Import paths

    @Test func importPathsMustStayInsideAllowedFolders() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let allowed = root.appendingPathComponent("home", isDirectory: true)
        let outside = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: allowed.appendingPathComponent("My Packs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let roots = [allowed]

        let inside = allowed.appendingPathComponent("My Packs/pack one.zip").path
        #expect(PipeCommandParser.allowedImportURL(inside, roots: roots)?.lastPathComponent == "pack one.zip")
        #expect(PipeCommandParser.allowedImportURL(outside.path, roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL(allowed.path, roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL(allowed.path + "/../elsewhere", roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL("My Packs/pack.zip", roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL("~/pack.zip", roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL("/etc/passwd", roots: roots) == nil)
        #expect(PipeCommandParser.allowedImportURL(allowed.path + "/a\0b", roots: roots) == nil)

        // A link inside the allowed folder that leads out of it is refused
        let link = allowed.appendingPathComponent("sneaky")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(PipeCommandParser.allowedImportURL(link.appendingPathComponent("pack.zip").path, roots: roots) == nil)
    }

    @Test func defaultRootsAreHomeAndVolumes() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(PipeCommandParser.allowedImportURL(home.appendingPathComponent("Downloads/pack.zip").path) != nil)
        #expect(PipeCommandParser.allowedImportURL("/Volumes/USB Stick/pack.zip") != nil)
        #expect(PipeCommandParser.allowedImportURL("/Volumes") == nil)
        #expect(PipeCommandParser.allowedImportURL("/private/etc/hosts") == nil)
        #expect(PipeCommandParser.allowedImportURL("/Applications/Thock.app") == nil)
    }
}

struct CLIPackCommandsTests {
    private let root: URL
    private let sources: URL
    private let library: URL
    private let commands: CLIPackCommands
    private let requestID = "0B7C6B8E-8F0E-4D43-9C0E-0A6F3C1D2E4F"

    init() throws {
        root = try ImportFixtures.temporaryFolder()
        sources = root.appendingPathComponent("home", isDirectory: true)
        library = root.appendingPathComponent("Soundpacks", isDirectory: true)
        commands = CLIPackCommands(importer: SoundpackImporter(libraryDirectory: library),
                                   importRoots: [sources],
                                   discard: { try FileManager.default.removeItem(at: $0) },
                                   registryIds: { [] })
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// A Thock-format pack with one generated click, in a folder whose name has spaces
    private func makePack(named folder: String, seed: UInt64) throws -> URL {
        let pack = sources.appendingPathComponent(folder, isDirectory: true)
        try ClickAudio.writeWAV(ClickAudio.click(seed: seed), to: pack.appendingPathComponent("1.wav"))
        try ImportFixtures.write("""
        {"metadata": {"name": "CLI \(seed)", "brand": "B", "author": "A", "category": "keyboard"},
         "license": {"type": "MIT", "url": ""}, "sounds": {"default": {"down": ["1.wav", "gone.wav"]}}}
        """, to: pack.appendingPathComponent("config.json"))
        return pack
    }

    @Test func importsReportsDuplicatesAndSkips() throws {
        defer { cleanUp() }
        let pack = try makePack(named: "my pack", seed: 300).path
        let missing = sources.appendingPathComponent("not here.zip").path

        let report = commands.importPacks(paths: [pack, pack, missing, "/etc/hosts"], force: false, requestID: requestID)
        #expect(report.requestId == requestID)
        #expect(report.command == "import")
        #expect(!report.ok)
        #expect(report.results.map(\.status) == [.imported, .duplicate, .skipped, .skipped])

        let imported = report.results[0]
        #expect(imported.format == "thock")
        #expect(imported.pack?.name == "CLI 300")
        #expect(imported.skippedFiles == [CLISkippedFile(path: "gone.wav", reason: "missing")])
        #expect(report.results[1].duplicateOf?.id == imported.pack?.id)
        #expect(report.results[2].reason == "not_found")
        #expect(report.results[3].reason == "outside_allowed_folders")
        #expect(report.results[3].path == "/etc/hosts")
    }

    @Test func forceImportsADuplicate() throws {
        defer { cleanUp() }
        let pack = try makePack(named: "p", seed: 301).path
        #expect(commands.importPacks(paths: [pack], force: false, requestID: requestID).ok)
        let forced = commands.importPacks(paths: [pack], force: true, requestID: requestID)
        #expect(forced.ok)
        #expect(forced.results.first?.status == .imported)
        #expect(commands.importer.installedPacks().count == 2)
    }

    @Test func anEmptyImportIsNotOK() {
        #expect(!CLIImportReport(requestId: requestID, results: []).ok)
    }

    @Test func importErrorsHaveStableReasons() {
        let unrecognized = CLIImportEntry.reason(for: SoundpackImportError.unrecognizedFormat)
        #expect(unrecognized.code == "unrecognized_format")
        #expect(unrecognized.detail == nil)
        let unsafe = CLIImportEntry.reason(for: SoundpackImportError.unsafeArchiveEntry("../x"))
        #expect(unsafe.code == "unsafe_archive_entry")
        #expect(unsafe.detail == "../x")
        #expect(CLIImportEntry.describe(.unmappedKeys(["menu", "f20"])) == "unmapped_keys: menu, f20")
        #expect(CLIImportEntry.describe(.licenseUnknown) == "license_unknown")
    }

    @Test func removesAnInstalledPack() throws {
        defer { cleanUp() }
        let report = commands.importPacks(paths: [try makePack(named: "p", seed: 302).path], force: false, requestID: requestID)
        let id = try #require(report.results.first?.pack.flatMap { UUID(uuidString: $0.id) })

        let (removal, removed) = commands.removePack(id: id, requestID: requestID)
        #expect(removal.ok)
        #expect(removal.status == .removed)
        #expect(removal.trashed == true)
        #expect(removed?.pack.id == id)
        #expect(removed?.wasTrashed == true)
        #expect(commands.importer.installedPacks().isEmpty)

        let (again, none) = commands.removePack(id: id, requestID: requestID)
        #expect(again.status == .notFound)
        #expect(!again.ok)
        #expect(none == nil)
    }

    @Test func aFailedRemovalIsReported() throws {
        defer { cleanUp() }
        struct Refused: Error {}
        let report = commands.importPacks(paths: [try makePack(named: "p", seed: 303).path], force: false, requestID: requestID)
        let id = try #require(report.results.first?.pack.flatMap { UUID(uuidString: $0.id) })
        let stubborn = CLIPackCommands(importer: commands.importer, importRoots: [sources],
                                       discard: { _ in throw Refused() }, registryIds: { [] })

        let (removal, removed) = stubborn.removePack(id: id, requestID: requestID)
        #expect(removal.status == .failed)
        #expect(removed == nil)
        #expect(commands.importer.installedPacks().count == 1)
    }
}

extension CLIPackCommandsTests {
    @Test func removesARegistryPackTheWaySettingsDoes() throws {
        defer { cleanUp() }
        let report = commands.importPacks(paths: [try makePack(named: "p", seed: 304).path], force: false, requestID: requestID)
        let id = try #require(report.results.first?.pack.flatMap { UUID(uuidString: $0.id) })
        var trashed: [URL] = []
        var uninstalled: [URL] = []
        let registry = CLIPackCommands(importer: commands.importer, importRoots: [sources],
                                       discard: { trashed.append($0) },
                                       uninstall: { uninstalled.append($0); try FileManager.default.removeItem(at: $0) },
                                       registryIds: { [id] })

        let (removal, removed) = registry.removePack(id: id, requestID: requestID)
        #expect(removal.status == .removed)
        #expect(removal.trashed == false)
        #expect(removed?.source == .registry)
        #expect(removed?.wasTrashed == false)
        #expect(trashed.isEmpty)
        #expect(uninstalled.map(\.lastPathComponent) == [id.uuidString])
    }

    @Test func importReportsProgressAfterEachPath() throws {
        defer { cleanUp() }
        var calls = 0
        let missing = sources.appendingPathComponent("gone.zip").path
        _ = commands.importPacks(paths: [missing, "/etc/hosts"], force: false, requestID: requestID) { calls += 1 }
        #expect(calls == 2)
    }
}

struct CLIRequestHeartbeatTests {
    private let requestID = "1B7C6B8E-8F0E-4D43-9C0E-0A6F3C1D2E4F"

    @Test func keepsAProgressFileUntilTheResultIsWritten() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CLIResultStore(directory: root)
        let heartbeat = CLIRequestHeartbeat(requestID: requestID, total: 2, store: store, interval: 60)

        let progressURL = store.progressURL(for: requestID)
        var progress = try JSONDecoder().decode(CLIRequestProgress.self, from: Data(contentsOf: progressURL))
        #expect(progress == CLIRequestProgress(requestId: requestID, state: .queued, done: 0, total: 2))

        heartbeat.started()
        heartbeat.advance()
        progress = try JSONDecoder().decode(CLIRequestProgress.self, from: Data(contentsOf: progressURL))
        #expect(progress == CLIRequestProgress(requestId: requestID, state: .running, done: 1, total: 2))

        heartbeat.finish(with: CLIRemoveReport(requestId: requestID, status: .notFound))
        #expect(FileManager.default.fileExists(atPath: store.url(for: requestID).path))
        #expect(!FileManager.default.fileExists(atPath: progressURL.path))
        // Nothing writes the progress file again after the result
        heartbeat.advance()
        #expect(!FileManager.default.fileExists(atPath: progressURL.path))
    }
}

struct CLIResultStoreTests {
    private let requestID = "0B7C6B8E-8F0E-4D43-9C0E-0A6F3C1D2E4F"

    @Test func writesTheReportUnderItsRequestId() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CLIResultStore(directory: root.appendingPathComponent("cli-results"))
        let report = CLIImportReport(requestId: requestID, results: [
            CLIImportEntry(path: "/Users/me/a b.zip", status: .skipped, reason: "not_found"),
        ])

        let url = try store.write(report, requestID: requestID)
        #expect(url.lastPathComponent == "\(requestID).json")
        let json = try ImportFixtures.parse(String(decoding: Data(contentsOf: url), as: UTF8.self))
        #expect(json["requestId"] as? String == requestID)
        #expect(json["command"] as? String == "import")
        #expect(json["ok"] as? Bool == false)
        let entry = try #require((json["results"] as? [[String: Any]])?.first)
        #expect(entry["path"] as? String == "/Users/me/a b.zip")
        #expect(entry["status"] as? String == "skipped")
        #expect(entry["reason"] as? String == "not_found")
        #expect(entry["pack"] == nil)
    }

    @Test func refusesARequestIdThatIsNotAUUID() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CLIResultStore(directory: root.appendingPathComponent("cli-results"))
        #expect(throws: CLIResultStore.InvalidRequestID.self) {
            try store.write(CLIRemoveReport(requestId: "x", status: .notFound), requestID: "../escape")
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.json").path))
    }

    @Test func prunesResultsNobodyCollected() throws {
        let root = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CLIResultStore(directory: root)
        let old = root.appendingPathComponent("old.json")
        let oldProgress = root.appendingPathComponent("old.progress")
        try Data("{}".utf8).write(to: oldProgress)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * CLIResultStore.staleAge)],
                                              ofItemAtPath: oldProgress.path)
        let fresh = root.appendingPathComponent("fresh.json")
        try Data("{}".utf8).write(to: old)
        try Data("{}".utf8).write(to: fresh)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * CLIResultStore.staleAge)],
                                              ofItemAtPath: old.path)

        store.pruneStale()
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(!FileManager.default.fileExists(atPath: oldProgress.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
    }
}
