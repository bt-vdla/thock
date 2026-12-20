import Foundation
import AVFoundation
import OSLog

// MARK: - PCMSound

/// A decoded sound, ready for the render thread
final class PCMSound {
    /// Interleaved stereo, allocated once so the render thread reads it through a pointer
    let samples: UnsafeBufferPointer<Float>
    let frameCount: Int
    /// Rate the samples were recorded at, nil when they already match the output
    let sampleRate: Double?
    private var monoCache: UnsafeBufferPointer<Float>?
    private let monoLock = NSLock()

    init(data: [Float], frameCount: Int, sampleRate: Double? = nil) {
        let storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: max(data.count, 1))
        _ = storage.initialize(from: data)
        self.samples = UnsafeBufferPointer(start: storage.baseAddress, count: data.count)
        self.frameCount = frameCount
        self.sampleRate = sampleRate
    }

    deinit {
        samples.baseAddress.map { UnsafeMutablePointer(mutating: $0).deallocate() }
        monoCache?.baseAddress.map { UnsafeMutablePointer(mutating: $0).deallocate() }
    }

    /// Mono downmix fed to the spatial mixer, built on first use (never on the render thread)
    /// so it costs no memory while spatial audio is off or playing through speakers
    var mono: UnsafeBufferPointer<Float> {
        monoLock.lock()
        defer { monoLock.unlock() }
        if let monoCache { return monoCache }
        let downmix = SpatialMath.monoDownmix(interleavedStereo: Array(samples))
        let storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: max(downmix.count, 1))
        _ = storage.initialize(from: downmix)
        let mono = UnsafeBufferPointer(start: storage.baseAddress, count: downmix.count)
        monoCache = mono
        return mono
    }
}

// MARK: - SoundDecoder

/// Turns soundpack files into PCMSounds
enum SoundDecoder {
    /// Decodes a file to interleaved stereo float at the rate it was recorded at
    static func loadPCMSound(from url: URL) -> PCMSound? {
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let frameCount = UInt32(file.length)

            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                return nil
            }

            try file.read(into: buffer)

            // Convert to stereo Float32 array
            guard let pcmData = interleavedStereo(from: buffer) else {
                return nil
            }

            return PCMSound(data: pcmData, frameCount: Int(buffer.frameLength), sampleRate: format.sampleRate)

        } catch {
            Logger.audio.error("PCM decode failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Interleaved stereo from a deinterleaved float buffer: mono is duplicated to both sides,
    /// more than two channels keep the first two
    static func interleavedStereo(from buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let floatChannelData = buffer.floatChannelData else { return nil }

        let frameCount = Int(buffer.frameLength)
        let inputChannelCount = Int(buffer.format.channelCount)

        var stereoData: [Float] = []
        stereoData.reserveCapacity(frameCount * 2)

        if inputChannelCount == 1 {
            // Mono to stereo: duplicate channel
            let monoData = floatChannelData[0]
            for frame in 0..<frameCount {
                let sample = monoData[frame]
                stereoData.append(sample)  // Left
                stereoData.append(sample)  // Right
            }
        } else {
            // Stereo, or more than 2 channels: interleave the first two
            let leftData = floatChannelData[0]
            let rightData = floatChannelData[1]
            for frame in 0..<frameCount {
                stereoData.append(leftData[frame])   // Left
                stereoData.append(rightData[frame])  // Right
            }
        }

        return stereoData
    }

    /// Where a soundpack's files live: custom packs in Application Support, bundled ones in the app
    static func soundDirectory(for soundpack: Soundpack) -> URL? {
        let isCustom = soundpack.path.hasPrefix("Soundpacks/")
        let trimmedPath = soundpack.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if isCustom {
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Thock/\(trimmedPath)", isDirectory: true)
        } else {
            return Bundle.main.resourceURL?
                .appendingPathComponent(trimmedPath, isDirectory: true)
        }
    }
}

// MARK: - SoundpackPreview

/// Picks and decodes the sample the soundpack library plays to preview a pack that is not
/// in use, without touching the current pack's SoundLibrary
enum SoundpackPreview {
    /// The first key-down sample of the pack: `default`, then a mouse pack's `left`, then any
    /// other key in name order
    static func sampleName(in config: SoundpackConfig) -> String? {
        let preferred = ["default", "left"]
        let keys = preferred.filter { config.sounds[$0] != nil }
            + config.sounds.keys.filter { !preferred.contains($0) }.sorted()
        for key in keys {
            if let name = config.sounds[key]?.down.first(where: { !$0.isEmpty }) { return name }
        }
        return nil
    }

    /// The preview sample's file, nil when the pack has none or it would lie outside the pack
    static func sampleURL(for soundpack: Soundpack, config: SoundpackConfig) -> URL? {
        guard let name = sampleName(in: config),
              let directory = SoundDecoder.soundDirectory(for: soundpack) else { return nil }
        let root = directory.standardizedFileURL.path
        let url = directory.appendingPathComponent(name).standardizedFileURL
        guard url.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return nil }
        return url
    }

    /// Decodes the preview sample. Reads a file: call it off the main thread.
    static func loadSound(for soundpack: Soundpack, config: SoundpackConfig) -> PCMSound? {
        sampleURL(for: soundpack, config: config).flatMap(SoundDecoder.loadPCMSound(from:))
    }
}

