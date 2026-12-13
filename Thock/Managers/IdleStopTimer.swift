import Foundation

/// One-shot countdown to stopping an idle output, after the idle timeout setting. Thread safe.
final class IdleStopTimer {
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    /// Set once by the owner before the first schedule
    var onTimeout: (() -> Void)?
    
    /// Starts the countdown from the current setting. No countdown when it is 0 (never).
    func schedule() {
        lock.lock()
        defer { lock.unlock() }
        scheduleLocked()
    }
    
    /// Starts the countdown over
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
        scheduleLocked()
    }
    
    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
    }
    
    private func scheduleLocked() {
        let timeoutSeconds = SettingsEngine.shared.getIdleTimeoutSeconds()
        
        // 0 means nevaa
        guard timeoutSeconds > 0 else {
            timer = nil
            return
        }
        
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeoutSeconds, repeating: .never)
        timer.setEventHandler { [onTimeout] in
            onTimeout?()
        }
        timer.resume()
        self.timer = timer
    }
}
