import Foundation
import AVFoundation
import Testing
@testable import Thock

struct SoundLibraryTests {
    private func buffer(channels: [[Float]]) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000,
                                                channels: AVAudioChannelCount(channels.count), interleaved: false))
        let frames = channels[0].count
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = try #require(buffer.floatChannelData)
        for (channel, samples) in channels.enumerated() {
            for (frame, sample) in samples.enumerated() {
                data[channel][frame] = sample
            }
        }
        return buffer
    }

    @Test func monoIsDuplicatedToBothSides() throws {
        let stereo = SoundDecoder.interleavedStereo(from: try buffer(channels: [[0.1, 0.2, 0.3]]))
        #expect(stereo == [0.1, 0.1, 0.2, 0.2, 0.3, 0.3])
    }

    @Test func stereoIsInterleaved() throws {
        let stereo = SoundDecoder.interleavedStereo(from: try buffer(channels: [[0.1, 0.2], [-0.1, -0.2]]))
        #expect(stereo == [0.1, -0.1, 0.2, -0.2])
    }

    @Test func extraChannelsAreDropped() throws {
        let stereo = SoundDecoder.interleavedStereo(from: try buffer(channels: [[0.1, 0.2], [-0.1, -0.2], [0.9, 0.9]]))
        #expect(stereo == [0.1, -0.1, 0.2, -0.2])
    }

    private func soundpack(path: String) -> Soundpack {
        Soundpack(id: UUID(), name: "Test", brand: "", author: "", category: "keyboard", path: path)
    }

    @Test func customSoundpacksLiveInApplicationSupport() throws {
        let directory = try #require(SoundDecoder.soundDirectory(for: soundpack(path: "Soundpacks/custom/pack/")))
        #expect(directory.path.hasSuffix("Library/Application Support/Thock/Soundpacks/custom/pack"))
    }

    @Test func bundledSoundpacksLiveInTheApp() throws {
        let directory = try #require(SoundDecoder.soundDirectory(for: soundpack(path: "/Resources/Sounds/pack/")))
        let resources = try #require(Bundle.main.resourceURL)
        #expect(directory.path == resources.appendingPathComponent("Resources/Sounds/pack").path)
    }

    @Test func missingSoundpackLeavesTheLibraryEmpty() {
        let library = SoundLibrary()
        library.loadKeyboardSounds(for: soundpack(path: "Soundpacks/thock-tests-missing"))
        #expect(library.keyboardSoundCount == 0)
        #expect(library.keyboardSound(named: "a.mp3") == nil)
        #expect(library.mouseSound(for: .leftDown) == nil)
        #expect(library.mouseSoundCount == 0)
        #expect(library.keyboardSampleRates.isEmpty)
    }
}
