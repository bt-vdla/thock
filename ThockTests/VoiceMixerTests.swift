import Foundation
import CoreAudio
import Testing
@testable import Thock

/// The mixer on its own, without an output unit or SoundManager
struct VoiceMixerTests {
    private func makeMixer() -> VoiceMixer {
        VoiceMixer(producerLock: NSRecursiveLock(), softClipping: false)
    }

    private func start(_ sound: PCMSound, on mixer: VoiceMixer) throws {
        let record = try #require(mixer.reserveRecord(sound: sound, rate: 1, latencyId: nil,
                                                      source: .keyboard, position: nil))
        mixer.submit(VoiceMixer.VoiceRequest(
            record: record, samples: sound.samples, mono: nil, frameCount: sound.frameCount,
            step: 1, gains: (1, 1), source: .keyboard, position: nil))
    }

    private func render(_ mixer: VoiceMixer, frames: Int) -> [Float] {
        var output = [Float](repeating: 0, count: frames * 2)
        output.withUnsafeMutableBufferPointer {
            mixer.renderSamples(into: $0.baseAddress!, frameCount: frames)
        }
        return output
    }

    @Test func rendersASubmittedVoiceAndFreesItsRecord() throws {
        let mixer = makeMixer()
        let sound = PCMSound(data: Array(repeating: 0.5, count: 16), frameCount: 8)
        try start(sound, on: mixer)
        #expect(mixer.outstandingVoiceCount == 1)

        let output = render(mixer, frames: 16)
        #expect(output.prefix(16).allSatisfy { $0 != 0 }, "The voice plays its 8 frames")
        #expect(output.suffix(16).allSatisfy { $0 == 0 }, "Then silence")

        // The end is handed back on the next exchange
        _ = render(mixer, frames: 16)
        #expect(mixer.outstandingVoiceCount == 0)
    }

    @Test func stopPlaybackForgetsEveryVoiceAndKeepsTheNewest() throws {
        let mixer = makeMixer()
        let older = PCMSound(data: Array(repeating: 0.5, count: 64), frameCount: 32)
        let newest = PCMSound(data: Array(repeating: 0.25, count: 64), frameCount: 32)
        try start(older, on: mixer)
        try start(newest, on: mixer)

        var stopped = false
        let latest = mixer.stopPlayback(preservingLatestSound: true) { stopped = true }
        #expect(stopped)
        #expect(latest?.sound === newest)
        #expect(mixer.outstandingVoiceCount == 0)
        #expect(render(mixer, frames: 32).allSatisfy { $0 == 0 })
    }

    @Test func fillOutputSilencesAnUnexpectedLayout() {
        let mixer = makeMixer()
        var samples = [Float](repeating: 1, count: 64)
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            mixer.fillOutput(&list, frameCount: 64, blockFrames: 16)
        }
        #expect(samples.allSatisfy { $0 == 0 })
    }

    @Test func boostedMasterIsLimitedEvenWithSoftClippingOff() throws {
        let mixer = makeMixer()
        // Constant volume at its cap with the soft-clipping setting off
        mixer.publish(levels: VolumeLevels(master: SystemVolumeCompensation.maxMaster))
        let sound = PCMSound(data: Array(repeating: 0.7, count: 16), frameCount: 8)
        try start(sound, on: mixer)
        let output = render(mixer, frames: 8)
        #expect(output.allSatisfy { $0 > 0.7 && $0 < 1 }, "Peaks above full scale are softened, never hard-clipped")
    }

    @Test func unityMasterLeavesPeaksAloneWithSoftClippingOff() throws {
        let mixer = makeMixer()
        mixer.publish(levels: VolumeLevels(master: 1))
        let sound = PCMSound(data: Array(repeating: 0.9, count: 16), frameCount: 8)
        try start(sound, on: mixer)
        let output = render(mixer, frames: 8)
        #expect(output.allSatisfy { abs($0 - 0.9) < 0.000001 })
    }
}
