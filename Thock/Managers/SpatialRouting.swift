import Foundation

/// Whether new voices go through the HRTF renderer or the speaker pan, and the strong reference
/// that keeps the renderer the render thread uses alive. Thread safe.
final class SpatialRouting {
    struct Snapshot {
        let enabled: Bool
        let outputKind: OutputKind
        let hasRenderer: Bool
    }

    private let lock = NSLock()
    /// Only replaced while the output is stopped, or installed where there was none
    private var renderer: SpatialRenderer?
    private var outputKind: OutputKind = .speakers
    private var enabled: Bool

    init(enabled: Bool) {
        self.enabled = enabled
    }

    var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(enabled: enabled, outputKind: outputKind, hasRenderer: renderer != nil)
    }

    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }

    /// Records the toggle. Returns true when spatial audio is now on without a renderer.
    func setEnabled(_ enabled: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        self.enabled = enabled
        return enabled && renderer == nil
    }

    func setOutputKind(_ kind: OutputKind) {
        lock.lock()
        outputKind = kind
        lock.unlock()
    }

    /// Holds a new renderer, or none. Only while no output unit renders.
    func replaceRenderer(_ renderer: SpatialRenderer?) {
        lock.lock()
        self.renderer = renderer
        lock.unlock()
    }

    /// Holds `renderer` if spatial audio is on and none is held yet. Returns whether it did.
    func installIfMissing(_ renderer: SpatialRenderer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let install = enabled && self.renderer == nil
        if install {
            // Holds it until the next rebuild, which runs with the output stopped
            self.renderer = renderer
        }
        return install
    }
}
