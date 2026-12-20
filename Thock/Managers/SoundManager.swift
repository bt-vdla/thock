import Foundation
import AudioToolbox
import CoreAudio
import CoreGraphics
import OSLog

/// The audio system the rest of the app calls: plays keyboard and mouse sounds, loads soundpacks
/// and follows settings and device changes. The work is done by
///  - AudioOutput: the HAL output unit's lifetime, device format, buffer size and recovery,
///  - VoiceMixer: the voices and the realtime render,
///  - SoundLibrary: the decoded soundpack sounds,
///  - SpatialRouting: whether voices go through HRTF or the speaker pan.
final class SoundManager {
    static let shared = SoundManager()

    /// Serial queue for playback requests from the event taps, play() is not safe to run concurrently
    static let playbackQueue = DispatchQueue(label: "com.thock.playback", qos: .userInteractive)

    typealias PCMSound = Thock.PCMSound
    typealias VoiceRecord = VoiceMixer.VoiceRecord
    typealias VoiceRequest = VoiceMixer.VoiceRequest
    static let maxPolyphony = VoiceMixer.maxPolyphony
    static let voiceRecordCapacity = VoiceMixer.voiceRecordCapacity

    /// Serializes output lifetime operations and voice producers, shared with the output and the
    /// mixer. Render callbacks never take it: synchronous Stop/Dispose waits for callbacks before
    /// formats are replaced.
    private let audioLifecycleLock: NSRecursiveLock
    private let mixer: VoiceMixer
    private let output: AudioOutput
    /// Guarded by audioLifecycleLock
    private let library = SoundLibrary()
    private let routing = SpatialRouting(enabled: SettingsEngine.shared.isSpatialAudioEnabled())
    private lazy var outputKindMonitor = OutputKindMonitor { [weak self] in
        self?.refreshOutputKind()
    }
    /// Follows the routed device's volume while constant volume is on
    private lazy var outputVolumeMonitor = OutputVolumeMonitor { [weak self] in
        self?.updateVolumeFromSettings()
    }

    var isReady: Bool { output.isReady }

