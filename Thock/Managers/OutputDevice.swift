import Foundation
import CoreAudio
import AudioToolbox
import OSLog

/// Core Audio lookups for the device Thock plays through: which device that is, and the
/// properties the output layer reads and sets on it
enum OutputDevice {
    /// Per-device volume key used when no device UID can be read
    static let defaultDeviceUID = "default"

    // MARK: - Device Lookup

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        var defaultDeviceID = AudioDeviceID(0)
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &defaultDeviceID
        )

        return status == noErr ? defaultDeviceID : nil
    }

    /// Validates that a device ID is still valid and available
    /// - Parameter deviceID: The device ID to validate
    /// - Returns: true if device is valid, false otherwise
    static func isValid(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != 0 else { return false }

        // Check if device exists
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Check if property exists
        return AudioObjectHasProperty(deviceID, &propertyAddress)
    }

    /// Returns the preferred output device ID based on user selection
    /// Returns nil if user selected a specific device that's not available (privacy protection)
    static func preferredOutputDeviceID() -> AudioDeviceID? {
        // Check user preference
        if let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() {
            if let device = AudioDeviceManager.shared.findDevice(byUID: selectedUID) {
                let deviceID = device.deviceID

                guard deviceID != 0 else {
                    Logger.audio.error("Selected device '\(selectedUID)' has invalid device ID. Stopping playback")
                    return nil
                }

                // Validate device still exists before returning
                guard isValid(deviceID) else {
                    Logger.audio.error("Selected device '\(selectedUID)' is no longer valid. Stopping playback")
                    return nil
                }

                Logger.audio.debug("Using selected device: \(device.name) (\(device.id))")
                return deviceID
            }
            Logger.audio.error("Selected device '\(selectedUID)' not found. Stopping playback")
            return nil
        }

        if let defaultDeviceID = defaultOutputDeviceID() {
            // Validate before returning
            guard isValid(defaultDeviceID) else {
                Logger.audio.error("System default device is no longer valid")
                return nil
            }
            return defaultDeviceID
        }

        return nil
    }

    /// UID the per-device volume is stored under: the selected device's, else the system default's
    static func currentOutputDeviceUID() -> String {
        if let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() {
            // Return selected device UID if available
            if AudioDeviceManager.shared.findDevice(byUID: selectedUID) != nil {
                return selectedUID
            }
            // Device not found, keep the preference in case of reconnect or whatever
            Logger.audio.warning("Selected device '\(selectedUID)' not currently available")
        }

        // Fall back to system default for per-device volume tracking
        guard let defaultDeviceID = defaultOutputDeviceID() else {
            return defaultDeviceUID
        }
        return stringProperty(kAudioDevicePropertyDeviceUID, of: defaultDeviceID) ?? defaultDeviceUID
    }

    // MARK: - Properties

    private static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    /// The preferred device's nominal sample rate, nil (logged) when there is no device or the
    /// query fails, the output then keeps 44.1 kHz
    static func hardwareSampleRate() -> Float64? {
        guard let deviceID = preferredOutputDeviceID() else {
            Logger.audio.warning("Preferred output device unavailable, using 44.1kHz fallback")
            return nil
        }
        guard let rate = nominalSampleRate(deviceID) else {
            Logger.audio.warning("Sample rate query failed, using 44.1kHz fallback")
            return nil
        }
        Logger.audio.info("Hardware sample rate detected: \(String(format: "%.1f Hz", rate))")
        return rate
    }

    /// The nominal sample rate as the device reports it, nil when the query fails
    static func nominalSampleRate(_ deviceID: AudioDeviceID) -> Float64? {
        var address = globalAddress(kAudioDevicePropertyNominalSampleRate)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return status == noErr ? rate : nil
    }

    static func bufferFrameSize(_ deviceID: AudioDeviceID) -> UInt32? {
        var address = globalAddress(kAudioDevicePropertyBufferFrameSize)
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames)
        return status == noErr && frames > 0 ? frames : nil
    }

    static func setBufferFrameSize(_ frames: UInt32, on deviceID: AudioDeviceID) -> OSStatus {
        var address = globalAddress(kAudioDevicePropertyBufferFrameSize)
        var value = frames
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    static func bufferFrameSizeRange(_ deviceID: AudioDeviceID) -> ClosedRange<UInt32>? {
        var address = globalAddress(kAudioDevicePropertyBufferFrameSizeRange)
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &range)
        guard status == noErr else { return nil }
        return DeviceBufferSizing.frameRange(minimum: range.mMinimum, maximum: range.mMaximum)
    }

    static func transportType(_ deviceID: AudioDeviceID) -> UInt32? {
        var address = globalAddress(kAudioDevicePropertyTransportType)
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transportType)
        return status == noErr ? transportType : nil
    }

    static func stringProperty(_ selector: AudioObjectPropertySelector, of deviceID: AudioDeviceID) -> String? {
        var address = globalAddress(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    // MARK: - Output Volume

    /// Output-scope properties a volume change shows up on. The virtual main volume covers
    /// devices that only have per-channel controls; the scalars are listened to as well since not
    /// every driver reports changes on the virtual one.
    static let outputVolumeAddresses: [AudioObjectPropertyAddress] = {
        let virtualMain = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let scalars = [kAudioObjectPropertyElementMain, 1, 2].map {
            AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                       mScope: kAudioDevicePropertyScopeOutput, mElement: $0)
        }
        return [virtualMain] + scalars
    }()

    /// How far the device's own volume control (the one the system volume moves) turns its
    /// output down, in dB at or below 0. Nil when the device has no such control, its output is
    /// then fixed and nothing needs making up.
    static func outputAttenuation(_ deviceID: AudioDeviceID) -> Float? {
        guard let scalar = outputVolumeScalar(deviceID) else { return nil }
        // The device's own taper when it publishes one, the scalar as an amplitude otherwise
        for element in [kAudioObjectPropertyElementMain, 1] {
            if let decibels = decibels(forScalar: scalar, element: element, of: deviceID) {
                return decibels
            }
        }
        return SystemVolumeCompensation.decibels(forScalar: scalar)
    }

    /// The system volume of the device as a 0...1 scalar, nil without a volume control
    static func outputVolumeScalar(_ deviceID: AudioDeviceID) -> Float? {
        for candidate in outputVolumeAddresses.prefix(2) {
            var address = candidate
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var volume = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr,
                  volume.isFinite else { continue }
            return max(0, min(1, volume))
        }
        return nil
    }

    /// `scalar` as the element's control would set it, in dB below the control's maximum
    private static func decibels(forScalar scalar: Float, element: AudioObjectPropertyElement,
                                 of deviceID: AudioDeviceID) -> Float? {
        var convert = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalarToDecibels,
                                                 mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        var rangeAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeRangeDecibels,
                                                      mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(deviceID, &convert), AudioObjectHasProperty(deviceID, &rangeAddress) else {
            return nil
        }
        // Translated in place: the scalar goes in, its level in dB comes out
        var value = Float32(scalar)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &convert, 0, nil, &size, &value) == noErr else { return nil }
        var range = AudioValueRange()
        var rangeSize = UInt32(MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(deviceID, &rangeAddress, 0, nil, &rangeSize, &range) == noErr,
              range.mMaximum.isFinite, range.mMaximum > range.mMinimum else { return nil }
        // At the bottom of the range the control is as good as silent
        if Double(value) <= range.mMinimum { return -.infinity }
        let attenuation = Double(value) - range.mMaximum
        return attenuation.isFinite ? Float(min(attenuation, 0)) : nil
    }
}

