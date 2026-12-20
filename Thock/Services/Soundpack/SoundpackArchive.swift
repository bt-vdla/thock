import Foundation

/// Safe handling of pack archives and folders: a zip's central directory is checked for
/// unsafe paths, links and size before anything is extracted, and the extracted tree is
/// checked again afterwards.
enum SoundpackArchive {

    struct ZipSummary: Equatable {
        let fileCount: Int
        let totalUncompressedBytes: Int64
    }

    struct EndOfCentralDirectory: Equatable {
        let entryCount: Int
        let size: Int
        let offset: Int
    }

    private static let endSignature: UInt32 = 0x0605_4b50
    private static let entrySignature: UInt32 = 0x0201_4b50

    // MARK: - Zip parsing (pure)

    /// The end-of-central-directory record in the last bytes of a zip. Zip64 archives are
    /// refused as too large: no soundpack needs one.
    static func endOfCentralDirectory(inTail tail: Data) throws -> EndOfCentralDirectory {
        let bytes = [UInt8](tail)
        guard bytes.count >= 22 else { throw SoundpackImportError.extractionFailed }
        var index = bytes.count - 22
        while index >= 0 {
            if read32(bytes, index) == endSignature {
                let count = Int(read16(bytes, index + 10))
                let size = Int(read32(bytes, index + 12))
                let offset = Int(read32(bytes, index + 16))
                if count == 0xFFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
                    throw SoundpackImportError.archiveTooLarge
                }
                return EndOfCentralDirectory(entryCount: count, size: size, offset: offset)
            }
            index -= 1
        }
        throw SoundpackImportError.extractionFailed
    }

    /// Checks every central directory entry: relative paths only, no `..`, no symlinks,
    /// and within the file count and size limits
    static func inspectCentralDirectory(_ data: Data, entryCount: Int,
                                        maxFiles: Int = SoundpackImportLimits.maxFileCount,
                                        maxBytes: Int64 = SoundpackImportLimits.maxTotalBytes) throws -> ZipSummary {
        guard entryCount <= maxFiles else { throw SoundpackImportError.tooManyFiles }
        let bytes = [UInt8](data)
        var index = 0
        var files = 0
        var total: Int64 = 0
        for _ in 0..<entryCount {
            guard index + 46 <= bytes.count, read32(bytes, index) == entrySignature else {
                throw SoundpackImportError.extractionFailed
            }
            let uncompressed = read32(bytes, index + 24)
            let nameLength = Int(read16(bytes, index + 28))
            let extraLength = Int(read16(bytes, index + 30))
            let commentLength = Int(read16(bytes, index + 32))
            let attributes = read32(bytes, index + 38)
            guard index + 46 + nameLength <= bytes.count else { throw SoundpackImportError.extractionFailed }
            let name = String(decoding: bytes[(index + 46)..<(index + 46 + nameLength)], as: UTF8.self)

            guard SafePaths.isSafeRelativePath(name) else { throw SoundpackImportError.unsafeArchiveEntry(name) }
            let mode = (attributes >> 16) & 0o170000
            if mode == 0o120000 { throw SoundpackImportError.unsafeArchiveEntry(name) }
            if uncompressed == 0xFFFF_FFFF { throw SoundpackImportError.archiveTooLarge }

            if !name.hasSuffix("/") { files += 1 }
            total += Int64(uncompressed)
            guard files <= maxFiles else { throw SoundpackImportError.tooManyFiles }
            guard total <= maxBytes else { throw SoundpackImportError.archiveTooLarge }
            index += 46 + nameLength + extraLength + commentLength
        }
        return ZipSummary(fileCount: files, totalUncompressedBytes: total)
    }

    /// Reads and checks a zip's central directory from disk
    static func inspectZip(at url: URL) throws -> ZipSummary {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        guard Int64(size) <= SoundpackImportLimits.maxTotalBytes else { throw SoundpackImportError.archiveTooLarge }
        let tailLength = min(size, 22 + 0xFFFF)
        try handle.seek(toOffset: UInt64(size - tailLength))
        let tail = try handle.read(upToCount: tailLength) ?? Data()
        let end = try endOfCentralDirectory(inTail: tail)
        guard end.offset + end.size <= size else { throw SoundpackImportError.extractionFailed }
        try handle.seek(toOffset: UInt64(end.offset))
        let directory = try handle.read(upToCount: end.size) ?? Data()
        return try inspectCentralDirectory(directory, entryCount: end.entryCount)
    }

    // MARK: - Extraction

    /// Extracts a checked zip into `destination` with ditto, then checks what came out
    static func extractZip(at url: URL, to destination: URL) throws {
        _ = try inspectZip(at: url)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", url.path, destination.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SoundpackImportError.extractionFailed }
        _ = try checkTree(at: destination, removingLinks: true)
    }

    /// Counts the files under a folder against the import limits. Symlinks are removed
    /// (extracted archives) or rejected (user folders are only read, never followed).
    @discardableResult
    static func checkTree(at root: URL, removingLinks: Bool) throws -> ZipSummary {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            throw SoundpackImportError.notFound
        }
        var files = 0
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                if removingLinks { try FileManager.default.removeItem(at: url) }
                continue
            }
            guard values.isRegularFile == true else { continue }
            files += 1
            total += Int64(values.fileSize ?? 0)
            guard files <= SoundpackImportLimits.maxFileCount else { throw SoundpackImportError.tooManyFiles }
            guard total <= SoundpackImportLimits.maxTotalBytes else { throw SoundpackImportError.archiveTooLarge }
        }
        return ZipSummary(fileCount: files, totalUncompressedBytes: total)
    }

    // MARK: - Finding the pack

    /// Folders under `root` (up to three levels deep, shallowest first) that hold a pack's
    /// `config.json` or `pack.json`. Hidden folders and macOS resource forks are skipped.
    static func packFolders(in root: URL, maxDepth: Int = 3) -> [URL] {
        var found: [URL] = []
        var level = [root]
        for _ in 0...maxDepth {
            var next: [URL] = []
            for folder in level {
                let fm = FileManager.default
                if fm.fileExists(atPath: folder.appendingPathComponent("config.json").path)
                    || fm.fileExists(atPath: folder.appendingPathComponent("pack.json").path) {
                    found.append(folder)
                    continue
                }
                let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
                next += children.filter { child in
                    let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    let name = child.lastPathComponent
                    return values?.isDirectory == true && values?.isSymbolicLink != true
                        && !name.hasPrefix(".") && name != "__MACOSX"
                }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
            if !found.isEmpty || next.isEmpty { break }
            level = next
        }
        return found
    }

    // MARK: - Bytes

    private static func read16(_ bytes: [UInt8], _ index: Int) -> UInt16 {
        UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
    }

    private static func read32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
    }
}
