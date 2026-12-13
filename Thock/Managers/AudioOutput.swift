import Foundation
import AudioToolbox
import CoreAudio
import OSLog

/// The HAL output unit's lifetime: the device's format and buffer size, creating the unit,
/// stopping it when idle and restarting it on demand, reinitializing on device changes,
/// retrying failed starts and recovering an output whose callbacks stopped.
final class AudioOutput {
    weak var delegate: AudioOutputDelegate?

    // Serialize output lifetime operations. Render callbacks must not take this lock:
    // synchronous Stop/Dispose waits for callbacks before formats are replaced.
    private let lifecycleLock: NSRecursiveLock
    private let mixer: VoiceMixer

    // Guarded by queueStateLock
    private let queueStateLock = NSLock()
    private var outputUnit: AudioUnit?
    /// Largest cycle the unit was initialized to render, MaximumFramesPerSlice
    private var outputUnitMaxFrames: UInt32 = 0
    private var isOutputRunning = false
    private var ready = false
    private var outputGeneration: UInt64 = 0 // Incremented on each reinitialization to detect stale references
    private var initRetryCount: Int = 0

    /// Stops the unit once nothing played for the idle timeout
    private let idleTimer = IdleStopTimer()

    private let playbackRecovery = PlaybackRecoveryGuard()
    private let deviceBuffer: DeviceBufferOverride

    // MARK: - Format
    private(set) var sampleRate: Float64 = 44100.0
    /// Frames rendered per block, the size the device runs at
    private(set) var framesPerBuffer: UInt32
    private var storedBufferSize: UInt32
    /// Buffer size the latency setting asks for
    var currentBufferSize: UInt32 {
        get {
            lifecycleLock.lock()
            defer { lifecycleLock.unlock() }
            return storedBufferSize
        }
        set {
            lifecycleLock.lock()
            defer { lifecycleLock.unlock() }
            storedBufferSize = newValue
        }
    }
    private var audioFormat = AudioStreamBasicDescription()

    init(lifecycleLock: NSRecursiveLock, mixer: VoiceMixer, bufferSize: UInt32) {
        self.lifecycleLock = lifecycleLock
        self.mixer = mixer
        storedBufferSize = bufferSize
        framesPerBuffer = bufferSize
        deviceBuffer = DeviceBufferOverride(lock: lifecycleLock)
        idleTimer.onTimeout = { [weak self] in
            self?.stopOutputIfIdle()
        }
    }

    /// Releases the unit and the device's buffer size, as the owner goes away
    func shutdown() {
        idleTimer.cancel()
        if let unit = outputUnit {
            HALOutputUnit.dispose(unit)
        }
        deviceBuffer.restore()
    }

    var isReady: Bool {
        unitSnapshot().isReady
    }

    /// The unit and its flags, read together
    private struct UnitSnapshot {
        let unit: AudioUnit?
        let maxFrames: UInt32
        let isRunning: Bool
        let isReady: Bool
        let generation: UInt64
        let retries: Int
    }

    private func unitSnapshot() -> UnitSnapshot {
        queueStateLock.lock()
        defer { queueStateLock.unlock() }
        return UnitSnapshot(unit: outputUnit, maxFrames: outputUnitMaxFrames, isRunning: isOutputRunning,
                            isReady: ready, generation: outputGeneration, retries: initRetryCount)
    }

    /// Whether no reinitialization happened since `generation`
    private func isCurrent(_ generation: UInt64) -> Bool {
        queueStateLock.lock()
        defer { queueStateLock.unlock() }
        return outputGeneration == generation
    }

    // MARK: - Setup

    /// Reads the device's rate and sets its buffer size, before the first unit is created
    func prepare() {
        detectHardwareSampleRate()
        setupAudioFormat()
        configureLowLatencyAudio()
    }

    /// Format for rendering PCM offline, without hardware
    func prepareOffline() {
        setupAudioFormat()
    }

    /// Follows the preferred device's rate, keeping the current one when it cannot be read
    private func detectHardwareSampleRate() {
        if let rate = OutputDevice.hardwareSampleRate() {
            sampleRate = rate
        }
    }

