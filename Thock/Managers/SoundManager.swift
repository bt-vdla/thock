import Foundation
import AudioToolbox
import AVFoundation
import CoreAudio
import OSLog
import os
import Accelerate

final class SoundManager {
    static let shared = SoundManager()
    
    /// Serial queue for playback requests from the event taps, play() is not safe to run concurrently
    static let playbackQueue = DispatchQueue(label: "com.thock.playback", qos: .userInteractive)
    
    // MARK: - Constants
    private static let defaultDeviceUID = "default"
    
    // MARK: - State
    private(set) var isReady = false
    
    // MARK: - Audio Output State
    // Serialize output lifetime operations. Render callbacks must not take this lock:
    // synchronous Stop/Dispose waits for callbacks before formats are replaced.
    private let audioLifecycleLock = NSRecursiveLock()
    /// HAL output unit. Its render callback runs inside the device's IO cycle, so a new voice
    /// reaches the device in the next buffer with nothing queued ahead of it (an AudioQueue kept
    /// three buffers in flight in front of every sound).
    private var outputUnit: AudioUnit?
    /// Largest cycle the unit was initialized to render, MaximumFramesPerSlice
    private var outputUnitMaxFrames: UInt32 = 0
    private var isOutputRunning = false
    private var outputGeneration: UInt64 = 0 // Incremented on each reinitialization to detect stale references
    private var initRetryCount: Int = 0
    private var idleTimeoutTimer: DispatchSourceTimer?
    private let timerLock = NSLock()
    private let queueStateLock = NSLock() // Protects outputUnit, isOutputRunning, isReady, initRetryCount and outputGeneration
    
    private let playbackRecovery = PlaybackRecoveryGuard()

    // MARK: - Audio Format
    private var sampleRate: Float64 = 44100.0
    private let channelCount: UInt32 = 2
    private let bitsPerChannel: UInt32 = 32
    private var framesPerBuffer: UInt32
    private var storedBufferSize: UInt32 = SettingsManager.shared.audioBufferSize
    private var currentBufferSize: UInt32 {
        get {
            audioLifecycleLock.lock()
            defer { audioLifecycleLock.unlock() }
            return storedBufferSize
        }
        set {
            audioLifecycleLock.lock()
            defer { audioLifecycleLock.unlock() }
            storedBufferSize = newValue
        }
    }
    
    private var audioFormat = AudioStreamBasicDescription()
    
    // MARK: - Sound Storage
    private var soundLibrary: [String: PCMSound] = [:]
    private var mouseSoundLibrary: [MouseButtonEvent: [PCMSound]] = [:]
    private var activeSounds: [ActiveSound] = []
    // The render callback takes this lock and the volume lock on the device's realtime IO
    // thread. Unfair locks hand that thread's priority to whoever holds them.
    private let activeSoundsLock = OSAllocatedUnfairLock()
    
    // MARK: - Spatial Audio (guarded by activeSoundsLock)
    private var spatialRenderer: SpatialRenderer?
    private var outputKind: OutputKind = .speakers
    private var spatialEnabled = SettingsEngine.shared.isSpatialAudioEnabled()
    private lazy var outputKindMonitor = OutputKindMonitor { [weak self] in
        self?.refreshOutputKind()
    }
    
    // MARK: - Volume Control
    private var volumeLevels = VolumeLevels(master: 0.5)
    private var softClippingEnabled = SettingsEngine.shared.isSoftClippingEnabled()
    private let volumeLock = OSAllocatedUnfairLock()
    
    // MARK: - Models
    final class PCMSound {
        /// Interleaved stereo
        let data: [Float]
        let frameCount: Int
        /// Rate the samples were recorded at, nil when they already match the output
        let sampleRate: Double?
        private var monoCache: [Float]?
        private let monoLock = NSLock()
        
        init(data: [Float], frameCount: Int, sampleRate: Double? = nil) {
            self.data = data
            self.frameCount = frameCount
            self.sampleRate = sampleRate
        }
        
        /// Mono downmix fed to the spatial mixer, built on first use so it costs no memory while
        /// spatial audio is off or playing through speakers
        var mono: [Float] {
            monoLock.lock()
            defer { monoLock.unlock() }
            if let monoCache { return monoCache }
            let mono = SpatialMath.monoDownmix(interleavedStereo: data)
            monoCache = mono
            return mono
        }
    }
    
    final class ActiveSound {
        let sound: PCMSound
        /// Pitch as a playback rate, 1 plays the sound as recorded
        let rate: Double
        /// Source frames consumed per output frame: the pitch rate scaled by the ratio of the
        /// sound's sample rate to the output's, so a 44.1 kHz pack is not sharp on a 48 kHz device
        let step: Double
        var sourcePosition: Double = 0
        let latencyId: UUID?
        var hasReportedPlayback: Bool = false
        /// Stereo gains for the dry path, (1, 1) unless panned for speakers
        let gains: (left: Float, right: Float)
        /// Spatial mixer input bus and its mono source when rendered through HRTF
        let bus: Int?
        let mono: [Float]?
        let source: VolumeLevels.Source
        let position: SoundPosition?

        init(sound: PCMSound, rate: Double, outputSampleRate: Double, latencyId: UUID?, gains: (left: Float, right: Float), bus: Int?, mono: [Float]?, source: VolumeLevels.Source, position: SoundPosition?) {
            self.sound = sound
            self.rate = rate
            self.step = Self.step(rate: rate, soundSampleRate: sound.sampleRate, outputSampleRate: outputSampleRate)
            self.latencyId = latencyId
            self.gains = gains
            self.bus = bus
            self.mono = mono
            self.source = source
            self.position = position
        }

        var isFinished: Bool {
            sourcePosition >= Double(sound.frameCount)
        }

        /// Matching rates return the pitch rate untouched, keeping the resampler's unity fast path exact
        static func step(rate: Double, soundSampleRate: Double?, outputSampleRate: Double) -> Double {
            guard let soundSampleRate, soundSampleRate > 0, outputSampleRate > 0,
                  soundSampleRate != outputSampleRate else { return rate }
            return rate * soundSampleRate / outputSampleRate
        }
    }
    
