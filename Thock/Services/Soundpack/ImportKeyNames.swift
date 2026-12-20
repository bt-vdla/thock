import Foundation

/// A Thock key name (see KeyMapper and docs/SOUNDPACKS.md) a foreign key maps to.
/// A secondary mapping (numpad digits, numpad Enter, Insert…) shares its name with a main
/// key and only stands in when the pack has no sound for that main key.
struct ImportKeyName: Equatable {
    let name: String
    let isSecondary: Bool

    static func main(_ name: String) -> ImportKeyName { ImportKeyName(name: name, isSecondary: false) }
    static func secondary(_ name: String) -> ImportKeyName { ImportKeyName(name: name, isSecondary: true) }
}

/// Tables from other apps' key identifiers to Thock key names. Keys a Mac keyboard
/// doesn't have (Print Screen, Scroll Lock, Pause) take the F13–F15 they sit on in
/// Apple's extended layout; Insert takes `fn`, which sits there on a Mac.
enum ImportKeyNames {

    // MARK: Browser KeyboardEvent.code (Mechvibes v2)

    static func browserCode(_ code: String) -> ImportKeyName? {
        if code.count == 4, code.hasPrefix("Key"), let letter = code.last, letter.isLetter {
            return .main(String(letter).lowercased())
        }
        if code.count == 6, code.hasPrefix("Digit"), let digit = code.last, digit.isNumber {
            return .main(String(digit))
        }
        if code.count == 7, code.hasPrefix("Numpad"), let digit = code.last, digit.isNumber {
            return .secondary(String(digit))
        }
        if code.hasPrefix("F"), let number = Int(code.dropFirst()), (1...20).contains(number) {
            return .main("f\(number)")
        }
        return browserCodes[code]
    }

    private static let browserCodes: [String: ImportKeyName] = [
        "Backquote": .main("`"), "Minus": .main("-"), "Equal": .main("="),
        "BracketLeft": .main("["), "BracketRight": .main("]"), "Backslash": .main("\\"),
        "Semicolon": .main(";"), "Quote": .main("'"), "Comma": .main(","),
        "Period": .main("."), "Slash": .main("/"),
        "IntlBackslash": .main("§"), "IntlYen": .main("¥"), "IntlRo": .main("_"),
        "Space": .main("space"), "Enter": .main("enter"), "Tab": .main("tab"),
        "Escape": .main("esc"), "Backspace": .main("backspace"), "Delete": .main("fwdDel"),
        "CapsLock": .main("capsLock"), "Fn": .main("fn"), "Insert": .secondary("fn"),
        "ShiftLeft": .main("shiftLeft"), "ShiftRight": .main("shiftRight"),
        "ControlLeft": .main("ctrlLeft"), "ControlRight": .main("ctrlRight"),
        "AltLeft": .main("optionLeft"), "AltRight": .main("optionRight"),
        "MetaLeft": .main("commandLeft"), "MetaRight": .main("commandRight"),
        "OSLeft": .main("commandLeft"), "OSRight": .main("commandRight"),
        "ArrowUp": .main("arrUp"), "ArrowDown": .main("arrDown"),
        "ArrowLeft": .main("arrLeft"), "ArrowRight": .main("arrRight"),
        "Home": .main("home"), "End": .main("end"), "PageUp": .main("pgUp"), "PageDown": .main("pgDn"),
        "NumpadMultiply": .main("*"), "NumpadAdd": .main("+"), "NumpadDivide": .secondary("/"),
        "NumpadSubtract": .secondary("-"), "NumpadDecimal": .secondary("."),
        "NumpadEqual": .secondary("="), "NumpadEnter": .secondary("enter"), "NumLock": .main("clear"),
        "PrintScreen": .secondary("f13"), "ScrollLock": .secondary("f14"), "Pause": .secondary("f15"),
    ]

    // MARK: Mechvibes v1 keycodes (libuiohook)

    /// Mechvibes v1 `defines` keys, libuiohook virtual codes. The low codes are PC set-1
    /// scancodes; extended keys carry 0x0E00 or 0xE000.
    static func uiohookCode(_ code: Int) -> ImportKeyName? {
        if let shared = scancodeKeys[code] { return shared }
        return uiohookExtended[code]
    }

