# Soundpack format

A soundpack is a folder in `~/Library/Application Support/Thock/Soundpacks/` holding a
`config.json` and the sound files it names (`.wav` or `.mp3`, next to `config.json`).
Open the folder from Settings → Soundpacks → Soundpack directory, drop a pack in, and pick it.

MechVibes packs can be converted with [`scripts/mechvibes2thock.py`](../scripts/mechvibes2thock.py).

## `config.json`

```json
{
    "id": "0b7c6b8e-8f0e-4d43-9c0e-0a6f3c1d2e4f",
    "metadata": {
        "name": "My Switches",
        "brand": "Custom",
        "author": "you",
        "category": "keyboard",
        "supportsKeyUp": true
    },
    "license": { "type": "CC BY 4.0", "url": "https://creativecommons.org/licenses/by/4.0/" },
    "sounds": {
        "default":   { "down": ["key1.wav", "key2.wav", "key3.wav"], "up": ["release.wav"] },
        "space":     { "down": ["space.wav"], "up": ["space-up.wav"] },
        "enter":     { "down": ["enter.wav"] },
        "backspace": { "down": ["backspace.wav"] },
        "modifiers": { "down": ["wide.wav"] },
        "navigation":{ "down": ["arrow-soft.wav"] }
    }
}
```

- `id` is a UUID unique to the pack.
- `category` is `keyboard` (the default) or `mouse`.
- Each entry in `sounds` has a `down` (press) and an `up` (release) list. Either may be
  left out. When a list holds several files, one is picked at random on every press.

## Different sounds for different keys

Every pack needs a `default` entry; that is all most packs have, and every key plays it.
To give keys their own sound, add entries named after a key or a group of keys. For each
key Thock tries these names in order and plays the first one whose list (for that
direction) is not empty:

1. the key's own name (table below), e.g. `shiftRight`
2. its alias, if it has one, e.g. `shift`
3. its group, e.g. `modifiers`
4. `default`

So a pack can map a single key, a whole group, or both (the key wins), and anything it
leaves out still sounds. Press and release resolve separately: an entry with only `down`
releases with the `default` `up` sound.

### Groups

| Group          | Keys                                                                 |
| -------------- | -------------------------------------------------------------------- |
| `alphanumeric` | letters, digits (number row and numpad), punctuation                 |
| `modifiers`    | Shift, Control, Option, Command (left and right), Fn, Caps Lock      |
| `navigation`   | arrows, Home, End, Page Up, Page Down                                |
| `functionKeys` | F1–F20                                                               |

Tab, Space, Esc, Enter, Backspace, Forward Delete and numpad Clear are in no group: map
them by name, or they play `default`.

### Key names

| Keys                          | Names                                                               |
| ----------------------------- | ------------------------------------------------------------------- |
| Letters                       | `a` … `z`                                                           |
| Digits (row and numpad)       | `0` … `9`                                                           |
| Punctuation                   | `` ` `` `-` `=` `[` `]` `\` `;` `'` `,` `.` `/` `§` (ISO) `¥` `_` (JIS) |
| Numpad operators              | `*` `/` `+` `-` `=` `.` `clear`                                     |
| Editing                       | `space` `enter` `tab` `esc` `backspace` `fwdDel`                    |
| Modifiers                     | `shiftLeft` `shiftRight` `ctrlLeft` `ctrlRight` `optionLeft` `optionRight` `commandLeft` `commandRight` `capsLock` `fn` |
| Navigation                    | `arrUp` `arrDown` `arrLeft` `arrRight` `home` `end` `pgUp` `pgDn`   |
| Function row                  | `f1` … `f20`                                                        |

Aliases: `shift`, `ctrl`, `option` and `command` match either side, and `del` matches
both Backspace and Forward Delete (older packs used `del` for Backspace).

A key Thock doesn't know plays `default`.

## Mouse packs

A pack with `"category": "mouse"` maps `left` and `right` instead of keys, each with
`down` and `up` lists.
