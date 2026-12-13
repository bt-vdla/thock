// Tests for PermissionHelper's decisions: which permission each feature needs and
// when cleaning mode may turn on. See Thock/Helpers/PermissionHelper.swift.

import CoreGraphics
import Foundation
import Testing
@testable import Thock

struct PermissionHelperTests {
    @Test func listeningFeaturesNeedOnlyInputMonitoring() {
        #expect(PermissionHelper.requiredPermission(for: .keyboardSounds) == .inputMonitoring)
        #expect(PermissionHelper.requiredPermission(for: .mouseSounds) == .inputMonitoring)
        #expect(PermissionHelper.requiredPermission(for: .keyOverlay) == .inputMonitoring)
    }

    @Test func cleaningModeNeedsAccessibility() {
        #expect(PermissionHelper.requiredPermission(for: .cleaningMode) == .accessibility)
        #expect(PermissionHelper.requiredPermission(forKeyboardTapInCleaningMode: true) == .accessibility)
        #expect(PermissionHelper.requiredPermission(forKeyboardTapInCleaningMode: false) == .inputMonitoring)
    }

    @Test func onlyCleaningModeSwallowsKeyEvents() {
        #expect(PermissionHelper.keyboardTapOptions(cleaningMode: false) == .listenOnly)
        #expect(PermissionHelper.keyboardTapOptions(cleaningMode: true) == .defaultTap)
    }

    @Test func cleaningModeStaysOffWithoutAccessibility() {
        #expect(PermissionHelper.canEnableCleaningMode(accessibilityGranted: false) == false)
        #expect(PermissionHelper.canEnableCleaningMode(accessibilityGranted: true))
    }

    @Test func inputMonitoringAloneIsEnoughToListen() {
        #expect(PermissionHelper.canListen(inputMonitoringGranted: true, accessibilityGranted: false))
        #expect(PermissionHelper.canListen(inputMonitoringGranted: false, accessibilityGranted: true))
        #expect(PermissionHelper.canListen(inputMonitoringGranted: true, accessibilityGranted: true))
        #expect(PermissionHelper.canListen(inputMonitoringGranted: false, accessibilityGranted: false) == false)
    }

    @Test func normalCaseDeepLinksToInputMonitoring() {
        let url = PermissionHelper.settingsURL(for: PermissionHelper.requiredPermission(for: .keyboardSounds))
        #expect(url.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        #expect(PermissionHelper.settingsURL(for: .accessibility).absoluteString.hasSuffix("Privacy_Accessibility"))
    }
}
