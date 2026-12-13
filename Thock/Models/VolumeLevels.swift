import Foundation

/// A snapshot of the master volume and the relative level of each sound source.
struct VolumeLevels {
    enum Source {
        case keyboard
        case mouse
    }

    let master: Float
    var keyboard: Float = 1
    var mouse: Float = 1

    func gain(for source: Source) -> Float {
        master * sourceGain(for: source)
    }

    /// Relative gain applied before spatial mixing; master scales the shared output.
    func sourceGain(for source: Source) -> Float {
        switch source {
        case .keyboard: return keyboard
        case .mouse: return mouse
        }
    }

    /// These levels with the master raised to make up for the output device's own volume
    /// control turning the device down, so Thock keeps one loudness as the system volume moves.
    /// Keyboard and mouse levels are kept, so the dry and spatial paths stay balanced.
    func compensating(outputAttenuation decibels: Float?) -> Self {
        let master = SystemVolumeCompensation.compensatedMaster(master, outputAttenuation: decibels)
        return Self(master: master, keyboard: keyboard, mouse: mouse)
    }

    /// Whether the master is above unity, which only constant volume does. Samples can then pass
    /// full scale, so the mix is always soft-limited instead of hard-clipping at the device.
    var requiresLimiting: Bool {
        master > 1
    }

    static func clamped(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return max(0, min(1, value))
    }
}

/// Constant perceived volume (#74, #138): Thock's volume is how loud it plays with the system
/// volume at full, and as the output device turns down, the master is raised by as much as the
/// device took away. The raise is capped, so a system volume near zero cannot turn a key press
/// into a blast, and a device without a volume control is left alone.
enum SystemVolumeCompensation {
    /// The most the master is raised, +12 dB (4x). Past this the system volume wins.
    static let maxBoostDecibels: Float = 12
    /// The highest compensated master, twice Thock's own maximum. A master above 1 always runs
    /// the soft limiter, whatever the soft-clipping setting (`VolumeLevels.requiresLimiting`).
    static let maxMaster: Float = 2

    /// Linear gain undoing `decibels` of attenuation (at or below 0) up to the cap. Nil, a
    /// positive value or NaN means nothing to undo.
    static func gain(outputAttenuation decibels: Float?) -> Float {
        guard let decibels, !decibels.isNaN else { return 1 }
        let boost = min(max(-decibels, 0), maxBoostDecibels)
        return pow(10, boost / 20)
    }

    /// `master` raised by the gain, within `maxMaster`. A muted master stays muted.
    static func compensatedMaster(_ master: Float, outputAttenuation decibels: Float?) -> Float {
        guard master.isFinite, master > 0 else { return 0 }
        return min(master * gain(outputAttenuation: decibels), max(master, maxMaster))
    }

    /// Attenuation of a volume scalar taken as a linear amplitude, for devices that cannot
    /// translate their scalar into decibels. 0 is silence, -infinity, which the cap absorbs.
    static func decibels(forScalar scalar: Float) -> Float {
        guard scalar.isFinite else { return 0 }
        guard scalar > 0 else { return -.infinity }
        return 20 * log10(min(scalar, 1))
    }
}
