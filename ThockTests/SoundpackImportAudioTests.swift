// Tests for the importer's audio shaping, WAV writing, fingerprint maths and archive checks.
// All audio is generated here; see SoundpackImportTestSupport.swift.

import Foundation
import Testing
@testable import Thock

struct ImportAudioTests {
    private func audio(_ samples: [Float], rate: Double = 1_000) -> DecodedAudio {
        DecodedAudio(channels: [samples], sampleRate: rate)
    }

    @Test func slicesByMillisecondsAndClampsTheEnd() throws {
        let source = audio((0..<100).map(Float.init))
        let cut = try #require(ImportAudio.slice(source, startMs: 10, endMs: 20))
        #expect(cut.channels[0] == (10..<20).map(Float.init))
        #expect(ImportAudio.slice(source, startMs: 90, endMs: 500)?.frameCount == 10)
        #expect(ImportAudio.slice(source, startMs: 100, endMs: 150) == nil)
    }

    @Test func trimsLeadingSilenceKeepingAShortPreRoll() {
        let samples = [Float](repeating: 0, count: 50) + [Float](repeating: 0.5, count: 50)
        let (trimmed, cut) = ImportAudio.trimLeadingSilence(audio(samples))
        // 2 ms at 1 kHz is two frames of pre-roll
        #expect(cut == 48)
        #expect(trimmed.frameCount == 52)
    }

    @Test func soundStartingAtOnceIsNotTrimmed() {
        let (_, cut) = ImportAudio.trimLeadingSilence(audio([Float](repeating: 0.5, count: 20)))
        #expect(cut == 0)
    }

    @Test func fadesBothEdges() {
        var shaped = audio([Float](repeating: 1, count: 100))
        ImportAudio.applyFades(&shaped, fadeIn: true, fadeOut: true)
        #expect(shaped.channels[0].first == 0)
        #expect(shaped.channels[0].last == 0)
        #expect(shaped.channels[0][50] == 1)
    }

    @Test func silenceIsDetected() {
        #expect(ImportAudio.isSilent(audio([Float](repeating: 0.0001, count: 100))))
        #expect(!ImportAudio.isSilent(audio([Float](repeating: 0.1, count: 100))))
        #expect(ImportAudio.isSilent(DecodedAudio(channels: [[]], sampleRate: 1_000)))
    }

    @Test func renderReportsWhyARefWasDropped() {
        let source = audio([Float](repeating: 0, count: 50) + [Float](repeating: 0.5, count: 50))
        #expect(ImportAudio.render(ImportSoundRef(file: "x", startMs: 0, endMs: 40), from: source).reason == .silent)
        #expect(ImportAudio.render(ImportSoundRef(file: "x", startMs: 200, endMs: 300), from: source).reason == .outOfRange)
        let kept = ImportAudio.render(ImportSoundRef(file: "x", startMs: 40, endMs: 100, gain: 0.5), from: source)
        #expect(kept.audio != nil)
        #expect(ImportAudio.peak(kept.audio!) <= 0.25 + 1e-6)
    }

    @Test func wavRoundTripsThroughAVAudioFile() throws {
        let folder = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let left = ClickAudio.click(seed: 1)
        let right = ClickAudio.click(seed: 2)
        let url = folder.appendingPathComponent("stereo.wav")
        try ImportAudio.wavData(DecodedAudio(channels: [left, right], sampleRate: 48_000)).write(to: url)

        let decoded = try #require(ImportAudio.decode(url: url))
        #expect(decoded.sampleRate == 48_000)
        #expect(decoded.channels.count == 2)
        #expect(decoded.frameCount == left.count)
        #expect(abs(decoded.channels[1][10] - right[10]) < 1e-3)
    }

    @Test func undecodableFileGivesNil() throws {
        let folder = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("broken.ogg")
        try Data("not audio".utf8).write(to: url)
        #expect(ImportAudio.decode(url: url) == nil)
    }

    @Test func resamplesToMono16k() {
        let source = DecodedAudio(channels: [[Float](repeating: 0.2, count: 48_000), [Float](repeating: 0.4, count: 48_000)],
                                  sampleRate: 48_000)
        let mono = ImportAudio.monoResampled(source, to: 16_000)
        #expect(abs(mono.count - 16_000) < 200)
        #expect(abs(mono[8_000] - 0.3) < 0.01)
    }
}

