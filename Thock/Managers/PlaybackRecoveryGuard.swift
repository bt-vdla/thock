import Foundation
import os

/// Pending playback keeps one delayed check armed. Silence alone never arms recovery.
/// Callbacks only increment a counter, never waiting for it; they never touch queue lifecycle state.
final class PlaybackRecoveryGuard {
    struct Probe: Equatable {
        let id: UInt64
        let generation: UInt64
        let callbackCount: UInt64
        let startedAt: TimeInterval
        let delay: TimeInterval
    }

    let observationInterval: TimeInterval
    private let cooldown: TimeInterval
    // recordCallback runs on the device's realtime IO thread, which only ever tries this lock
    private let lock = OSAllocatedUnfairLock()
    private var callbacks: UInt64 = 0
    /// Callbacks counted while the lock was busy, touched by the callback thread only
    private var uncountedCallbacks: UInt64 = 0
    private var nextID: UInt64 = 0
    private var pending: Probe?
    private var lastRecovery: TimeInterval?
    private var recoveries: UInt64 = 0
    /// mach_absolute_time of the newest callback counted under the lock, 0 before the first
    private var lastCallbackHostTime: UInt64 = 0

    /// What the diagnostics report shows about the render callback and recoveries
    struct Snapshot: Equatable {
        let callbackCount: UInt64
        /// mach_absolute_time of the newest counted callback, nil before the first
        let lastCallbackHostTime: UInt64?
        let recoveryCount: UInt64
    }

    init(observationInterval: TimeInterval = 1.0, cooldown: TimeInterval = 10.0) {
        self.observationInterval = observationInterval
        self.cooldown = cooldown
    }

    /// Never waits: when a probe holds the lock the callback is added on a later one
    func recordCallback() {
        uncountedCallbacks &+= 1
        guard lock.lockIfAvailable() else { return }
        callbacks &+= uncountedCallbacks
        lastCallbackHostTime = mach_absolute_time()
        lock.unlock()
        uncountedCallbacks = 0
    }

    func beginProbe(generation: UInt64, now: TimeInterval) -> Probe? {
        lock.lock()
        defer { lock.unlock() }
        guard pending == nil else { return nil }
        nextID &+= 1
        let cooldownRemaining = lastRecovery.map { $0 + cooldown - now } ?? 0
        let probe = Probe(id: nextID, generation: generation, callbackCount: callbacks,
                          startedAt: now, delay: max(observationInterval, cooldownRemaining))
        pending = probe
        return probe
    }

    /// Called after the observation delay, with queue lifetime protected by the caller.
    func authorizeRecovery(_ probe: Probe, generation: UInt64, expectedRunning: Bool,
                           hasPendingSounds: Bool, deviceAvailable: Bool, now: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard pending == probe else { return false }
        pending = nil
        guard probe.generation == generation, expectedRunning, hasPendingSounds,
              deviceAvailable, callbacks == probe.callbackCount,
              now - probe.startedAt >= observationInterval, outsideCooldown(now) else { return false }
        lastRecovery = now
        recoveries &+= 1
        return true
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(callbackCount: callbacks,
                        lastCallbackHostTime: lastCallbackHostTime == 0 ? nil : lastCallbackHostTime,
                        recoveryCount: recoveries)
    }

    func invalidate() {
        lock.lock()
        pending = nil
        lock.unlock()
    }

    private func outsideCooldown(_ now: TimeInterval) -> Bool {
        guard let lastRecovery else { return true }
        return now - lastRecovery >= cooldown
    }
}
