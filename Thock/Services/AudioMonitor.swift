import Foundation
import AppKit

/**
 Monitors the state of the Apple Music, Spotify, and VLC applications to determine if music is currently playing.
 
 This class uses an `osascript` subprocess to query the `player state` of running music apps.
 This approach was chosen as a workaround for the complexities and silent failures associated with using `ScriptingBridge`,
 especially in unsigned applications that may not correctly trigger system permissions prompts for Automation.
 
 Before invoking `osascript`, the monitor checks `NSWorkspace.shared.runningApplications` to determine which
 music apps are actually running. This avoids relying on AppleScript's `application "X" is running` construct,
 which can unexpectedly launch apps on some macOS versions. If no monitored apps are running, the `osascript`
 call is skipped entirely.
 
 The subprocess is blocking, so polling runs on a private queue rather than the main run loop: the main run
 loop also hosts the event taps and the UI, and blocking it for an `osascript` round trip delayed both.
 Each polling session has a generation number, so a query that was already running when polling stopped
 (or restarted) can never publish into the next session.

 The monitor polls at a set interval (`3.0` seconds) to update the `isMusicAppPlaying` property.
 */
class AudioMonitor {
    /// A shared singleton instance of the `AudioMonitor`.
    static let shared = AudioMonitor()
    
    /// A boolean property indicating whether music is currently playing in the Music app.
    var isMusicAppPlaying: Bool { state.isPlaying }

    /// Thread-safe, generation-gated playback state. Read from any thread.
    private let state = MusicPlaybackState()

    /// The timer responsible for periodically polling the music apps' player state.
    /// Only touched on the main thread.
    private var timer: DispatchSourceTimer?

    /// Serial queue the blocking `osascript` query runs on.
    private let pollingQueue = DispatchQueue(
        label: "dev.kamillobinski.Thock.audio-monitor",
        qos: .utility
    )
    
    /// Bundle identifiers for monitored music apps.
    private let monitoredApps: [(bundleId: String, scriptBlock: String)] = [
        ("com.apple.Music", "tell application \"Music\" to if player state is playing then set isPlaying to true"),
        ("com.spotify.client", "tell application \"Spotify\" to if player state is playing then set isPlaying to true"),
        ("org.videolan.vlc", "tell application \"VLC\" to if playing then set isPlaying to true")
    ]
    
    private init() {
        // Listen for setting changes to start/stop polling dynamically
        NotificationCenter.default.addObserver(
            forName: .settingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSettingsChanged()
        }

        // Start polling on init if enabled. The timer's first fire is immediate,
        // so this doubles as the initial check.
        if SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled() {
            startPolling()
        }
    }
    
    /// Starts the timer to periodically poll the music apps' player state.
    private func startPolling() {
        stopPolling() // Clearing any prev timer
        let generation = state.currentGeneration

        let timer = DispatchSource.makeTimerSource(queue: pollingQueue)
        timer.schedule(deadline: .now(), repeating: 3.0, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            // Blocks until osascript exits, so it must stay off the main run loop.
            let isPlaying = self.queryAllAudioApps()
            self.state.publish(isPlaying, generation: generation)
        }
        timer.resume()
        self.timer = timer
    }
    
    /// Stops the polling timer and resets the player state.
    func stopPolling() {
        timer?.cancel()
        timer = nil
        state.reset()
    }
    
    /// Queries all music apps player state using an `osascript` subprocess.
    ///
    /// Uses `NSWorkspace.shared.runningApplications` to determine which music apps are running
    /// before building the AppleScript. This prevents AppleScript from launching apps that are not running.
    /// If no monitored apps are running, the osascript call is skipped entirely.
    ///
    /// - Returns: `true` if music is playing, `false` otherwise.
    private func queryAllAudioApps() -> Bool {
        let runningBundleIds = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }
        )
        
        // Build script blocks only for apps that are currently running
        let activeBlocks = monitoredApps
            .filter { runningBundleIds.contains($0.bundleId) }
            .map { $0.scriptBlock }
        
        // If no monitored apps are running, skip osascript entirely
        if activeBlocks.isEmpty {
            return false
        }
        
        let script = (["set isPlaying to false"] + activeBlocks + ["return isPlaying"])
            .joined(separator: "\n")
        
        let task = Process()
        task.launchPath = "/usr/bin/osascript"
        task.arguments = ["-e", script]
        
        let pipe = Pipe()
        task.standardOutput = pipe
        task.launch()
        task.waitUntilExit()
        
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "false"
        return output.lowercased() == "true"
    }
    
    /// Handles setting changes by starting or stopping the polling timer.
    private func handleSettingsChanged() {
        let shouldPoll = SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled()
        shouldPoll ? startPolling() : stopPolling()
    }
}

/// Whether a monitored music app is playing, as last reported by the current polling session.
///
/// `reset()` starts a new generation and clears the value; a result published with an older
/// generation (a query that was in flight when polling stopped or restarted) is dropped.
final class MusicPlaybackState {
    private let lock = NSLock()
    private var playing = false
    private var generation: UInt64 = 0

    var isPlaying: Bool { lock.withLock { playing } }

    var currentGeneration: UInt64 { lock.withLock { generation } }

    /// Records a poll result if it belongs to the current generation.
    /// - Returns: `true` if the value was accepted.
    @discardableResult
    func publish(_ isPlaying: Bool, generation: UInt64) -> Bool {
        lock.withLock {
            guard generation == self.generation else { return false }
            playing = isPlaying
            return true
        }
    }

    /// Clears the value and invalidates every result still in flight.
    func reset() {
        lock.withLock {
            generation &+= 1
            playing = false
        }
    }
}
