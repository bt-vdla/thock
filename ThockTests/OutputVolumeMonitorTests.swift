import Testing
import Foundation
import CoreAudio
import AudioToolbox
@testable import Thock

@Suite(.serialized)
struct OutputVolumeMonitorTests {
    @Test func volumeChangesOnTheDeviceCallBack() throws {
        let properties = VolumeProperties()
        var changes = 0
        let monitor = properties.monitor { changes += 1 }
        monitor.update(deviceID: 10)

        #expect(properties.registrations.count == OutputDevice.outputVolumeAddresses.count)
        try properties.send(object: 10, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        #expect(changes == 1)
        try properties.send(object: 10, selector: kAudioDevicePropertyVolumeScalar)
        #expect(changes == 2)
    }

    @Test func deviceWithoutVolumeControlRegistersNothing() {
        let properties = VolumeProperties()
        properties.supported = false
        let monitor = properties.monitor {}
        monitor.update(deviceID: 10)
        #expect(properties.registrations.isEmpty)
        #expect(monitor.deviceID == 10)
    }

    @Test func switchingOrStoppingDropsQueuedCallbacks() throws {
        let properties = VolumeProperties()
        var changes = 0
        let monitor = properties.monitor { changes += 1 }
        monitor.update(deviceID: 10)
        let oldCallback = try properties.callback(object: 10, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume)

        monitor.update(deviceID: 20)
        properties.invoke(oldCallback)
        #expect(changes == 0)
        #expect(!properties.registrations.values.contains { $0.object == 10 })

        let currentCallback = try properties.callback(object: 20, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        monitor.update(deviceID: nil)
        properties.invoke(currentCallback)
        #expect(changes == 0)
        #expect(properties.registrations.isEmpty)
    }

    @Test func sameDeviceKeepsItsListeners() throws {
        let properties = VolumeProperties()
        var changes = 0
        let monitor = properties.monitor { changes += 1 }
        monitor.update(deviceID: 10)
        let callback = try properties.callback(object: 10, selector: kAudioDevicePropertyVolumeScalar)
        monitor.update(deviceID: 10)
        properties.invoke(callback)
        #expect(changes == 1)
    }
}

private final class VolumeProperties {
    struct Registration {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let callback: AudioObjectPropertyListenerBlock
    }
    var supported = true
    var registrations: [String: Registration] = [:]

    func monitor(onChange: @escaping () -> Void) -> OutputVolumeMonitor {
        OutputVolumeMonitor(addListener: { [self] object, address, callback in
                                guard supported else { return kAudioHardwareUnknownPropertyError }
                                registrations[key(object, address)] = Registration(object: object, address: address, callback: callback)
                                return noErr
                            },
                            removeListener: { [self] object, address, _ in
                                registrations.removeValue(forKey: key(object, address))
                            }, onChange: onChange)
    }

    func callback(object: AudioObjectID, selector: AudioObjectPropertySelector) throws -> AudioObjectPropertyListenerBlock {
        try #require(registrations.values.first { $0.object == object && $0.address.mSelector == selector }?.callback)
    }

    func send(object: AudioObjectID, selector: AudioObjectPropertySelector) throws {
        invoke(try callback(object: object, selector: selector))
    }

    func invoke(_ callback: AudioObjectPropertyListenerBlock) {
        var address = AudioObjectPropertyAddress()
        withUnsafePointer(to: &address) { callback(1, $0) }
    }

    private func key(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> String {
        "\(object)-\(address.mSelector)-\(address.mScope)-\(address.mElement)"
    }
}
