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
    
    // MARK: - Voices
    //
    // The render callback runs on the device's realtime IO thread and must never wait on a lock
    // another thread holds, allocate, free or log. Voices therefore cross threads in three parts:
    //  - Producers (play/enqueue, serialised by audioLifecycleLock) keep every voice's references
    //    (its PCMSound, latency id) in a fixed table of records, and publish a plain-value
    //    VoiceRequest into a preallocated ring.
    //  - The render thread takes requests and the published mix settings only when it gets the
    //    handoff lock on the first try, otherwise it renders this block with what it has and
    //    picks them up on the next. It owns the voice list, in preallocated storage.
    //  - Voices that start or end become events the render thread hands back the same way. A
    //    producer collects them, completes latency measurements and frees the records.
    
    /// Voices mixed at once, a new voice past this takes the oldest one's place
    static let maxPolyphony = 64
    /// Voices admitted and not yet reported finished by the render thread. Bounds every ring, so
    /// none can overflow, a play() past it is dropped (only when the output stopped calling back).
    static let voiceRecordCapacity = 128
    
    /// What the producer keeps of a voice while the render thread plays it
    struct VoiceRecord {
        let sound: PCMSound
        /// Pitch as a playback rate, 1 plays the sound as recorded
        let rate: Double
        let latencyId: UUID?
        let source: VolumeLevels.Source
        let position: SoundPosition?
        /// Admission order, the largest is the newest voice
        let sequence: UInt64
    }
    
    // Guarded by audioLifecycleLock
    private var voiceRecords = [VoiceRecord?](repeating: nil, count: SoundManager.voiceRecordCapacity)
    private var freeVoiceRecords = Array((0..<SoundManager.voiceRecordCapacity).reversed())
    private var voiceSequence: UInt64 = 0
    
    /// Plain values only, so handing one over never retains or releases. The pointers stay valid
    /// while the record keeps the PCMSound alive.
    struct VoiceRequest {
        let record: Int
        /// Interleaved stereo
        let samples: UnsafeBufferPointer<Float>
        /// Mono downmix, set when the voice should go through the spatial renderer
        let mono: UnsafeBufferPointer<Float>?
        let frameCount: Int
        /// Source frames consumed per output frame
        let step: Double
        /// Stereo gains on the dry path, (1, 1) unless panned for speakers
        let gains: (left: Float, right: Float)
        let source: VolumeLevels.Source
        let position: SoundPosition?
        
        /// The pitch rate scaled by the ratio of the sound's sample rate to the output's, so a
        /// 44.1 kHz pack is not sharp on a 48 kHz device. Matching rates return the pitch rate
        /// untouched, keeping the resampler's unity fast path exact.
        static func step(rate: Double, soundSampleRate: Double?, outputSampleRate: Double) -> Double {
            guard let soundSampleRate, soundSampleRate > 0, outputSampleRate > 0,
                  soundSampleRate != outputSampleRate else { return rate }
            return rate * soundSampleRate / outputSampleRate
        }
    }
    
    enum VoiceEvent {
        case started(record: Int, at: CFAbsoluteTime)
        case finished(record: Int)
    }
    
    private struct MixSettings {
        var levels: VolumeLevels
        var softClipping: Bool
    }
    
    // Handoff, guarded by handoffLock. Producers lock it, the render thread only tries it.
    private let handoffLock = OSAllocatedUnfairLock()
    private let pendingVoices = FixedRing<VoiceRequest>(capacity: SoundManager.voiceRecordCapacity)
    /// Each record yields at most a start and an end
    private let voiceEvents = FixedRing<VoiceEvent>(capacity: 2 * SoundManager.voiceRecordCapacity)
    private var publishedMix = MixSettings(levels: VolumeLevels(master: 0.5),
                                           softClipping: SettingsEngine.shared.isSoftClippingEnabled())
    private var publishedRenderer: Unmanaged<SpatialRenderer>?
    private var clearVoicesRequested = false
    
    // Render state, touched by the render thread only, or by teardown once callbacks have stopped
    private struct Voice {
        let request: VoiceRequest
        var sourcePosition: Double = 0
        /// Spatial mixer input bus when rendered through HRTF
        var bus: Int?
        var reportedStart = false
    }
    private let voices = UnsafeMutablePointer<Voice>.allocate(capacity: SoundManager.maxPolyphony)
    private var voiceCount = 0
    /// Events not yet handed back, kept while the handoff lock was busy
    private let unpostedEvents = FixedRing<VoiceEvent>(capacity: 2 * SoundManager.voiceRecordCapacity)
    private var renderMix = MixSettings(levels: VolumeLevels(master: 0.5),
                                         softClipping: SettingsEngine.shared.isSoftClippingEnabled())
    /// Kept alive by spatialRenderer, read without retaining it
    private var renderRenderer: Unmanaged<SpatialRenderer>?
    
    // MARK: - Spatial Audio (guarded by routingLock)
    private let routingLock = NSLock()
    /// Strong reference keeping the renderer the render thread uses alive. Only replaced while the
    /// output is stopped, or installed where there was none.
    private var spatialRenderer: SpatialRenderer?
    private var outputKind: OutputKind = .speakers
    private var spatialEnabled = SettingsEngine.shared.isSpatialAudioEnabled()
    private lazy var outputKindMonitor = OutputKindMonitor { [weak self] in
        self?.refreshOutputKind()
    }
    
    // MARK: - Models
    final class PCMSound {
        /// Interleaved stereo, allocated once so the render thread reads it through a pointer
        let samples: UnsafeBufferPointer<Float>
        let frameCount: Int
        /// Rate the samples were recorded at, nil when they already match the output
        let sampleRate: Double?
        private var monoCache: UnsafeBufferPointer<Float>?
        private let monoLock = NSLock()
        
        init(data: [Float], frameCount: Int, sampleRate: Double? = nil) {
            let storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: max(data.count, 1))
            _ = storage.initialize(from: data)
            self.samples = UnsafeBufferPointer(start: storage.baseAddress, count: data.count)
            self.frameCount = frameCount
            self.sampleRate = sampleRate
        }
        
        deinit {
            samples.baseAddress.map { UnsafeMutablePointer(mutating: $0).deallocate() }
            monoCache?.baseAddress.map { UnsafeMutablePointer(mutating: $0).deallocate() }
        }
        
        /// Mono downmix fed to the spatial mixer, built on first use (never on the render thread)
        /// so it costs no memory while spatial audio is off or playing through speakers
        var mono: UnsafeBufferPointer<Float> {
            monoLock.lock()
            defer { monoLock.unlock() }
            if let monoCache { return monoCache }
            let downmix = SpatialMath.monoDownmix(interleavedStereo: Array(samples))
            let storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: max(downmix.count, 1))
            _ = storage.initialize(from: downmix)
            let mono = UnsafeBufferPointer(start: storage.baseAddress, count: downmix.count)
            monoCache = mono
            return mono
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
        handoffLock.lock()
        publishedMix.softClipping = enabled
        handoffLock.unlock()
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
        
        routingLock.lock()
        spatialEnabled = enabled
        let needsRenderer = enabled && spatialRenderer == nil
        routingLock.unlock()
        
        // Disabling keeps the renderer so voices on it finish naturally, it costs nothing while idle
        if needsRenderer {
            buildSpatialRendererInBackground()
        }
        Logger.audio.info("Spatial audio \(enabled ? "enabled" : "disabled")")
    }
    
    @objc private func handleHeadphoneJackChange() {
        refreshOutputKind()
    }
    
    /// Creates the spatial renderer for the current format when spatial audio is on, drops it otherwise.
    /// Only called while no output unit renders (at startup, and in reinit after the old unit is
    /// disposed and the voices reset), so the old renderer can go right away.
    private func rebuildSpatialRenderer() {
        routingLock.lock()
        let enabled = spatialEnabled
        routingLock.unlock()
        
        // Built outside the lock, AU setup is slow
        let renderer = enabled ? SpatialRenderer.make(sampleRate: sampleRate, maxFrames: Int(framesPerBuffer)) : nil
        
        handoffLock.lock()
        publishedRenderer = renderer.map { Unmanaged.passUnretained($0) }
        handoffLock.unlock()
        renderRenderer = renderer.map { Unmanaged.passUnretained($0) }
        
        routingLock.lock()
        spatialRenderer = renderer
        routingLock.unlock()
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
            
            self.routingLock.lock()
            let install = self.spatialEnabled && self.spatialRenderer == nil
            if install {
                // Holds it until the next rebuild, which runs with the output stopped
                self.spatialRenderer = renderer
            }
            self.routingLock.unlock()
            
            // The render thread takes it on its next handoff
            if install {
                self.handoffLock.lock()
                self.publishedRenderer = Unmanaged.passUnretained(renderer)
                self.handoffLock.unlock()
            }
        }
    }
    
    /// Resolves whether the routed device gets HRTF or the speaker pan
    private func refreshOutputKind() {
        let deviceID = getPreferredOutputDeviceID()
        outputKindMonitor.update(deviceID: deviceID)
        let kind = deviceID.map { HeadphoneDetector.shared.outputKind(for: $0) } ?? .speakers
        
        routingLock.lock()
        outputKind = kind
        routingLock.unlock()
        
        Logger.audio.info("Spatial output kind: \(String(describing: kind))")
    }
    
    private func updateVolumeFromSettings(postNotification: Bool = false) {
        let deviceUID = getCurrentOutputDeviceUID()
        let newLevels = VolumeLevels(
            master: SettingsEngine.shared.getVolume(for: deviceUID),
            keyboard: SettingsEngine.shared.getKeyboardVolume(),
            mouse: SettingsEngine.shared.getMouseVolume()
        )
        
        handoffLock.lock()
        publishedMix.levels = newLevels
        handoffLock.unlock()
        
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

    /// Drops every voice around `stopOutput`, which must leave no render callback running (it
    /// stops or disposes the unit). Returns the newest voice's record when asked, to restart it.
    func stopPlayback(preservingLatestSound: Bool, stopOutput: () -> Void) -> VoiceRecord? {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        collectVoiceEvents()
        // The records belong to this side, so the render thread cannot consume the one retained
        let latestSound = preservingLatestSound
            ? voiceRecords.compactMap { $0 }.max { $0.sequence < $1.sequence }
            : nil
        // Callbacks that still run while the unit stops play silence once they see this
        handoffLock.lock()
        clearVoicesRequested = true
        pendingVoices.removeAll()
        handoffLock.unlock()
        // Never hold the handoff lock across synchronous CoreAudio teardown
        stopOutput()
        resetVoices()
        return latestSound
    }
    
    /// Forgets every voice, record and event. Only while no render callback can run.
    private func resetVoices() {
        handoffLock.lock()
        clearVoicesRequested = false
        pendingVoices.removeAll()
        voiceEvents.removeAll()
        handoffLock.unlock()
        dropAllVoices()
        unpostedEvents.removeAll()
        for record in voiceRecords.indices {
            voiceRecords[record] = nil
        }
        freeVoiceRecords = Array((0..<Self.voiceRecordCapacity).reversed())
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
        voices.deallocate()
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

        collectVoiceEvents()
        let isEmpty = outstandingVoiceRecords == 0
        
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
    
    // MARK: - Diagnostics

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

    /// Reads the output's state without changing it. Off the render thread only.
    func outputDiagnostics() -> OutputDiagnostics {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        collectVoiceEvents()

        queueStateLock.lock()
        let unit = outputUnit
        let ready = isReady
        let running = isOutputRunning
        let generation = outputGeneration
        let retries = initRetryCount
        queueStateLock.unlock()

        var unitRunning: Bool?
        if let unit {
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0,
                                    &value, &size) == noErr {
                unitRunning = value != 0
            }
        }

        let recovery = playbackRecovery.snapshot()
        let callbackAge = recovery.lastCallbackHostTime.map { Self.secondsSince(hostTime: $0) }

        routingLock.lock()
        let spatial = spatialEnabled
        let rendererReady = spatialRenderer != nil
        let kind = outputKind
        routingLock.unlock()

        let rates = Set(soundLibrary.values.compactMap(\.sampleRate)).sorted()
        let deviceID = getPreferredOutputDeviceID()

        return OutputDiagnostics(
            deviceName: deviceID.flatMap { Self.readStringProperty(kAudioObjectPropertyName, of: $0) },
            deviceUID: deviceID.flatMap { Self.readStringProperty(kAudioDevicePropertyDeviceUID, of: $0) },
            transportType: deviceID.flatMap { readTransportType($0) },
            deviceSampleRate: deviceID.flatMap { Self.readNominalSampleRate($0) },
            outputSampleRate: sampleRate,
            requestedBufferFrames: storedBufferSize,
            effectiveBufferFrames: deviceID.flatMap { readBufferFrameSize($0) },
            bufferFrameRange: deviceID.flatMap { readBufferFrameSizeRange($0) },
            isReady: ready,
            isOutputRunning: running,
            unitReportsRunning: unitRunning,
            outputGeneration: generation,
            initRetryCount: retries,
            recovery: recovery,
            lastCallbackAge: callbackAge,
            outstandingVoices: outstandingVoiceRecords,
            keyboardSoundCount: soundLibrary.count,
            keyboardSoundSampleRates: rates,
            mouseSoundCount: mouseSoundLibrary.values.reduce(0) { $0 + $1.count },
            spatialEnabled: spatial,
            spatialRendererReady: rendererReady,
            outputKind: kind,
            autoMutedByMusic: SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled() && AudioMonitor.shared.isMusicAppPlaying,
            autoMutedByMicrophone: MicrophoneMonitor.shared.shouldMute
        )
    }

    private static func secondsSince(hostTime: UInt64) -> TimeInterval {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let now = mach_absolute_time()
        guard now > hostTime, timebase.denom != 0 else { return 0 }
        let nanoseconds = Double(now - hostTime) * Double(timebase.numer) / Double(timebase.denom)
        return nanoseconds / 1_000_000_000
    }

    private static func readStringProperty(_ selector: AudioObjectPropertySelector, of deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func readNominalSampleRate(_ deviceID: AudioDeviceID) -> Float64? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return status == noErr && rate > 0 ? rate : nil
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
        // The unit never outlives the manager, so the callback borrows it without retaining
        Unmanaged<SoundManager>.fromOpaque(userData)._withUnsafeGuaranteedRef {
            $0.fillOutput(ioData, frameCount: Int(frameCount))
        }
        return noErr
    }
    
    /// Fills one IO cycle. Runs on the device's realtime thread: no logging, no allocation, no
    /// lock it would wait for.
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

    /// Renders interleaved stereo PCM into the block the device is about to play. Realtime safe:
    /// it only tries the handoff lock, and everything it touches was allocated beforehand.
    func renderSamples(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int) {
        exchangeWithProducers()
        
        // Always clear, the device hands over the buffer with whatever it held before
        memset(outputBuffer, 0, frameCount * Int(channelCount) * MemoryLayout<Float>.size)
        
        if let renderer = renderRenderer {
            renderer._withUnsafeGuaranteedRef {
                mixVoices(into: outputBuffer, frameCount: frameCount, renderer: $0)
            }
        } else {
            mixVoices(into: outputBuffer, frameCount: frameCount, renderer: nil)
        }
        
        // Sanitize the final mix, with optional soft clipping of finite peaks.
        OutputLimiter.apply(to: outputBuffer, sampleCount: frameCount * Int(channelCount),
                            softClippingEnabled: renderMix.softClipping)
    }
    
    /// Render thread side of the handoff: new voices, mix settings and renderer in, events out.
    /// When a producer holds the lock this block goes ahead with what it already has.
    private func exchangeWithProducers() {
        guard handoffLock.lockIfAvailable() else { return }
        if clearVoicesRequested {
            clearVoicesRequested = false
            // Teardown resets the records once callbacks stop, these need no events
            dropAllVoices()
            unpostedEvents.removeAll()
        }
        if publishedRenderer?.toOpaque() != renderRenderer?.toOpaque() {
            // Buses belong to the renderer that handed them out, its voices continue dry
            for index in 0..<voiceCount {
                voices[index].bus = nil
            }
            renderRenderer = publishedRenderer
        }
        renderMix = publishedMix
        while let request = pendingVoices.pop() {
            admit(request)
        }
        // Fits: records bound the events, and producers empty the ring before admitting more
        while let event = unpostedEvents.pop() {
            voiceEvents.push(event)
        }
        handoffLock.unlock()
    }
    
    /// Appends a voice, taking the oldest one's place when every slot is playing
    private func admit(_ request: VoiceRequest) {
        if voiceCount == Self.maxPolyphony {
            finishVoice(at: 0)
        }
        var voice = Voice(request: request)
        if request.mono != nil, let position = request.position, let renderer = renderRenderer {
            // Without a free bus the voice takes its speaker pan
            voice.bus = renderer._withUnsafeGuaranteedRef { $0.acquireBus(position: position) }
        }
        (voices + voiceCount).initialize(to: voice)
        voiceCount += 1
    }
    
    /// Removes a voice keeping the rest in admission order, and reports it ended
    private func finishVoice(at index: Int) {
        if let bus = voices[index].bus, let renderer = renderRenderer {
            renderer._withUnsafeGuaranteedRef { $0.releaseBus(bus) }
        }
        unpostedEvents.push(.finished(record: voices[index].request.record))
        for slot in index..<(voiceCount - 1) {
            voices[slot] = voices[slot + 1]
        }
        voiceCount -= 1
    }
    
    private func dropAllVoices() {
        if let renderer = renderRenderer {
            for index in 0..<voiceCount {
                if let bus = voices[index].bus {
                    renderer._withUnsafeGuaranteedRef { $0.releaseBus(bus) }
                }
            }
        }
        voiceCount = 0
    }
    
    private func mixVoices(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int, renderer: SpatialRenderer?) {
        // A renderer built for smaller buffers can't hold this block, its voices play dry instead
        let blockRenderer = renderer.flatMap { $0.maxFrames >= frameCount ? $0 : nil }
        // No voices and no spatial tails, the cleared buffer is the output
        guard voiceCount > 0 || !(blockRenderer?.isIdle ?? true) else { return }
        
        let levels = renderMix.levels
        let channels = Int(channelCount)
        blockRenderer?.beginBlock(frames: frameCount)
        
        var index = 0
        while index < voiceCount {
            let voice = voices + index
            let request = voice.pointee.request
            // Report playback started on first render, the producer side completes the measurement
            if ENABLE_LATENCY_MEASUREMENT && !voice.pointee.reportedStart {
                voice.pointee.reportedStart = true
                unpostedEvents.push(.started(record: request.record, at: CFAbsoluteTimeGetCurrent()))
            }
            
            if let bus = voice.pointee.bus, let mono = request.mono, let blockRenderer {
                // Apply the source level before spatial mixing; master scales the shared output
                let sourceGain = levels.sourceGain(for: request.source)
                _ = Resampler.mix(
                    source: mono, channels: 1, frameCount: request.frameCount,
                    position: &voice.pointee.sourcePosition, rate: request.step,
                    into: blockRenderer.busInput(bus), outChannels: 1, outFrames: frameCount,
                    gains: (sourceGain, sourceGain)
                )
            } else {
                let gain = levels.gain(for: request.source)
                _ = Resampler.mix(
                    source: request.samples, channels: channels, frameCount: request.frameCount,
                    position: &voice.pointee.sourcePosition, rate: request.step,
                    into: outputBuffer, outChannels: channels, outFrames: frameCount,
                    gains: (request.gains.left * gain, request.gains.right * gain)
                )
            }
            
            if voice.pointee.sourcePosition >= Double(request.frameCount) {
                finishVoice(at: index)
            } else {
                index += 1
            }
        }
        
        blockRenderer?.render(frames: frameCount, into: outputBuffer, gain: levels.master * SpatialRenderer.calibrationGain)
    }
    
    /// Takes the render thread's events: completes latency measurements and frees the records of
    /// voices that ended. Caller holds audioLifecycleLock.
    private func collectVoiceEvents() {
        while true {
            handoffLock.lock()
            let event = voiceEvents.pop()
            handoffLock.unlock()
            guard let event else { return }
            switch event {
            case let .started(record, time):
                if ENABLE_LATENCY_MEASUREMENT, let latencyId = voiceRecords[record]?.latencyId {
                    recordLatencyCheckpoint(latencyId, point: .playbackStarted, at: time)
                    completeLatencyMeasurement(latencyId)
                }
            case let .finished(record):
                if voiceRecords[record] != nil {
                    voiceRecords[record] = nil
                    freeVoiceRecords.append(record)
                }
            }
        }
    }
    
    /// Voices admitted and not yet reported ended. Caller holds audioLifecycleLock.
    private var outstandingVoiceRecords: Int {
        Self.voiceRecordCapacity - freeVoiceRecords.count
    }
    
    /// Voices still playing or waiting to, as far as the render thread has reported
    var outstandingVoiceCount: Int {
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        collectVoiceEvents()
        return outstandingVoiceRecords
    }
    
    /// Holds the handoff lock as a producer in the middle of publishing would, for tests
    func withHandoffLockHeld(_ body: () -> Void) {
        handoffLock.lock()
        defer { handoffLock.unlock() }
        body()
    }
    
    private func schedulePlaybackProgressCheck() {
        queueStateLock.lock()
        let generation = outputGeneration
        let expectedRunning = isReady && isOutputRunning
        queueStateLock.unlock()
        audioLifecycleLock.lock()
        collectVoiceEvents()
        let hasPendingSounds = outstandingVoiceRecords > 0
        audioLifecycleLock.unlock()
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
        collectVoiceEvents()
        let pendingCount = outstandingVoiceRecords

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
        // Producers are serialised here, the handoff has a single writer at a time. Output
        // replacement also rebuilds spatial routing and resets the voices under this lock.
        audioLifecycleLock.lock()
        defer { audioLifecycleLock.unlock() }
        let pitchOffset: Float = pitchVariation > 0.0 ? Float.random(in: -pitchVariation...pitchVariation) : 0.0
        // Semitones to playback rate
        let rate = playbackRate ?? (pitchOffset == 0.0 ? 1.0 : Double(pow(2.0, pitchOffset / 12.0)))

        // Ended voices give their records back first
        collectVoiceEvents()
        guard let record = freeVoiceRecords.popLast() else {
            Logger.audio.warning("Playback dropped: \(Self.voiceRecordCapacity) voices are waiting on the output")
            return
        }
        voiceSequence &+= 1
        voiceRecords[record] = VoiceRecord(sound: pcmSound, rate: rate, latencyId: latencyId, source: source,
                                           position: position, sequence: voiceSequence)

        routingLock.lock()
        let enabled = spatialEnabled
        let kind = outputKind
        let hasRenderer = spatialRenderer != nil
        routingLock.unlock()
        // The render thread claims a bus, a voice it cannot place there plays with the speaker pan
        let pan = SpatialMath.route(position: position, spatialEnabled: enabled, outputKind: kind) { _ in nil }
        let wantsSpatial = position != nil && enabled && kind == .headphones && hasRenderer
        // The mono downmix is built here, never on the render thread
        let mono = wantsSpatial ? pcmSound.mono : nil

        let request = VoiceRequest(
            record: record, samples: pcmSound.samples, mono: mono, frameCount: pcmSound.frameCount,
            step: VoiceRequest.step(rate: rate, soundSampleRate: pcmSound.sampleRate, outputSampleRate: sampleRate),
            gains: pan.gains, source: source, position: position)
        handoffLock.lock()
        // Always room: the ring holds as many requests as there are records
        pendingVoices.push(request)
        handoffLock.unlock()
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
        
        routingLock.lock()
        let enabled = spatialEnabled
        routingLock.unlock()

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
