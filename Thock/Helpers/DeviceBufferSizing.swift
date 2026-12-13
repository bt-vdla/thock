import CoreAudio

/// Decides the hardware IO buffer size Thock asks an output device for.
///
/// The latency setting is a wish, not something every device can honour: each device publishes
/// the range it accepts (kAudioDevicePropertyBufferFrameSizeRange), and wireless transports
/// (Bluetooth, AirPlay) go silent or crackle at buffer sizes a wired device handles fine
/// (issue #186: AirPods silent on "Ultra Low"). Pure so it can be tested without hardware.
enum DeviceBufferSizing {
    /// Smallest buffer used on Bluetooth and AirPlay outputs. Their codecs work in large packets
    /// and add tens to hundreds of milliseconds of latency on their own, so a smaller IO buffer
    /// buys nothing audible there and starves the link instead.
    static let wirelessMinimumFrames: UInt32 = 512

    enum Adjustment: Equatable {
        /// The requested size is used as is
        case none
        /// Raised to the wireless floor
        case wirelessFloor
        /// Moved into the range the device reports
        case deviceRange
    }

    struct Decision: Equatable {
        let frames: UInt32
        let adjustment: Adjustment
    }

    /// Smallest MaximumFramesPerSlice the output unit is given, Core Audio's usual default
    static let minimumFramesPerSlice: UInt32 = 4096
    /// Upper bound for MaximumFramesPerSlice, the unit allocates its internal buffers for it
    static let framesPerSliceCeiling: UInt32 = 32768

    /// Largest cycle the output unit is initialized to render. A HAL output unit refuses a cycle
    /// above it and plays silence, and the IO cycle can ask for more than the buffer size Thock
    /// set: another client of the device, a later change of the device's buffer size, or the
    /// unit's converter when the device's rate drifts from the stream's. So the slice covers
    /// twice the configured buffer and everything the device's range allows, within the ceiling.
    static func maximumFramesPerSlice(deviceFrames: UInt32, range: ClosedRange<UInt32>?) -> UInt32 {
        let doubled = deviceFrames > UInt32.max / 2 ? UInt32.max : deviceFrames * 2
        let wanted = max(minimumFramesPerSlice, doubled, range?.upperBound ?? 0)
        // Never below one configured cycle, even for a device beyond the ceiling
        return max(min(wanted, framesPerSliceCeiling), deviceFrames)
    }

    /// Whether the transport needs the wireless floor
    static func isWireless(transportType: UInt32?) -> Bool {
        switch transportType {
        case kAudioDeviceTransportTypeBluetooth,
             kAudioDeviceTransportTypeBluetoothLE,
             kAudioDeviceTransportTypeAirPlay:
            return true
        default:
            return false
        }
    }

    /// Converts the device's reported range to whole frames, nil when it is missing or nonsensical
    static func frameRange(minimum: Double, maximum: Double) -> ClosedRange<UInt32>? {
        guard minimum.isFinite, maximum.isFinite, maximum >= 1 else { return nil }
        let lower = UInt32(max(1, min(Double(UInt32.max), minimum.rounded(.up))))
        let upper = UInt32(min(Double(UInt32.max), maximum.rounded(.down)))
        return lower <= upper ? lower...upper : nil
    }

    /// The buffer size to request: the user's choice, raised to the wireless floor when the
    /// transport needs it, then kept inside the device's range (the range wins over the floor,
    /// a device cannot be given a size it refuses).
    static func effectiveFrames(requested: UInt32, range: ClosedRange<UInt32>?, transportType: UInt32?) -> Decision {
        var frames = max(1, requested)
        var adjustment = Adjustment.none

        if isWireless(transportType: transportType), frames < wirelessMinimumFrames {
            frames = wirelessMinimumFrames
            adjustment = .wirelessFloor
        }

        if let range {
            let clamped = min(max(frames, range.lowerBound), range.upperBound)
            if clamped != frames {
                frames = clamped
                adjustment = .deviceRange
            }
        }

        return Decision(frames: frames, adjustment: adjustment)
    }
}
