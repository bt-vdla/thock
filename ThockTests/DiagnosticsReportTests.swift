// Tests for the diagnostics report: scrubbing personal data, the log filter, formatting, the
// recovery guard's counters it reports, and the keyboard tracker's repeat handling (#116).
// See Thock/Helpers/DiagnosticsReport.swift.

import CoreAudio
import CoreGraphics
import Foundation
import OSLog
import Testing
@testable import Thock

struct DiagnosticsReportTests {
    private let scrubber = DiagnosticsReport.Scrubber(homeDirectory: "/Users/jdoe",
                                                      userNames: ["jdoe", "Jane", "Doe", "J"])

    @Test func scrubberReplacesHomeFolderAndNames() {
        let text = "Loaded /Users/jdoe/Library/Application Support/Thock for Jane's AirPods (jdoe)"
        #expect(scrubber.scrub(text) == "Loaded ~/Library/Application Support/Thock for <user>'s AirPods (<user>)")
    }

    @Test func scrubberMatchesNamesAsWholeWordsOnly() {
        // "Doe" inside another word, and one-letter name parts, are left alone
        #expect(scrubber.scrub("Doesn't matter, JDOE and doe go") == "Doesn't matter, <user> and <user> go")
        #expect(scrubber.scrub("J key") == "J key")
    }

    @Test func scrubberMasksHardwareAddresses() {
        let uid = "AC-1F-6B-2C-3D-4E:output and 00:11:22:aa:bb:cc"
        #expect(scrubber.scrub(uid) == "xx-xx-xx-xx-xx-xx:output and xx-xx-xx-xx-xx-xx")
        // A built-in device's UID has no address to mask
        #expect(scrubber.scrub("BuiltInSpeakerDevice") == "BuiltInSpeakerDevice")
    }

    @Test func renderedReportIsScrubbed() {
        let report = DiagnosticsReport(
            generatedAt: Date(timeIntervalSince1970: 0),
            sections: [.init(title: "Audio output", rows: [.init(label: "Device", value: "Jane's AirPods")])],
            logLines: ["opened /Users/jdoe/x"], logUnavailableReason: nil)
        let text = report.render(scrubber: scrubber)
        #expect(text.contains("== Audio output =="))
        #expect(text.contains("Device: <user>'s AirPods"))
        #expect(text.contains("opened ~/x"))
        #expect(!text.contains("Jane"))
        #expect(!text.contains("jdoe"))
    }

    @Test func renderedReportSaysWhyTheLogIsMissing() {
        let report = DiagnosticsReport(generatedAt: Date(), sections: [], logLines: [],
                                       logUnavailableReason: "denied")
        #expect(report.render(scrubber: scrubber).contains("(log unavailable: denied)"))
    }

    @Test func logFilterLeavesOutKeystrokeCategoriesAndDebug() {
        #expect(!DiagnosticsReport.includesLogEntry(category: "latency", level: .info))
        #expect(!DiagnosticsReport.includesLogEntry(category: "ui", level: .error))
        #expect(!DiagnosticsReport.includesLogEntry(category: "audio", level: .debug))
        #expect(DiagnosticsReport.includesLogEntry(category: "audio", level: .notice))
        #expect(DiagnosticsReport.includesLogEntry(category: "keyboard", level: .error))
    }

    @Test func logLineIsOneLine() {
        let line = DiagnosticsReport.logLine(date: Date(), category: "audio", level: .error, message: "a\nb")
        #expect(!line.contains("\n"))
        #expect(line.hasSuffix("[audio] error: a b"))
    }

    @Test func transportTypesAreNamed() {
        #expect(DiagnosticsReport.transportTypeName(kAudioDeviceTransportTypeBluetooth) == "Bluetooth (blue)")
        #expect(DiagnosticsReport.transportTypeName(kAudioDeviceTransportTypeBuiltIn) == "built-in (bltn)")
        #expect(DiagnosticsReport.transportTypeName(nil) == "unknown")
        #expect(DiagnosticsReport.fourCharCode(1) == "0x00000001")
    }

    @Test func framesShowLatency() {
        #expect(DiagnosticsReport.frames(480, sampleRate: 48000) == "480 frames (10.0 ms)")
        #expect(DiagnosticsReport.frames(nil, sampleRate: 48000) == "unknown")
        #expect(DiagnosticsReport.sampleRate(44100) == "44100 Hz")
    }
}

