import Foundation
import AudioToolbox
import CoreAudio
import OSLog

/// Creating, routing and releasing the HAL output unit. Its render callback runs inside the
/// device's IO cycle, so a new voice reaches the device in the next buffer with nothing queued
/// ahead of it (an AudioQueue kept three buffers in flight in front of every sound).
enum HALOutputUnit {
    static let channelCount: UInt32 = 2
    static let bitsPerChannel: UInt32 = 32

    /// What the render callback writes: interleaved stereo float at `sampleRate`
    static func streamFormat(sampleRate: Float64) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size) * channelCount,
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size) * channelCount,
            mChannelsPerFrame: channelCount,
            mBitsPerChannel: bitsPerChannel,
            mReserved: 0
        )
    }

    /// A new, unconfigured HAL output unit, nil when Core Audio cannot make one
    static func instantiate() -> AudioUnit? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        var newUnit: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &newUnit) == noErr else { return nil }
        return newUnit
    }

    /// Routes the unit to the device, sets the stream format, installs the render callback and
    /// initializes it. Returns the status of the first step that failed.
    static func configure(_ unit: AudioUnit, deviceID: AudioDeviceID, format: AudioStreamBasicDescription,
                          maxFrames: UInt32, callback: AURenderCallbackStruct) -> OSStatus {
        func set<Value>(_ property: AudioUnitPropertyID, scope: AudioUnitScope, to value: Value) -> OSStatus {
            var value = value
            return AudioUnitSetProperty(unit, property, scope, 0, &value, UInt32(MemoryLayout<Value>.size))
        }

        var status = set(kAudioOutputUnitProperty_CurrentDevice, scope: kAudioUnitScope_Global, to: deviceID)
        if status == noErr {
            status = set(kAudioUnitProperty_MaximumFramesPerSlice, scope: kAudioUnitScope_Global, to: maxFrames)
        }
        if status == noErr {
            // What the callback writes: interleaved stereo float at the device's rate. The unit
            // converts to the device's own layout (channel count, interleaving, rate drift).
            status = set(kAudioUnitProperty_StreamFormat, scope: kAudioUnitScope_Input, to: format)
        }
        if status == noErr {
            status = set(kAudioUnitProperty_SetRenderCallback, scope: kAudioUnitScope_Input, to: callback)
        }
        if status == noErr {
            status = AudioUnitInitialize(unit)
        }
        if status == noErr {
            Logger.audio.info("Output unit routed to device: \(deviceID), up to \(maxFrames) frames per cycle")
        }
        return status
    }

    /// kAudioOutputUnitProperty_IsRunning as Core Audio reports it, with the query's status
    static func isRunning(_ unit: AudioUnit) -> (value: UInt32, status: OSStatus) {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0,
                                          &value, &size)
        return (value, status)
    }

    /// Stops and releases an output unit. Stop returns once its render callback can no longer run.
    static func dispose(_ unit: AudioUnit) {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
}
