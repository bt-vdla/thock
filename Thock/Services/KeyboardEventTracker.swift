import Cocoa
import OSLog
import KeyboardShortcuts

class KeyboardEventTracker {
    private var pressedKeys: Set<Int64> = []
    /// Held-key state for the visual overlay path, tracked separately so
    /// sound-related filters (rapid-event filter, music auto-mute, cleaning
    /// mode) can never leave it stale.
    private var visualPressedKeys: Set<Int64> = []
    private var eventMonitor: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var trackedRunLoop: CFRunLoop?
    /// Time of the last key press in milliseconds; releases are not recorded.
    private var lastEventTime: Double = 0
    /// Keys whose press the rapid-event filter muted, so their release is muted too.
    private var rapidKeys: Set<Int64> = []
    /// Last state each modifier sounded with, so a repeated flagsChanged that changes nothing for
    /// that key stays silent. A modifier with no entry sounds whatever its state.
    private var modifierStates: [Int64: Bool] = [:]
    /// Times the system disabled the tap (timeout or user input) and it was re-enabled
    private(set) var tapReEnableCount = 0
    
    /// Receives every key transition (keyCode, isKeyDown) for visual display,
    /// independent of sound-related settings. Invoked on the tap's run loop (main).
    var onKeyVisualEvent: ((_ keyCode: Int64, _ isKeyDown: Bool) -> Void)?

    /// Invoked when the tracker drops its held-key state (tap re-enable,
    /// stop tracking): overlays should clear any held-key visuals.
    var onKeyVisualReset: (() -> Void)?

    /// Invoked on main when the tap can't be created or has lost its permission
    /// (Input Monitoring missing or revoked): the app should ask for it again.
    var onTapUnavailable: (() -> Void)?

    /// Whether the event tap exists and is delivering events.
    var isTracking: Bool { eventMonitor != nil }

