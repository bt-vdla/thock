import Foundation
import Accelerate

/// What a pack sounds like, compact enough to compare against every installed pack.
///
/// Each of up to 40 key-down samples gives a 100 ms mono 16 kHz snippet starting just
/// before its onset, mean-removed and scaled to unit energy. A snippet has a twin in the
/// other pack when their peak normalised cross-correlation reaches 0.8. Two packs are
/// duplicates when the twins found make up at least half of the smaller pack, counted as no
/// fewer than `minComparableSnippets`, so a pack of one or two samples can't be called a
/// duplicate because a single click happens to match (exact copies are caught by digest). Offline, the same recording re-encoded scored a median
/// of about 0.87 and different switches about 0.44.
struct AudioFingerprint: Equatable {
    static let version = 1
    static let sampleRate: Double = 16_000
    static let snippetLength = 1_600
    /// Samples kept before the onset (5 ms)
    static let preRoll = 80
    static let maxSnippets = 40
    static let matchThreshold: Float = 0.8
    static let duplicateFraction = 0.5
    /// The smallest pack size the matched count is divided by: at least three twins are
    /// needed for a duplicate, however few samples either pack has
    static let minComparableSnippets = 6

    /// Unit-norm snippets, `snippetLength` samples each
    var snippets: [[Float]]

    // MARK: - Snippets (pure)

    /// A snippet aligned at the first sample louder than 5% of the peak, nil for audio too
    /// short or quiet to compare
    static func snippet(fromMono samples: [Float]) -> [Float]? {
        guard samples.count >= 400 else { return nil }
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
        guard peak >= 1e-3 else { return nil }
        let onset = samples.firstIndex { abs($0) > 0.05 * peak } ?? 0
        let start = max(0, onset - preRoll)
        var snippet = Array(samples[start..<min(samples.count, start + snippetLength)])
        snippet += [Float](repeating: 0, count: snippetLength - snippet.count)

        let centred = vDSP.add(-vDSP.mean(snippet), snippet)
        let energy = vDSP.sumOfSquares(centred)
        guard energy > 0 else { return nil }
        snippet = vDSP.multiply(1 / energy.squareRoot(), centred)
        return snippet
    }

    /// Peak |cross-correlation| over every lag, computed directly. Slow; the reference the
    /// FFT path is tested against.
    static func directCorrelationPeak(_ a: [Float], _ b: [Float]) -> Float {
        var best: Float = 0
        for lag in -(b.count - 1)..<a.count {
            var sum: Float = 0
            for index in 0..<b.count {
                let aIndex = index + lag
                if aIndex >= 0, aIndex < a.count { sum += a[aIndex] * b[index] }
            }
            best = max(best, abs(sum))
        }
        return best
    }

    // MARK: - Comparison

    /// How many snippets have a twin in the other pack, as a share of the smaller pack
    /// (but of no fewer than `minComparableSnippets`), 0…1. Symmetric.
    static func similarity(_ lhs: AudioFingerprint, _ rhs: AudioFingerprint,
                           correlator: SnippetCorrelator = SnippetCorrelator()) -> Double {
        let left = lhs.snippets.prefix(maxSnippets).map(correlator.spectrum)
        let right = rhs.snippets.prefix(maxSnippets).map(correlator.spectrum)
        guard !left.isEmpty, !right.isEmpty else { return 0 }

        var rowMatched = [Bool](repeating: false, count: left.count)
        var columnMatched = [Bool](repeating: false, count: right.count)
        for (row, a) in left.enumerated() {
            for (column, b) in right.enumerated() where !(rowMatched[row] && columnMatched[column]) {
                if correlator.peak(a, b) >= matchThreshold {
                    rowMatched[row] = true
                    columnMatched[column] = true
                }
            }
        }
        let matched = min(rowMatched.filter { $0 }.count, columnMatched.filter { $0 }.count)
        let comparable = max(min(left.count, right.count), minComparableSnippets)
        return min(1, Double(matched) / Double(comparable))
    }

    func isDuplicate(of other: AudioFingerprint, correlator: SnippetCorrelator = SnippetCorrelator()) -> Bool {
        Self.similarity(self, other, correlator: correlator) >= Self.duplicateFraction
    }
}

// MARK: - SnippetCorrelator

/// FFT cross-correlation of snippets with vDSP. Zero-padded to 4096 points, so the circular
/// correlation of two 1600-sample snippets equals the linear one.
final class SnippetCorrelator {
    static let length = 4_096

    struct Spectrum {
        let real: [Float]
        let imag: [Float]
    }

