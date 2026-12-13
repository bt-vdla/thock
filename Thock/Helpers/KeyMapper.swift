//
//  KeyMapper.swift
//  Thock
//
//  Created by Kamil Łobiński on 13/03/2025.
//

/// A utility struct that maps macOS hardware key codes to the names a soundpack's
/// `config.json` uses in its `sounds` object.
///
/// A key is looked up through a chain of names, most specific first, so a pack can give
/// a single key its own sample, give a whole group of keys one sample, or do neither and
/// let everything play `default`:
///
///     key name  →  legacy / side-agnostic aliases  →  key group  →  "default"
///
/// e.g. Right Shift tries `shiftRight`, `shift`, `modifiers`, then `default`.
/// The names are documented for pack authors in docs/SOUNDPACKS.md.
struct KeyMapper {

    /// The name every pack falls back to for a key it doesn't map.
    static let keyCodeNotFound: String = "default"

    /// Groups of keys a pack can map to one sample instead of key by key.
    enum Group: String, CaseIterable {
        /// Letters, digits (number row and numpad) and punctuation
        case alphanumeric
        /// Shift, Control, Option, Command, Fn and Caps Lock
        case modifiers
        /// Arrows, Home, End, Page Up and Page Down
        case navigation
        /// F1–F20
        case functionKeys
    }

    private static let keyCodeMap: [Int64: String] = [
        // NUMBERS
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7",
        28: "8", 25: "9", 29: "0",

        // NUMPAD
        83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7",
        91: "8", 92: "9", 82: "0", 67: "*", 75: "/", 69: "+", 78: "-",
        81: "=", 65: ".", 71: "clear",

        // LETTERS
        12: "q", 13: "w", 14: "e", 15: "r", 17: "t", 16: "y", 32: "u",
        34: "i", 31: "o", 35: "p", 0: "a", 1: "s", 2: "d", 3: "f",
        5: "g", 4: "h", 38: "j", 40: "k", 37: "l", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 45: "n", 46: "m",

        // SYMBOLS (93 and 94 are the JIS yen and underscore keys, 10 the ISO § key)
        24: "=", 27: "-", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",",
        47: ".", 44: "/", 42: "\\", 50: "`", 10: "§", 93: "¥", 94: "_",

        // EDITING
        48: "tab", 49: "space", 53: "esc",
        36: "enter", 76: "enter",
        51: "backspace", 117: "fwdDel",

        // MODIFIERS
        57: "capsLock", 63: "fn",
        59: "ctrlLeft", 62: "ctrlRight",
        55: "commandLeft", 54: "commandRight",
        56: "shiftLeft", 60: "shiftRight",
        58: "optionLeft", 61: "optionRight",

        // NAVIGATION
        123: "arrLeft", 124: "arrRight", 125: "arrDown", 126: "arrUp",
        115: "home", 119: "end", 116: "pgUp", 121: "pgDn",

        // FUNCTION
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
        98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
        105: "f13", 107: "f14", 113: "f15", 106: "f16", 64: "f17", 79: "f18",
        80: "f19", 90: "f20",
    ]

    /// Other names a key answers to after its own, kept so packs written against older
    /// names still match: Backspace was `del` here (the key is labelled delete on a Mac)
    /// and both Command keys were `command`.
    private static let aliases: [String: [String]] = [
        "backspace": ["del"],
        "fwdDel": ["del"],
        "commandLeft": ["command"], "commandRight": ["command"],
        "shiftLeft": ["shift"], "shiftRight": ["shift"],
        "ctrlLeft": ["ctrl"], "ctrlRight": ["ctrl"],
        "optionLeft": ["option"], "optionRight": ["option"],
    ]

    private static let modifierKeys: Set<String> = [
        "capsLock", "fn", "ctrlLeft", "ctrlRight", "commandLeft", "commandRight",
        "shiftLeft", "shiftRight", "optionLeft", "optionRight",
    ]

    private static let navigationKeys: Set<String> = [
        "arrLeft", "arrRight", "arrDown", "arrUp", "home", "end", "pgUp", "pgDn",
    ]

    private static let ownSoundKeys: Set<String> = [
        "tab", "space", "esc", "enter", "backspace", "fwdDel", "clear",
    ]

    /// The group a named key belongs to, if any. Tab, Space, Esc, Enter and the delete
    /// keys are in no group: a pack maps them by name or they play `default`.
    static func group(of name: String) -> Group? {
        if modifierKeys.contains(name) { return .modifiers }
        if navigationKeys.contains(name) { return .navigation }
        if ownSoundKeys.contains(name) { return nil }
        if name.count > 1, name.first == "f", Int(name.dropFirst()) != nil { return .functionKeys }
        return .alphanumeric
    }

    /// Lookup chains for every known key, built once so a key press allocates nothing.
    private static let chains: [Int64: [String]] = keyCodeMap.mapValues(buildChain)

    private static let unknownChain: [String] = [keyCodeNotFound]

    private static func buildChain(for name: String) -> [String] {
        var chain = [name] + (aliases[name] ?? [])
        if let group = group(of: name) {
            chain.append(group.rawValue)
        }
        chain.append(keyCodeNotFound)
        return chain
    }

    /// The key's own name, or `default` for a key code Thock doesn't know.
    static func fromKeyCode(_ keyCode: Int64) -> String {
        return keyCodeMap[keyCode] ?? keyCodeNotFound
    }

    /// The names to look the key up by in a pack's `sounds`, most specific first,
    /// always ending in `default`.
    static func soundKeys(for keyCode: Int64) -> [String] {
        return chains[keyCode] ?? unknownChain
    }
}
