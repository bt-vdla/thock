//
//  PermissionHelper.swift
//  Thock
//
//  Created by Kamil Łobiński on 07/03/2025.
//

import AppKit
import ApplicationServices
import CoreGraphics
import OSLog

extension Notification.Name {
    /// Something may have changed the app's privacy permissions (the user came back
    /// from System Settings, clicked the menu bar icon, the permission window saw a
    /// grant): whoever is waiting for a permission should check again.
    static let permissionRecheckRequested = Notification.Name("permissionRecheckRequested")
}

/// The single place that answers which privacy permission Thock needs and whether it has it.
///
/// Normal operation (key and mouse sounds, key overlay) only *listens* to input, which
/// needs Input Monitoring. Cleaning mode swallows key events with a `.defaultTap`, which
/// additionally needs Accessibility, so Accessibility is only asked for when the user
/// turns cleaning mode on.
enum PermissionHelper {
    enum Permission: Equatable {
        case inputMonitoring
        case accessibility
    }

    enum Feature: CaseIterable {
        case keyboardSounds
        case mouseSounds
        case keyOverlay
        case cleaningMode
    }

    // MARK: - Requirements

    /// The permission a feature's event tap needs.
    static func requiredPermission(for feature: Feature) -> Permission {
        switch feature {
        case .keyboardSounds, .mouseSounds, .keyOverlay:
            return .inputMonitoring
        case .cleaningMode:
            return .accessibility
        }
    }

    /// The permission the keyboard tap needs in its current mode.
    static func requiredPermission(forKeyboardTapInCleaningMode cleaningMode: Bool) -> Permission {
        requiredPermission(for: cleaningMode ? .cleaningMode : .keyboardSounds)
    }

    /// Tap options for the keyboard tap: only cleaning mode swallows events.
    static func keyboardTapOptions(cleaningMode: Bool) -> CGEventTapOptions {
        cleaningMode ? .defaultTap : .listenOnly
    }

    /// Whether cleaning mode may be turned on given the current Accessibility state.
    static func canEnableCleaningMode(accessibilityGranted: Bool) -> Bool {
        accessibilityGranted
    }

    /// Whether a listen-only tap is allowed. Either permission lets a listen-only tap
    /// receive events, so users who only granted Accessibility in the past keep working.
    static func canListen(inputMonitoringGranted: Bool, accessibilityGranted: Bool) -> Bool {
        inputMonitoringGranted || accessibilityGranted
    }

    // MARK: - Input Monitoring

    /// Whether Input Monitoring is granted.
    static func isInputMonitoringGranted() -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "onboardingSimulateNoAccess") { return false }
        #endif
        return CGPreflightListenEventAccess()
    }

    /// Asks for Input Monitoring. Shows the system prompt the first time and adds
    /// Thock to the Input Monitoring list so the user only has to flip the switch.
    @discardableResult
    static func requestInputMonitoring() -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "onboardingSimulateNoAccess") { return false }
        #endif
        let granted = CGRequestListenEventAccess()
        Logger.lifecycle.info("Requested Input Monitoring access (granted: \(granted))")
        return granted
    }

    /// Whether the keyboard and mouse listen-only taps may be created.
    static func canListenToInput() -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "onboardingSimulateNoAccess") { return false }
        #endif
        return canListen(inputMonitoringGranted: isInputMonitoringGranted(),
                         accessibilityGranted: isAccessibilityGranted())
    }

    // MARK: - Accessibility

    /// Whether Accessibility is granted. With `prompt`, macOS shows its own request dialog
    /// when it is not.
    static func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        guard prompt else { return AXIsProcessTrusted() }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Asks for Accessibility: the system dialog the first time, the Settings pane after that
    /// (macOS shows its dialog only once per app).
    static func requestAccessibility() {
        let promptedKey = "didPromptForAccessibility"
        if UserDefaults.standard.bool(forKey: promptedKey) {
            openSettings(for: .accessibility)
        } else {
            UserDefaults.standard.set(true, forKey: promptedKey)
            _ = isAccessibilityGranted(prompt: true)
        }
        Logger.lifecycle.info("Requested Accessibility access for cleaning mode")
    }

    // MARK: - Generic

    static func isGranted(_ permission: Permission) -> Bool {
        switch permission {
        case .inputMonitoring: return canListenToInput()
        case .accessibility: return isAccessibilityGranted()
        }
    }

    static func settingsURL(for permission: Permission) -> URL {
        switch permission {
        case .inputMonitoring:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        }
    }

    static func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(settingsURL(for: permission))
    }

    /// Main thread only. True while Input Monitoring reads as granted but the event tap still
    /// cannot be created: a stale TCC entry (the app was re-signed by an update) or a grant that
    /// needs a relaunch. Retrying will not help; the permission window says what will.
    static var isInputTapBlockedDespiteGrant = false

    /// Asks whoever waits for a permission to check again.
    static func requestRecheck() {
        NotificationCenter.default.post(name: .permissionRecheckRequested, object: nil)
    }
}
