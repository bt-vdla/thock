import Foundation
import Compression

/// Safe handling of pack archives and folders. A zip's central directory is checked for
/// unsafe paths, links and size before anything is extracted. Extraction is done here, not
/// by a tool: each entry's local header must agree with its central directory entry, and
/// every entry is inflated with a cap at the size it declares, so a zip that lies about its
/// sizes or names is stopped before it can write more than the limits allow. The extracted
/// tree is checked again afterwards.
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

    /// One central directory entry, as far as extraction needs it
    struct ZipEntry: Equatable {
        let name: String
        let nameBytes: [UInt8]
        let flags: UInt16
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int

        var isDirectory: Bool { name.hasSuffix("/") }
    }

    private static let endSignature: UInt32 = 0x0605_4b50
    private static let entrySignature: UInt32 = 0x0201_4b50
    private static let localSignature: UInt32 = 0x0403_4b50
    private static let methodStored: UInt16 = 0
    private static let methodDeflate: UInt16 = 8
    private static let flagEncrypted: UInt16 = 1
    /// Sizes and CRC follow the data instead of being in the local header
    private static let flagDataDescriptor: UInt16 = 1 << 3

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
        let entries = try centralDirectoryEntries(data, entryCount: entryCount, maxFiles: maxFiles, maxBytes: maxBytes)
        let files = entries.filter { !$0.isDirectory }
        return ZipSummary(fileCount: files.count,
                          totalUncompressedBytes: files.reduce(0) { $0 + Int64($1.uncompressedSize) })
    }

    /// The checked central directory entries, in the order they are listed
    static func centralDirectoryEntries(_ data: Data, entryCount: Int,
                                        maxFiles: Int = SoundpackImportLimits.maxFileCount,
                                        maxBytes: Int64 = SoundpackImportLimits.maxTotalBytes) throws -> [ZipEntry] {
        guard entryCount <= maxFiles else { throw SoundpackImportError.tooManyFiles }
        let bytes = [UInt8](data)
        var index = 0
        var files = 0
        var total: Int64 = 0
        var entries: [ZipEntry] = []
        for _ in 0..<entryCount {
            guard index + 46 <= bytes.count, read32(bytes, index) == entrySignature else {
                throw SoundpackImportError.extractionFailed
            }
            let flags = read16(bytes, index + 8)
            let method = read16(bytes, index + 10)
            let compressed = read32(bytes, index + 20)
            let uncompressed = read32(bytes, index + 24)
            let nameLength = Int(read16(bytes, index + 28))
            let extraLength = Int(read16(bytes, index + 30))
            let commentLength = Int(read16(bytes, index + 32))
            let attributes = read32(bytes, index + 38)
            let localOffset = read32(bytes, index + 42)
            guard index + 46 + nameLength <= bytes.count else { throw SoundpackImportError.extractionFailed }
            let nameBytes = Array(bytes[(index + 46)..<(index + 46 + nameLength)])
            let name = String(decoding: nameBytes, as: UTF8.self)

            guard SafePaths.isSafeRelativePath(name) else { throw SoundpackImportError.unsafeArchiveEntry(name) }
            let mode = (attributes >> 16) & 0o170000
            if mode == 0o120000 { throw SoundpackImportError.unsafeArchiveEntry(name) }
            if uncompressed == 0xFFFF_FFFF || compressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                throw SoundpackImportError.archiveTooLarge
            }

            if !name.hasSuffix("/") { files += 1 }
            total += Int64(uncompressed)
            guard files <= maxFiles else { throw SoundpackImportError.tooManyFiles }
            guard total <= maxBytes else { throw SoundpackImportError.archiveTooLarge }
            entries.append(ZipEntry(name: name, nameBytes: nameBytes, flags: flags, method: method,
                                    compressedSize: Int(compressed), uncompressedSize: Int(uncompressed),
                                    localHeaderOffset: Int(localOffset)))
            index += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// Where an entry's data starts in the archive, after checking that its local header
    /// names the same path with the same method (and sizes, when the header carries them)
    /// as the central directory entry that was checked
    static func dataOffset(of entry: ZipEntry, in archive: UnsafeRawBufferPointer) throws -> Int {
        let start = entry.localHeaderOffset
        guard start >= 0, start + 30 <= archive.count,
              archive.loadUnaligned(fromByteOffset: start, as: UInt32.self).littleEndian == localSignature else {
            throw SoundpackImportError.extractionFailed
        }
        func field16(_ offset: Int) -> UInt16 { archive.loadUnaligned(fromByteOffset: start + offset, as: UInt16.self).littleEndian }
        func field32(_ offset: Int) -> UInt32 { archive.loadUnaligned(fromByteOffset: start + offset, as: UInt32.self).littleEndian }
        let flags = field16(6)
        let method = field16(8)
        let nameLength = Int(field16(26))
        let extraLength = Int(field16(28))
        guard start + 30 + nameLength <= archive.count else { throw SoundpackImportError.extractionFailed }
        let localName = Array(archive[(start + 30)..<(start + 30 + nameLength)])
        guard localName == entry.nameBytes else {
            throw SoundpackImportError.unsafeArchiveEntry(String(decoding: localName, as: UTF8.self))
        }
        guard method == entry.method else { throw SoundpackImportError.extractionFailed }
        if flags & flagDataDescriptor == 0 {
            guard Int(field32(18)) == entry.compressedSize, Int(field32(22)) == entry.uncompressedSize else {
                throw SoundpackImportError.extractionFailed
            }
        }
        let dataStart = start + 30 + nameLength + extraLength
        guard dataStart + entry.compressedSize <= archive.count else { throw SoundpackImportError.extractionFailed }
        return dataStart
    }

    /// Reads and checks a zip's central directory from disk
    static func inspectZip(at url: URL) throws -> ZipSummary {
        let entries = try zipEntries(at: url)
        let files = entries.filter { !$0.isDirectory }
        return ZipSummary(fileCount: files.count,
                          totalUncompressedBytes: files.reduce(0) { $0 + Int64($1.uncompressedSize) })
    }

    private static func zipEntries(at url: URL) throws -> [ZipEntry] {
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
        return try centralDirectoryEntries(directory, entryCount: end.entryCount)
    }

    // MARK: - Extraction

    /// Extracts a checked zip into `destination`, then checks what came out. Only stored and
    /// deflated entries are supported; encrypted ones are refused. No entry can write more
    /// than the size it declared, and those sizes were checked against the limits, so the
    /// total written stays within `SoundpackImportLimits.maxTotalBytes`.
    static func extractZip(at url: URL, to destination: URL) throws {
        let entries = try zipEntries(at: url)
        let archive = try Data(contentsOf: url, options: .alwaysMapped)
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            try archive.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for entry in entries {
                    guard entry.flags & flagEncrypted == 0 else { throw SoundpackImportError.extractionFailed }
                    let start = try dataOffset(of: entry, in: raw)
                    let target = destination.appendingPathComponent(entry.name)
                    if entry.isDirectory {
                        try fm.createDirectory(at: target, withIntermediateDirectories: true)
                        continue
                    }
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard !fm.fileExists(atPath: target.path),
                          fm.createFile(atPath: target.path, contents: nil) else {
                        throw SoundpackImportError.extractionFailed
                    }
                    let handle = try FileHandle(forWritingTo: target)
                    defer { try? handle.close() }
                    let input = UnsafeRawBufferPointer(rebasing: raw[start..<(start + entry.compressedSize)])
                    try writeEntry(input, method: entry.method, expectedSize: entry.uncompressedSize) { chunk in
                        try handle.write(contentsOf: chunk)
                    }
                }
            }
        } catch let error as SoundpackImportError {
            throw error
        } catch {
            throw SoundpackImportError.extractionFailed
        }
        _ = try checkTree(at: destination, removingLinks: true)
    }

    /// Decodes one entry's data, handing it on in chunks. Throws `archiveTooLarge` as soon
    /// as the output passes `expectedSize`, and `extractionFailed` when it ends short or the
    /// data is damaged.
    static func writeEntry(_ input: UnsafeRawBufferPointer, method: UInt16, expectedSize: Int,
                           chunkSize: Int = 64 * 1024, write: (Data) throws -> Void) throws {
        switch method {
        case methodStored:
            guard input.count == expectedSize else {
                throw input.count > expectedSize ? SoundpackImportError.archiveTooLarge : SoundpackImportError.extractionFailed
            }
            guard let base = input.baseAddress else { return }
            var offset = 0
            while offset < input.count {
                let end = min(input.count, offset + chunkSize)
                try write(Data(bytes: base + offset, count: end - offset))
                offset = end
            }
        case methodDeflate:
            try inflate(input, limit: expectedSize, chunkSize: chunkSize, write: write)
        default:
            throw SoundpackImportError.extractionFailed
        }
    }

    /// Raw deflate (zip method 8) with the Compression framework, stopping once more than
    /// `limit` bytes come out
    private static func inflate(_ input: UnsafeRawBufferPointer, limit: Int, chunkSize: Int,
                                write: (Data) throws -> Void) throws {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw SoundpackImportError.extractionFailed
        }
        defer { compression_stream_destroy(stream) }

        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { output.deallocate() }
        guard !input.isEmpty, let base = input.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
            // An empty deflate stream can only stand for an empty file
            guard limit == 0 else { throw SoundpackImportError.extractionFailed }
            return
        }
        stream.pointee.src_ptr = base
        stream.pointee.src_size = input.count

        var produced = 0
        while true {
            stream.pointee.dst_ptr = output
            stream.pointee.dst_size = chunkSize
            let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let count = chunkSize - stream.pointee.dst_size
            produced += count
            guard produced <= limit else { throw SoundpackImportError.archiveTooLarge }
            if count > 0 { try write(Data(bytes: output, count: count)) }
            switch status {
            case COMPRESSION_STATUS_END:
                guard produced == limit else { throw SoundpackImportError.extractionFailed }
                return
            case COMPRESSION_STATUS_OK:
                // No progress with input left over means the stream is truncated
                if count == 0 && stream.pointee.src_size == 0 { throw SoundpackImportError.extractionFailed }
            default:
                throw SoundpackImportError.extractionFailed
            }
        }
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
