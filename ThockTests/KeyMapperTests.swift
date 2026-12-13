// Tests for per-key and per-group soundpack lookups (#119): KeyMapper's lookup chains
// and SoundpackConfig's resolution through them. See Thock/Helpers/KeyMapper.swift and
// docs/SOUNDPACKS.md.

import Foundation
import Testing
@testable import Thock

struct KeyMapperTests {
    private func config(_ sounds: String) throws -> SoundpackConfig {
        let json = """
        {
            "id": "\(UUID().uuidString)",
            "metadata": { "name": "Test", "brand": "Test", "author": "Test" },
            "license": { "type": "MIT", "url": "" },
            "sounds": \(sounds)
        }
        """
        return try JSONDecoder().decode(SoundpackConfig.self, from: Data(json.utf8))
    }

    // MARK: - Chains

    @Test func letterTriesItsNameThenAlphanumericThenDefault() {
        #expect(KeyMapper.soundKeys(for: 0) == ["a", "alphanumeric", "default"])
    }

    @Test func spaceEnterAndBackspaceHaveNoGroup() {
        #expect(KeyMapper.soundKeys(for: 49) == ["space", "default"])
        #expect(KeyMapper.soundKeys(for: 36) == ["enter", "default"])
        #expect(KeyMapper.soundKeys(for: 76) == ["enter", "default"])
        #expect(KeyMapper.soundKeys(for: 51) == ["backspace", "del", "default"])
    }

    @Test func sidedModifiersFallBackToSideAgnosticNameThenModifiers() {
        #expect(KeyMapper.soundKeys(for: 60) == ["shiftRight", "shift", "modifiers", "default"])
        #expect(KeyMapper.soundKeys(for: 55) == ["commandLeft", "command", "modifiers", "default"])
        #expect(KeyMapper.soundKeys(for: 54) == ["commandRight", "command", "modifiers", "default"])
        #expect(KeyMapper.soundKeys(for: 62) == ["ctrlRight", "ctrl", "modifiers", "default"])
        #expect(KeyMapper.soundKeys(for: 57) == ["capsLock", "modifiers", "default"])
    }

    @Test func arrowsAndFunctionKeysHaveTheirGroups() {
        #expect(KeyMapper.soundKeys(for: 126) == ["arrUp", "navigation", "default"])
        #expect(KeyMapper.soundKeys(for: 122) == ["f1", "functionKeys", "default"])
        #expect(KeyMapper.soundKeys(for: 90) == ["f20", "functionKeys", "default"])
    }

    @Test func unknownKeyCodeOnlyTriesDefault() {
        #expect(KeyMapper.soundKeys(for: 9999) == ["default"])
        #expect(KeyMapper.fromKeyCode(9999) == "default")
    }

    @Test func everyChainEndsInDefault() {
        for keyCode in Int64(0)...130 {
            #expect(KeyMapper.soundKeys(for: keyCode).last == KeyMapper.keyCodeNotFound)
        }
    }

    @Test func groupClassification() {
        #expect(KeyMapper.group(of: "f") == .alphanumeric)
        #expect(KeyMapper.group(of: "fn") == .modifiers)
        #expect(KeyMapper.group(of: "f12") == .functionKeys)
        #expect(KeyMapper.group(of: "tab") == nil)
    }

    // MARK: - Resolution

    @Test func defaultOnlyPackPlaysDefaultForEveryKey() throws {
        let pack = try config(#"{ "default": { "down": ["d.wav"], "up": [] } }"#)
        for keyCode: Int64 in [0, 49, 51, 60, 126, 122, 9999] {
            #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: keyCode)) == ["d.wav"])
            #expect(pack.keyUpSounds(for: KeyMapper.soundKeys(for: keyCode)) == [])
        }
    }

    @Test func keyBeatsGroupBeatsDefault() throws {
        let pack = try config("""
        {
            "default": { "down": ["d.wav"], "up": [] },
            "modifiers": { "down": ["mod.wav"], "up": [] },
            "shiftRight": { "down": ["rshift.wav"], "up": [] }
        }
        """)
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 60)) == ["rshift.wav"])
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 56)) == ["mod.wav"])
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 0)) == ["d.wav"])
    }

    @Test func backspaceMatchesBothItsNameAndTheLegacyDel() throws {
        let named = try config(#"{ "default": { "down": ["d.wav"], "up": [] }, "backspace": { "down": ["bs.wav"], "up": [] } }"#)
        let legacy = try config(#"{ "default": { "down": ["d.wav"], "up": [] }, "del": { "down": ["del.wav"], "up": [] } }"#)
        #expect(named.keyDownSounds(for: KeyMapper.soundKeys(for: 51)) == ["bs.wav"])
        #expect(legacy.keyDownSounds(for: KeyMapper.soundKeys(for: 51)) == ["del.wav"])
        #expect(legacy.keyDownSounds(for: KeyMapper.soundKeys(for: 117)) == ["del.wav"])
    }

    @Test func legacyCommandNameStillMatchesBothCommandKeys() throws {
        let pack = try config(#"{ "default": { "down": ["d.wav"], "up": [] }, "command": { "down": ["cmd.wav"], "up": [] } }"#)
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 54)) == ["cmd.wav"])
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 55)) == ["cmd.wav"])
    }

    @Test func pressAndReleaseResolveSeparately() throws {
        let pack = try config("""
        {
            "default": { "down": ["d.wav"], "up": ["u.wav"] },
            "space": { "down": ["space.wav"] }
        }
        """)
        let space = KeyMapper.soundKeys(for: 49)
        #expect(pack.keyDownSounds(for: space) == ["space.wav"])
        #expect(pack.keyUpSounds(for: space) == ["u.wav"])
    }

    @Test func entryWithEmptyListFallsThrough() throws {
        let pack = try config(#"{ "default": { "down": ["d.wav"], "up": [] }, "enter": { "down": [], "up": [] } }"#)
        #expect(pack.keyDownSounds(for: KeyMapper.soundKeys(for: 36)) == ["d.wav"])
    }
}
