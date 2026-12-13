import AppKit
import Foundation
import OSLog

/// Builds the diagnostics report from the running app and hands it to the user, as a file shown
/// in Finder or on the clipboard. See DiagnosticsReport for what it holds and leaves out.
enum DiagnosticsExporter {
    /// Supplies the input taps' state. Set by AppDelegate, which owns the trackers.
    static var inputTapProvider: (() -> DiagnosticsReport.InputTaps)?

    /// How many of the app's own log entries the report ends with
    static let logEntryLimit = 200

    /// Writes the report to ~/Library/Logs/Thock and selects it in Finder. Calls back on main
    /// with the file, or nil when it could not be written.
    static func exportToFile(completion: @escaping (URL?) -> Void) {
        build { text in
            let url: URL?
            do {
                url = try write(text)
            } catch {
                Logger.lifecycle.error("Writing the diagnostics report failed: \(error.localizedDescription)")
                url = nil
            }
            DispatchQueue.main.async {
                if let url {
                    Logger.lifecycle.info("Diagnostics report written")
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                completion(url)
            }
        }
    }

    /// Puts the report on the clipboard. Calls back on main.
    static func copyToClipboard(completion: @escaping (Bool) -> Void) {
        build { text in
            DispatchQueue.main.async {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                let copied = pasteboard.setString(text, forType: .string)
                Logger.lifecycle.info("Diagnostics report copied (\(copied))")
                completion(copied)
            }
        }
    }

    // MARK: - Building

    /// Reads the app's state on main, where the trackers and settings live, then the log and the
    /// audio output off main (reading the log store can take a moment). Calls back off main.
    private static func build(_ completion: @escaping (String) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        let generatedAt = Date()
        let leading = [appSection(), permissionSection(), inputSection()]
        let settings = settingsSection()
        DispatchQueue.global(qos: .userInitiated).async {
            let sections = leading + audioSections() + [settings]
            let log = recentLogLines()
            let report = DiagnosticsReport(generatedAt: generatedAt, sections: sections,
                                           logLines: log.lines, logUnavailableReason: log.failure)
            completion(report.render(scrubber: .current))
        }
    }

    private static func write(_ text: String) throws -> URL {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Thock", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appendingPathComponent("Thock-diagnostics-\(formatter.string(from: Date())).txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Sections

    private typealias Row = DiagnosticsReport.Row

    private static func appSection() -> DiagnosticsReport.Section {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return .init(title: "App", rows: [
            Row(label: "Version", value: "\(AppInfoHelper.appVersion) (\(AppInfoHelper.buildNumber))"),
            Row(label: "Bundle", value: Bundle.main.bundleIdentifier ?? "unknown"),
            Row(label: "macOS", value: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion) (\(ProcessInfo.processInfo.operatingSystemVersionString))"),
            Row(label: "Hardware", value: sysctlString("hw.model") ?? "unknown"),
            Row(label: "Architecture", value: machineArchitecture()),
            Row(label: "Uptime of app", value: String(format: "%.0f s", ProcessInfo.processInfo.systemUptime - launchUptime)),
            Row(label: "Language", value: LocalizationManager.shared.current.rawValue),
            Row(label: "Sounds enabled", value: DiagnosticsReport.yesNo(AppEngine.shared.isEnabled())),
        ])
    }

    private static func permissionSection() -> DiagnosticsReport.Section {
        .init(title: "Permissions", rows: [
            Row(label: "Input Monitoring", value: granted(PermissionHelper.isInputMonitoringGranted())),
            Row(label: "Accessibility", value: granted(PermissionHelper.isAccessibilityGranted())),
            Row(label: "Can listen to input", value: DiagnosticsReport.yesNo(PermissionHelper.canListenToInput())),
        ])
    }

    private static func inputSection() -> DiagnosticsReport.Section {
        guard let taps = inputTapProvider?() else {
            return .init(title: "Input taps", rows: [Row(label: "State", value: "not started")])
        }
        let yesNo = DiagnosticsReport.yesNo
        return .init(title: "Input taps", rows: [
            Row(label: "Waiting for permission", value: yesNo(taps.waitingForPermission)),
            Row(label: "Keyboard tap exists", value: yesNo(taps.keyboardTapExists)),
            Row(label: "Keyboard tap enabled", value: yesNo(taps.keyboardTapEnabled)),
            Row(label: "Keyboard tap mode", value: taps.keyboardCleaningModeTap ? "swallowing (cleaning mode)" : "listen only"),
            Row(label: "Keyboard tap re-enabled after timeout/user input", value: "\(taps.keyboardTapReEnables)"),
            Row(label: "Mouse tap exists", value: yesNo(taps.mouseTapExists)),
            Row(label: "Mouse tap enabled", value: yesNo(taps.mouseTapEnabled)),
            Row(label: "Mouse tap re-enabled after timeout/user input", value: "\(taps.mouseTapReEnables)"),
        ])
    }

    private static func audioSections() -> [DiagnosticsReport.Section] {
        let audio = SoundManager.shared.outputDiagnostics()
        let yesNo = DiagnosticsReport.yesNo
        let rate = audio.outputSampleRate
        let output = DiagnosticsReport.Section(title: "Audio output", rows: [
            Row(label: "Device", value: audio.deviceName ?? "none available"),
            Row(label: "Device UID", value: audio.deviceUID ?? "unknown"),
            Row(label: "Device selection", value: SettingsEngine.shared.getSelectedAudioDeviceUID() == nil ? "system default" : "chosen in Thock"),
            Row(label: "Transport", value: DiagnosticsReport.transportTypeName(audio.transportType)),
            Row(label: "Device sample rate", value: DiagnosticsReport.sampleRate(audio.deviceSampleRate)),
            Row(label: "Output sample rate", value: DiagnosticsReport.sampleRate(rate)),
            Row(label: "Requested buffer", value: DiagnosticsReport.frames(audio.requestedBufferFrames, sampleRate: rate)),
            Row(label: "Effective buffer", value: DiagnosticsReport.frames(audio.effectiveBufferFrames, sampleRate: rate)),
            Row(label: "Device buffer range", value: DiagnosticsReport.optional(audio.bufferFrameRange) { "\($0.lowerBound)-\($0.upperBound) frames" }),
            Row(label: "Ready", value: yesNo(audio.isReady)),
            Row(label: "Output running", value: yesNo(audio.isOutputRunning)),
            Row(label: "Unit reports running", value: DiagnosticsReport.optional(audio.unitReportsRunning, yesNo)),
            Row(label: "Output generation", value: "\(audio.outputGeneration)"),
            Row(label: "Init retries", value: "\(audio.initRetryCount)"),
            Row(label: "Render callbacks", value: "\(audio.recovery.callbackCount)"),
            Row(label: "Last render callback", value: DiagnosticsReport.seconds(audio.lastCallbackAge)),
            Row(label: "Stall recoveries", value: "\(audio.recovery.recoveryCount)"),
            Row(label: "Voices playing or queued", value: "\(audio.outstandingVoices)"),
            Row(label: "Idle timeout", value: String(format: "%.0f s", SettingsEngine.shared.getIdleTimeoutSeconds())),
            Row(label: "Output kind", value: audio.outputKind == .headphones ? "headphones" : "speakers"),
            Row(label: "Spatial renderer ready", value: yesNo(audio.spatialRendererReady)),
            Row(label: "Muted by music now", value: yesNo(audio.autoMutedByMusic)),
            Row(label: "Muted by microphone now", value: yesNo(audio.autoMutedByMicrophone)),
        ])
        let keyboardPack = SoundpackEngine.shared.getCurrentKeyboardSoundpack()
        let mousePack = SoundpackEngine.shared.getCurrentMouseSoundpack()
        let rates = audio.keyboardSoundSampleRates.map { DiagnosticsReport.sampleRate($0) }
        let packs = DiagnosticsReport.Section(title: "Soundpacks", rows: [
            Row(label: "Keyboard soundpack", value: describe(keyboardPack)),
            Row(label: "Keyboard sounds loaded", value: "\(audio.keyboardSoundCount)"),
            Row(label: "Keyboard sound sample rates", value: rates.isEmpty ? "none" : rates.joined(separator: ", ")),
            Row(label: "Mouse soundpack", value: describe(mousePack)),
            Row(label: "Mouse sounds loaded", value: "\(audio.mouseSoundCount)"),
        ])
        return [output, packs]
    }

    private static func settingsSection() -> DiagnosticsReport.Section {
        let settings = SettingsEngine.shared
        let yesNo = DiagnosticsReport.yesNo
        return .init(title: "Settings", rows: [
            Row(label: "Ignore rapid key events", value: yesNo(settings.isIgnoreRapidKeyEventsEnabled())),
            Row(label: "Modifier key sounds", value: settings.isModifierKeySoundDisabled() ? "off" : "on"),
            Row(label: "Mouse sounds", value: yesNo(settings.isMouseSoundEnabled())),
            Row(label: "Auto-mute on music", value: yesNo(settings.isAutoMuteOnMusicPlaybackEnabled())),
            Row(label: "Auto-mute on microphone", value: yesNo(settings.isAutoMuteOnMicrophoneUseEnabled())),
            Row(label: "Cleaning mode", value: yesNo(settings.isCleaningModeEnabled())),
            Row(label: "Spatial audio", value: yesNo(settings.isSpatialAudioEnabled())),
            Row(label: "Spatial width", value: String(format: "%.2f", settings.getSpatialWidth())),
            Row(label: "Soft clipping", value: yesNo(settings.isSoftClippingEnabled())),
            Row(label: "Pitch variation", value: String(format: "%.2f", settings.getPitchVariation())),
            Row(label: "Volume (master/keyboard/mouse)", value: String(format: "%.2f / %.2f / %.2f", settings.getVolume(), settings.getKeyboardVolume(), settings.getMouseVolume())),
            Row(label: "Auto-enable on headphones", value: yesNo(settings.isAutoEnableOnHeadphoneEnabled())),
            Row(label: "Key overlay", value: settings.isKeyOverlayEnabled() ? "on (\(settings.keyOverlayMode()))" : "off"),
            Row(label: "Constant volume", value: constantVolumeDescription()),
            // The mode and how many apps are chosen, never which ones
            Row(label: "App filter", value: "\(settings.getAppFilterMode().rawValue) (\(settings.getAppFilterBundleIDs().count) apps chosen)"),
            Row(label: "Muted by app filter now", value: yesNo(!AppFilterService.shared.isSoundAllowed)),
            Row(label: "Menu bar icon hidden", value: yesNo(settings.isMenuBarIconHidden())),
        ])
    }

    /// Whether constant volume is on and how far it raises the master right now. Main thread.
    private static func constantVolumeDescription() -> String {
        guard SettingsEngine.shared.isConstantVolumeEnabled() else { return "off" }
        let attenuation = OutputDevice.preferredOutputDeviceID().flatMap { OutputDevice.outputAttenuation($0) }
        let master = SettingsEngine.shared.getVolume()
        let compensated = SystemVolumeCompensation.compensatedMaster(master, outputAttenuation: attenuation)
        let device = attenuation.map { String(format: "%.1f dB", $0) } ?? "no volume control"
        return String(format: "on (device %@, master %.2f played as %.2f)", device, master, compensated)
    }

    // MARK: - Log

    /// The app's own most recent log entries, oldest first, filtered as DiagnosticsReport says
    private static func recentLogLines() -> (lines: [String], failure: String?) {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let subsystem = Logger.subsystem
            let predicate = NSPredicate(format: "subsystem == %@", subsystem)
            var lines: [String] = []
            for case let entry as OSLogEntryLog in try store.getEntries(matching: predicate) {
                guard DiagnosticsReport.includesLogEntry(category: entry.category, level: entry.level) else { continue }
                lines.append(DiagnosticsReport.logLine(date: entry.date, category: entry.category,
                                                       level: entry.level, message: entry.composedMessage))
                if lines.count > 2 * logEntryLimit {
                    lines.removeFirst(lines.count - logEntryLimit)
                }
            }
            return (Array(lines.suffix(logEntryLimit)), nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    // MARK: - Helpers

    /// When the app's code first ran, close enough to launch for the report
    private static let launchUptime = ProcessInfo.processInfo.systemUptime

    /// Starts the app uptime clock. Called once at launch.
    static func markLaunch() {
        _ = launchUptime
    }

    private static func granted(_ value: Bool) -> String {
        value ? "granted" : "not granted"
    }

    private static func describe(_ soundpack: Soundpack?) -> String {
        guard let soundpack else { return "none" }
        let kind = soundpack.path.hasPrefix("Soundpacks/") ? "custom" : "built-in"
        return "\(soundpack.brand) \(soundpack.name) (\(kind))"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func machineArchitecture() -> String {
        #if arch(arm64)
        let build = "arm64"
        #else
        let build = "x86_64"
        #endif
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let rosetta = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 && translated == 1
        return rosetta ? "\(build) (Rosetta)" : build
    }
}