struct PlaybackRecoveryGuardDiagnosticsTests {
    @Test func countsCallbacksAndRecoveries() {
        let guardian = PlaybackRecoveryGuard(observationInterval: 1, cooldown: 10)
        #expect(guardian.snapshot() == .init(callbackCount: 0, lastCallbackHostTime: nil, recoveryCount: 0))
        guardian.recordCallback()
        guardian.recordCallback()
        let afterCallbacks = guardian.snapshot()
        #expect(afterCallbacks.callbackCount == 2)
        #expect(afterCallbacks.lastCallbackHostTime != nil)

        let probe = guardian.beginProbe(generation: 1, now: 100)!
        #expect(guardian.authorizeRecovery(probe, generation: 1, expectedRunning: true, hasPendingSounds: true,
                                           deviceAvailable: true, now: 101))
        #expect(guardian.snapshot().recoveryCount == 1)

        // A probe that sees progress is not a recovery
        let second = guardian.beginProbe(generation: 1, now: 200)!
        guardian.recordCallback()
        #expect(!guardian.authorizeRecovery(second, generation: 1, expectedRunning: true, hasPendingSounds: true,
                                            deviceAvailable: true, now: 201))
        #expect(guardian.snapshot().recoveryCount == 1)
    }
}

struct KeyRepeatSoundTests {
    private func press(_ tracker: KeyboardEventTracker, _ key: Int64, repeat isRepeat: Bool = false) -> Bool? {
        tracker.soundAction(for: .keyDown, keyCode: key, isAutorepeat: isRepeat, flags: [],
                            modifierSoundDisabled: false)?.isKeyDown
    }

    @Test func heldKeyRepeatsStaySilent() {
        let tracker = KeyboardEventTracker()
        #expect(press(tracker, 0) == true)
        #expect(press(tracker, 0, repeat: true) == nil)
        #expect(press(tracker, 0, repeat: true) == nil)
        #expect(tracker.soundAction(for: .keyUp, keyCode: 0, isAutorepeat: false, flags: [],
                                    modifierSoundDisabled: false)?.isKeyDown == false)
    }

    @Test func repeatOfAKeyHeldBeforeTrackingStaysSilent() {
        // The held-key record was cleared (tap re-enabled) while the key kept repeating (#116)
        let tracker = KeyboardEventTracker()
        #expect(press(tracker, 4, repeat: true) == nil)
        #expect(press(tracker, 4, repeat: true) == nil)
        #expect(tracker.soundAction(for: .keyUp, keyCode: 4, isAutorepeat: false, flags: [],
                                    modifierSoundDisabled: false)?.isKeyDown == false)
        #expect(press(tracker, 4) == true)
    }

    @Test func freshPressAfterAMissedReleaseStillSounds() {
        // Secure Event Input turned on between press and release, so the key-up never arrived
        let tracker = KeyboardEventTracker()
        #expect(press(tracker, 48) == true)
        #expect(press(tracker, 48) == true)
        #expect(press(tracker, 48, repeat: true) == nil)
    }

    @Test func visualResetReachesTheOverlayAfterTheTrackerIsReleased() async {
        // stopTracking runs again from deinit, so the continuation is resumed once only
        var pending: CheckedContinuation<Void, Never>?
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pending = continuation
            var tracker: KeyboardEventTracker? = KeyboardEventTracker()
            tracker?.onKeyVisualReset = {
                pending?.resume()
                pending = nil
            }
            tracker?.stopTracking()
            tracker = nil
        }
    }

    @Test func modifierSoundsOnlyWhenItsStateChanges() {
        let tracker = KeyboardEventTracker()
        let leftShift: Int64 = 56
        let shiftDown = tracker.modifierMask(for: leftShift)!
        func flags(_ value: CGEventFlags) -> Bool? {
            tracker.soundAction(for: .flagsChanged, keyCode: leftShift, isAutorepeat: false, flags: value,
                                modifierSoundDisabled: false)?.isKeyDown
        }
        #expect(flags(shiftDown) == true)
        // The same state posted again, e.g. by a remapping tool
        #expect(flags(shiftDown) == nil)
        #expect(flags([]) == false)
        #expect(flags([]) == nil)
        #expect(flags(shiftDown) == true)
    }

    @Test func disabledModifierSoundsStillTrackState() {
        let tracker = KeyboardEventTracker()
        let leftShift: Int64 = 56
        let shiftDown = tracker.modifierMask(for: leftShift)!
        #expect(tracker.soundAction(for: .flagsChanged, keyCode: leftShift, isAutorepeat: false,
                                    flags: shiftDown, modifierSoundDisabled: true) == nil)
        #expect(tracker.soundAction(for: .flagsChanged, keyCode: leftShift, isAutorepeat: false,
                                    flags: [], modifierSoundDisabled: false)?.isKeyDown == false)
    }

    @Test func systemDefinedEventsNeverSound() {
        let tracker = KeyboardEventTracker()
        let systemDefined = CGEventType(rawValue: 14)!
        #expect(tracker.soundAction(for: systemDefined, keyCode: 0, isAutorepeat: false, flags: [],
                                    modifierSoundDisabled: false) == nil)
    }
}