    // MARK: - Initialization
    /// Hardware output can be disabled when rendering PCM offline.
    init(audioOutputEnabled: Bool = true) {
        let lifecycleLock = NSRecursiveLock()
        audioLifecycleLock = lifecycleLock
        mixer = VoiceMixer(producerLock: lifecycleLock,
                           softClipping: SettingsEngine.shared.isSoftClippingEnabled())
        output = AudioOutput(lifecycleLock: lifecycleLock, mixer: mixer,
                             bufferSize: SettingsManager.shared.audioBufferSize)
        output.delegate = self

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSoftClippingChange),
            name: .softClippingDidChange,
            object: nil
        )
        guard audioOutputEnabled else {
            output.prepareOffline()
            return
        }
        output.prepare()
        rebuildSpatialRenderer()
        output.start()

        let observers: [(Selector, Notification.Name)] = [
            (#selector(handleSettingsChange), .settingsDidChange),
            (#selector(handleAudioDeviceChange), .audioDeviceDidChange),
            // Only acted on while "System Default" is selected
            (#selector(handleSystemDefaultDeviceChange), .systemDefaultAudioDeviceDidChange),
            (#selector(handleVolumeChange), .volumeDidChange),
            // Devices connected or disconnected
            (#selector(handleDeviceListChange), .audioDeviceListDidChange),
            (#selector(handleSpatialAudioChange), .spatialAudioDidChange),
            (#selector(handleConstantVolumeChange), .constantVolumeDidChange),
            // Headphones plugged into or pulled from the built-in jack
            (#selector(handleHeadphoneJackChange), .headphoneJackDidChange)
        ]
        for (selector, name) in observers {
            NotificationCenter.default.addObserver(self, selector: selector, name: name, object: nil)
        }

        // Initialize volume from settings
        updateVolumeFromSettings()

        // Start monitoring audio device changes
        AudioDeviceManager.shared.startMonitoring()
    }

    deinit {
        outputKindMonitor.update(deviceID: nil)
        outputVolumeMonitor.update(deviceID: nil)
        NotificationCenter.default.removeObserver(self)
        output.shutdown()
    }

    // MARK: - Notifications

    @objc private func handleSettingsChange() {
        let newBufferSize = SettingsManager.shared.audioBufferSize

        // Handle buffer size change
        if newBufferSize != output.currentBufferSize {
            output.reinitialize(with: newBufferSize)
            return
        }

        // Reset idle timer with new timeout value
        output.resetIdleTimer()
    }

    @objc private func handleAudioDeviceChange() {
        Logger.audio.info("Audio device selection changed, reinitializing audio output")
        output.reinitialize(with: output.currentBufferSize)

        updateVolumeFromSettings(postNotification: true)
    }

    @objc private func handleSystemDefaultDeviceChange() {
        // only if selected "System Default"
        if SettingsEngine.shared.getSelectedAudioDeviceUID() == nil {
            Logger.audio.info("System default device changed while using System Default, reinitializing audio output")
            output.reinitialize(with: output.currentBufferSize)

            updateVolumeFromSettings(postNotification: true)
        }
    }

    @objc private func handleVolumeChange() {
        updateVolumeFromSettings()
    }

    @objc private func handleConstantVolumeChange() {
        refreshOutputVolumeMonitor()
        updateVolumeFromSettings()
        Logger.audio.info("Constant volume \(SettingsEngine.shared.isConstantVolumeEnabled() ? "enabled" : "disabled")")
    }

    @objc private func handleSoftClippingChange() {
        mixer.publish(softClipping: SettingsEngine.shared.isSoftClippingEnabled())
    }

    @objc private func handleDeviceListChange() {
        Logger.audio.info("Audio device list changed, checking if selected device status changed")

        // Check if specific device selected
        guard let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() else {
            return
        }

        let ready = output.isReady

        // Check if the selected device is available
        if AudioDeviceManager.shared.findDevice(byUID: selectedUID) != nil {
            // Device reconnected
            if !ready {
                Logger.audio.info("Selected device '\(selectedUID)' reconnected, reinitializing audio output")
                output.reinitialize(with: output.currentBufferSize)
                updateVolumeFromSettings(postNotification: true)
            } else {
                Logger.audio.debug("Selected device '\(selectedUID)' is available and system is ready")
            }
        } else {
            // Device disconnected
            if ready {
                Logger.audio.warning("Selected device '\(selectedUID)' disconnected, reinitializing to clean up audio output")
                output.reinitialize(with: output.currentBufferSize)
            } else {
                Logger.audio.debug("Selected device '\(selectedUID)' is not available and audio was already not ready")
            }
        }
    }

    @objc private func handleSpatialAudioChange() {
        let enabled = SettingsEngine.shared.isSpatialAudioEnabled()
        let needsRenderer = routing.setEnabled(enabled)

        // Disabling keeps the renderer so voices on it finish naturally, it costs nothing while idle
        if needsRenderer {
            buildSpatialRendererInBackground()
        }
        Logger.audio.info("Spatial audio \(enabled ? "enabled" : "disabled")")
    }

    @objc private func handleHeadphoneJackChange() {
        refreshOutputKind()
    }

    // MARK: - Spatial Routing

    /// Creates the spatial renderer for the current format when spatial audio is on, drops it otherwise.
    /// Only called while no output unit renders (at startup, and in reinit after the old unit is
    /// disposed and the voices reset), so the old renderer can go right away.
    private func rebuildSpatialRenderer() {
        // Built outside the routing lock, AU setup is slow
        let renderer = routing.isEnabled
            ? SpatialRenderer.make(sampleRate: output.sampleRate, maxFrames: Int(output.framesPerBuffer))
            : nil
        mixer.replaceRenderer(renderer)
        routing.replaceRenderer(renderer)
    }

    /// Builds the renderer off the main thread to keep slow AU setup out of UI work
    private func buildSpatialRendererInBackground() {
        let parameters = output.renderParameters()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, let renderer = SpatialRenderer.make(sampleRate: parameters.sampleRate,
                                                                maxFrames: parameters.maxFrames) else { return }
            // Hold the output state so a reinit cannot slip between the check and the swap,
            // a reinit since builds its own
            self.output.ifCurrent(generation: parameters.generation) {
                // The render thread takes it on its next handoff
                if self.routing.installIfMissing(renderer) {
                    self.mixer.publish(renderer: renderer)
                }
            }
        }
    }

    /// Resolves whether the routed device gets HRTF or the speaker pan
    private func refreshOutputKind() {
        let deviceID = OutputDevice.preferredOutputDeviceID()
        outputKindMonitor.update(deviceID: deviceID)
        let kind = deviceID.map { HeadphoneDetector.shared.outputKind(for: $0) } ?? .speakers
        routing.setOutputKind(kind)

        Logger.audio.info("Spatial output kind: \(String(describing: kind))")
    }

    /// Listens to the routed device's volume only while constant volume is on. Main queue.
    private func refreshOutputVolumeMonitor() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refreshOutputVolumeMonitor() }
            return
        }
        let deviceID = SettingsEngine.shared.isConstantVolumeEnabled() ? OutputDevice.preferredOutputDeviceID() : nil
        outputVolumeMonitor.update(deviceID: deviceID)
    }

    private func updateVolumeFromSettings(postNotification: Bool = false) {
        let deviceUID = getCurrentOutputDeviceUID()
        var levels = VolumeLevels(
            master: SettingsEngine.shared.getVolume(for: deviceUID),
            keyboard: SettingsEngine.shared.getKeyboardVolume(),
            mouse: SettingsEngine.shared.getMouseVolume()
        )
        if SettingsEngine.shared.isConstantVolumeEnabled() {
            // Read here, off the render thread; the gain reaches it through the published levels
            let attenuation = OutputDevice.preferredOutputDeviceID().flatMap { OutputDevice.outputAttenuation($0) }
            levels = levels.compensating(outputAttenuation: attenuation)
        }
        mixer.publish(levels: levels)

        if postNotification {
            NotificationCenter.default.post(name: .volumeDidChange, object: nil)
        }
    }

    // MARK: - Output Lifetime

    /// Reinitializes the audio system after wake from sleep.
    func reinitializeAfterWake() {
        Logger.audio.info("Reinitializing audio system after wake from sleep")
        output.reinitialize(with: output.currentBufferSize)
        updateVolumeFromSettings(postNotification: true)
    }

    /// Stops playback and gives the output device its own buffer size back, for app termination
    func releaseOutputDevice() {
        output.release()
    }

    /// Drops every voice around `stopOutput`, which must leave no render callback running (it
    /// stops or disposes the unit). Returns the newest voice's record when asked, to restart it.
    func stopPlayback(preservingLatestSound: Bool, stopOutput: () -> Void) -> VoiceRecord? {
        mixer.stopPlayback(preservingLatestSound: preservingLatestSound, stopOutput: stopOutput)
    }

    // MARK: - Rendering

    /// Fills one IO cycle as the output unit's render callback does
    func fillOutput(_ ioData: UnsafeMutablePointer<AudioBufferList>?, frameCount: Int) {
        output.fillOutput(ioData, frameCount: frameCount)
    }

    /// Renders one block of the mix, as the render thread does
    func renderSamples(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int) {
        mixer.renderSamples(into: outputBuffer, frameCount: frameCount)
    }

    /// Voices still playing or waiting to, as far as the render thread has reported
    var outstandingVoiceCount: Int {
        mixer.outstandingVoiceCount
    }

    /// Holds the handoff lock as a producer in the middle of publishing would, for tests
    func withHandoffLockHeld(_ body: () -> Void) {
        mixer.withHandoffLockHeld(body)
    }

    // MARK: - Public API

    private var isAutoMuted: Bool {
        if SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled() && AudioMonitor.shared.isMusicAppPlaying {
            return true
        }
        return MicrophoneMonitor.shared.shouldMute
    }

    func play(sound name: String, pitchVariation: Float = 0.0, latencyId: UUID? = nil, position: SoundPosition? = nil) {
        guard !isAutoMuted else { return }
        // Keep the readiness check, restart, and voice admission atomic with idle stop/replacement.
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        guard output.isReady else {
            Logger.audio.warning("Playback blocked: audio system not ready")
            return
        }

        guard let pcmSound = library.keyboardSound(named: name) else {
            Logger.audio.warning("Sound file not found: '\(name)'")
            return
        }

        // Restart the output if stopped due to idle timeout
        guard output.wakeForPlayback() else {
            Logger.audio.debug("Playback blocked: audio system became not ready during play()")
            return
        }

        if ENABLE_LATENCY_MEASUREMENT {
            recordLatencyCheckpoint(latencyId, point: .bufferScheduling)
        }

        enqueue(pcmSound, pitchVariation: pitchVariation, latencyId: latencyId, position: position, source: .keyboard)
    }

    /// Creates a voice with a random pitch offset in [-variation, +variation] and starts it on the next callback
    func enqueue(_ pcmSound: PCMSound, pitchVariation: Float, latencyId: UUID?, position: SoundPosition?, source: VolumeLevels.Source,
                 playbackRate: Double? = nil) {
        // Producers are serialised here, the handoff has a single writer at a time. Output
        // replacement also rebuilds spatial routing and resets the voices under this lock.
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        let pitchOffset: Float = pitchVariation > 0.0 ? Float.random(in: -pitchVariation...pitchVariation) : 0.0
        // Semitones to playback rate
        let rate = playbackRate ?? (pitchOffset == 0.0 ? 1.0 : Double(pow(2.0, pitchOffset / 12.0)))

        guard let record = mixer.reserveRecord(sound: pcmSound, rate: rate, latencyId: latencyId,
                                               source: source, position: position) else { return }

        let route = routing.snapshot
        // The render thread claims a bus, a voice it cannot place there plays with the speaker pan
        let pan = SpatialMath.route(position: position, spatialEnabled: route.enabled, outputKind: route.outputKind) { _ in nil }
        let wantsSpatial = position != nil && route.enabled && route.outputKind == .headphones && route.hasRenderer
        // The mono downmix is built here, never on the render thread
        let mono = wantsSpatial ? pcmSound.mono : nil

        mixer.submit(VoiceRequest(
            record: record, samples: pcmSound.samples, mono: mono, frameCount: pcmSound.frameCount,
            step: VoiceRequest.step(rate: rate, soundSampleRate: pcmSound.sampleRate, outputSampleRate: output.sampleRate),
            gains: pan.gains, source: source, position: position))
        output.schedulePlaybackProgressCheck()
    }

    func preloadSounds(for soundpack: Soundpack) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        library.loadKeyboardSounds(for: soundpack)
    }

    /// Preloads mouse sounds from a downloaded soundpack.
    /// Config sounds keys: "left" (down/up arrays) and "right" (down/up arrays).
    func preloadMouseSoundsFromPack(for soundpack: Soundpack, config: SoundpackConfig) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        library.loadMouseSounds(for: soundpack, config: config)
    }

    /// Plays one key-down sample of `soundpack` (see SoundpackPreview) through the normal
    /// output, volume and mixer, without making it the current pack. The soundpack library
    /// calls it to preview a pack. Decodes a file, so call it on `playbackQueue` (or use
    /// `previewInBackground`). It is an explicit request, so auto-mute does not apply.
    func playPreview(of soundpack: Soundpack, config: SoundpackConfig) {
        guard let sound = SoundpackPreview.loadSound(for: soundpack, config: config) else {
            Logger.audio.warning("No preview sample in soundpack: '\(soundpack.name)'")
            return
        }
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        guard output.isReady, output.wakeForPlayback() else {
            Logger.audio.warning("Preview blocked: audio system not ready")
            return
        }
        enqueue(sound, pitchVariation: 0, latencyId: nil, position: nil,
                source: soundpack.category == "mouse" ? .mouse : .keyboard)
    }

    /// Loads and plays a preview on the playback queue
    static func previewInBackground(_ soundpack: Soundpack, config: SoundpackConfig) {
        playbackQueue.async {
            shared.playPreview(of: soundpack, config: config)
        }
    }

    /// Plays a sound for the specified mouse button event.
    /// - Parameter location: Cursor location in global CG coordinates, used for spatial audio
    func playMouseSound(for event: MouseButtonEvent, location: CGPoint? = nil) {
        guard !isAutoMuted else { return }
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        guard let sound = library.mouseSound(for: event) else {
            Logger.audio.warning("Mouse sound not found for event: \(event)")
            return
        }

        guard output.isReady else {
            Logger.audio.warning("Mouse sound blocked: audio system not ready")
            return
        }

        // Restart the output if stopped due to idle timeout
        guard output.wakeForPlayback() else {
            Logger.audio.debug("Mouse sound blocked: audio system became not ready")
            return
        }

        let position = routing.isEnabled ? location.map {
            SpatialMath.mousePosition(location: $0, displayBounds: SpatialMath.desktopBounds(activeDisplayBounds()),
                                     width: SettingsEngine.shared.getSpatialWidth())
        } : nil
        enqueue(sound, pitchVariation: SettingsEngine.shared.getPitchVariation(), latencyId: nil, position: position, source: .mouse)
    }

    private func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    func getCurrentOutputDeviceUID() -> String {
        OutputDevice.currentOutputDeviceUID()
    }

    // MARK: - Diagnostics

    /// Reads the output's state without changing it. Off the render thread only.
    func outputDiagnostics() -> OutputDiagnostics {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        mixer.collectVoiceEvents()

        let state = output.state()
        let route = routing.snapshot
        let deviceID = OutputDevice.preferredOutputDeviceID()

        return OutputDiagnostics(
            deviceName: deviceID.flatMap { OutputDevice.stringProperty(kAudioObjectPropertyName, of: $0) },
            deviceUID: deviceID.flatMap { OutputDevice.stringProperty(kAudioDevicePropertyDeviceUID, of: $0) },
            transportType: deviceID.flatMap { OutputDevice.transportType($0) },
            deviceSampleRate: deviceID.flatMap { OutputDevice.nominalSampleRate($0) }.flatMap { $0 > 0 ? $0 : nil },
            outputSampleRate: state.outputSampleRate,
            requestedBufferFrames: state.requestedBufferFrames,
            effectiveBufferFrames: deviceID.flatMap { OutputDevice.bufferFrameSize($0) },
            bufferFrameRange: deviceID.flatMap { OutputDevice.bufferFrameSizeRange($0) },
            isReady: state.isReady,
            isOutputRunning: state.isOutputRunning,
            unitReportsRunning: state.unitReportsRunning,
            outputGeneration: state.outputGeneration,
            initRetryCount: state.initRetryCount,
            recovery: state.recovery,
            lastCallbackAge: state.lastCallbackAge,
            outstandingVoices: mixer.outstandingRecords,
            keyboardSoundCount: library.keyboardSoundCount,
            keyboardSoundSampleRates: library.keyboardSampleRates,
            mouseSoundCount: library.mouseSoundCount,
            spatialEnabled: route.enabled,
            spatialRendererReady: route.hasRenderer,
            outputKind: route.outputKind,
            autoMutedByMusic: SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled() && AudioMonitor.shared.isMusicAppPlaying,
            autoMutedByMicrophone: MicrophoneMonitor.shared.shouldMute
        )
    }
}

