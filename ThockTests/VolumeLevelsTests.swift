import Testing
import Foundation
@testable import Thock

struct VolumeLevelsTests {
    @Test func spatialSourceGainsExcludeMasterAppliedAtMixerOutput() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0.8, mouse: 0.2)
        #expect(levels.sourceGain(for: .keyboard) == 0.8)
        #expect(levels.sourceGain(for: .mouse) == 0.2)
        let mutedMaster = VolumeLevels(master: 0, keyboard: 0.8, mouse: 0.2)
        #expect(mutedMaster.sourceGain(for: .keyboard) == 0.8)
        #expect(mutedMaster.sourceGain(for: .mouse) == 0.2)
    }

    @Test func sourceLevelsPreserveExistingMasterByDefault() {
        let levels = VolumeLevels(master: 0.37)
        #expect(levels.gain(for: .keyboard) == 0.37)
        #expect(levels.gain(for: .mouse) == 0.37)
    }

    @Test func masterScalesEachSourceIndependently() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0.8, mouse: 0.2)
        #expect(levels.gain(for: .keyboard) == 0.4)
        #expect(levels.gain(for: .mouse) == 0.1)
    }

    @Test func masterMuteSilencesBothSources() {
        let levels = VolumeLevels(master: 0, keyboard: 0.8, mouse: 0.2)
        #expect(levels.gain(for: .keyboard) == 0)
        #expect(levels.gain(for: .mouse) == 0)
    }

    @Test func keyboardMuteLeavesMouseAudible() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0, mouse: 0.6)
        #expect(levels.gain(for: .keyboard) == 0)
        #expect(levels.gain(for: .mouse) == 0.3)
    }

    @Test func mouseMuteLeavesKeyboardAudible() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0.6, mouse: 0)
        #expect(levels.gain(for: .keyboard) == 0.3)
        #expect(levels.gain(for: .mouse) == 0)
    }

    @Test(arguments: [
        (-0.1, 0), (0, 0), (0.42, 0.42), (1, 1), (1.1, 1),
        (.nan, 0), (.infinity, 0), (-.infinity, 0)
    ] as [(Float, Float)])
    func channelVolumesStayFiniteAndWithinRange(input: Float, expected: Float) {
        #expect(VolumeLevels.clamped(input) == expected)
    }
}

struct SystemVolumeCompensationTests {
    private func isClose(_ a: Float, _ b: Float, tolerance: Float = 0.0001) -> Bool {
        abs(a - b) <= tolerance
    }

    @Test func fullSystemVolumeLeavesLevelsUntouched() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0.8, mouse: 0.3)
        let compensated = levels.compensating(outputAttenuation: 0)
        #expect(compensated.master == 0.5)
        #expect(compensated.keyboard == 0.8)
        #expect(compensated.mouse == 0.3)
    }

    @Test func noVolumeControlMeansNoCompensation() {
        #expect(SystemVolumeCompensation.gain(outputAttenuation: nil) == 1)
        #expect(VolumeLevels(master: 0.4).compensating(outputAttenuation: nil).master == 0.4)
    }

    @Test func attenuationIsUndoneDecibelForDecibel() {
        #expect(isClose(SystemVolumeCompensation.gain(outputAttenuation: -6), pow(10, 6 / 20)))
        #expect(isClose(SystemVolumeCompensation.gain(outputAttenuation: -20 * log10(2)), 2))
        let compensated = VolumeLevels(master: 0.25).compensating(outputAttenuation: -20 * log10(2))
        #expect(isClose(compensated.master, 0.5))
    }

    @Test func gainGrowsAsTheSystemVolumeFalls() {
        let attenuations: [Float] = [0, -1, -3, -6, -9, -12]
        let gains = attenuations.map { SystemVolumeCompensation.gain(outputAttenuation: $0) }
        #expect(zip(gains, gains.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test(arguments: [-12, -20, -60, -.infinity] as [Float])
    func boostIsCappedNearSilence(attenuation: Float) {
        let gain = SystemVolumeCompensation.gain(outputAttenuation: attenuation)
        #expect(isClose(gain, pow(10, SystemVolumeCompensation.maxBoostDecibels / 20)))
        #expect(gain.isFinite)
    }

    @Test func compensatedMasterStaysWithinTheCap() {
        let loud = VolumeLevels(master: 1).compensating(outputAttenuation: -.infinity)
        #expect(loud.master == SystemVolumeCompensation.maxMaster)
        let quiet = VolumeLevels(master: 0.1).compensating(outputAttenuation: -40)
        #expect(isClose(quiet.master, 0.1 * pow(10, SystemVolumeCompensation.maxBoostDecibels / 20)))
    }

    @Test func mutedOrInvalidMasterIsNeverRaised() {
        #expect(VolumeLevels(master: 0).compensating(outputAttenuation: -.infinity).master == 0)
        #expect(VolumeLevels(master: .nan).compensating(outputAttenuation: -6).master == 0)
        #expect(VolumeLevels(master: -0.2).compensating(outputAttenuation: -6).master == 0)
    }

    @Test func positiveOrUnknownAttenuationNeverLowersTheLevel() {
        #expect(SystemVolumeCompensation.gain(outputAttenuation: 6) == 1)
        #expect(SystemVolumeCompensation.gain(outputAttenuation: .nan) == 1)
        #expect(SystemVolumeCompensation.gain(outputAttenuation: .infinity) == 1)
    }

    @Test func sourceLevelsAndMutesSurviveCompensation() {
        let levels = VolumeLevels(master: 0.5, keyboard: 0.8, mouse: 0).compensating(outputAttenuation: -6)
        #expect(levels.keyboard == 0.8)
        #expect(levels.gain(for: .mouse) == 0)
        #expect(levels.sourceGain(for: .keyboard) == 0.8)
    }

    @Test(arguments: [
        (Float(1), Float(0)), (0.5, -6.0206), (0.25, -12.0412), (2, 0), (.nan, 0)
    ] as [(Float, Float)])
    func scalarsReadAsAmplitudes(scalar: Float, expected: Float) {
        #expect(isClose(SystemVolumeCompensation.decibels(forScalar: scalar), expected, tolerance: 0.001))
    }

    @Test func silentScalarMapsToTheCap() {
        #expect(SystemVolumeCompensation.decibels(forScalar: 0) == -.infinity)
        #expect(SystemVolumeCompensation.decibels(forScalar: -1) == -.infinity)
        let gain = SystemVolumeCompensation.gain(outputAttenuation: SystemVolumeCompensation.decibels(forScalar: 0))
        #expect(isClose(gain, pow(10, SystemVolumeCompensation.maxBoostDecibels / 20)))
    }

    @Test func onlyAMasterAboveUnityRequiresLimiting() {
        #expect(!VolumeLevels(master: 1).requiresLimiting)
        #expect(!VolumeLevels(master: 0.5).compensating(outputAttenuation: -3).requiresLimiting)
        #expect(VolumeLevels(master: 1).compensating(outputAttenuation: -6).requiresLimiting)
    }
}
