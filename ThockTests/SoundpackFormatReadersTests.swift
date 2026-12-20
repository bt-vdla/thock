// Tests for the soundpack importer's pure parts: format detection, Mechvibes timings,
// key-name tables and the per-format readers. See Thock/Services/Soundpack/.

import Foundation
import Testing
@testable import Thock

struct SoundpackFormatReadersTests {
    private typealias Readers = SoundpackFormatReaders

    // MARK: - Detection

    @Test func detectsEveryFixture() throws {
        #expect(Readers.detect(config: try ImportFixtures.json("mechvibes-v2-single.json"), packJSON: nil) == .mechvibes)
        #expect(Readers.detect(config: try ImportFixtures.json("mechvibes-v2-multi.json"), packJSON: nil) == .mechvibes)
        #expect(Readers.detect(config: try ImportFixtures.json("wayclick.json"), packJSON: nil) == .wayclick)
        #expect(Readers.detect(config: try ImportFixtures.json("wayclick-ogg.json"), packJSON: nil) == .wayclick)
        #expect(Readers.detect(config: nil, packJSON: try ImportFixtures.json("leantype-pack.json")) == .leantype)
    }

    @Test func detectsThockAndMechvibesV1() throws {
        let thock = try ImportFixtures.parse(#"{"metadata": {"name": "x"}, "sounds": {"default": {"down": []}}}"#)
        #expect(Readers.detect(config: thock, packJSON: nil) == .thock)
        let v1 = try ImportFixtures.parse(#"{"key_define_type": "multi", "defines": {}}"#)
        #expect(Readers.detect(config: v1, packJSON: nil) == .mechvibes)
        #expect(Readers.detect(config: ["name": "nothing"], packJSON: nil) == nil)
        #expect(Readers.detect(config: nil, packJSON: ["name": "no schema"]) == nil)
    }

    // MARK: - Timings

    @Test func v2TimingIsStartAndEnd() throws {
        let range = try #require(Readers.timingRange([225, 400], isV1: false))
        #expect(range.start == 225 && range.end == 400)
    }

    @Test func secondValueNotPastTheFirstIsADuration() throws {
        let range = try #require(Readers.timingRange([400, 175], isV1: false))
        #expect(range.start == 400 && range.end == 575)
    }

    @Test func v1TimingIsStartAndDuration() throws {
        let range = try #require(Readers.timingRange([100, 300], isV1: true))
        #expect(range.start == 100 && range.end == 400)
    }

    @Test func invalidTimingsAreRejected() {
        #expect(Readers.timingRange([-1, 5], isV1: false) == nil)
        #expect(Readers.timingRange([5, 0], isV1: false) == nil)
        #expect(Readers.timingRange([5], isV1: false) == nil)
    }

    @Test func nestedTimingsKeepTheReleaseSecond() {
        let ranges = Readers.timingRanges([[0, 100], [100, 180]] as [Any], isV1: false)
        #expect(ranges.count == 2)
        #expect(ranges[1].start == 100 && ranges[1].end == 180)
        let flat = Readers.timingRanges([50, 20] as [Any], isV1: true)
        #expect(flat.count == 1 && flat[0].end == 70)
    }

    // MARK: - Mechvibes

    @Test func readsMechvibesV2Single() throws {
        let plan = Readers.readMechvibes(try ImportFixtures.json("mechvibes-v2-single.json"), folderName: "r2")
        #expect(plan.name == "Wooting 60HE V2")
        #expect(plan.author == "AACON")
        #expect(plan.icon == "icon.jpg")
        #expect(plan.sounds["q"]?.down == [ImportSoundRef(file: "audio.ogg", startMs: 225, endMs: 400)])
        #expect(plan.sounds["arrUp"] != nil)
        #expect(plan.sounds["commandLeft"] != nil)
        #expect(plan.sounds["f13"] != nil)
        #expect(plan.sounds["default"]?.down.isEmpty == false)
        #expect(plan.unmappedKeys.contains("ContextMenu"))
        #expect(plan.unmappedKeys.contains("key"))
    }

    @Test func readsMechvibesV2Multi() throws {
        let plan = Readers.readMechvibes(try ImportFixtures.json("mechvibes-v2-multi.json"), folderName: "r1")
        #expect(plan.author == "samuel quiceno")
        #expect(plan.sounds["space"]?.down == [ImportSoundRef(file: "spacebar.ogg")])
        #expect(plan.sounds["1"]?.down == [ImportSoundRef(file: "1.ogg")])
        #expect(plan.sounds["shiftRight"] != nil)
        #expect(plan.sounds["optionRight"] != nil)
    }

    @Test func readsMechvibesV1WithNumericKeycodes() throws {
        let json = try ImportFixtures.parse("""
        {"name": "Old", "key_define_type": "single", "sound": "s.ogg",
         "defines": {"30": [100, 50], "57": [200, 80], "3612": [300, 40], "28": null, "9999": [1, 2]}}
        """)
        let plan = Readers.readMechvibes(json, folderName: "old")
        #expect(plan.sounds["a"]?.down == [ImportSoundRef(file: "s.ogg", startMs: 100, endMs: 150)])
        #expect(plan.sounds["space"]?.down == [ImportSoundRef(file: "s.ogg", startMs: 200, endMs: 280)])
        // Return has no sound of its own, so numpad Enter stands in
        #expect(plan.sounds["enter"]?.down == [ImportSoundRef(file: "s.ogg", startMs: 300, endMs: 340)])
        #expect(plan.unmappedKeys == ["9999"])
    }

    @Test func mainKeyWinsOverSecondaryKey() throws {
        let json = try ImportFixtures.parse("""
        {"key_define_type": "single", "sound": "s.ogg", "defines": {"3612": [300, 40], "28": [400, 40]}}
        """)
        let plan = Readers.readMechvibes(json, folderName: "old")
        #expect(plan.sounds["enter"]?.down == [ImportSoundRef(file: "s.ogg", startMs: 400, endMs: 440)])
    }

    @Test func secondTimingRangeBecomesTheRelease() throws {
        let json = try ImportFixtures.parse("""
        {"definition_method": "single", "audio_file": "a.wav",
         "definitions": {"KeyA": {"timing": [[0, 100], [100, 200]]}}}
        """)
        let plan = Readers.readMechvibes(json, folderName: "x")
        #expect(plan.sounds["a"]?.up == [ImportSoundRef(file: "a.wav", startMs: 100, endMs: 200)])
        #expect(plan.sounds["default"]?.up == [ImportSoundRef(file: "a.wav", startMs: 100, endMs: 200)])
    }

    @Test func defaultUsesTheSamplesLettersShareMost() throws {
        let json = try ImportFixtures.parse("""
        {"definition_method": "single", "audio_file": "a.wav", "definitions": {
          "KeyA": {"timing": [[0, 10]]}, "KeyB": {"timing": [[0, 10]]}, "KeyC": {"timing": [[20, 30]]},
          "Space": {"timing": [[50, 60]]}, "Enter": {"timing": [[50, 60]]}, "Tab": {"timing": [[50, 60]]}}}
        """)
        let plan = Readers.readMechvibes(json, folderName: "x")
        #expect(plan.sounds["default"]?.down == [
            ImportSoundRef(file: "a.wav", startMs: 0, endMs: 10),
            ImportSoundRef(file: "a.wav", startMs: 20, endMs: 30),
        ])
    }

