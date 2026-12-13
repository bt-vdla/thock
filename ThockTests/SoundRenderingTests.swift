import Foundation
import CoreAudio
import Testing
@testable import Thock

struct SoundRenderingTests {
    /// Frames of output that carry signal when one sound is rendered on its own
    private func renderedFrames(of sound: SoundManager.PCMSound) -> Int {
        let manager = SoundManager(audioOutputEnabled: false)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        var output = [Float](repeating: 0, count: 1024)
        output.withUnsafeMutableBufferPointer {
            manager.renderSamples(into: $0.baseAddress!, frameCount: 512)
        }
        return stride(from: 0, to: output.count, by: 2).filter { output[$0] != 0 }.count
    }

    // The offline manager renders at 44.1 kHz
    @Test func soundsPlayAtTheirRecordedSampleRate() {
        let samples = [Float](repeating: 0.8, count: 200)
        #expect(renderedFrames(of: .init(data: samples, frameCount: 100, sampleRate: 44100)) == 100)
        #expect(renderedFrames(of: .init(data: samples, frameCount: 100, sampleRate: 22050)) == 200)
        #expect(renderedFrames(of: .init(data: samples, frameCount: 100, sampleRate: 88200)) == 50)
        #expect(renderedFrames(of: .init(data: samples, frameCount: 100)) == 100)
    }

    @Test func stepScalesThePitchRateBySampleRateRatio() {
        typealias Voice = SoundManager.VoiceRequest
        #expect(Voice.step(rate: 1, soundSampleRate: 48000, outputSampleRate: 48000) == 1)
        #expect(Voice.step(rate: 1.25, soundSampleRate: 44100, outputSampleRate: 44100) == 1.25)
        #expect(Voice.step(rate: 1.1, soundSampleRate: nil, outputSampleRate: 48000) == 1.1)
        #expect(Voice.step(rate: 1, soundSampleRate: 0, outputSampleRate: 48000) == 1)
        #expect(abs(Voice.step(rate: 1, soundSampleRate: 44100, outputSampleRate: 48000) - 0.91875) < 1e-12)
        #expect(abs(Voice.step(rate: 2, soundSampleRate: 96000, outputSampleRate: 48000) - 4) < 1e-12)
    }

    @Test func keepsFractionalPositionAcrossRenderBlocks() {
        // A 48 kHz sound on the 44.1 kHz offline output: most output frames fall between source frames
        let frameCount = 300
        let ramp = (0..<frameCount).map { 0.1 + Float($0) * 0.001 }
        let sound = SoundManager.PCMSound(data: ramp.flatMap { [$0, -$0] }, frameCount: frameCount, sampleRate: 48000)
        let manager = SoundManager(audioOutputEnabled: false)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)

        let blockFrames = 64
        var output = [Float](repeating: 0, count: 5 * blockFrames * 2)
        output.withUnsafeMutableBufferPointer { buffer in
            for block in 0..<5 {
                manager.renderSamples(into: buffer.baseAddress! + block * blockFrames * 2, frameCount: blockFrames)
            }
        }

