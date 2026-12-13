import Foundation

/// What the output layer asks of the rest of the audio system around replacing its unit
protocol AudioOutputDelegate: AnyObject {
    /// A reinitialization begins, the device being left is no longer followed
    func audioOutputWillReinitialize()
    /// No unit renders and the new format is set, the unit is created next. Rebuild what depends
    /// on the format, and start `latestSound` again when recovery kept it.
    func audioOutputDidReset(restarting latestSound: VoiceMixer.VoiceRecord?)
    /// A new unit is bound to its device and about to start
    func audioOutputDidBindDevice()
    /// A stalled output was replaced
    func audioOutputDidRecover()
}

extension AudioOutput {
    /// The unit's state for the diagnostics report
    struct State {
        var outputSampleRate: Float64
        var requestedBufferFrames: UInt32
        var isReady: Bool
        var isOutputRunning: Bool
        /// kAudioOutputUnitProperty_IsRunning as Core Audio reports it, nil without a unit
        var unitReportsRunning: Bool?
        var outputGeneration: UInt64
        var initRetryCount: Int
        var recovery: PlaybackRecoveryGuard.Snapshot
        /// Seconds since the newest render callback, nil before the first
        var lastCallbackAge: TimeInterval?
    }
    
    /// Seconds from a mach host time to now
    static func secondsSince(hostTime: UInt64) -> TimeInterval {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let now = mach_absolute_time()
        guard now > hostTime, timebase.denom != 0 else { return 0 }
        let nanoseconds = Double(now - hostTime) * Double(timebase.numer) / Double(timebase.denom)
        return nanoseconds / 1_000_000_000
    }
}