    private static let uiohookExtended: [Int: ImportKeyName] = [
        91: .main("f13"), 92: .main("f14"), 93: .main("f15"), 99: .main("f16"),
        100: .main("f17"), 101: .main("f18"), 102: .main("f19"), 103: .main("f20"),
        3612: .secondary("enter"), 3613: .main("ctrlRight"), 3637: .secondary("/"),
        3639: .secondary("f13"), 3640: .main("optionRight"), 3653: .secondary("f15"),
        3655: .main("home"), 3657: .main("pgUp"), 3663: .main("end"), 3665: .main("pgDn"),
        3666: .secondary("fn"), 3667: .main("fwdDel"), 3675: .main("commandLeft"),
        3676: .main("commandRight"), 3597: .secondary("="),
        // The numpad with Num Lock off (0xEE00 | scancode)
        60999: .secondary("7"), 61000: .secondary("8"), 61001: .secondary("9"), 61003: .secondary("4"),
        61005: .secondary("6"), 61007: .secondary("1"), 61008: .secondary("2"), 61009: .secondary("3"),
        61010: .secondary("0"), 61011: .secondary("."),
        57416: .main("arrUp"), 57419: .main("arrLeft"), 57421: .main("arrRight"), 57424: .main("arrDown"),
    ]

    // MARK: WayClick (Linux evdev)

    /// WayClick `mappings` keys, Linux input-event-codes. Packs converted from Mechvibes
    /// often keep libuiohook's codes, so a code evdev doesn't use for a Mac key is read as
    /// libuiohook's (F13–F15 at 91–93, the 0x0E00 and 0xE000 extended keys).
    static func evdevCode(_ code: Int) -> ImportKeyName? {
        if let shared = scancodeKeys[code] { return shared }
        if let own = evdevKeys[code] { return own }
        return uiohookExtended[code]
    }

    private static let evdevKeys: [Int: ImportKeyName] = [
        86: .main("§"), 89: .main("_"), 96: .secondary("enter"), 97: .main("ctrlRight"),
        98: .secondary("/"), 99: .secondary("f13"), 100: .main("optionRight"),
        102: .main("home"), 103: .main("arrUp"), 104: .main("pgUp"), 105: .main("arrLeft"),
        106: .main("arrRight"), 107: .main("end"), 108: .main("arrDown"), 109: .main("pgDn"),
        110: .secondary("fn"), 111: .main("fwdDel"), 117: .secondary("="), 119: .secondary("f15"),
        121: .secondary("."), 124: .main("¥"), 125: .main("commandLeft"), 126: .main("commandRight"),
        183: .main("f13"), 184: .main("f14"), 185: .main("f15"), 186: .main("f16"),
        187: .main("f17"), 188: .main("f18"), 189: .main("f19"), 190: .main("f20"),
        464: .main("fn"),
    ]

    // MARK: Shared PC set-1 scancodes (codes 1–88 mean the same in libuiohook and evdev)

    private static let scancodeKeys: [Int: ImportKeyName] = {
        var table: [Int: ImportKeyName] = [
            1: .main("esc"), 12: .main("-"), 13: .main("="), 14: .main("backspace"), 15: .main("tab"),
            26: .main("["), 27: .main("]"), 28: .main("enter"), 29: .main("ctrlLeft"),
            39: .main(";"), 40: .main("'"), 41: .main("`"), 42: .main("shiftLeft"), 43: .main("\\"),
            51: .main(","), 52: .main("."), 53: .main("/"), 54: .main("shiftRight"),
            55: .main("*"), 56: .main("optionLeft"), 57: .main("space"), 58: .main("capsLock"),
            69: .main("clear"), 70: .secondary("f14"),
            71: .secondary("7"), 72: .secondary("8"), 73: .secondary("9"), 74: .secondary("-"),
            75: .secondary("4"), 76: .secondary("5"), 77: .secondary("6"), 78: .main("+"),
            79: .secondary("1"), 80: .secondary("2"), 81: .secondary("3"), 82: .secondary("0"),
            83: .secondary("."), 87: .main("f11"), 88: .main("f12"),
        ]
        for (offset, digit) in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].enumerated() {
            table[2 + offset] = .main(digit)
        }
        for (offset, letter) in "qwertyuiop".enumerated() { table[16 + offset] = .main(String(letter)) }
        for (offset, letter) in "asdfghjkl".enumerated() { table[30 + offset] = .main(String(letter)) }
        for (offset, letter) in "zxcvbnm".enumerated() { table[44 + offset] = .main(String(letter)) }
        for number in 1...10 { table[58 + number] = .main("f\(number)") }
        return table
    }()

    // MARK: LeanType

    /// Punctuation keys LeanType's `keypress.symbol` stands for
    static let punctuationKeys = ["`", "-", "=", "[", "]", "\\", ";", "'", ",", ".", "/", "§", "¥", "_"]

    /// Thock names a LeanType sound id maps to, nil for ids Thock doesn't play
    static func leanTypeSound(_ id: String) -> [String]? {
        switch id {
        case "keypress.default": return [KeyMapper.keyCodeNotFound]
        case "keypress.space": return ["space"]
        case "keypress.delete": return ["backspace"]
        case "keypress.return": return ["enter"]
        case "keypress.shift": return ["shift"]
        case "keypress.symbol": return punctuationKeys
        default: return nil
        }
    }
}
