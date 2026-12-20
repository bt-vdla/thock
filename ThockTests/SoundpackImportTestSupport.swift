// Shared helpers for the soundpack importer tests: generated click audio (no audio files are
// committed), temporary folders and the JSON fixtures in Fixtures/SoundpackImport.

import Foundation
@testable import Thock

enum ImportFixtures {
    /// A JSON fixture from ThockTests/Fixtures/SoundpackImport
    static func json(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/SoundpackImport/\(name)")
        return try object(Data(contentsOf: url))
    }

    static func parse(_ text: String) throws -> [String: Any] {
        try object(Data(text.utf8))
    }

    struct NotAnObject: Error {}

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NotAnObject() }
        return object
    }

    /// A fresh temporary folder, removed by the caller
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThockImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}

/// Deterministic noise, so a "switch" sounds the same every run
struct SeededNoise {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }

    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float(Int64(bitPattern: state >> 11) % 2_000_001 - 1_000_000) / 1_000_000
    }
}

enum ClickAudio {
    static let sampleRate: Double = 44_100

    /// A key click: decaying noise burst after `leadMs` of silence
    static func click(seed: UInt64, lengthMs: Double = 120, leadMs: Double = 0) -> [Float] {
        var noise = SeededNoise(seed: seed)
        let lead = Int(leadMs * sampleRate / 1000)
        let count = Int(lengthMs * sampleRate / 1000)
        var samples = [Float](repeating: 0, count: lead)
        for index in 0..<count {
            let envelope = Float(exp(-Double(index) / (sampleRate * 0.015)))
            samples.append(noise.next() * 0.8 * envelope)
        }
        return samples
    }

    /// Clicks laid out at the given millisecond offsets, like a Mechvibes sprite
    static func sprite(seeds: [UInt64], spacingMs: Double, totalMs: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(totalMs * sampleRate / 1000))
        for (index, seed) in seeds.enumerated() {
            let start = Int(Double(index) * spacingMs * sampleRate / 1000)
            for (offset, value) in click(seed: seed).enumerated() where start + offset < samples.count {
                samples[start + offset] = value
            }
        }
        return samples
    }

    static func writeWAV(_ samples: [Float], to url: URL, sampleRate: Double = sampleRate) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ImportAudio.wavData(DecodedAudio(channels: [samples], sampleRate: sampleRate)).write(to: url)
    }
}