    // MARK: - WayClick

    @Test func readsWayClick() throws {
        let plan = Readers.readWayClick(try ImportFixtures.json("wayclick.json"), folderName: "cherry_mx_black_abs")
        #expect(plan.name == "Cherry MX Black ABS")
        #expect(plan.sounds["default"]?.down == [ImportSoundRef(file: "a.wav")])
        #expect(plan.sounds["esc"]?.down == [ImportSoundRef(file: "q.wav")])
        #expect(plan.sounds["q"]?.down == [ImportSoundRef(file: "q.wav")])
        #expect(plan.sounds["backspace"]?.down == [ImportSoundRef(file: "backspace.wav")])
        #expect(plan.sounds["space"]?.down == [ImportSoundRef(file: "space.wav")])
        #expect(plan.sounds["capsLock"]?.down == [ImportSoundRef(file: "caps lock.wav")])
    }

    @Test func wayClickReadsLibuiohookExtendedCodesAndIgnoresMouseButtons() throws {
        let plan = Readers.readWayClick(try ImportFixtures.json("wayclick-ogg.json"), folderName: "x")
        #expect(plan.sounds["commandLeft"]?.down == [ImportSoundRef(file: "key_3675.ogg")])
        #expect(plan.sounds["arrUp"]?.down == [ImportSoundRef(file: "key_57416.ogg")])
        #expect(!plan.unmappedKeys.contains("272"))
        #expect(!plan.unmappedKeys.contains("61010"))
        #expect(plan.unmappedKeys.contains("3677"))
    }