        let step = 48000.0 / 44100.0
        let gain = output[0] / ramp[0]
        let playedFrames = Int((Double(frameCount) / step).rounded(.up))
        for frame in 0..<(5 * blockFrames) {
            let position = Double(frame) * step
            if frame >= playedFrames {
                #expect(output[frame * 2] == 0, "The sound ends after \(playedFrames) frames")
            } else if position >= 1, position <= Double(frameCount - 2) {
                let expected = (0.1 + Float(position) * 0.001) * gain
                #expect(abs(output[frame * 2] - expected) < 0.0001)
                #expect(abs(output[frame * 2 + 1] + expected) < 0.0001)
            }
        }
    }

    @Test func recoveryDetachesTheNewestVoiceBeforeTeardownCallbacksRender() throws {
        let manager = SoundManager(audioOutputEnabled: false)
        let older = SoundManager.PCMSound(data: Array(repeating: 0.8, count: 1024), frameCount: 512)
        let newest = SoundManager.PCMSound(data: Array(repeating: -0.4, count: 8), frameCount: 4)
        let position = SoundPosition(azimuth: 30, elevation: -10)
        let latencyID = UUID()
        manager.enqueue(older, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        manager.enqueue(newest, pitchVariation: 0, latencyId: latencyID, position: position,
                        source: .mouse, playbackRate: 1.25)

        var output = [Float](repeating: 0, count: 64)
        let retained = try #require(manager.stopPlayback(preservingLatestSound: true) {
            // Model render callbacks that still run while the output unit stops. A late
            // snapshot would consume the short newest voice and retain the older one.
            for _ in 0..<3 {
                output.withUnsafeMutableBufferPointer {
                    manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
                }
                #expect(output.allSatisfy { $0 == 0 }, "Teardown callbacks must not render pending voices")
            }
        })
        #expect(retained.sound === newest)
        #expect(retained.rate == 1.25)
        #expect(retained.source == .mouse)
        #expect(retained.position == position)
        #expect(retained.latencyId == latencyID)
        #expect(manager.outstandingVoiceCount == 0, "Teardown forgets every voice")

        // The reset manager takes new voices again
        let next = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 16), frameCount: 8)
        manager.enqueue(next, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        output.withUnsafeMutableBufferPointer {
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
        }
        #expect(output.prefix(16).allSatisfy { $0 != 0 })
    }

    @Test func aBusyHandoffDelaysANewVoiceByOneBlockWithoutDroppingIt() {
        let manager = SoundManager(audioOutputEnabled: false)
        let first = SoundManager.PCMSound(data: Array(repeating: 0.25, count: 2000), frameCount: 1000)
        let second = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 2000), frameCount: 1000)
        var output = [Float](repeating: 0, count: 64)
        func render() -> Float {
            output.withUnsafeMutableBufferPointer {
                manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
            }
            return output[0]
        }

        manager.enqueue(first, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        let firstAlone = render()
        #expect(firstAlone > 0)

        manager.enqueue(second, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        // A producer holds the handoff: the render thread does not wait, it keeps its voices
        var blocked: Float = 0
        manager.withHandoffLockHeld { blocked = render() }
        #expect(blocked == firstAlone, "The block renders without the voice it could not pick up")

        // The next block picks the voice up
        #expect(abs(render() - firstAlone * 3) < 0.000001)
    }

    @Test func aVoicePastMaxPolyphonyTakesTheOldestVoicesPlace() {
        let manager = SoundManager(audioOutputEnabled: false)
        let oldest = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 2000), frameCount: 1000)
        let quiet = SoundManager.PCMSound(data: Array(repeating: 0.001, count: 2000), frameCount: 1000)
        manager.enqueue(oldest, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        for _ in 1..<SoundManager.maxPolyphony {
            manager.enqueue(quiet, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        }
        var output = [Float](repeating: 0, count: 64)
        output.withUnsafeMutableBufferPointer {
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
        }
        let full = output[0]
        let gain = full / (0.5 + 0.001 * Float(SoundManager.maxPolyphony - 1))
        #expect(gain > 0)

        manager.enqueue(quiet, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        output.withUnsafeMutableBufferPointer {
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
        }
        let expected = 0.001 * Float(SoundManager.maxPolyphony) * gain
        #expect(abs(output[0] - expected) < 0.00001, "The oldest voice stopped, the new one plays")
        #expect(manager.outstandingVoiceCount == SoundManager.maxPolyphony)
    }

    @Test func endedVoicesGiveTheirRecordsBack() {
        let manager = SoundManager(audioOutputEnabled: false)
        let short = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 16), frameCount: 8)
        for _ in 0..<3 {
            manager.enqueue(short, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        }
        #expect(manager.outstandingVoiceCount == 3)

        var output = [Float](repeating: 0, count: 64)
        output.withUnsafeMutableBufferPointer {
            // The voices end in the first block and are reported on the next handoff
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
        }
        #expect(manager.outstandingVoiceCount == 0)
    }

    @Test func voicesBeyondTheRecordsAreDroppedUntilTheOutputCatchesUp() {
        let manager = SoundManager(audioOutputEnabled: false)
        let short = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 16), frameCount: 8)
        // Nothing renders, as when the output stopped calling back
        for _ in 0...SoundManager.voiceRecordCapacity {
            manager.enqueue(short, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        }
        #expect(manager.outstandingVoiceCount == SoundManager.voiceRecordCapacity)

        var output = [Float](repeating: 0, count: 64)
        output.withUnsafeMutableBufferPointer {
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
            manager.renderSamples(into: $0.baseAddress!, frameCount: 32)
        }
        #expect(manager.outstandingVoiceCount == 0)
        manager.enqueue(short, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)
        #expect(manager.outstandingVoiceCount == 1)
    }
    /// Runs one IO cycle through fillOutput with a single buffer of the given layout
    private func renderCycle(_ manager: SoundManager, frames: Int, bufferFrames: Int? = nil,
                             channels: UInt32 = 2, fill: Float = 0) -> [Float] {
        let sampleCount = (bufferFrames ?? frames) * Int(channels)
        var samples = [Float](repeating: fill, count: sampleCount)
        samples.withUnsafeMutableBufferPointer { storage in
            let list = AudioBufferList.allocate(maximumBuffers: 1)
            defer { free(list.unsafeMutablePointer) }
            list[0] = AudioBuffer(mNumberChannels: channels,
                                  mDataByteSize: UInt32(sampleCount * MemoryLayout<Float>.size),
                                  mData: UnsafeMutableRawPointer(storage.baseAddress!))
            manager.fillOutput(list.unsafeMutablePointer, frameCount: frames)
        }
        return samples
    }

    @Test func rendersIOCyclesLargerThanTheConfiguredBuffer() {
        let manager = SoundManager(audioOutputEnabled: false)
        // Every frame and channel differs, so a repeated block or swapped channels would show
        let samples = (0..<3000).flatMap { frame -> [Float] in
            let left = 0.1 + Float(frame) * 0.0002
            return [left, -left / 2]
        }
        let sound = SoundManager.PCMSound(data: samples, frameCount: 3000)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)

        // More frames than the largest buffer setting, so the cycle spans several render blocks
        let output = renderCycle(manager, frames: 4096)

        let gain = output[0] / samples[0]
        #expect(gain > 0)
        for (index, sample) in samples.enumerated() {
            #expect(abs(output[index] - sample * gain) < 0.0001, "The sound continues across block boundaries")
        }
        #expect(output.dropFirst(samples.count).allSatisfy { $0 == 0 })
    }

    @Test func silencesBufferSpaceBeyondTheFramesAskedFor() {
        let manager = SoundManager(audioOutputEnabled: false)
        let sound = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 2000), frameCount: 1000)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)

        // The buffer holds stale samples and room for more frames than the cycle asks for
        let output = renderCycle(manager, frames: 100, bufferFrames: 300, fill: 0.9)
        #expect(output.prefix(200).allSatisfy { $0 != 0 && $0 != 0.9 })
        #expect(output.dropFirst(200).allSatisfy { $0 == 0 })
    }

    @Test func neverWritesPastTheBufferTheDeviceHandsOver() {
        let manager = SoundManager(audioOutputEnabled: false)
        let sound = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 2000), frameCount: 1000)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)

        // A cycle claiming more frames than its buffer holds renders only what fits
        let output = renderCycle(manager, frames: 400, bufferFrames: 64)
        #expect(output.count == 128)
        #expect(output.allSatisfy { $0 != 0 })
    }

    @Test func unexpectedBufferLayoutPlaysSilence() {
        let manager = SoundManager(audioOutputEnabled: false)
        let sound = SoundManager.PCMSound(data: Array(repeating: 0.5, count: 2000), frameCount: 1000)
        manager.enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil, source: .keyboard)

        // Mono where the unit was given interleaved stereo: zeros, not stereo frames squeezed in
        let output = renderCycle(manager, frames: 64, channels: 1, fill: 0.9)
        #expect(output.allSatisfy { $0 == 0 })
    }

    @Test func toleratesAMissingBufferList() {
        let manager = SoundManager(audioOutputEnabled: false)
        manager.fillOutput(nil, frameCount: 512)
    }
}