    private func setupAudioFormat() {
        audioFormat = HALOutputUnit.streamFormat(sampleRate: sampleRate)
    }

    private func configureLowLatencyAudio() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        // Render blocks and the spatial renderer follow the size the device actually runs at
        // (issue #186), the IO cycle asks for about that many frames
        if let frames = deviceBuffer.configurePreferredDevice(requested: currentBufferSize, sampleRate: sampleRate) {
            framesPerBuffer = frames
        }
    }

    /// Asks the device for the user's buffer size, clamped to what the device and its transport
    /// can sustain. Returns the size the device runs at afterwards.
    @discardableResult
    private func applyDeviceBufferSize(_ deviceID: AudioDeviceID) -> UInt32 {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        return deviceBuffer.apply(requested: currentBufferSize, to: deviceID, sampleRate: sampleRate)
    }

    // MARK: - Reinitialization

    func reinitialize(with newBufferSize: UInt32, isRetry: Bool = false, preservingLatestSound: Bool = false) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        playbackRecovery.invalidate()
        delegate?.audioOutputWillReinitialize()
        detectHardwareSampleRate()

        // Cancel idle timer
        idleTimer.cancel()

        // Stop and dispose the current output unit
        queueStateLock.lock()
        outputGeneration += 1
        let unit = outputUnit
        queueStateLock.unlock()

        let latestSound = mixer.stopPlayback(preservingLatestSound: preservingLatestSound) {
            if let unit {
                HALOutputUnit.dispose(unit)
            }
        }

        // Update output state
        queueStateLock.lock()
        currentBufferSize = newBufferSize
        framesPerBuffer = newBufferSize
        outputUnit = nil
        outputUnitMaxFrames = 0
        isOutputRunning = false
        ready = false
        if !isRetry {
            initRetryCount = 0
        }
        queueStateLock.unlock()

        // Rebuild the output
        setupAudioFormat()
        configureLowLatencyAudio()
        delegate?.audioOutputDidReset(restarting: latestSound)
        start()

        Logger.audio.info("Audio output reinitialized with buffer size: \(newBufferSize) frames")
    }

    /// Stops playback and gives the output device its own buffer size back, for app termination
    func release() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        queueStateLock.lock()
        outputGeneration += 1
        let unit = outputUnit
        outputUnit = nil
        outputUnitMaxFrames = 0
        isOutputRunning = false
        ready = false
        queueStateLock.unlock()

        if let unit {
            HALOutputUnit.dispose(unit)
        }
        deviceBuffer.restore()
    }

    /// Spatial renderer parameters for the current output, with the generation they belong to
    func renderParameters() -> (generation: UInt64, sampleRate: Float64, maxFrames: Int) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        queueStateLock.lock()
        let generation = outputGeneration
        queueStateLock.unlock()
        return (generation, sampleRate, Int(framesPerBuffer))
    }

    /// Runs `body` only if no reinitialization happened since `generation`, and none can start
    /// before it returns
    func ifCurrent(generation: UInt64, _ body: () -> Void) {
        queueStateLock.lock()
        defer { queueStateLock.unlock() }
        guard outputGeneration == generation else { return }
        body()
    }

    // MARK: - Idle Timeout Management

    /// Starts the idle countdown over, with the current timeout setting
    func resetIdleTimer() {
        idleTimer.reset()
    }

    private func stopOutputIfIdle() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        mixer.collectVoiceEvents()
        let isEmpty = mixer.outstandingRecords == 0

        let state = unitSnapshot()
        let generation = state.generation
        guard isEmpty && state.isRunning, let unit = state.unit else { return }

        // Validate generation before calling core audio api
        guard isCurrent(generation) else {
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
            deviceBuffer.restore()
        } else {
            Logger.audio.error("Failed to stop audio output: \(status)")
        }
    }

    /// Gets a ready output rendering for a new sound: restarts it after an idle stop, or pushes
    /// the idle stop back. False when the output stopped being ready.
    func wakeForPlayback() -> Bool {
        let state = unitSnapshot()
        let isRunning = state.isRunning
        let stillReady = state.isReady // could have changed during device reinit
        if stillReady && !isRunning {
            restartOutput()
        } else if stillReady && isRunning {
            resetIdleTimer()
        } else {
            return false
        }
        return true
    }

    private func restartOutput() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        let state = unitSnapshot()
        let maxFrames = state.maxFrames
        let generation = state.generation
        guard !state.isRunning, let unit = state.unit else { return }

        // Validate generation before calling core audio api
        guard isCurrent(generation) else {
            Logger.audio.debug("Output was reinitialized, aborting restart")
            return
        }

        // Take the device's buffer size again, it was given back at idle stop. The unit renders
        // whatever cycle the device asks for in blocks of framesPerBuffer, so a different size
        // needs no rebuild unless the cycle outgrows what the unit was initialized for.
        if let deviceID = OutputDevice.preferredOutputDeviceID() {
            let effective = applyDeviceBufferSize(deviceID)
            if effective > maxFrames {
                Logger.audio.info("Device buffer is now \(effective) frames, above the unit's \(maxFrames), reinitializing")
                // This runs on the playback queue; the rebuild touches main-queue state (output
                // kind and volume monitors, the spatial renderer), so it happens on main like the
                // failure path below. The sound about to be enqueued is kept across the rebuild.
                scheduleRecoveryReinitialization(ifStillAt: generation, preservingLatestSound: true)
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
            scheduleRecoveryReinitialization(ifStillAt: generation, preservingLatestSound: false)
        }
    }

    /// Rebuilds the output on the main queue, unless it was rebuilt or restarted since `generation`
    private func scheduleRecoveryReinitialization(ifStillAt generation: UInt64, preservingLatestSound: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lifecycleLock.lock()
            defer { self.lifecycleLock.unlock() }
            self.queueStateLock.lock()
            let needsRecovery = self.outputGeneration == generation && !self.isOutputRunning
            self.queueStateLock.unlock()
            guard needsRecovery else { return }
            self.reinitialize(with: self.currentBufferSize, preservingLatestSound: preservingLatestSound)
        }
    }

    // MARK: - Output Unit Creation

    /// Creates, binds and starts a unit on the preferred device. Renders on the device's IO
    /// thread, independently of the UI run loop.
    func start() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        // A HAL unit plays through the device it is bound to and nothing else, so an
        // unavailable preferred device aborts here instead of falling back to the default.
        guard let deviceID = OutputDevice.preferredOutputDeviceID() else {
            Logger.audio.error("Preferred audio device unavailable, scheduling retry")
            disposeOutputUnitAndScheduleRetry(nil)
            return
        }

        guard let unit = HALOutputUnit.instantiate() else {
            Logger.audio.error("Output unit creation failed, scheduling retry")
            disposeOutputUnitAndScheduleRetry(nil)
            return
        }

        // The device can be asked for more than its configured buffer (another client, a
        // converter in the unit), so the unit is sized for the largest cycle the device allows
        let maxFrames = DeviceBufferSizing.maximumFramesPerSlice(
            deviceFrames: framesPerBuffer, range: OutputDevice.bufferFrameSizeRange(deviceID))
        let callback = AURenderCallbackStruct(inputProc: Self.renderCallback,
                                              inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        let setupStatus = HALOutputUnit.configure(unit, deviceID: deviceID, format: audioFormat,
                                                  maxFrames: maxFrames, callback: callback)
        guard setupStatus == noErr else {
            // Never start a unit left on the default device when binding the preferred one fails
            Logger.audio.error("Output unit setup failed with status: \(setupStatus), cleaning up and scheduling retry")
            disposeOutputUnitAndScheduleRetry(unit)
            return
        }
        delegate?.audioOutputDidBindDevice()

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
        ready = true
        initRetryCount = 0
        queueStateLock.unlock()

        idleTimer.schedule()

        Logger.audio.info("Audio system initialized successfully")
    }

    /// Caller holds the lifecycle lock. Ignore this retry if another initialization supersedes it.
    private func disposeOutputUnitAndScheduleRetry(_ unit: AudioUnit?) {
        if let unit {
            HALOutputUnit.dispose(unit)
        }
        queueStateLock.lock()
        outputUnit = nil
        outputUnitMaxFrames = 0
        ready = false
        isOutputRunning = false
        let generation = outputGeneration
        let currentRetry = initRetryCount
        initRetryCount += 1
        queueStateLock.unlock()

        let delay = min(15.0, pow(2.0, Double(currentRetry)))
        Logger.audio.info("Scheduling audio initialization retry #\(currentRetry + 1) after \(delay)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lifecycleLock.lock()
            defer { self.lifecycleLock.unlock() }
            self.queueStateLock.lock()
            let needsRetry = self.outputGeneration == generation && !self.ready && self.outputUnit == nil
            self.queueStateLock.unlock()
            guard needsRetry else { return }
            self.reinitialize(with: self.currentBufferSize, isRetry: true)
        }
    }

    // MARK: - Audio Callback

    private static let renderCallback: AURenderCallback = { userData, _, _, _, frameCount, ioData in
        // The unit never outlives the output, so the callback borrows it without retaining
        Unmanaged<AudioOutput>.fromOpaque(userData)._withUnsafeGuaranteedRef {
            $0.fillOutput(ioData, frameCount: Int(frameCount))
        }
        return noErr
    }

    /// Fills one IO cycle on the device's realtime thread, see VoiceMixer.fillOutput
    func fillOutput(_ ioData: UnsafeMutablePointer<AudioBufferList>?, frameCount: Int) {
        playbackRecovery.recordCallback()
        mixer.fillOutput(ioData, frameCount: frameCount, blockFrames: Int(framesPerBuffer))
    }

    // MARK: - Stall Recovery

    /// Watches for callbacks after new playback demand, replacing the unit if none arrive
    func schedulePlaybackProgressCheck() {
        let state = unitSnapshot()
        let generation = state.generation
        let expectedRunning = state.isReady && state.isRunning
        lifecycleLock.lock()
        mixer.collectVoiceEvents()
        let hasPendingSounds = mixer.outstandingRecords > 0
        lifecycleLock.unlock()
        guard expectedRunning && hasPendingSounds,
              let probe = playbackRecovery.beginProbe(generation: generation, now: ProcessInfo.processInfo.systemUptime)
        else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + probe.delay) { [weak self] in
            self?.recoverIfPlaybackStalled(probe)
        }
    }

    private func recoverIfPlaybackStalled(_ probe: PlaybackRecoveryGuard.Probe) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        let state = unitSnapshot()
        let generation = state.generation
        let expectedRunning = state.isReady && state.isRunning && state.unit != nil
        let unit = state.unit
        mixer.collectVoiceEvents()
        let pendingCount = mixer.outstandingRecords

        // A disconnected selected device must not cause fallback to a different output.
        let deviceAvailable = expectedRunning && pendingCount > 0 && OutputDevice.preferredOutputDeviceID() != nil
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
        let actual = HALOutputUnit.isRunning(unit)
        Logger.audio.warning("Audio recovery: no callbacks after playback demand; generation=\(generation) pending=\(pendingCount) actualRunning=\(actual.value) propertyStatus=\(actual.status)")
        reinitialize(with: currentBufferSize, preservingLatestSound: true)
        delegate?.audioOutputDidRecover()
        schedulePlaybackProgressCheck()
    }

    // MARK: - Diagnostics

    /// Reads the unit's state without changing it. Off the render thread only.
    func state() -> State {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        let unitState = unitSnapshot()
        var unitRunning: Bool?
        if let unit = unitState.unit {
            let reported = HALOutputUnit.isRunning(unit)
            if reported.status == noErr {
                unitRunning = reported.value != 0
            }
        }

        let recovery = playbackRecovery.snapshot()
        return State(
            outputSampleRate: sampleRate,
            requestedBufferFrames: storedBufferSize,
            isReady: unitState.isReady,
            isOutputRunning: unitState.isRunning,
            unitReportsRunning: unitRunning,
            outputGeneration: unitState.generation,
            initRetryCount: unitState.retries,
            recovery: recovery,
            lastCallbackAge: recovery.lastCallbackHostTime.map { Self.secondsSince(hostTime: $0) }
        )
    }
}