    // MARK: - LeanType

    @Test func readsLeanType() throws {
        let plan = Readers.readLeanType(try ImportFixtures.json("leantype-pack.json"), folderName: "thock")
        #expect(plan.name == "Deep Thock")
        #expect(plan.author == "LeanType Sound Lab")
        #expect(plan.license == "CC0-1.0")
        #expect(plan.sounds["default"]?.down.count == 3)
        #expect(plan.sounds["space"]?.down == [ImportSoundRef(file: "audio/space.ogg")])
        #expect(plan.sounds["backspace"]?.down == [ImportSoundRef(file: "audio/delete.ogg", gain: 0.95)])
        #expect(plan.sounds["enter"]?.down.first?.file == "audio/return.ogg")
        #expect(plan.sounds["shift"]?.down.first?.file == "audio/shift.ogg")
        for key in ImportKeyNames.punctuationKeys {
            #expect(plan.sounds[key]?.down.first?.file == "audio/symbol.ogg")
        }
        #expect(plan.sounds["a"] == nil)
    }

    // MARK: - Key names

    /// Every name KeyMapper resolves a Mac key code to, plus its aliases
    private var thockNames: Set<String> {
        var names: Set<String> = []
        for keyCode in Int64(0)...130 { names.formUnion(KeyMapper.soundKeys(for: keyCode)) }
        return names
    }

