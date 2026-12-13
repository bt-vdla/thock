import Cocoa
import AppKit
import UserNotifications
import OSLog

class AppDelegate: NSObject, NSApplicationDelegate, MenuBarControllerDelegate {
    private var statusBarItem: NSStatusItem!
    var menuBarController: MenuBarController!
    private var keyboardEventTracker: KeyboardEventTracker!
    private var mouseEventTracker: MouseEventTracker!
    private var isWaitingForPermission = false
    private var permissionObservers: [NSObjectProtocol] = []
    private var didCompleteOneTimeSetup = false
    
    // MARK: - App Lifecycle
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        DiagnosticsExporter.markLaunch()
        DiagnosticsExporter.inputTapProvider = { [weak self] in
            self?.inputTapDiagnostics() ?? DiagnosticsReport.InputTaps(
                waitingForPermission: false, keyboardTapExists: false, keyboardTapEnabled: false,
                keyboardCleaningModeTap: false, keyboardTapReEnables: 0, mouseTapExists: false,
                mouseTapEnabled: false, mouseTapReEnables: 0)
        }
        setupMenuBar()
        initializeAudio()

        if #available(macOS 14.0, *), OnboardingWindowController.shared.shouldShowOnLaunch {
            OnboardingWindowController.shared.statusItemButton = statusBarItem.button
            OnboardingWindowController.shared.show()
        }

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "onboardingSimulateNoAccess") || UserDefaults.standard.bool(forKey: "onboardingShowRecovery") {
            showPermissionRecovery(takeFocus: !UserDefaults.standard.bool(forKey: "onboardingSimulateRevocation"))
        }
        #endif

        startPermissionObservers()

        if PermissionHelper.canListenToInput() {
            continueAppInitialization()
        } else {
            // Ask up front (adds Thock to the Input Monitoring list) unless onboarding
            // is about to walk the user through it.
            if !isOnboardingVisible() { PermissionHelper.requestInputMonitoring() }
            handleInputPermissionMissing(takeFocus: true)
        }
    }
    
    /// Opening Thock again while it runs (Finder, Spotlight, Launchpad, `open -a Thock`)
    /// shows settings: the way back when the menu bar icon is hidden (#33).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isOnboardingVisible() {
            NSApp.activate(ignoringOtherApps: true)
            return false
        }
        Logger.lifecycle.info("App reopened, showing settings")
        SettingsWindowPresenter.show()
        return false
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        permissionObservers.forEach {
            NotificationCenter.default.removeObserver($0)
            DistributedNotificationCenter.default().removeObserver($0)
        }
        keyboardEventTracker?.stopTracking()
        mouseEventTracker?.stopTracking()
        PipeListenerService.shared.cleanUp()
        // Hand the output device its own IO buffer size back
        SoundManager.shared.releaseOutputDevice()
    }
    
    // MARK: - MenuBarControllerDelegate
    
    func quitApp() {
        NSApplication.shared.terminate(nil)
    }
    
    // MARK: - Diagnostics

    /// The input taps' state for the diagnostics report. Main thread, where the taps run.
    private func inputTapDiagnostics() -> DiagnosticsReport.InputTaps {
        DiagnosticsReport.InputTaps(
            waitingForPermission: isWaitingForPermission,
            keyboardTapExists: keyboardEventTracker?.isTracking ?? false,
            keyboardTapEnabled: keyboardEventTracker?.isTapEnabled ?? false,
            keyboardCleaningModeTap: keyboardEventTracker?.isCleaningModeTap ?? false,
            keyboardTapReEnables: keyboardEventTracker?.tapReEnableCount ?? 0,
            mouseTapExists: mouseEventTracker?.isTracking ?? false,
            mouseTapEnabled: mouseEventTracker?.isTapEnabled ?? false,
            mouseTapReEnables: mouseEventTracker?.tapReEnableCount ?? 0
        )
    }

    // MARK: - Setup
    
    private func setupMenuBar() {
        statusBarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menuBarController = MenuBarController(statusBarItem: statusBarItem, delegate: self)
        menuBarController.updateMenuBarIcon(for: AppEngine.shared.isEnabled())
        AppUpdater.shared.onUpdateAvailabilityChange = { [weak self] isAvailable in
            self?.menuBarController.setUpdateAvailable(isAvailable)
        }
        AppUpdater.shared.start()
    }

    private func setupGlobalShortcuts() {
        GlobalShortcutManager.shared.setupGlobalShortcuts()
    }
    
    private func initializeKeyboardEventTracker() {
        if keyboardEventTracker == nil {
            keyboardEventTracker = KeyboardEventTracker()
            keyboardEventTracker.onKeyVisualEvent = { keyCode, isKeyDown in
                KeyOverlayManager.shared.handleKeyEvent(keyCode: keyCode, isKeyDown: isKeyDown)
                KeyHudManager.shared.handleKeyEvent(keyCode: keyCode, isKeyDown: isKeyDown)
            }
            keyboardEventTracker.onKeyVisualReset = {
                KeyOverlayManager.shared.model.reset()
                KeyHudManager.shared.model.reset()
            }
            keyboardEventTracker.onTapUnavailable = { [weak self] in
                self?.handleInputPermissionMissing(takeFocus: false)
            }
            keyboardEventTracker.startTracking()
        }
    }
    
    private func initializeMouseEventTracker() {
        if mouseEventTracker == nil {
            mouseEventTracker = MouseEventTracker()
            mouseEventTracker.onTapUnavailable = { [weak self] in
                self?.handleInputPermissionMissing(takeFocus: false)
            }
            mouseEventTracker.startTrackingIfEnabled()
        }
    }
    
    private func initializeAudioMonitor() {
        _ = AppFilterService.shared
        _ = AudioMonitor.shared
        _ = MicrophoneMonitor.shared
    }
    
    // MARK: - Permission Monitoring
    
    /// Permissions are re-checked on events instead of polled: when the app becomes active,
    /// when the menu bar icon is clicked, and when the permission window sees a change.
    /// A missing or revoked permission is also detected by the trackers themselves
    /// (tap creation fails, or the tap gets disabled).
    private func startPermissionObservers() {
        permissionObservers.append(NotificationCenter.default.addObserver(
            forName: .permissionRecheckRequested, object: nil, queue: .main
        ) { [weak self] _ in
            self?.recheckPermissions()
        })
        permissionObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.recheckPermissions()
        })
        // Accessibility only matters for cleaning mode: leave it if access goes away.
        permissionObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard SettingsEngine.shared.isCleaningModeEnabled(), !PermissionHelper.isAccessibilityGranted() else { return }
                Logger.lifecycle.warning("Accessibility revoked, turning cleaning mode off")
                SettingsEngine.shared.setCleaningMode(false)
            }
        })
    }

    private func recheckPermissions() {
        if SettingsEngine.shared.isCleaningModeEnabled(), !PermissionHelper.isAccessibilityGranted() {
            SettingsEngine.shared.setCleaningMode(false)
        }

        let canListen = PermissionHelper.canListenToInput()
        if isWaitingForPermission {
            guard canListen else { return }
            Logger.lifecycle.info("Input Monitoring granted, starting event trackers")
            isWaitingForPermission = false
            menuBarController.setNeedsAuthorization(false)
            continueAppInitialization()
        } else if !canListen, keyboardEventTracker != nil {
            Logger.lifecycle.warning("Input Monitoring revoked, stopping event trackers")
            handleInputPermissionMissing(takeFocus: false)
        }
    }

    /// Stops the trackers and shows the permission window until Input Monitoring is back.
    private func handleInputPermissionMissing(takeFocus: Bool) {
        if SettingsEngine.shared.isCleaningModeEnabled() {
            SettingsEngine.shared.setCleaningMode(false)
        }
        keyboardEventTracker?.stopTracking()
        keyboardEventTracker = nil
        mouseEventTracker?.stopTracking()
        mouseEventTracker = nil

        isWaitingForPermission = true
        menuBarController.setNeedsAuthorization(true)
        showPermissionRecovery(takeFocus: takeFocus)
    }

    private func isOnboardingVisible() -> Bool {
        if #available(macOS 14.0, *) {
            return MainActor.assumeIsolated { OnboardingWindowController.shared.isShowingOnboarding }
        }
        return false
    }

    private func showPermissionRecovery(takeFocus: Bool) {
        if #available(macOS 14.0, *) {
            MainActor.assumeIsolated {
                OnboardingWindowController.shared.showPermissionRecovery(takeFocus: takeFocus)
            }
        }
    }
    
    // MARK: - Initialization
    
    private func initializeAudio() {
        migrateCustomSoundsDirectoryIfNeeded()
        SoundpackEngine.shared.loadInitialSoundpacks()

        AudioDeviceManager.shared.startMonitoring()
        HeadphoneDetector.shared.startMonitoring()
    }

    private func continueAppInitialization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error = error {
                Logger.lifecycle.error("Error requesting notification permissions: \(error.localizedDescription)")
            }
        }

        _ = PipeListenerService.shared
        initializeKeyboardEventTracker()
        guard keyboardEventTracker?.isTracking == true else {
            // Permission checks passed but the tap still can't be created (e.g. the
            // permission moved in System Settings): treat it as missing.
            handleInputPermissionMissing(takeFocus: false)
            return
        }
        NotificationCenter.default.post(name: .keyboardTrackingDidStart, object: nil)
        initializeMouseEventTracker()
        initializeAudioMonitor()

        menuBarController.updateMenuBarIcon(for: AppEngine.shared.isEnabled())
        
        KeyOverlayManager.shared.applyInitialState()
        KeyHudManager.shared.applyInitialState()
        
        guard !didCompleteOneTimeSetup else { return }
        didCompleteOneTimeSetup = true
        setupGlobalShortcuts()
        setupSleepWakeMonitoring()
    }
    
    // MARK: - Migration
    
    private func migrateCustomSoundsDirectoryIfNeeded() {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Thock")
        let old = support.appendingPathComponent("CustomSounds")
        let new = support.appendingPathComponent("Soundpacks")
        
        guard FileManager.default.fileExists(atPath: old.path),
              !FileManager.default.fileExists(atPath: new.path) else { return }
        
        try? FileManager.default.moveItem(at: old, to: new)
    }
    
    // MARK: - Sleep/Wake
    
    private func setupSleepWakeMonitoring() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }
    
    @objc private func handleSystemWillSleep(_ notification: Notification) {
        Logger.audio.info("System going to sleep")
    }
    
    @objc private func handleSystemDidWake(_ notification: Notification) {
        Logger.audio.info("System woke from sleep, reinitializing audio system")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            AudioDeviceManager.shared.enumerateAndCacheDevices()
            SoundManager.shared.reinitializeAfterWake()
        }
    }
}