    // MARK: - Initialization
    /// Hardware output can be disabled when rendering PCM offline.
    init(audioOutputEnabled: Bool = true) {
        framesPerBuffer = storedBufferSize
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSoftClippingChange),
            name: .softClippingDidChange,
            object: nil
        )
        guard audioOutputEnabled else {
            setupAudioFormat()
            return
        }
        detectHardwareSampleRate()
        setupAudioFormat()
        configureLowLatencyAudio()
        rebuildSpatialRenderer()
        createOutputUnit()
        
        // Listen for settings changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsChange),
            name: .settingsDidChange,
            object: nil
        )
        
        // Listen for audio device changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioDeviceChange),
            name: .audioDeviceDidChange,
            object: nil
        )
        
        // Listen for system default device changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSystemDefaultDeviceChange),
            name: .systemDefaultAudioDeviceDidChange,
            object: nil
        )
        
        // Listen for volume changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleVolumeChange),
            name: .volumeDidChange,
            object: nil
        )
        
        // Listen for device list changes (conn/disconn)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDeviceListChange),
            name: .audioDeviceListDidChange,
            object: nil
        )
        
        // Listen for spatial audio toggle
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSpatialAudioChange),
            name: .spatialAudioDidChange,
            object: nil
        )
        
        // Headphones plugged into or pulled from the built-in jack
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleHeadphoneJackChange),
            name: .headphoneJackDidChange,
            object: nil
        )
        
        // Initialize volume from settings
        updateVolumeFromSettings()
        
        // Start monitoring audio device changes
        AudioDeviceManager.shared.startMonitoring()
    }
    
    @objc private func handleSettingsChange() {
        let newBufferSize = SettingsManager.shared.audioBufferSize
        
        // Handle buffer size change
        if newBufferSize != currentBufferSize {
            reinitializeAudioOutput(with: newBufferSize)
            return
        }
        
        // Reset idle timer with new timeout value
        resetIdleTimer()
    }
    
    @objc private func handleAudioDeviceChange() {
        Logger.audio.info("Audio device selection changed, reinitializing audio output")
        reinitializeAudioOutput(with: currentBufferSize)
        
        updateVolumeFromSettings(postNotification: true)
    }
    
    @objc private func handleSystemDefaultDeviceChange() {
        // only if selected "System Default"
        if SettingsEngine.shared.getSelectedAudioDeviceUID() == nil {
            Logger.audio.info("System default device changed while using System Default, reinitializing audio output")
            reinitializeAudioOutput(with: currentBufferSize)
            
            updateVolumeFromSettings(postNotification: true)
        }
    }
    
    @objc private func handleVolumeChange() {
        updateVolumeFromSettings()
    }

    @objc private func handleSoftClippingChange() {
        let enabled = SettingsEngine.shared.isSoftClippingEnabled()
        volumeLock.lock()
        softClippingEnabled = enabled
        volumeLock.unlock()
    }
    
    @objc private func handleDeviceListChange() {
        Logger.audio.info("Audio device list changed, checking if selected device status changed")
        
        // Check if specific device selected
        guard let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() else {
            return
        }
        
        queueStateLock.lock()
        let ready = isReady
        queueStateLock.unlock()
        
        // Check if the selected device is available
        if AudioDeviceManager.shared.findDevice(byUID: selectedUID) != nil {
            // Device reconnected
            if !ready {
                Logger.audio.info("Selected device '\(selectedUID)' reconnected, reinitializing audio output")
                reinitializeAudioOutput(with: currentBufferSize)
                updateVolumeFromSettings(postNotification: true)
            } else {
                Logger.audio.debug("Selected device '\(selectedUID)' is available and system is ready")
            }
        } else {
            // Device disconnected
            if ready {
                Logger.audio.warning("Selected device '\(selectedUID)' disconnected, reinitializing to clean up audio output")
                reinitializeAudioOutput(with: currentBufferSize)
            } else {
                Logger.audio.debug("Selected device '\(selectedUID)' is not available and audio was already not ready")
            }
        }
    }
    
    @objc private func handleSpatialAudioChange() {
        let enabled = SettingsEngine.shared.isSpatialAudioEnabled()
        
        activeSoundsLock.lock()
        spatialEnabled = enabled
        let needsRenderer = enabled && spatialRenderer == nil
        activeSoundsLock.unlock()
        
        // Disabling keeps the renderer so voices on it finish naturally, it costs nothing while idle
        if needsRenderer {
            buildSpatialRendererInBackground()
        }
        Logger.audio.info("Spatial audio \(enabled ? "enabled" : "disabled")")
    }
    
    @objc private func handleHeadphoneJackChange() {
        refreshOutputKind()
    }
    
    /// Creates the spatial renderer for the current format when spatial audio is on, drops it otherwise
    private func rebuildSpatialRenderer() {
        activeSoundsLock.lock()
        let enabled = spatialEnabled
        activeSoundsLock.unlock()
        
        // Built outside the lock, AU setup is slow
        let renderer = enabled ? SpatialRenderer.make(sampleRate: sampleRate, maxFrames: Int(framesPerBuffer)) : nil
        
        activeSoundsLock.lock()
        spatialRenderer = renderer
        // A play() racing the reinit can take a bus on the old renderer after activeSounds was cleared,
        // its index means nothing on the new one
        activeSounds.removeAll { $0.bus != nil }
        activeSoundsLock.unlock()
    }
    
    /// Builds the renderer off the main thread to keep slow AU setup out of UI work
    private func buildSpatialRendererInBackground() {
        audioLifecycleLock.lock()
        queueStateLock.lock()
        let generation = outputGeneration
        queueStateLock.unlock()
        let rate = sampleRate
        let frames = Int(framesPerBuffer)
        audioLifecycleLock.unlock()
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, let renderer = SpatialRenderer.make(sampleRate: rate, maxFrames: frames) else { return }
            
            // Hold the output state so a reinit cannot slip between the check and the swap
            self.queueStateLock.lock()
            defer { self.queueStateLock.unlock() }
            guard self.outputGeneration == generation else { return } // reinit built its own
            
            self.activeSoundsLock.lock()
            if self.spatialEnabled && self.spatialRenderer == nil {
                self.spatialRenderer = renderer
            }
            self.activeSoundsLock.unlock()
        }
    }
    
    /// Resolves whether the routed device gets HRTF or the speaker pan
    private func refreshOutputKind() {
        let deviceID = getPreferredOutputDeviceID()
        outputKindMonitor.update(deviceID: deviceID)
        let kind = deviceID.map { HeadphoneDetector.shared.outputKind(for: $0) } ?? .speakers
        
        activeSoundsLock.lock()
        outputKind = kind
        activeSoundsLock.unlock()
        
        Logger.audio.info("Spatial output kind: \(String(describing: kind))")
    }
    
    private func updateVolumeFromSettings(postNotification: Bool = false) {
        let deviceUID = getCurrentOutputDeviceUID()
        let newLevels = VolumeLevels(
            master: SettingsEngine.shared.getVolume(for: deviceUID),
            keyboard: SettingsEngine.shared.getKeyboardVolume(),
            mouse: SettingsEngine.shared.getMouseVolume()
        )
        
        volumeLock.lock()
        volumeLevels = newLevels
        volumeLock.unlock()
        
        if postNotification {
            NotificationCenter.default.post(name: .volumeDidChange, object: nil)
        }
    }
    
    private func reinitializeAudioOutput(with newBufferSize: UInt32, isRetry: Bool = false,
                                       preservingLatestSound: Bool = false) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        playbackRecovery.invalidate()
        outputKindMonitor.update(deviceID: nil)
        detectHardwareSampleRate()
        
        // Cancel idle timer
        timerLock.lock()
        idleTimeoutTimer?.cancel()
        idleTimeoutTimer = nil
        timerLock.unlock()
        
        // Stop and dispose the current output unit
        queueStateLock.lock()
        outputGeneration += 1
        let unit = outputUnit
        queueStateLock.unlock()
        
        let latestSound = stopPlayback(preservingLatestSound: preservingLatestSound) {
            if let unit {
                Self.dispose(unit)
            }
        }
        
        // Update output state
        queueStateLock.lock()
        currentBufferSize = newBufferSize
        framesPerBuffer = newBufferSize
        outputUnit = nil
        outputUnitMaxFrames = 0
        isOutputRunning = false
        isReady = false
        if !isRetry {
            initRetryCount = 0
        }
        queueStateLock.unlock()
        
        // Rebuild the output
        setupAudioFormat()
        configureLowLatencyAudio()
        rebuildSpatialRenderer()
        if let latestSound {
            enqueue(latestSound.sound, pitchVariation: 0, latencyId: latestSound.latencyId,
                    position: latestSound.position, source: latestSound.source, playbackRate: latestSound.rate)
        }
        createOutputUnit()
        
        Logger.audio.info("Audio output reinitialized with buffer size: \(newBufferSize) frames")
    }

    func stopPlayback(preservingLatestSound: Bool, stopOutput: () -> Void) -> ActiveSound? {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        // A render callback can still run while the unit stops. Detach voices
        // first so it cannot consume the one we intend to retain.
        activeSoundsLock.lock()
        let latestSound = preservingLatestSound ? activeSounds.last : nil
        activeSounds.removeAll()
        activeSoundsLock.unlock()
        // Never hold the callback's lock across synchronous CoreAudio teardown.
        stopOutput()
        return latestSound
    }
    
    /// Reinitializes the audio system after wake from sleep.
    func reinitializeAfterWake() {
        Logger.audio.info("Reinitializing audio system after wake from sleep")
        reinitializeAudioOutput(with: currentBufferSize)
        updateVolumeFromSettings(postNotification: true)
    }
    
    deinit {
        outputKindMonitor.update(deviceID: nil)
        NotificationCenter.default.removeObserver(self)
        idleTimeoutTimer?.cancel()
        if let unit = outputUnit {
            Self.dispose(unit)
        }
        restoreDeviceBufferSize()
    }
    
    /// Stops and releases an output unit. Stop returns once its render callback can no longer run.
    private static func dispose(_ unit: AudioUnit) {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
    
    // MARK: - Idle Timeout Management
    
    private func setupIdleTimeoutTimer() {
        let timeoutSeconds = SettingsEngine.shared.getIdleTimeoutSeconds()
        
        // 0 means nevaa
        guard timeoutSeconds > 0 else {
            idleTimeoutTimer = nil
            return
        }
        
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeoutSeconds, repeating: .never)
        timer.setEventHandler { [weak self] in
            self?.stopOutputIfIdle()
        }
        timer.resume()
        idleTimeoutTimer = timer
    }
    
    private func resetIdleTimer() {
        timerLock.lock()
        defer { timerLock.unlock() }
        
        idleTimeoutTimer?.cancel()
        idleTimeoutTimer = nil
        setupIdleTimeoutTimer()
    }
    
    private func stopOutputIfIdle() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        activeSoundsLock.lock()
        let isEmpty = activeSounds.isEmpty
        activeSoundsLock.unlock()
        
        queueStateLock.lock()
        let isRunning = isOutputRunning
        let unit = outputUnit
        let generation = outputGeneration
        queueStateLock.unlock()
        
        guard isEmpty && isRunning, let unit else { return }
        
        // Validate generation before calling core audio api
        queueStateLock.lock()
        let stillValid = (outputGeneration == generation)
        queueStateLock.unlock()
        
        guard stillValid else {
            Logger.audio.debug("Output was reinitialized, aborting stop")
            return
        }
        
        let status = AudioOutputUnitStop(unit)
        if status == noErr {
            queueStateLock.lock()
            // Update state only if the output hasnt been reinitialized
            if outputGeneration == generation {
                isOutputRunning = false
            }
            queueStateLock.unlock()
            
            let timeoutSeconds = SettingsEngine.shared.getIdleTimeoutSeconds()
            Logger.audio.info("Audio output stopped after \(timeoutSeconds)s idle")
            // Not playing, so the device can have its own buffer size back until the next sound
            restoreDeviceBufferSize()
        } else {
            Logger.audio.error("Failed to stop audio output: \(status)")
        }
    }
    
    private func restartOutput() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        queueStateLock.lock()
        let isRunning = isOutputRunning
        let unit = outputUnit
        let maxFrames = outputUnitMaxFrames
        let generation = outputGeneration
        queueStateLock.unlock()
        
        guard !isRunning, let unit else { return }
        
        // Validate generation before calling core audio api
        queueStateLock.lock()
        let stillValid = (outputGeneration == generation)
        queueStateLock.unlock()
        
        guard stillValid else {
            Logger.audio.debug("Output was reinitialized, aborting restart")
            return
        }
        
        // Take the device's buffer size again, it was given back at idle stop. The unit renders
        // whatever cycle the device asks for in blocks of framesPerBuffer, so a different size
        // needs no rebuild unless the cycle outgrows what the unit was initialized for.
        if let deviceID = getPreferredOutputDeviceID() {
            let effective = applyDeviceBufferSize(deviceID)
            if effective > maxFrames {
                Logger.audio.info("Device buffer is now \(effective) frames, above the unit's \(maxFrames), reinitializing")
                reinitializeAudioOutput(with: currentBufferSize)
                return
            }
        }
        
        let status = AudioOutputUnitStart(unit)
        if status == noErr {
            queueStateLock.lock()
            // Update state only if the output hasnt been reinitialized
            if outputGeneration == generation {
                isOutputRunning = true
            }
            queueStateLock.unlock()
            
            resetIdleTimer()
            Logger.audio.info("Audio output restarted")
        } else {
            Logger.audio.error("Failed to restart audio output: \(status), unit is in bad state - reinitializing")
            
            // Unit failed to restart, full reinit to recover
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.audioLifecycleLock.lock()
                defer { self.audioLifecycleLock.unlock() }
                self.queueStateLock.lock()
                let needsRecovery = self.outputGeneration == generation && !self.isOutputRunning
                self.queueStateLock.unlock()
                guard needsRecovery else { return }
                self.reinitializeAudioOutput(with: self.currentBufferSize)
            }
        }
    }
    
    // MARK: - Audio Format Setup
    private func detectHardwareSampleRate() {
        guard let preferredDeviceID = getPreferredOutputDeviceID() else {
            Logger.audio.warning("Preferred output device unavailable, using 44.1kHz fallback")
            return
        }
        let defaultDeviceID = preferredDeviceID
        
        // Query nominal sample rate
        var nominalSampleRate: Float64 = 44100.0
        var sampleRateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var sampleRateSize = UInt32(MemoryLayout<Float64>.size)
        
        let sampleRateStatus = AudioObjectGetPropertyData(
            defaultDeviceID,
            &sampleRateAddress,
            0,
            nil,
            &sampleRateSize,
            &nominalSampleRate
        )
        
        if sampleRateStatus == noErr {
            sampleRate = nominalSampleRate
            Logger.audio.info("Hardware sample rate detected: \(String(format: "%.1f Hz", self.sampleRate))")
        } else {
            Logger.audio.warning("Sample rate query failed, using 44.1kHz fallback")
        }
    }
    
    private func setupAudioFormat() {
        audioFormat = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size) * channelCount,
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size) * channelCount,
            mChannelsPerFrame: channelCount,
            mBitsPerChannel: bitsPerChannel,
            mReserved: 0
        )
    }
    
    // MARK: - Low-Latency Configuration

    /// Device whose IO buffer size Thock changed and the size it had before, so it can be put back
    /// once Thock stops using that device (device switch, idle stop, quit). The HAL scopes this
    /// property to the process on current macOS and drops it when Thock exits, but while Thock runs
    /// a stale override would keep the device cycling at Thock's size after Thock moved on, so it is
    /// restored explicitly. Guarded by audioLifecycleLock.
    private var deviceBufferOverride: (deviceID: AudioDeviceID, originalFrames: UInt32)?

    private func configureLowLatencyAudio() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        guard let deviceID = getPreferredOutputDeviceID() else {
            Logger.audio.error("Cannot configure audio: preferred output device unavailable")
            restoreDeviceBufferSize()
            return
        }

        if let override = deviceBufferOverride, override.deviceID != deviceID {
            restoreDeviceBufferSize()
        }

        // Render blocks and the spatial renderer follow the size the device actually runs at
        // (issue #186), the IO cycle asks for about that many frames
        framesPerBuffer = applyDeviceBufferSize(deviceID)
        measureHardwareLatency(deviceID: deviceID)
    }

    /// Asks the device for the user's buffer size, clamped to what the device and its transport
    /// can sustain. Returns the size the device runs at afterwards.
    @discardableResult
    private func applyDeviceBufferSize(_ deviceID: AudioDeviceID) -> UInt32 {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        let requested = currentBufferSize
        let transportType = readTransportType(deviceID)
        let decision = DeviceBufferSizing.effectiveFrames(
            requested: requested,
            range: readBufferFrameSizeRange(deviceID),
            transportType: transportType
        )

        switch decision.adjustment {
        case .none:
            break
        case .wirelessFloor:
            Logger.audio.notice("Wireless output: raising buffer from \(requested) to \(decision.frames) frames, smaller buffers go silent over Bluetooth/AirPlay")
        case .deviceRange:
            Logger.audio.notice("Output device does not support \(requested) frames, using \(decision.frames) frames")
        }

        let current = readBufferFrameSize(deviceID)
        if current != decision.frames {
            let status = writeBufferFrameSize(decision.frames, to: deviceID)
            if status == noErr {
                if deviceBufferOverride == nil, let current {
                    deviceBufferOverride = (deviceID, current)
                }
            } else {
                // Leave the device as it was rather than guessing, the output follows its size below
                Logger.audio.error("Setting hardware buffer to \(decision.frames) frames failed (\(status)), keeping the device's \(current.map(String.init) ?? "unknown") frames")
            }
        }

        let effective = readBufferFrameSize(deviceID) ?? current ?? decision.frames
        let latencyMs = (Double(effective) / sampleRate) * 1000.0
        if effective != requested {
            Logger.audio.notice("Hardware buffer: \(effective) frames (~\(String(format: "%.1f", latencyMs))ms), latency setting asked for \(requested) frames")
        } else {
            Logger.audio.info("Hardware buffer configured: \(effective) frames (~\(String(format: "%.1f", latencyMs))ms)")
        }
        return effective
    }

    /// Puts back the buffer size Thock found on the device it last configured
    private func restoreDeviceBufferSize() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        guard let override = deviceBufferOverride else { return }
        deviceBufferOverride = nil

        // A device that went away takes its setting with it
        guard isDeviceValid(override.deviceID) else { return }

        let status = writeBufferFrameSize(override.originalFrames, to: override.deviceID)
        if status == noErr {
            Logger.audio.info("Restored device buffer to \(override.originalFrames) frames")
        } else {
            Logger.audio.warning("Restoring device buffer to \(override.originalFrames) frames failed: \(status)")
        }
    }

    /// Stops playback and gives the output device its own buffer size back, for app termination
    func releaseOutputDevice() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }

        queueStateLock.lock()
        outputGeneration += 1
        let unit = outputUnit
        outputUnit = nil
        outputUnitMaxFrames = 0
        isOutputRunning = false
        isReady = false
        queueStateLock.unlock()

        if let unit {
            Self.dispose(unit)
        }
        restoreDeviceBufferSize()
    }

    private static let bufferFrameSizeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyBufferFrameSize,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private func readBufferFrameSize(_ deviceID: AudioDeviceID) -> UInt32? {
        var address = Self.bufferFrameSizeAddress
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames)
        return status == noErr && frames > 0 ? frames : nil
    }

    private func writeBufferFrameSize(_ frames: UInt32, to deviceID: AudioDeviceID) -> OSStatus {
        var address = Self.bufferFrameSizeAddress
        var value = frames
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private func readBufferFrameSizeRange(_ deviceID: AudioDeviceID) -> ClosedRange<UInt32>? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &range)
        guard status == noErr else { return nil }
        return DeviceBufferSizing.frameRange(minimum: range.mMinimum, maximum: range.mMaximum)
    }

    private func readTransportType(_ deviceID: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transportType)
        return status == noErr ? transportType : nil
    }
    
    // MARK: - Output Unit Creation
    
    /// Renders on the device's IO thread, independently of the UI run loop.
    private func createOutputUnit() {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        createOutputUnitInternal()
    }

    /// Internal output unit creation
    private func createOutputUnitInternal() {
        // A HAL unit plays through the device it is bound to and nothing else, so an
        // unavailable preferred device aborts here instead of falling back to the default.
        guard let deviceID = getPreferredOutputDeviceID() else {
            Logger.audio.error("Preferred audio device unavailable, scheduling retry")
            disposeOutputUnitAndScheduleRetry(nil)
            return
        }
        
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        var newUnit: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &newUnit) == noErr, let unit = newUnit else {
            Logger.audio.error("Output unit creation failed, scheduling retry")
            disposeOutputUnitAndScheduleRetry(nil)
            return
        }
        
        // The device can be asked for more than its configured buffer (another client, a
        // converter in the unit), so the unit is sized for the largest cycle the device allows
        let maxFrames = DeviceBufferSizing.maximumFramesPerSlice(
            deviceFrames: framesPerBuffer, range: readBufferFrameSizeRange(deviceID))
        let setupStatus = configure(unit, deviceID: deviceID, maxFrames: maxFrames)
        guard setupStatus == noErr else {
            // Never start a unit left on the default device when binding the preferred one fails
            Logger.audio.error("Output unit setup failed with status: \(setupStatus), cleaning up and scheduling retry")
            disposeOutputUnitAndScheduleRetry(unit)
            return
        }
        refreshOutputKind()
        
        // Start rendering
        let startStatus = AudioOutputUnitStart(unit)
        guard startStatus == noErr else {
            Logger.audio.error("Output unit start failed with status: \(startStatus), cleaning up and scheduling retry")
            disposeOutputUnitAndScheduleRetry(unit)
            return
        }
        
        queueStateLock.lock()
        outputUnit = unit
        outputUnitMaxFrames = maxFrames
        isOutputRunning = true
        isReady = true
        initRetryCount = 0
        queueStateLock.unlock()
        
        timerLock.lock()
        setupIdleTimeoutTimer()
        timerLock.unlock()
        
        Logger.audio.info("Audio system initialized successfully")
    }
    
    /// Routes the unit to the device, sets the stream format, installs the render callback and
    /// initializes it. Returns the status of the first step that failed.
    private func configure(_ unit: AudioUnit, deviceID: AudioDeviceID, maxFrames: UInt32) -> OSStatus {
        func set<Value>(_ property: AudioUnitPropertyID, scope: AudioUnitScope, to value: Value) -> OSStatus {
            var value = value
            return AudioUnitSetProperty(unit, property, scope, 0, &value, UInt32(MemoryLayout<Value>.size))
        }
        let callback = AURenderCallbackStruct(inputProc: renderCallback,
                                              inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        
        var status = set(kAudioOutputUnitProperty_CurrentDevice, scope: kAudioUnitScope_Global, to: deviceID)
        if status == noErr {
            status = set(kAudioUnitProperty_MaximumFramesPerSlice, scope: kAudioUnitScope_Global, to: maxFrames)
        }
        if status == noErr {
            // What the callback writes: interleaved stereo float at the device's rate. The unit
            // converts to the device's own layout (channel count, interleaving, rate drift).
            status = set(kAudioUnitProperty_StreamFormat, scope: kAudioUnitScope_Input, to: audioFormat)
        }
        if status == noErr {
            status = set(kAudioUnitProperty_SetRenderCallback, scope: kAudioUnitScope_Input, to: callback)
        }
        if status == noErr {
            status = AudioUnitInitialize(unit)
        }
        if status == noErr {
            Logger.audio.info("Output unit routed to device: \(deviceID), up to \(maxFrames) frames per cycle")
        }
        return status
    }

    /// Caller holds audioLifecycleLock. Ignore this retry if another initialization supersedes it.
    private func disposeOutputUnitAndScheduleRetry(_ unit: AudioUnit?) {
        if let unit {
            Self.dispose(unit)
        }
        queueStateLock.lock()
        outputUnit = nil
        outputUnitMaxFrames = 0
        isReady = false
        isOutputRunning = false
        let generation = outputGeneration
        let currentRetry = initRetryCount
        initRetryCount += 1
        queueStateLock.unlock()

        let delay = min(15.0, pow(2.0, Double(currentRetry)))
        Logger.audio.info("Scheduling audio initialization retry #\(currentRetry + 1) after \(delay)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.audioLifecycleLock.lock()
            defer { self.audioLifecycleLock.unlock() }
            self.queueStateLock.lock()
            let needsRetry = self.outputGeneration == generation && !self.isReady && self.outputUnit == nil
            self.queueStateLock.unlock()
            guard needsRetry else { return }
            self.reinitializeAudioOutput(with: self.currentBufferSize, isRetry: true)
        }
    }
    
    // MARK: - Audio Callback
    private let renderCallback: AURenderCallback = { userData, _, _, _, frameCount, ioData in
        let manager = Unmanaged<SoundManager>.fromOpaque(userData).takeUnretainedValue()
        manager.fillOutput(ioData, frameCount: Int(frameCount))
        return noErr
    }
    
    /// Fills one IO cycle. Runs on the device's realtime thread: no logging, no allocation
    /// beyond what rendering already does, no lifecycle lock.
    ///
    /// The device decides how many frames a cycle asks for, which need not match its configured
    /// buffer size, so the cycle is rendered in blocks no larger than framesPerBuffer, the size
    /// the spatial renderer's scratch buffers hold. A buffer list that is not the interleaved
    /// stereo layout set on the unit gets silence rather than samples in the wrong places.
    func fillOutput(_ ioData: UnsafeMutablePointer<AudioBufferList>?, frameCount: Int) {
        playbackRecovery.recordCallback()
        guard let ioData else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        let channels = Int(channelCount)
        let bytesPerFrame = channels * MemoryLayout<Float>.size
        
        guard buffers.count == 1, let data = buffers[0].mData,
              Int(buffers[0].mNumberChannels) == channels else {
            for buffer in buffers {
                if let bytes = buffer.mData {
                    memset(bytes, 0, Int(buffer.mDataByteSize))
                }
            }
            return
        }
        
        let byteSize = Int(buffers[0].mDataByteSize)
        let frames = min(max(frameCount, 0), byteSize / bytesPerFrame)
        let output = data.assumingMemoryBound(to: Float.self)
        let blockFrames = max(Int(framesPerBuffer), 1)
        var rendered = 0
        while rendered < frames {
            let block = min(blockFrames, frames - rendered)
            renderSamples(into: output + rendered * channels, frameCount: block)
            rendered += block
        }
        // Anything past the frames asked for would otherwise play what the buffer held before
        let renderedBytes = frames * bytesPerFrame
        if byteSize > renderedBytes {
            memset(data + renderedBytes, 0, byteSize - renderedBytes)
        }
    }

    /// Renders interleaved stereo PCM into the block the device is about to play.
    func renderSamples(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int) {
        activeSoundsLock.lock()
        
        // A renderer built for smaller buffers can't hold this block, its voices play dry instead
        let renderer = spatialRenderer.flatMap { $0.maxFrames >= frameCount ? $0 : nil }
        
        if activeSounds.isEmpty && (renderer?.isIdle ?? true) {
            // No active sounds or spatial tails, output silence and return early.
            // Always clear, the device hands over the buffer with whatever it held before
            activeSoundsLock.unlock()
            memset(outputBuffer, 0, frameCount * Int(channelCount) * MemoryLayout<Float>.size)
            return
        }
        
        // Zero out buffer
        memset(outputBuffer, 0, frameCount * Int(channelCount) * MemoryLayout<Float>.size)
        
        volumeLock.lock()
        let currentLevels = volumeLevels
        let softClippingEnabled = self.softClippingEnabled
        volumeLock.unlock()
        
        renderer?.beginBlock(frames: frameCount)
        
        for sound in activeSounds {
            let currentVolume = currentLevels.gain(for: sound.source)
            // Report playback started on first render
            if ENABLE_LATENCY_MEASUREMENT && !sound.hasReportedPlayback {
                sound.hasReportedPlayback = true
                recordLatencyCheckpoint(sound.latencyId, point: .playbackStarted)
                completeLatencyMeasurement(sound.latencyId)
            }
            
            if let bus = sound.bus, let mono = sound.mono, let renderer {
                // Apply the source level before spatial mixing; master scales the shared output
                let sourceGain = currentLevels.sourceGain(for: sound.source)
                _ = mono.withUnsafeBufferPointer { pcm in
                    Resampler.mix(
                        source: pcm, channels: 1, frameCount: sound.sound.frameCount,
                        position: &sound.sourcePosition, rate: sound.step,
                        into: renderer.busInput(bus), outChannels: 1, outFrames: frameCount,
                        gains: (sourceGain, sourceGain)
                    )
                }
                if sound.isFinished {
                    renderer.releaseBus(bus)
                }
            } else {
                _ = sound.sound.data.withUnsafeBufferPointer { pcm in
                    Resampler.mix(
                        source: pcm, channels: Int(channelCount), frameCount: sound.sound.frameCount,
                        position: &sound.sourcePosition, rate: sound.step,
                        into: outputBuffer, outChannels: Int(channelCount), outFrames: frameCount,
                        gains: (sound.gains.left * currentVolume, sound.gains.right * currentVolume)
                    )
                }
            }
        }
        
        renderer?.render(frames: frameCount, into: outputBuffer, gain: currentLevels.master * SpatialRenderer.calibrationGain)
        
        activeSounds.removeAll(where: { $0.isFinished })
        
        activeSoundsLock.unlock()
        
        // Sanitize the final mix, with optional soft clipping of finite peaks.
        OutputLimiter.apply(to: outputBuffer, sampleCount: frameCount * Int(channelCount), softClippingEnabled: softClippingEnabled)
    }
    
    private func schedulePlaybackProgressCheck() {
        queueStateLock.lock()
        let generation = outputGeneration
        let expectedRunning = isReady && isOutputRunning
        queueStateLock.unlock()
        activeSoundsLock.lock()
        let hasPendingSounds = !activeSounds.isEmpty
        activeSoundsLock.unlock()
        guard expectedRunning && hasPendingSounds,
              let probe = playbackRecovery.beginProbe(generation: generation, now: ProcessInfo.processInfo.systemUptime)
        else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + probe.delay) { [weak self] in
            self?.recoverIfPlaybackStalled(probe)
        }
    }

    private func recoverIfPlaybackStalled(_ probe: PlaybackRecoveryGuard.Probe) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        queueStateLock.lock()
        let generation = outputGeneration
        let expectedRunning = isReady && isOutputRunning && outputUnit != nil
        let unit = outputUnit
        queueStateLock.unlock()
        activeSoundsLock.lock()
        let pendingCount = activeSounds.count
        activeSoundsLock.unlock()

        // A disconnected selected device must not cause fallback to a different output.
        let deviceAvailable = expectedRunning && pendingCount > 0 && getPreferredOutputDeviceID() != nil
        guard playbackRecovery.authorizeRecovery(probe, generation: generation,
                expectedRunning: expectedRunning, hasPendingSounds: pendingCount > 0,
                deviceAvailable: deviceAvailable, now: ProcessInfo.processInfo.systemUptime),
              let unit else {
            if deviceAvailable {
                schedulePlaybackProgressCheck()
            }
            return
        }

        // The running flag can remain true even when render callbacks stop. Log the
        // actual CoreAudio property, but base recovery on missing callback progress.
        var actualRunning: UInt32 = 0
        var propertySize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0,
                                          &actualRunning, &propertySize)
        Logger.audio.warning("Audio recovery: no callbacks after playback demand; generation=\(generation) pending=\(pendingCount) actualRunning=\(actualRunning) propertyStatus=\(status)")
        reinitializeAudioOutput(with: currentBufferSize, preservingLatestSound: true)
        updateVolumeFromSettings()
        schedulePlaybackProgressCheck()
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
        queueStateLock.lock()
        let ready = isReady
        queueStateLock.unlock()
        
        guard ready else {
            Logger.audio.warning("Playback blocked: audio system not ready")
            return
        }
        
        guard let pcmSound = soundLibrary[name] else {
            Logger.audio.warning("Sound file not found: '\(name)'")
            return
        }
        
        // Restart the output if stopped due to idle timeout
        queueStateLock.lock()
        let isRunning = isOutputRunning
        let stillReady = isReady // could have changed during device reinit
        queueStateLock.unlock()
        
        if stillReady && !isRunning {
            restartOutput()
        } else if stillReady && isRunning {
            resetIdleTimer()
        } else {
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
        // Output replacement also rebuilds spatial routing. Serialize voice admission
        // with it so a request cannot retain a bus from the replaced renderer.
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        let pitchOffset: Float = pitchVariation > 0.0 ? Float.random(in: -pitchVariation...pitchVariation) : 0.0
        // Semitones to playback rate
        let rate = playbackRate ?? (pitchOffset == 0.0 ? 1.0 : Double(pow(2.0, pitchOffset / 12.0)))

        // The mono downmix is only needed on the HRTF path, build it outside the lock the audio thread takes
        activeSoundsLock.lock()
        let wantsMono = position != nil && spatialEnabled && outputKind == .headphones
        activeSoundsLock.unlock()
        let mono = wantsMono ? pcmSound.mono : nil

        activeSoundsLock.lock()
        let renderer = spatialRenderer
        // Without a mono source (settings changed in between) the voice takes the speaker pan
        let route = SpatialMath.route(position: position, spatialEnabled: spatialEnabled, outputKind: outputKind) {
            mono == nil ? nil : renderer?.acquireBus(position: $0)
        }
        activeSounds.append(ActiveSound(sound: pcmSound, rate: rate, outputSampleRate: sampleRate, latencyId: latencyId,
                                        gains: route.gains, bus: route.bus, mono: route.bus == nil ? nil : mono,
                                        source: source, position: position))
        activeSoundsLock.unlock()
        schedulePlaybackProgressCheck()
    }
    
    func preloadSounds(for soundpack: Soundpack) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        soundLibrary.removeAll()
        
        guard let soundDirectory = resolveSoundDirectory(for: soundpack) else {
            Logger.audio.error("Sound directory not found for soundpack: '\(soundpack.name)'")
            return
        }
        
        do {
            let soundFiles = try FileManager.default.contentsOfDirectory(atPath: soundDirectory.path)
                .filter { $0.hasSuffix(".mp3") || $0.hasSuffix(".wav") }
            
            for file in soundFiles {
                let fileURL = soundDirectory.appendingPathComponent(file)
                if let pcmSound = loadPCMSound(from: fileURL) {
                    soundLibrary[file] = pcmSound
                }
            }
            
            Logger.audio.info("Preloaded \(self.soundLibrary.count) sounds for soundpack: '\(soundpack.name)'")
        } catch {
            Logger.audio.error("Failed to load sound files: \(error.localizedDescription)")
        }
    }
    
    /// Preloads mouse sounds from a downloaded soundpack.
    /// Config sounds keys: "left" (down/up arrays) and "right" (down/up arrays).
    func preloadMouseSoundsFromPack(for soundpack: Soundpack, config: SoundpackConfig) {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        mouseSoundLibrary.removeAll()
        
        guard let dir = resolveSoundDirectory(for: soundpack) else {
            Logger.audio.error("Mouse sound directory not found for soundpack: '\(soundpack.name)'")
            return
        }
        
        let mapping: [(MouseButtonEvent, String, Bool)] = [
            (.leftDown,  "left",  false),
            (.leftUp,    "left",  true),
            (.rightDown, "right", false),
            (.rightUp,   "right", true)
        ]
        
        for (event, key, isUp) in mapping {
            guard let keySound = config.sounds[key] else { continue }
            let fileNames = isUp ? keySound.up : keySound.down
            let sounds = fileNames.compactMap { loadPCMSound(from: dir.appendingPathComponent($0)) }
            if !sounds.isEmpty {
                mouseSoundLibrary[event] = sounds
            }
        }
        
        Logger.audio.info("Preloaded mouse sounds: \(self.mouseSoundLibrary.count) events for '\(soundpack.name)'")
    }
    
    /// Plays a sound for the specified mouse button event.
    /// - Parameter location: Cursor location in global CG coordinates, used for spatial audio
    func playMouseSound(for event: MouseButtonEvent, location: CGPoint? = nil) {
        guard !isAutoMuted else { return }
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        guard let sounds = mouseSoundLibrary[event], let sound = sounds.randomElement() else {
            Logger.audio.warning("Mouse sound not found for event: \(event)")
            return
        }
        
        queueStateLock.lock()
        let ready = isReady
        queueStateLock.unlock()
        
        guard ready else {
            Logger.audio.warning("Mouse sound blocked: audio system not ready")
            return
        }
        
        // Restart the output if stopped due to idle timeout
        queueStateLock.lock()
        let isRunning = isOutputRunning
        let stillReady = isReady
        queueStateLock.unlock()
        
        if stillReady && !isRunning {
            restartOutput()
        } else if stillReady && isRunning {
            resetIdleTimer()
        } else {
            Logger.audio.debug("Mouse sound blocked: audio system became not ready")
            return
        }
        
        activeSoundsLock.lock()
        let enabled = spatialEnabled
        activeSoundsLock.unlock()

        let position = enabled ? location.map {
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
    
    // MARK: - Sound Loading
    
    private func loadPCMSound(from url: URL) -> PCMSound? {
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let frameCount = UInt32(file.length)
            
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                return nil
            }
            
            try file.read(into: buffer)
            
            // Convert to stereo Float32 array
            guard let pcmData = convertToStereoFloat(buffer: buffer) else {
                return nil
            }
            
            return PCMSound(data: pcmData, frameCount: Int(buffer.frameLength), sampleRate: format.sampleRate)
            
        } catch {
            Logger.audio.error("PCM decode failed: \(error.localizedDescription)")
            return nil
        }
    }
    
    private func convertToStereoFloat(buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let floatChannelData = buffer.floatChannelData else { return nil }
        
        let frameCount = Int(buffer.frameLength)
        let inputChannelCount = Int(buffer.format.channelCount)
        
        var stereoData: [Float] = []
        stereoData.reserveCapacity(frameCount * 2)
        
        if inputChannelCount == 1 {
            // Mono to stereo: duplicate channel
            let monoData = floatChannelData[0]
            for frame in 0..<frameCount {
                let sample = monoData[frame]
                stereoData.append(sample)  // Left
                stereoData.append(sample)  // Right
            }
        } else if inputChannelCount == 2 {
            // Stereo: interleave channels
            let leftData = floatChannelData[0]
            let rightData = floatChannelData[1]
            for frame in 0..<frameCount {
                stereoData.append(leftData[frame])   // Left
                stereoData.append(rightData[frame])  // Right
            }
        } else {
            // More than 2 channels: take first two
            let leftData = floatChannelData[0]
            let rightData = floatChannelData[1]
            for frame in 0..<frameCount {
                stereoData.append(leftData[frame])
                stereoData.append(rightData[frame])
            }
        }
        
        return stereoData
    }
    
    // MARK: - Device Management
    
    private func getDefaultOutputDeviceID() -> AudioDeviceID? {
        var defaultDeviceID = AudioDeviceID(0)
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &defaultDeviceID
        )
        
        return status == noErr ? defaultDeviceID : nil
    }
    
    /// Validates that a device ID is still valid and available
    /// - Parameter deviceID: The device ID to validate
    /// - Returns: true if device is valid, false otherwise
    private func isDeviceValid(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != 0 else { return false }
        
        // Check if device exists
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        // Check if property exists
        let hasProperty = AudioObjectHasProperty(deviceID, &propertyAddress)
        return hasProperty
    }
    
    /// Returns the preferred output device ID based on user selection
    /// Returns nil if user selected a specific device that's not available (privacy protection)
    private func getPreferredOutputDeviceID() -> AudioDeviceID? {
        // Check user preference
        if let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() {
            if let device = AudioDeviceManager.shared.findDevice(byUID: selectedUID) {
                let deviceID = device.deviceID
                
                guard deviceID != 0 else {
                    Logger.audio.error("Selected device '\(selectedUID)' has invalid device ID. Stopping playback")
                    return nil
                }
                
                // Validate device still exists before returning
                guard isDeviceValid(deviceID) else {
                    Logger.audio.error("Selected device '\(selectedUID)' is no longer valid. Stopping playback")
                    return nil
                }
                
                Logger.audio.debug("Using selected device: \(device.name) (\(device.id))")
                return deviceID
            }
            Logger.audio.error("Selected device '\(selectedUID)' not found. Stopping playback")
            return nil
        }
        
        if let defaultDeviceID = getDefaultOutputDeviceID() {
            // Validate before returning
            guard isDeviceValid(defaultDeviceID) else {
                Logger.audio.error("System default device is no longer valid")
                return nil
            }
            return defaultDeviceID
        }
        
        return nil
    }
    
    func getCurrentOutputDeviceUID() -> String {
        if let selectedUID = SettingsEngine.shared.getSelectedAudioDeviceUID() {
            // Return selected device UID if available
            if AudioDeviceManager.shared.findDevice(byUID: selectedUID) != nil {
                return selectedUID
            }
            // Device not found, keep the preference in case of reconnect or whatever
            Logger.audio.warning("Selected device '\(selectedUID)' not currently available")
        }
        
        // Fall back to system default for per-device volume tracking
        guard let defaultDeviceID = getDefaultOutputDeviceID() else {
            return Self.defaultDeviceUID
        }
        
        var deviceUID: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>>.size)
        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let uidStatus = AudioObjectGetPropertyData(
            defaultDeviceID,
            &uidAddress,
            0,
            nil,
            &uidSize,
            &deviceUID
        )
        if uidStatus == noErr, let uid = deviceUID?.takeRetainedValue() as String? {
            return uid
        }
        return Self.defaultDeviceUID
    }
    
    // MARK: - Helpers
    
    private func resolveSoundDirectory(for soundpack: Soundpack) -> URL? {
        let isCustom = soundpack.path.hasPrefix("Soundpacks/")
        let trimmedPath = soundpack.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        
        if isCustom {
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Thock/\(trimmedPath)", isDirectory: true)
        } else {
            return Bundle.main.resourceURL?
                .appendingPathComponent(trimmedPath, isDirectory: true)
        }
    }
}