// MARK: - AudioOutputDelegate

extension SoundManager: AudioOutputDelegate {
    func audioOutputWillReinitialize() {
        outputKindMonitor.update(deviceID: nil)
        if Thread.isMainThread {
            outputVolumeMonitor.update(deviceID: nil)
        }
    }

    func audioOutputDidReset(restarting latestSound: VoiceRecord?) {
        rebuildSpatialRenderer()
        if let latestSound {
            enqueue(latestSound.sound, pitchVariation: 0, latencyId: latestSound.latencyId,
                    position: latestSound.position, source: latestSound.source, playbackRate: latestSound.rate)
        }
    }

    func audioOutputDidBindDevice() {
        refreshOutputKind()
        refreshOutputVolumeMonitor()
        // The new device's volume control sets the compensation
        if SettingsEngine.shared.isConstantVolumeEnabled() {
            updateVolumeFromSettings()
        }
    }

    func audioOutputDidRecover() {
        updateVolumeFromSettings()
    }
}

// MARK: - OutputDiagnostics

extension SoundManager {
    /// The audio output's state for the diagnostics report
    struct OutputDiagnostics {
        var deviceName: String?
        var deviceUID: String?
        var transportType: UInt32?
        var deviceSampleRate: Float64?
        var outputSampleRate: Float64
        var requestedBufferFrames: UInt32
        var effectiveBufferFrames: UInt32?
        var bufferFrameRange: ClosedRange<UInt32>?
        var isReady: Bool
        var isOutputRunning: Bool
        /// kAudioOutputUnitProperty_IsRunning as Core Audio reports it, nil without a unit
        var unitReportsRunning: Bool?
        var outputGeneration: UInt64
        var initRetryCount: Int
        var recovery: PlaybackRecoveryGuard.Snapshot
        /// Seconds since the newest render callback, nil before the first
        var lastCallbackAge: TimeInterval?
        var outstandingVoices: Int
        var keyboardSoundCount: Int
        var keyboardSoundSampleRates: [Double]
        var mouseSoundCount: Int
        var spatialEnabled: Bool
        var spatialRendererReady: Bool
        var outputKind: OutputKind
        var autoMutedByMusic: Bool
        var autoMutedByMicrophone: Bool
    }
}