    /// Whether the system currently has the tap enabled.
    var isTapEnabled: Bool { eventMonitor.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Whether the tap swallows keys for cleaning mode rather than only listening.
    var isCleaningModeTap: Bool { eventMonitor != nil && tapIsActive }
    
    private var cleaningModeObserver: NSObjectProtocol?
    private var tapIsActive = false

    init() {
        cleaningModeObserver = NotificationCenter.default.addObserver(forName: .cleaningModeDidChange, object: nil, queue: nil) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.eventMonitor != nil else { return }
                if SettingsEngine.shared.isCleaningModeEnabled() != self.tapIsActive {
                    self.startTracking()
                }
            }
        }
    }

    deinit {
        if let cleaningModeObserver { NotificationCenter.default.removeObserver(cleaningModeObserver) }
        stopTracking()
    }
    
    /// Starts tracking key events.
    /// - Parameter delegate: The delegate to handle key events.
    func startTracking() {
        stopTracking()
        
        let eventMask: CGEventMask =
        (1 << CGEventType.keyDown.rawValue) |
        (1 << CGEventType.keyUp.rawValue) |
        (1 << CGEventType.flagsChanged.rawValue) |
        CGEventMask(1 << 14) // NSSystemDefined
        
        // AppDelegate owns the tracker and stops the tap before releasing it.
        let observer = Unmanaged.passUnretained(self).toOpaque()
        lastEventTime = currentTime()
        tapIsActive = SettingsEngine.shared.isCleaningModeEnabled()
        
        eventMonitor = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .tailAppendEventTap,
            options: PermissionHelper.keyboardTapOptions(cleaningMode: tapIsActive),
            eventsOfInterest: eventMask,
            callback: { _, type, event, userInfo in
                guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                let tracker = Unmanaged<KeyboardEventTracker>.fromOpaque(userInfo).takeUnretainedValue()
                
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    tracker.reenableTap()
                    return Unmanaged.passUnretained(event)
                }
                
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                
                // Forward the transition to the key overlay first, regardless of
                // any sound-related filtering below — cleaning mode included, so
                // releases swallowed there can never leave a key stuck lit.
                if let onKeyVisualEvent = tracker.onKeyVisualEvent {
                    switch type {
                    case .keyDown where !tracker.visualPressedKeys.contains(keyCode):
                        tracker.visualPressedKeys.insert(keyCode)
                        onKeyVisualEvent(keyCode, true)
                    case .keyUp:
                        tracker.visualPressedKeys.remove(keyCode)
                        onKeyVisualEvent(keyCode, false)
                    case .flagsChanged:
                        if let mask = tracker.modifierMask(for: keyCode) {
                            onKeyVisualEvent(keyCode, event.flags.contains(mask))
                        }
                    default:
                        break
                    }
                }
                
                if SettingsEngine.shared.isCleaningModeEnabled() {
                    if type == .keyDown,
                       let shortcut = KeyboardShortcuts.getShortcut(for: .toggleCleaningMode),
                       let shortcutKey = shortcut.key {
                        let relevantFlags: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
                        let eventModifiers = event.flags.intersection(relevantFlags)
                        let shortcutModifiers = CGEventFlags(rawValue: UInt64(shortcut.modifiers.rawValue)).intersection(relevantFlags)
                        if keyCode == Int64(shortcutKey.rawValue), eventModifiers == shortcutModifiers {
                            SettingsEngine.shared.toggleCleaningMode()
                        }
                    }
                    return nil
                }
                
                // Start latency measurement
                let latencyId = startLatencyMeasurement()
                recordLatencyCheckpoint(latencyId, point: .keyEventReceived)
                
                let soundAction = tracker.soundAction(
                    for: type, keyCode: keyCode,
                    isAutorepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                    flags: event.flags,
                    modifierSoundDisabled: SettingsEngine.shared.isModifierKeySoundDisabled())
                
                guard let action = soundAction else { return Unmanaged.passUnretained(event) }
                
                // Per-app filter (#66). Checked after held-key tracking so a key pressed in a
                // muted app and released elsewhere can't leave its key marked as held.
                guard AppFilterService.shared.isSoundAllowed else { return Unmanaged.passUnretained(event) }
                
                if SettingsEngine.shared.isIgnoreRapidKeyEventsEnabled(),
                   tracker.isRapid(keyCode: action.keyCode, isKeyDown: action.isKeyDown, at: tracker.currentTime()) {
                    return Unmanaged.passUnretained(event)
                }
                
                // The tap runs on the main run loop. Capture this event's keyboard before
                // another device can type and before leaving Carbon's supported thread.
                let layout = KeyLayout.Physical.fromKeyboardType(event.getIntegerValueField(.keyboardEventKeyboardType))
                SoundManager.playbackQueue.async {
                    SoundEngine.shared.play(for: action.keyCode, isKeyDown: action.isKeyDown, layout: layout, latencyId: latencyId)
                }
                
                return Unmanaged.passUnretained(event)
            },
            userInfo: observer
        )
        if let eventMonitor = eventMonitor {
            let runLoop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventMonitor, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            runLoopSource = source
            trackedRunLoop = runLoop
            CGEvent.tapEnable(tap: eventMonitor, enable: true)
        } else if tapIsActive {
            // Swallowing keys needs Accessibility. Without it, leave cleaning mode off and
            // keep normal sound working with a listen-only tap.
            Logger.keyboard.error("Failed to create cleaning mode event tap, falling back to listen-only")
            SettingsManager.shared.isCleaningMode = false
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .cleaningModeDidChange, object: nil)
            }
            PermissionHelper.requestAccessibility()
            startTracking()
        } else {
            Logger.keyboard.error("Failed to create event tap, Input Monitoring is likely missing")
            DispatchQueue.main.async { [weak self] in self?.onTapUnavailable?() }
        }
    }
    
    /// Stops tracking key events and releases the event tap and its run loop source.
    func stopTracking() {
        if let eventMonitor = eventMonitor {
            CFMachPortInvalidate(eventMonitor)
            self.eventMonitor = nil
        }

        // Remove the source from the run loop that registered it.
        if let source = runLoopSource, let runLoop = trackedRunLoop {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
        }
        pressedKeys.removeAll()
        rapidKeys.removeAll()
        modifierStates.removeAll()
        visualPressedKeys.removeAll()
        runLoopSource = nil
        trackedRunLoop = nil
        // Captured now: the owner often releases the tracker right after stopping it (or this
        // runs from deinit), and the reset must still reach the overlay and HUD.
        if let reset = onKeyVisualReset {
            DispatchQueue.main.async { reset() }
        }
    }
    
    /// Decides which key transition, if any, an event sounds as. Held keys are tracked here, before
    /// any filter runs: a muted release that skipped this would leave its key marked as held and
    /// silence that key's next press.
    ///
    /// A key-down the system marks as auto-repeat never sounds (#116). Holding a key makes the
    /// system post one every key-repeat interval (about ten a second); held-key tracking alone
    /// suppressed them only while the key was still recorded as held, and that record is cleared
    /// whenever the tap is re-enabled after the system disabled it or recreated, so a held key
    /// then sounded again on its next repeat. A modifier sounds only when its state changes, so
    /// a flagsChanged event that leaves it as it was (posted by remapping tools, or for a
    /// different key's change) does not replay it.
    func soundAction(for type: CGEventType, keyCode: Int64, isAutorepeat: Bool, flags: CGEventFlags,
                     modifierSoundDisabled: Bool) -> (keyCode: Int64, isKeyDown: Bool)? {
        switch type {
        case .keyDown:
            pressedKeys.insert(keyCode)
            // A repeat, including one of a key held since before the record was cleared: hold
            // it silently. Any other key-down is a new press even if the key still reads as
            // held: its release was missed (Secure Event Input turned on between press and
            // release, or an earlier tap swallowed the key-up), and must not mute the key.
            return isAutorepeat ? nil : (keyCode, true)
            
        case .keyUp:
            pressedKeys.remove(keyCode)
            return (keyCode, false)
            
        case .flagsChanged:
            // Event flags survive missed transitions. Side-specific masks also distinguish
            // releases while the opposite key stays held.
            guard let modifierMask = modifierMask(for: keyCode) else { return nil }
            let isDown = flags.contains(modifierMask)
            let previous = modifierStates.updateValue(isDown, forKey: keyCode)
            // Respect the user setting to ignore modifier key sounds
            guard !modifierSoundDisabled, previous != isDown else { return nil }
            return (keyCode, isDown)
            
        default:
            return nil
        }
    }
    
    /// Decides whether "Ignore rapid key events" mutes a key transition. A press is rapid when it
    /// follows the previous press within 10 ms, the burst that remappers and event-posting tools
    /// produce. Releases are never timed, so a press that lands right after another key's release
    /// still sounds. A release is muted only when its own press was.
    func isRapid(keyCode: Int64, isKeyDown: Bool, at time: Double) -> Bool {
        guard isKeyDown else { return rapidKeys.remove(keyCode) != nil }
        defer { lastEventTime = time }
        guard time - lastEventTime <= 10 else {
            rapidKeys.remove(keyCode)
            return false
        }
        rapidKeys.insert(keyCode)
        return true
    }
    
    // MARK: Private methods

    /// Maps a modifier key code to the event flag that reports its pressed state.
    func modifierMask(for keyCode: Int64) -> CGEventFlags? {
        switch keyCode {
        case 54: return CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
        case 55: return CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
        case 56: return CGEventFlags(rawValue: UInt64(NX_DEVICELSHIFTKEYMASK))
        case 57: return .maskAlphaShift
        case 58: return CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        case 59: return CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK))
        case 60: return CGEventFlags(rawValue: UInt64(NX_DEVICERSHIFTKEYMASK))
        case 61: return CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        case 62: return CGEventFlags(rawValue: UInt64(NX_DEVICERCTLKEYMASK))
        case 63: return .maskSecondaryFn
        default: return nil
        }
    }
    
    /// Re-enables the tap after the system disabled it.
    private func reenableTap() {
        guard let eventMonitor = eventMonitor else { return }
        pressedKeys.removeAll() // Key-up events may have been missed while disabled.
        rapidKeys.removeAll()
        modifierStates.removeAll()
        visualPressedKeys.removeAll()
        onKeyVisualReset?()
        CGEvent.tapEnable(tap: eventMonitor, enable: true)
        tapReEnableCount += 1
        Logger.keyboard.warning("Event tap was disabled by the system and re-enabled (re-enable #\(self.tapReEnableCount))")
        if !PermissionHelper.canListenToInput() {
            Logger.keyboard.error("Event tap lost its Input Monitoring permission")
            DispatchQueue.main.async { [weak self] in self?.onTapUnavailable?() }
        }
    }
    
    private func currentTime() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }
}