    @Test func everyMappedNameIsOneKeyMapperKnows() {
        let known = thockNames
        for code in 0...600 {
            if let name = ImportKeyNames.evdevCode(code)?.name { #expect(known.contains(name), "evdev \(code) → \(name)") }
            if let name = ImportKeyNames.uiohookCode(code)?.name { #expect(known.contains(name), "uiohook \(code) → \(name)") }
        }
        for code in [3612, 3613, 3637, 3639, 3640, 3653, 3655, 3657, 3663, 3665, 3666, 3667, 3675, 3676, 57416, 57419, 57421, 57424] {
            let name = ImportKeyNames.uiohookCode(code)?.name
            #expect(name.map(known.contains) == true, "uiohook \(code)")
        }
        let browser = ["KeyA", "KeyZ", "Digit0", "Numpad5", "F1", "F20", "Space", "Enter", "Backspace", "ShiftLeft",
                       "ArrowUp", "MetaRight", "AltLeft", "ControlRight", "Backquote", "IntlBackslash", "NumpadEnter",
                       "NumLock", "PageDown", "Delete", "Insert", "CapsLock", "Escape", "Tab", "Fn"]
        for code in browser {
            let name = ImportKeyNames.browserCode(code)?.name
            #expect(name.map(known.contains) == true, "browser \(code)")
        }
        for key in ImportKeyNames.punctuationKeys { #expect(known.contains(key)) }
    }

    @Test func browserCodes() {
        #expect(ImportKeyNames.browserCode("KeyA") == .main("a"))
        #expect(ImportKeyNames.browserCode("Digit7") == .main("7"))
        #expect(ImportKeyNames.browserCode("Numpad1") == .secondary("1"))
        #expect(ImportKeyNames.browserCode("F12") == .main("f12"))
        #expect(ImportKeyNames.browserCode("MetaLeft") == .main("commandLeft"))
        #expect(ImportKeyNames.browserCode("ContextMenu") == nil)
        #expect(ImportKeyNames.browserCode("F25") == nil)
    }

    @Test func evdevCodes() {
        #expect(ImportKeyNames.evdevCode(1) == .main("esc"))
        #expect(ImportKeyNames.evdevCode(11) == .main("0"))
        #expect(ImportKeyNames.evdevCode(30) == .main("a"))
        #expect(ImportKeyNames.evdevCode(68) == .main("f10"))
        #expect(ImportKeyNames.evdevCode(97) == .main("ctrlRight"))
        #expect(ImportKeyNames.evdevCode(100) == .main("optionRight"))
        #expect(ImportKeyNames.evdevCode(103) == .main("arrUp"))
        #expect(ImportKeyNames.evdevCode(111) == .main("fwdDel"))
        #expect(ImportKeyNames.evdevCode(126) == .main("commandRight"))
        #expect(ImportKeyNames.evdevCode(3675) == .main("commandLeft"))
        #expect(ImportKeyNames.evdevCode(272) == nil)
        #expect(ImportKeyNames.evdevCode(91) == .main("f13"))
        #expect(ImportKeyNames.evdevCode(61010) == .secondary("0"))
    }

    @Test func uiohookCodesDifferFromEvdevAbove88() {
        #expect(ImportKeyNames.uiohookCode(99) == .main("f16"))
        #expect(ImportKeyNames.evdevCode(99) == .secondary("f13"))
        #expect(ImportKeyNames.uiohookCode(3613) == .main("ctrlRight"))
        // Insert only fills in for a missing Fn sound, as in the browser and evdev tables
        #expect(ImportKeyNames.uiohookCode(3666) == .secondary("fn"))
        #expect(ImportKeyNames.evdevCode(3666) == .secondary("fn"))
    }

    // MARK: - Names and licences

    @Test func prettifiesFolderNames() {
        #expect(Readers.prettifiedName("cherry_mx_black_abs") == "Cherry MX Black ABS")
        #expect(Readers.prettifiedName("tealios_v2") == "Tealios V2")
        #expect(Readers.prettifiedName("animal-crossing") == "Animal Crossing")
    }

    @Test func recognisesLicenceTexts() {
        #expect(Readers.licenseType(fromText: "MIT License\n\nCopyright (c) 2024") == "MIT")
        #expect(Readers.licenseType(fromText: "Creative Commons Attribution 4.0 International") == "CC-BY-4.0")
        #expect(Readers.licenseType(fromText: "\n  All rights reserved by me  \n") == "All rights reserved by me")
        #expect(Readers.licenseType(fromText: "") == nil)
        #expect(Readers.licenseType(fromText: "GNU GENERAL PUBLIC LICENSE\n   Version 2, June 1991") == "GPL-2.0")
        #expect(Readers.licenseType(fromText: "GNU GENERAL PUBLIC LICENSE\n   Version 3, 29 June 2007") == "GPL-3.0")
        #expect(Readers.licenseType(fromText: """
        GNU LESSER GENERAL PUBLIC LICENSE
           Version 3, 29 June 2007
        This version of the GNU Lesser General Public License incorporates
        the terms and conditions of version 3 of the GNU General Public License
        """) == "LGPL-3.0")
        // A GPL text whose version can't be read is named by its first line, not guessed
        #expect(Readers.licenseType(fromText: "GNU General Public License\nSee the website.") == "GNU General Public License")
        #expect(Readers.licenseURL(for: "CC0-1.0") == "https://spdx.org/licenses/CC0-1.0.html")
        #expect(Readers.licenseURL(for: "Unknown") == "")
        #expect(Readers.licenseURL(for: "All rights reserved") == "")
    }

    @Test func mostCommonRanksByCountThenFirstSeen() {
        let a = ImportSoundRef(file: "a"), b = ImportSoundRef(file: "b"), c = ImportSoundRef(file: "c")
        #expect(PlanBuilder.mostCommon([a, b, b, c, c]) == [b, c, a])
    }
}
