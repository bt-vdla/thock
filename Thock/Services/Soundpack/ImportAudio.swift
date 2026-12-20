import Foundation
import AVFoundation
import OSLog

/// Deinterleaved float PCM at the rate it was recorded at
struct DecodedAudio: Equatable {
    var channels: [[Float]]
    let sampleRate: Double

    var frameCount: Int { channels.first?.count ?? 0 }
}

/// Decodes foreign packs' audio and turns it into the WAV files an imported pack ships, so
/// playback never depends on the OS decoding Ogg or anything else at runtime.
enum ImportAudio {
    /// Edge fade applied to slices, so a cut never clicks
    static let fadeMs: Double = 2
    /// Silence kept before the onset when leading silence is trimmed
    static let preRollMs: Double = 2
    /// A sound whose peak stays under this (-60 dBFS) is dropped as silent
    static let silenceThreshold: Float = 0.001
    /// Most channels written; Thock plays stereo
    static let maxChannels = 2

    // MARK: - Decoding

    /// The whole file as float PCM (capped at `SoundpackImportLimits.maxDecodedSeconds`),
    /// nil when the OS can't decode it
    static func decode(url: URL) -> DecodedAudio? {
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let cap = AVAudioFramePosition(SoundpackImportLimits.maxDecodedSeconds * format.sampleRate)
            let frames = AVAudioFrameCount(max(0, min(file.length, cap)))
            guard frames > 0, format.sampleRate > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
            try file.read(into: buffer, frameCount: frames)
            guard let data = buffer.floatChannelData else { return nil }
            let count = Int(buffer.frameLength)
            let channelCount = min(Int(format.channelCount), maxChannels)
            let channels = (0..<channelCount).map { Array(UnsafeBufferPointer(start: data[$0], count: count)) }
            return DecodedAudio(channels: channels, sampleRate: format.sampleRate)
        } catch {
            Logger.soundpacks.error("Couldn't decode \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Shaping (pure)

    /// The frames between two times in milliseconds, clamped to the audio; nil when the
    /// range starts past the end
    static func slice(_ audio: DecodedAudio, startMs: Double, endMs: Double) -> DecodedAudio? {
        let start = Int((startMs * audio.sampleRate / 1000).rounded())
        let end = min(Int((endMs * audio.sampleRate / 1000).rounded()), audio.frameCount)
        guard start >= 0, start < end else { return nil }
        return DecodedAudio(channels: audio.channels.map { Array($0[start..<end]) }, sampleRate: audio.sampleRate)
    }

    static func peak(_ audio: DecodedAudio) -> Float {
        audio.channels.reduce(0) { max($0, $1.reduce(0) { max($0, abs($1)) }) }
    }

    static func isSilent(_ audio: DecodedAudio) -> Bool {
        audio.frameCount < Int(audio.sampleRate / 1000) || peak(audio) < silenceThreshold
    }

    /// Drops leading silence up to `preRollMs` before the first frame louder than 1% of the
    /// peak. Returns the audio and how many frames were cut.
    static func trimLeadingSilence(_ audio: DecodedAudio) -> (audio: DecodedAudio, trimmed: Int) {
        let threshold = max(peak(audio) * 0.01, silenceThreshold / 10)
        var onset = audio.frameCount
        for channel in audio.channels {
            if let index = channel.firstIndex(where: { abs($0) > threshold }) { onset = min(onset, index) }
        }
        let start = max(0, onset - Int(preRollMs * audio.sampleRate / 1000))
        guard start > 0, start < audio.frameCount else { return (audio, 0) }
        return (DecodedAudio(channels: audio.channels.map { Array($0[start...]) }, sampleRate: audio.sampleRate), start)
    }

    /// Linear fades over `fadeMs` at the chosen ends
    static func applyFades(_ audio: inout DecodedAudio, fadeIn: Bool, fadeOut: Bool) {
        let length = min(Int(fadeMs * audio.sampleRate / 1000), audio.frameCount / 2)
        guard length > 0 else { return }
        for index in audio.channels.indices {
            let count = audio.channels[index].count
            for frame in 0..<length {
                let gain = Float(frame) / Float(length)
                if fadeIn { audio.channels[index][frame] *= gain }
                if fadeOut { audio.channels[index][count - 1 - frame] *= gain }
            }
        }
    }

    static func applyGain(_ audio: inout DecodedAudio, _ gain: Float) {
        guard gain != 1 else { return }
        for index in audio.channels.indices {
            audio.channels[index] = audio.channels[index].map { $0 * gain }
        }
    }

    /// A ref's audio cut from its decoded source: sliced, lightly trimmed, faded and
    /// scaled. Nil when the slice is out of range or silent.
    static func render(_ ref: ImportSoundRef, from source: DecodedAudio) -> (audio: DecodedAudio?, reason: SoundpackImportSkippedFile.Reason?) {
        var audio = source
        if let start = ref.startMs, let end = ref.endMs {
            guard let cut = slice(source, startMs: start, endMs: end) else { return (nil, .outOfRange) }
            audio = cut
        }
        guard !isSilent(audio) else { return (nil, .silent) }
        let trimmed = trimLeadingSilence(audio)
        audio = trimmed.audio
        applyFades(&audio, fadeIn: ref.isSlice || trimmed.trimmed > 0, fadeOut: ref.isSlice)
        applyGain(&audio, ref.gain)
        return isSilent(audio) ? (nil, .silent) : (audio, nil)
    }

    // MARK: - WAV

    /// 16-bit PCM WAV of the audio at its own rate and channel count
    static func wavData(_ audio: DecodedAudio) -> Data {
        let channels = max(1, min(audio.channels.count, maxChannels))
        let frames = audio.frameCount
        let rate = UInt32(audio.sampleRate.rounded())
        let dataSize = UInt32(frames * channels * 2)

        var data = Data(capacity: 44 + Int(dataSize))
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1))
        append(UInt16(channels)); append(rate); append(rate * UInt32(channels * 2))
        append(UInt16(channels * 2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(dataSize)

        var samples = [Int16](repeating: 0, count: frames * channels)
        for channel in 0..<channels where channel < audio.channels.count {
            let source = audio.channels[channel]
            for frame in 0..<frames {
                let clamped = max(-1, min(1, source[frame]))
                samples[frame * channels + channel] = Int16((clamped * 32767).rounded())
            }
        }
        samples.withUnsafeBytes { raw in
            if Int16(littleEndian: 1) == 1 {
                data.append(contentsOf: raw)
            } else {
                for sample in samples { append(sample) }
            }
        }
        return data
    }

    // MARK: - Fingerprint input

    /// Mono at `rate`, resampled with AVAudioConverter; the input duplicate detection uses
    static func monoResampled(_ audio: DecodedAudio, to rate: Double) -> [Float] {
        let frames = audio.frameCount
        guard frames > 0, !audio.channels.isEmpty else { return [] }
        var mono = [Float](repeating: 0, count: frames)
        let scale = 1 / Float(audio.channels.count)
        for channel in audio.channels {
            for frame in 0..<frames { mono[frame] += channel[frame] * scale }
        }
        if audio.sampleRate == rate { return mono }

        guard let inFormat = AVAudioFormat(standardFormatWithSampleRate: audio.sampleRate, channels: 1),
              let outFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(frames)) else { return [] }
        input.frameLength = AVAudioFrameCount(frames)
        guard let destination = input.floatChannelData?[0] else { return [] }
        mono.withUnsafeBytes { UnsafeMutableRawPointer(destination).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }

        let capacity = AVAudioFrameCount(Double(frames) * rate / audio.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, let data = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}