// MARK: - DeviceBufferOverride

/// Device whose IO buffer size Thock changed and the size it had before, so it can be put back
/// once Thock stops using that device (device switch, idle stop, quit). The HAL scopes this
/// property to the process on current macOS and drops it when Thock exits, but while Thock runs
/// a stale override would keep the device cycling at Thock's size after Thock moved on, so it is
/// restored explicitly.
final class DeviceBufferOverride {
    /// The output's lifecycle lock, guards `override`
    private let lock: NSRecursiveLock
    private var override: (deviceID: AudioDeviceID, originalFrames: UInt32)?

    init(lock: NSRecursiveLock) {
        self.lock = lock
    }

    /// Sets the buffer size on the preferred device, first giving a device Thock left its own
    /// size back. Returns the size the device runs at, nil without a preferred device.
    func configurePreferredDevice(requested: UInt32, sampleRate: Float64) -> UInt32? {
        lock.lock()
        defer { lock.unlock() }

        guard let deviceID = OutputDevice.preferredOutputDeviceID() else {
            Logger.audio.error("Cannot configure audio: preferred output device unavailable")
            restore()
            return nil
        }

        if let override, override.deviceID != deviceID {
            restore()
        }

        let frames = apply(requested: requested, to: deviceID, sampleRate: sampleRate)
        measureHardwareLatency(deviceID: deviceID)
        return frames
    }

    /// Asks the device for `requested` frames, clamped to what the device and its transport can
    /// sustain. Returns the size the device runs at afterwards.
    @discardableResult
    func apply(requested: UInt32, to deviceID: AudioDeviceID, sampleRate: Float64) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }

        let decision = DeviceBufferSizing.effectiveFrames(
            requested: requested,
            range: OutputDevice.bufferFrameSizeRange(deviceID),
            transportType: OutputDevice.transportType(deviceID)
        )

        switch decision.adjustment {
        case .none:
            break
        case .wirelessFloor:
            Logger.audio.notice("Wireless output: raising buffer from \(requested) to \(decision.frames) frames, smaller buffers go silent over Bluetooth/AirPlay")
        case .deviceRange:
            Logger.audio.notice("Output device does not support \(requested) frames, using \(decision.frames) frames")
        }

        let current = OutputDevice.bufferFrameSize(deviceID)
        if current != decision.frames {
            let status = OutputDevice.setBufferFrameSize(decision.frames, on: deviceID)
            if status == noErr {
                if override == nil, let current {
                    override = (deviceID, current)
                }
            } else {
                // Leave the device as it was rather than guessing, the output follows its size below
                Logger.audio.error("Setting hardware buffer to \(decision.frames) frames failed (\(status)), keeping the device's \(current.map(String.init) ?? "unknown") frames")
            }
        }

        let effective = OutputDevice.bufferFrameSize(deviceID) ?? current ?? decision.frames
        let latencyMs = (Double(effective) / sampleRate) * 1000.0
        if effective != requested {
            Logger.audio.notice("Hardware buffer: \(effective) frames (~\(String(format: "%.1f", latencyMs))ms), latency setting asked for \(requested) frames")
        } else {
            Logger.audio.info("Hardware buffer configured: \(effective) frames (~\(String(format: "%.1f", latencyMs))ms)")
        }
        return effective
    }

    /// Puts back the buffer size Thock found on the device it last configured
    func restore() {
        lock.lock()
        defer { lock.unlock() }

        guard let override else { return }
        self.override = nil

        // A device that went away takes its setting with it
        guard OutputDevice.isValid(override.deviceID) else { return }

        let status = OutputDevice.setBufferFrameSize(override.originalFrames, on: override.deviceID)
        if status == noErr {
            Logger.audio.info("Restored device buffer to \(override.originalFrames) frames")
        } else {
            Logger.audio.warning("Restoring device buffer to \(override.originalFrames) frames failed: \(status)")
        }
    }
}