    private let forward: vDSP_DFT_Setup
    private let inverse: vDSP_DFT_Setup
    private var productReal = [Float](repeating: 0, count: SnippetCorrelator.length)
    private var productImag = [Float](repeating: 0, count: SnippetCorrelator.length)
    private var outReal = [Float](repeating: 0, count: SnippetCorrelator.length)
    private var outImag = [Float](repeating: 0, count: SnippetCorrelator.length)
    private let zeros = [Float](repeating: 0, count: SnippetCorrelator.length)

    init() {
        let count = vDSP_Length(Self.length)
        guard let forward = vDSP_DFT_zop_CreateSetup(nil, count, .FORWARD),
              let inverse = vDSP_DFT_zop_CreateSetup(forward, count, .INVERSE) else {
            fatalError("vDSP can't set up a \(Self.length)-point DFT")
        }
        self.forward = forward
        self.inverse = inverse
    }

    deinit {
        vDSP_DFT_DestroySetup(inverse)
        vDSP_DFT_DestroySetup(forward)
    }

    func spectrum(_ snippet: [Float]) -> Spectrum {
        var input = [Float](repeating: 0, count: Self.length)
        for index in 0..<min(snippet.count, Self.length) { input[index] = snippet[index] }
        var real = [Float](repeating: 0, count: Self.length)
        var imag = [Float](repeating: 0, count: Self.length)
        vDSP_DFT_Execute(forward, input, zeros, &real, &imag)
        return Spectrum(real: real, imag: imag)
    }

    /// Peak |cross-correlation| of two unit-norm snippets, 0…1
    func peak(_ a: Spectrum, _ b: Spectrum) -> Float {
        let count = Self.length
        a.real.withUnsafeBufferPointer { ar in
            a.imag.withUnsafeBufferPointer { ai in
                b.real.withUnsafeBufferPointer { br in
                    b.imag.withUnsafeBufferPointer { bi in
                        for index in 0..<count {
                            // conj(A) · B
                            productReal[index] = ar[index] * br[index] + ai[index] * bi[index]
                            productImag[index] = ar[index] * bi[index] - ai[index] * br[index]
                        }
                    }
                }
            }
        }
        vDSP_DFT_Execute(inverse, productReal, productImag, &outReal, &outImag)
        var maximum: Float = 0
        vDSP_maxmgv(outReal, 1, &maximum, vDSP_Length(count))
        return maximum / Float(count)
    }
}

// MARK: - Cache

/// `fingerprint.json` in a pack's folder, so duplicate checks don't decode every pack
struct FingerprintCache: Codable, Equatable {
    struct EncodedSnippet: Codable, Equatable {
        /// Peak magnitude the Int16 samples are scaled by
        let scale: Float
        /// Little-endian Int16 samples, base64
        let samples: String
    }

    let version: Int
    /// Digest of the pack's config.json, so an edited pack is fingerprinted again
    let configDigest: String
    /// Digest of the names, sizes and modification dates of the audio files the pack plays,
    /// so a pack whose audio was replaced under the same config is fingerprinted again.
    /// Missing in caches written before it existed, which are then treated as stale.
    let audioStamp: String?
    /// Digest of the audio files the pack plays, for exact-match checks
    let audioDigest: String
    let snippets: [EncodedSnippet]

    static let fileName = "fingerprint.json"

    init(fingerprint: AudioFingerprint, configDigest: String, audioStamp: String, audioDigest: String) {
        version = AudioFingerprint.version
        self.configDigest = configDigest
        self.audioStamp = audioStamp
        self.audioDigest = audioDigest
        snippets = fingerprint.snippets.map { snippet in
            let scale = max(snippet.map(abs).max() ?? 0, .leastNonzeroMagnitude)
            var values = snippet.map { Int16((max(-1, min(1, $0 / scale)) * 32767).rounded()).littleEndian }
            let data = Data(bytes: &values, count: values.count * 2)
            return EncodedSnippet(scale: scale, samples: data.base64EncodedString())
        }
    }

    /// The fingerprint, nil when the cache is from another version or damaged
    var fingerprint: AudioFingerprint? {
        guard version == AudioFingerprint.version else { return nil }
        var decoded: [[Float]] = []
        for encoded in snippets {
            guard let data = Data(base64Encoded: encoded.samples),
                  data.count == AudioFingerprint.snippetLength * 2 else { return nil }
            let values: [Int16] = data.withUnsafeBytes { raw in
                (0..<AudioFingerprint.snippetLength).map {
                    Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
                }
            }
            decoded.append(values.map { Float($0) / 32767 * encoded.scale })
        }
        return AudioFingerprint(snippets: decoded)
    }
}
