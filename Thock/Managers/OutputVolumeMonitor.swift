import Foundation
import CoreAudio

/// Watches the routed device's volume control for constant perceived volume, so the gain follows
/// the system volume as it moves instead of being polled. Updated and called back on the main
/// queue. A device without a volume control registers nothing and never calls back.
final class OutputVolumeMonitor {
    typealias AddListener = (AudioObjectID, AudioObjectPropertyAddress, @escaping AudioObjectPropertyListenerBlock) -> OSStatus
    typealias RemoveListener = (AudioObjectID, AudioObjectPropertyAddress, @escaping AudioObjectPropertyListenerBlock) -> Void

    private let addListener: AddListener
    private let removeListener: RemoveListener
    private let onChange: () -> Void
    private(set) var deviceID: AudioDeviceID?
    private var generation: UInt64 = 0
    private var registrations: [(object: AudioObjectID, address: AudioObjectPropertyAddress, callback: AudioObjectPropertyListenerBlock)] = []

    init(addListener: @escaping AddListener = { object, address, callback in
             var address = address
             guard AudioObjectHasProperty(object, &address) else { return kAudioHardwareUnknownPropertyError }
             return AudioObjectAddPropertyListenerBlock(object, &address, .main, callback)
         },
         removeListener: @escaping RemoveListener = { object, address, callback in
             var address = address
             AudioObjectRemovePropertyListenerBlock(object, &address, .main, callback)
         }, onChange: @escaping () -> Void) {
        self.addListener = addListener
        self.removeListener = removeListener
        self.onChange = onChange
    }

    deinit { removeListeners() }

    /// Follows `deviceID`'s volume, nil stops listening
    func update(deviceID: AudioDeviceID?) {
        guard self.deviceID != deviceID else { return }
        self.deviceID = deviceID
        removeListeners()
        guard let deviceID else { return }

        let expectedGeneration = generation
        let callback: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // A callback already queued for a device left behind is dropped
            guard let self, self.generation == expectedGeneration else { return }
            self.onChange()
        }
        for address in OutputDevice.outputVolumeAddresses where addListener(deviceID, address, callback) == noErr {
            registrations.append((deviceID, address, callback))
        }
    }

    private func removeListeners() {
        generation &+= 1
        for registration in registrations {
            removeListener(registration.object, registration.address, registration.callback)
        }
        registrations.removeAll()
    }
}