// MARK: - SoundLibrary

/// The current soundpacks' decoded keyboard and mouse sounds. It does no synchronisation of its
/// own: SoundManager loads and reads it under its lifecycle lock.
final class SoundLibrary {
    private var keyboardSounds: [String: PCMSound] = [:]
    private var mouseSounds: [MouseButtonEvent: [PCMSound]] = [:]

    func keyboardSound(named name: String) -> PCMSound? {
        keyboardSounds[name]
    }

    /// One of the event's variants, picked at random
    func mouseSound(for event: MouseButtonEvent) -> PCMSound? {
        mouseSounds[event]?.randomElement()
    }

    var keyboardSoundCount: Int { keyboardSounds.count }

    /// Distinct recorded rates of the keyboard sounds, for diagnostics
    var keyboardSampleRates: [Double] {
        Set(keyboardSounds.values.compactMap(\.sampleRate)).sorted()
    }

    var mouseSoundCount: Int {
        mouseSounds.values.reduce(0) { $0 + $1.count }
    }

    /// Replaces the keyboard sounds with every .mp3 and .wav in the soundpack, keyed by file name
    func loadKeyboardSounds(for soundpack: Soundpack) {
        keyboardSounds.removeAll()

        guard let soundDirectory = SoundDecoder.soundDirectory(for: soundpack) else {
            Logger.audio.error("Sound directory not found for soundpack: '\(soundpack.name)'")
            return
        }

        do {
            let soundFiles = try FileManager.default.contentsOfDirectory(atPath: soundDirectory.path)
                .filter { $0.hasSuffix(".mp3") || $0.hasSuffix(".wav") }

            for file in soundFiles {
                let fileURL = soundDirectory.appendingPathComponent(file)
                if let pcmSound = SoundDecoder.loadPCMSound(from: fileURL) {
                    keyboardSounds[file] = pcmSound
                }
            }

            Logger.audio.info("Preloaded \(self.keyboardSounds.count) sounds for soundpack: '\(soundpack.name)'")
        } catch {
            Logger.audio.error("Failed to load sound files: \(error.localizedDescription)")
        }
    }

    /// Replaces the mouse sounds with a downloaded soundpack's.
    /// Config sounds keys: "left" (down/up arrays) and "right" (down/up arrays).
    func loadMouseSounds(for soundpack: Soundpack, config: SoundpackConfig) {
        mouseSounds.removeAll()

        guard let dir = SoundDecoder.soundDirectory(for: soundpack) else {
            Logger.audio.error("Mouse sound directory not found for soundpack: '\(soundpack.name)'")
            return
        }

        let mapping: [(MouseButtonEvent, String, Bool)] = [
            (.leftDown,  "left",  false),
            (.leftUp,    "left",  true),
            (.rightDown, "right", false),
            (.rightUp,   "right", true)
        ]

        for (event, key, isUp) in mapping {
            guard let keySound = config.sounds[key] else { continue }
            let fileNames = isUp ? keySound.up : keySound.down
            let sounds = fileNames.compactMap { SoundDecoder.loadPCMSound(from: dir.appendingPathComponent($0)) }
            if !sounds.isEmpty {
                mouseSounds[event] = sounds
            }
        }

        Logger.audio.info("Preloaded mouse sounds: \(self.mouseSounds.count) events for '\(soundpack.name)'")
    }
}
