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
    /// Light poll of the permission: picks up a grant made while Thock is in the background
    /// (a menu bar app rarely becomes active) and a revocation that leaves the tap enabled
    private var permissionPollTimer: Timer?
    private var lastPolledCanListen = false
    /// Set while the trackers are being started, so a recheck posted meanwhile cannot re-enter
    private var isStartingTrackers = false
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
        Task.detached(priority: .utility) { await SoundpackRegistryService.refreshRegistryIdsIfStale() }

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
        lastPolledCanListen = PermissionHelper.canListenToInput()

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
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
        permissionObservers.forEach {
            NotificationCenter.default.removeObserver($0)
            DistributedNotificationCenter.default().removeObserver($0)
        }
        keyboardEventTracker?.stopTracking()
        mouseEventTracker?.stopTracking()
        PipeListenerService.shared.cleanUp()
        menuBarController?.forgetSavedIconVisibility()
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
    
    /// Permissions are re-checked on events: when the app becomes active, when the menu bar
    /// icon is clicked, when the permission window sees a change and when Accessibility changes.
    /// A light poll backs them up (every second while waiting for access, every few seconds
    /// otherwise): Thock usually never becomes active, and a revoked listen-only tap often just
    /// stops receiving events without being disabled.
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
        // Accessibility gates cleaning mode, and still lets a legacy Accessibility-only setup
        // listen: recheck both when it changes (the new value settles a moment later).
        permissionObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self?.recheckPermissions()
            }
        })
        schedulePermissionPoll()
    }

    /// (Re)starts the poll at the cadence the current state needs
    private func schedulePermissionPoll() {
        let interval: TimeInterval = isWaitingForPermission ? 1 : 5
        if let timer = permissionPollTimer, timer.isValid, timer.timeInterval == interval { return }
        permissionPollTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.pollPermission()
        }
        timer.tolerance = interval / 2
        RunLoop.main.add(timer, forMode: .common)
        permissionPollTimer = timer
    }

    private func pollPermission() {
        let canListen = PermissionHelper.canListenToInput()
        let wasListening = lastPolledCanListen
        lastPolledCanListen = canListen
        if isWaitingForPermission {
            // Only a fresh grant: one that already reads as granted while the tap stays blocked
            // is retried on the user's next move, not every second.
            guard canListen, !wasListening else { return }
            recheckPermissions()
        } else if !canListen, keyboardEventTracker != nil {
            recheckPermissions()
        }
    }

    private func recheckPermissions() {
        guard !isStartingTrackers else { return }
        if SettingsEngine.shared.isCleaningModeEnabled(), !PermissionHelper.isAccessibilityGranted() {
            Logger.lifecycle.warning("Accessibility missing, turning cleaning mode off")
            SettingsEngine.shared.setCleaningMode(false)
        }

        let canListen = PermissionHelper.canListenToInput()
        if !canListen {
            PermissionHelper.isInputTapBlockedDespiteGrant = false
        }
        if isWaitingForPermission {
            guard canListen else { return }
            Logger.lifecycle.info("Input Monitoring granted, starting event trackers")
            isWaitingForPermission = false
            menuBarController.setNeedsAuthorization(false)
            continueAppInitialization()
            schedulePermissionPoll()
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
        schedulePermissionPoll()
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
        isStartingTrackers = true
        initializeKeyboardEventTracker()
        isStartingTrackers = false
        guard keyboardEventTracker?.isTracking == true else {
            // Permission checks passed but the tap still can't be created (a stale TCC entry
            // after the app was re-signed, or a grant that needs a relaunch). Retrying will not
            // help, so the permission window says to relaunch or re-add Thock instead of
            // reading as granted.
            let blocked = PermissionHelper.canListenToInput()
            PermissionHelper.isInputTapBlockedDespiteGrant = blocked
            if blocked {
                Logger.lifecycle.error("Input access reads as granted but the event tap can't be created")
            }
            handleInputPermissionMissing(takeFocus: false)
            return
        }
        PermissionHelper.isInputTapBlockedDespiteGrant = false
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
