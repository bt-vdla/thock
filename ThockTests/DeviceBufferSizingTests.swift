import Testing
import CoreAudio
@testable import Thock

struct DeviceBufferSizingTests {
    private let wiredRange: ClosedRange<UInt32> = 14...4096

    @Test func wiredDeviceKeepsRequestedSize() {
        for requested: UInt32 in [64, 128, 256, 512, 1024] {
            let decision = DeviceBufferSizing.effectiveFrames(
                requested: requested, range: wiredRange, transportType: kAudioDeviceTransportTypeUSB)
            #expect(decision == .init(frames: requested, adjustment: .none))
        }
    }

    @Test func bluetoothRaisesSmallBuffersToFloor() {
        // Issue #186: AirPods silent at 64 frames
        for transport in [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeAirPlay] {
            for requested: UInt32 in [64, 128, 256] {
                let decision = DeviceBufferSizing.effectiveFrames(
                    requested: requested, range: wiredRange, transportType: transport)
                #expect(decision == .init(frames: DeviceBufferSizing.wirelessMinimumFrames, adjustment: .wirelessFloor))
            }
        }
    }

    @Test func bluetoothKeepsLargeEnoughBuffers() {
        let decision = DeviceBufferSizing.effectiveFrames(
            requested: 1024, range: wiredRange, transportType: kAudioDeviceTransportTypeBluetooth)
        #expect(decision == .init(frames: 1024, adjustment: .none))
    }

    @Test func clampsIntoDeviceRange() {
        let low = DeviceBufferSizing.effectiveFrames(requested: 64, range: 128...2048, transportType: kAudioDeviceTransportTypeBuiltIn)
        #expect(low == .init(frames: 128, adjustment: .deviceRange))

        let high = DeviceBufferSizing.effectiveFrames(requested: 1024, range: 32...512, transportType: kAudioDeviceTransportTypeBuiltIn)
        #expect(high == .init(frames: 512, adjustment: .deviceRange))
    }

    @Test func deviceRangeWinsOverWirelessFloor() {
        let decision = DeviceBufferSizing.effectiveFrames(
            requested: 64, range: 32...256, transportType: kAudioDeviceTransportTypeBluetooth)
        #expect(decision == .init(frames: 256, adjustment: .deviceRange))
    }

    @Test func unknownRangeAndTransportKeepRequest() {
        let decision = DeviceBufferSizing.effectiveFrames(requested: 64, range: nil, transportType: nil)
        #expect(decision == .init(frames: 64, adjustment: .none))
    }

    @Test func zeroRequestBecomesOneFrame() {
        let decision = DeviceBufferSizing.effectiveFrames(requested: 0, range: nil, transportType: nil)
        #expect(decision.frames == 1)
    }

    @Test func wirelessTransports() {
        #expect(DeviceBufferSizing.isWireless(transportType: kAudioDeviceTransportTypeBluetooth))
        #expect(DeviceBufferSizing.isWireless(transportType: kAudioDeviceTransportTypeBluetoothLE))
        #expect(DeviceBufferSizing.isWireless(transportType: kAudioDeviceTransportTypeAirPlay))
        #expect(!DeviceBufferSizing.isWireless(transportType: kAudioDeviceTransportTypeBuiltIn))
        #expect(!DeviceBufferSizing.isWireless(transportType: kAudioDeviceTransportTypeUSB))
        #expect(!DeviceBufferSizing.isWireless(transportType: nil))
    }

    @Test func frameRangeConversion() {
        #expect(DeviceBufferSizing.frameRange(minimum: 14, maximum: 4096) == 14...4096)
        // Fractional bounds stay inside what the device reported
        #expect(DeviceBufferSizing.frameRange(minimum: 14.5, maximum: 4095.5) == 15...4095)
        #expect(DeviceBufferSizing.frameRange(minimum: 0, maximum: 512) == 1...512)
        #expect(DeviceBufferSizing.frameRange(minimum: 512, maximum: 64) == nil)
        #expect(DeviceBufferSizing.frameRange(minimum: 0, maximum: 0) == nil)
        #expect(DeviceBufferSizing.frameRange(minimum: .nan, maximum: 512) == nil)
        #expect(DeviceBufferSizing.frameRange(minimum: 0, maximum: .infinity) == nil)
    }
    @Test func sliceCoversTheDeviceRangeAndTwiceTheBuffer() {
        // Small buffers keep Core Audio's usual 4096
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: 64, range: 14...4096) == 4096)
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: 256, range: nil) == 4096)
        // A device that can be asked for larger cycles gets them
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: 512, range: 32...8192) == 8192)
        // Twice the configured buffer, for a converter or a later change of buffer size
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: 4096, range: 32...4096) == 8192)
    }

    @Test func sliceStaysUnderTheCeilingButNeverBelowOneCycle() {
        let ceiling = DeviceBufferSizing.framesPerSliceCeiling
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: 1024, range: 1...UInt32.max) == ceiling)
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: ceiling * 2, range: nil) == ceiling * 2)
        #expect(DeviceBufferSizing.maximumFramesPerSlice(deviceFrames: .max, range: nil) == .max)
    }
}