struct AudioFingerprintTests {
    private func noise(seed: UInt64, count: Int = AudioFingerprint.snippetLength) -> [Float] {
        var generator = SeededNoise(seed: seed)
        return (0..<count).map { _ in generator.next() }
    }

    @Test func snippetIsUnitNormAndFixedLength() throws {
        let snippet = try #require(AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: 3, leadMs: 20)))
        #expect(snippet.count == AudioFingerprint.snippetLength)
        let energy = snippet.reduce(0) { $0 + $1 * $1 }
        #expect(abs(energy - 1) < 1e-3)
        #expect(abs(snippet.reduce(0, +) / Float(snippet.count)) < 1e-4)
    }

    @Test func snippetSkipsSilentAndShortAudio() {
        #expect(AudioFingerprint.snippet(fromMono: [Float](repeating: 0, count: 2_000)) == nil)
        #expect(AudioFingerprint.snippet(fromMono: [Float](repeating: 0.5, count: 100)) == nil)
    }

    @Test func fftPeakMatchesDirectCorrelation() throws {
        let correlator = SnippetCorrelator()
        let a = try #require(AudioFingerprint.snippet(fromMono: noise(seed: 10, count: 1_000)))
        let b = try #require(AudioFingerprint.snippet(fromMono: noise(seed: 11, count: 1_000)))
        let fft = correlator.peak(correlator.spectrum(a), correlator.spectrum(b))
        #expect(abs(fft - AudioFingerprint.directCorrelationPeak(a, b)) < 1e-3)
        #expect(abs(correlator.peak(correlator.spectrum(a), correlator.spectrum(a)) - 1) < 1e-3)
    }

    @Test func shiftedCopyStillCorrelates() throws {
        let correlator = SnippetCorrelator()
        let click = ClickAudio.click(seed: 4)
        let a = try #require(AudioFingerprint.snippet(fromMono: click))
        // A small offset in the onset, as a re-encode might leave
        let shifted = [Float](repeating: 0, count: 7) + click.map { $0 * 0.6 }
        let b = try #require(AudioFingerprint.snippet(fromMono: shifted))
        #expect(correlator.peak(correlator.spectrum(a), correlator.spectrum(b)) > 0.95)
    }

    @Test func samePackIsADuplicateAndDifferentPacksAreNot() {
        let packA = AudioFingerprint(snippets: (0..<10).compactMap { AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: UInt64($0))) })
        let packB = AudioFingerprint(snippets: (100..<110).compactMap { AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: UInt64($0))) })
        // Half of A's samples plus others: A's half all have twins
        let mixed = AudioFingerprint(snippets: Array(packA.snippets.prefix(5)) + Array(packB.snippets.prefix(5)))
        #expect(AudioFingerprint.similarity(packA, packA) == 1)
        #expect(AudioFingerprint.similarity(packA, packB) < 0.5)
        #expect(!packA.isDuplicate(of: packB))
        #expect(mixed.isDuplicate(of: packA))
        #expect(AudioFingerprint.similarity(packA, AudioFingerprint(snippets: [])) == 0)
    }

    @Test func aPackOfOneOrTwoSamplesIsNotADuplicateOverOneMatch() {
        let keyboard = AudioFingerprint(snippets: (0..<40).compactMap { AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: UInt64($0))) })
        // A mouse pack whose left click happens to sound like one of the keys
        let mouse = AudioFingerprint(snippets: [keyboard.snippets[7], AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: 900))!])
        let single = AudioFingerprint(snippets: [keyboard.snippets[3]])
        #expect(!keyboard.isDuplicate(of: mouse))
        #expect(!mouse.isDuplicate(of: keyboard))
        #expect(!single.isDuplicate(of: keyboard))
        // Symmetric
        #expect(AudioFingerprint.similarity(keyboard, mouse) == AudioFingerprint.similarity(mouse, keyboard))
        // Three twins in a small pack are enough
        let small = AudioFingerprint(snippets: Array(keyboard.snippets.prefix(3)))
        #expect(small.isDuplicate(of: keyboard))
    }

    @Test func cacheRoundTrips() throws {
        let fingerprint = AudioFingerprint(snippets: (0..<3).compactMap { AudioFingerprint.snippet(fromMono: ClickAudio.click(seed: UInt64($0))) })
        let cache = FingerprintCache(fingerprint: fingerprint, configDigest: "c", audioStamp: "s", audioDigest: "a")
        let decoded = try JSONDecoder().decode(FingerprintCache.self, from: JSONEncoder().encode(cache))
        let restored = try #require(decoded.fingerprint)
        #expect(restored.snippets.count == 3)
        for (original, copy) in zip(fingerprint.snippets, restored.snippets) {
            #expect(zip(original, copy).allSatisfy { abs($0 - $1) < 1e-3 })
        }
        #expect(AudioFingerprint.similarity(fingerprint, restored) == 1)
    }
}

