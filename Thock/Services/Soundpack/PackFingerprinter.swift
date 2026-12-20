import Foundation
import CryptoKit
import OSLog

/// Fingerprints Thock packs on disk and caches the result in their folder
enum PackFingerprinter {

    /// The key-down files a fingerprint samples: `default` first, then every other entry by
    /// name, each file once, at most `AudioFingerprint.maxSnippets`
    static func fingerprintFiles(of config: SoundpackConfig) -> [String] {
        let names = [KeyMapper.keyCodeNotFound] + config.sounds.keys.filter { $0 != KeyMapper.keyCodeNotFound }.sorted()
        var files: [String] = []
        for name in names {
            for file in config.sounds[name]?.down ?? [] where !files.contains(file) {
                files.append(file)
                if files.count == AudioFingerprint.maxSnippets { return files }
            }
        }
        return files
    }

    /// Every file the pack plays, each once, sorted
    static func audioFiles(of config: SoundpackConfig) -> [String] {
        Array(Set(config.sounds.values.flatMap { $0.down + $0.up })).sorted()
    }

    static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Digest over the contents of every file the pack plays, independent of file names
    static func audioDigest(packFolder: URL, config: SoundpackConfig) -> String {
        let digests = audioFiles(of: config).compactMap { file -> String? in
            guard let url = resolve(file, in: packFolder), let data = try? Data(contentsOf: url) else { return nil }
            return hexDigest(data)
        }.sorted()
        return hexDigest(Data(digests.joined(separator: "\n").utf8))
    }

    /// Digest of the name, size and modification date of every file the pack plays, cheap
    /// enough to check on every load. A file that is missing still counts, by name.
    static func audioStamp(packFolder: URL, config: SoundpackConfig) -> String {
        let lines = audioFiles(of: config).map { file -> String in
            guard let url = resolve(file, in: packFolder),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
                return "\(file)\t-"
            }
            let modified = values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            return "\(file)\t\(values.fileSize ?? -1)\t\(modified)"
        }
        return hexDigest(Data(lines.joined(separator: "\n").utf8))
    }

    static func compute(packFolder: URL, config: SoundpackConfig) -> AudioFingerprint {
        let snippets = fingerprintFiles(of: config).compactMap { file -> [Float]? in
            guard let url = resolve(file, in: packFolder), let audio = ImportAudio.decode(url: url) else { return nil }
            return AudioFingerprint.snippet(fromMono: ImportAudio.monoResampled(audio, to: AudioFingerprint.sampleRate))
        }
        return AudioFingerprint(snippets: snippets)
    }

    /// The pack's fingerprint and audio digest, from `fingerprint.json` when it is current
    /// (same config.json, and audio files of the same names, sizes and dates), otherwise
    /// computed and written there
    static func load(packFolder: URL) -> (config: SoundpackConfig, fingerprint: AudioFingerprint, audioDigest: String)? {
        let configURL = packFolder.appendingPathComponent("config.json")
        guard let configData = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(SoundpackConfig.self, from: configData) else { return nil }
        let configDigest = hexDigest(configData)
        let audioStamp = audioStamp(packFolder: packFolder, config: config)
        let cacheURL = packFolder.appendingPathComponent(FingerprintCache.fileName)

        if let data = try? Data(contentsOf: cacheURL),
           let cache = try? JSONDecoder().decode(FingerprintCache.self, from: data),
           cache.configDigest == configDigest,
           cache.audioStamp == audioStamp,
           let fingerprint = cache.fingerprint {
            return (config, fingerprint, cache.audioDigest)
        }

        let fingerprint = compute(packFolder: packFolder, config: config)
        let audioDigest = audioDigest(packFolder: packFolder, config: config)
        let cache = FingerprintCache(fingerprint: fingerprint, configDigest: configDigest,
                                     audioStamp: audioStamp, audioDigest: audioDigest)
        do {
            try JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        } catch {
            Logger.soundpacks.error("Couldn't cache fingerprint for \(packFolder.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        return (config, fingerprint, audioDigest)
    }

    /// A file named by a pack, nil if the name would leave the pack's folder
    static func resolve(_ relativePath: String, in folder: URL) -> URL? {
        guard SafePaths.isSafeRelativePath(relativePath) else { return nil }
        // Symlinks are resolved too, so a link inside a pack can't point outside it
        let url = folder.appendingPathComponent(relativePath).standardizedFileURL.resolvingSymlinksInPath()
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard url.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return nil }
        return url
    }
}

/// Checks on paths read from packs and archives
enum SafePaths {
    /// True for a relative path with no `..` component, not absolute and not empty
    static func isSafeRelativePath(_ path: String) -> Bool {
        let normalised = path.replacingOccurrences(of: "\\", with: "/")
        guard !normalised.isEmpty, !normalised.hasPrefix("/"), !normalised.contains("\0") else { return false }
        if normalised.count >= 2, normalised.dropFirst().first == ":" { return false }
        return !normalised.split(separator: "/").contains("..")
    }
}
