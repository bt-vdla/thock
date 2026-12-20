// Tests for SoundpackArchive's own zip extraction: entries are inflated with a cap at their
// declared size, and local headers must agree with the central directory. Zips are built in
// code (no archive files are committed).

import Foundation
import Testing
@testable import Thock

/// Writes minimal zips: a local header and data per entry, then the central directory.
/// CRCs are left zero; the extractor doesn't read them.
enum TestZip {
    struct Entry {
        var name: String
        var contents: Data
        var deflate = false
        /// The uncompressed size written in both headers, when it should lie
        var declaredSize: Int?
        /// The name written in the local header, when it should differ from the central one
        var localName: String?
    }

    static func make(_ entries: [Entry]) throws -> Data {
        var archive = Data()
        var directory = Data()
        func append16(_ value: Int, to data: inout Data) {
            withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) }
        }
        func append32(_ value: Int, to data: inout Data) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }

        for entry in entries {
            let payload = entry.deflate ? try (entry.contents as NSData).compressed(using: .zlib) as Data : entry.contents
            let method = entry.deflate ? 8 : 0
            let size = entry.declaredSize ?? entry.contents.count
            let name = Data(entry.name.utf8)
            let localName = Data((entry.localName ?? entry.name).utf8)
            let offset = archive.count

            append32(0x0403_4b50, to: &archive)
            append16(20, to: &archive); append16(0, to: &archive); append16(method, to: &archive)
            append16(0, to: &archive); append16(0, to: &archive)
            append32(0, to: &archive); append32(payload.count, to: &archive); append32(size, to: &archive)
            append16(localName.count, to: &archive); append16(0, to: &archive)
            archive.append(localName)
            archive.append(payload)

            append32(0x0201_4b50, to: &directory)
            append16(20, to: &directory); append16(20, to: &directory); append16(0, to: &directory)
            append16(method, to: &directory); append16(0, to: &directory); append16(0, to: &directory)
            append32(0, to: &directory); append32(payload.count, to: &directory); append32(size, to: &directory)
            append16(name.count, to: &directory); append16(0, to: &directory); append16(0, to: &directory)
            append16(0, to: &directory); append16(0, to: &directory)
            append32(entry.name.hasSuffix("/") ? 0o040755 << 16 : 0o100644 << 16, to: &directory)
            append32(offset, to: &directory)
            directory.append(name)
        }

        let directoryOffset = archive.count
        archive.append(directory)
        append32(0x0605_4b50, to: &archive)
        append16(0, to: &archive); append16(0, to: &archive)
        append16(entries.count, to: &archive); append16(entries.count, to: &archive)
        append32(directory.count, to: &archive); append32(directoryOffset, to: &archive)
        append16(0, to: &archive)
        return archive
    }
}

struct SoundpackArchiveExtractionTests {
    private let root: URL

    init() throws {
        root = try ImportFixtures.temporaryFolder()
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func extract(_ entries: [TestZip.Entry]) throws -> URL {
        let zip = root.appendingPathComponent("pack.zip")
        try TestZip.make(entries).write(to: zip)
        let destination = root.appendingPathComponent("out", isDirectory: true)
        try SoundpackArchive.extractZip(at: zip, to: destination)
        return destination
    }

    @Test func extractsStoredAndDeflatedEntries() throws {
        defer { cleanUp() }
        let text = Data(String(repeating: "thock ", count: 5_000).utf8)
        let out = try extract([
            .init(name: "pack/", contents: Data()),
            .init(name: "pack/config.json", contents: Data(#"{"a": 1}"#.utf8)),
            .init(name: "pack/notes.txt", contents: text, deflate: true),
            .init(name: "pack/empty.txt", contents: Data()),
        ])
        #expect(try Data(contentsOf: out.appendingPathComponent("pack/config.json")) == Data(#"{"a": 1}"#.utf8))
        #expect(try Data(contentsOf: out.appendingPathComponent("pack/notes.txt")) == text)
        #expect(try Data(contentsOf: out.appendingPathComponent("pack/empty.txt")).isEmpty)
    }

    @Test func stopsAnEntryThatInflatesPastItsDeclaredSize() throws {
        defer { cleanUp() }
        // 1 MB of zeros deflates to about 1 KB, and claims to be 1 KB
        let bomb = Data(count: 1_000_000)
        #expect(throws: SoundpackImportError.archiveTooLarge) {
            _ = try extract([.init(name: "bomb.wav", contents: bomb, deflate: true, declaredSize: 1_024)])
        }
        let written = (try? FileManager.default.attributesOfItem(
            atPath: root.appendingPathComponent("out/bomb.wav").path)[.size] as? Int) ?? 0
        #expect(written <= 1_024)
    }

    @Test func refusesAStoredEntryLongerThanDeclared() throws {
        defer { cleanUp() }
        #expect(throws: SoundpackImportError.archiveTooLarge) {
            _ = try extract([.init(name: "a.wav", contents: Data(count: 4_096), declaredSize: 16)])
        }
    }

    @Test func refusesAnEntryShorterThanDeclared() throws {
        defer { cleanUp() }
        #expect(throws: SoundpackImportError.extractionFailed) {
            _ = try extract([.init(name: "a.txt", contents: Data("short".utf8), deflate: true, declaredSize: 50)])
        }
    }

    @Test func refusesALocalHeaderNamingAnotherPath() throws {
        defer { cleanUp() }
        #expect(throws: SoundpackImportError.unsafeArchiveEntry("../x")) {
            _ = try extract([.init(name: "x", contents: Data("hi".utf8), localName: "../x")])
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("x").path))
    }

    @Test func writeEntryCapsOutputInChunks() throws {
        let original = Data((0..<200_000).map { UInt8($0 % 251) })
        let compressed = try (original as NSData).compressed(using: .zlib) as Data
        var collected = Data()
        try compressed.withUnsafeBytes { raw in
            try SoundpackArchive.writeEntry(raw, method: 8, expectedSize: original.count, chunkSize: 4_096) {
                #expect($0.count <= 4_096)
                collected.append($0)
            }
        }
        #expect(collected == original)

        var partial = 0
        #expect(throws: SoundpackImportError.archiveTooLarge) {
            try compressed.withUnsafeBytes { raw in
                try SoundpackArchive.writeEntry(raw, method: 8, expectedSize: 10_000, chunkSize: 4_096) { partial += $0.count }
            }
        }
        #expect(partial <= 10_000)
    }
}