struct SoundpackArchiveTests {
    /// A central directory with one entry per name, as a zip writer would lay it out
    private func centralDirectory(_ entries: [(name: String, size: UInt32, mode: UInt32)]) -> Data {
        var data = Data()
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        for entry in entries {
            let name = Array(entry.name.utf8)
            append32(0x0201_4b50)
            append16(20); append16(20); append16(0); append16(0); append16(0); append16(0)
            append32(0); append32(entry.size); append32(entry.size)
            append16(UInt16(name.count)); append16(0); append16(0); append16(0); append16(0)
            append32(entry.mode << 16); append32(0)
            data.append(contentsOf: name)
        }
        return data
    }

    @Test func acceptsAnOrdinaryPack() throws {
        let directory = centralDirectory([("pack/", 0, 0o040755), ("pack/config.json", 100, 0o100644), ("pack/a.wav", 2_000, 0o100644)])
        let summary = try SoundpackArchive.inspectCentralDirectory(directory, entryCount: 3)
        #expect(summary == .init(fileCount: 2, totalUncompressedBytes: 2_100))
    }

    @Test func refusesZipSlipAbsolutePathsAndLinks() {
        for name in ["../evil.wav", "pack/../../evil", "/etc/passwd", "pack\\..\\evil", "C:/x"] {
            #expect(throws: SoundpackImportError.unsafeArchiveEntry(name)) {
                try SoundpackArchive.inspectCentralDirectory(centralDirectory([(name, 1, 0o100644)]), entryCount: 1)
            }
        }
        #expect(throws: SoundpackImportError.unsafeArchiveEntry("link")) {
            try SoundpackArchive.inspectCentralDirectory(centralDirectory([("link", 1, 0o120777)]), entryCount: 1)
        }
    }

    @Test func refusesHugeArchivesAndTooManyFiles() {
        #expect(throws: SoundpackImportError.archiveTooLarge) {
            try SoundpackArchive.inspectCentralDirectory(
                centralDirectory([("a", 150_000_000, 0o100644), ("b", 150_000_000, 0o100644)]), entryCount: 2)
        }
        #expect(throws: SoundpackImportError.tooManyFiles) {
            try SoundpackArchive.inspectCentralDirectory(
                centralDirectory((0..<5).map { ("f\($0)", 1, 0o100644) }), entryCount: 5, maxFiles: 4)
        }
    }

    @Test func findsTheEndRecord() throws {
        var tail = Data(repeating: 0, count: 10)
        tail += Data([0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 3, 0, 3, 0, 0x40, 0, 0, 0, 0x10, 0, 0, 0, 0, 0])
        let end = try SoundpackArchive.endOfCentralDirectory(inTail: tail)
        #expect(end == .init(entryCount: 3, size: 0x40, offset: 0x10))
        #expect(throws: SoundpackImportError.extractionFailed) {
            try SoundpackArchive.endOfCentralDirectory(inTail: Data(repeating: 1, count: 40))
        }
    }

    @Test func safeRelativePaths() {
        #expect(SafePaths.isSafeRelativePath("audio/a.wav"))
        #expect(SafePaths.isSafeRelativePath("caps lock.wav"))
        #expect(!SafePaths.isSafeRelativePath("../a.wav"))
        #expect(!SafePaths.isSafeRelativePath("/a.wav"))
        #expect(!SafePaths.isSafeRelativePath(""))
    }

    @Test func extractsARealZip() throws {
        let folder = try ImportFixtures.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pack = folder.appendingPathComponent("my_pack", isDirectory: true)
        try ImportFixtures.write("{}", to: pack.appendingPathComponent("config.json"))
        let zip = folder.appendingPathComponent("my_pack.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", pack.path, zip.path]
        try process.run()
        process.waitUntilExit()

        #expect(try SoundpackArchive.inspectZip(at: zip).fileCount == 1)
        let out = folder.appendingPathComponent("out", isDirectory: true)
        try SoundpackArchive.extractZip(at: zip, to: out)
        #expect(SoundpackArchive.packFolders(in: out).map(\.lastPathComponent) == ["my_pack"])
    }
}
