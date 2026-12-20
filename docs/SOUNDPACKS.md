# Soundpack format

A soundpack is a folder in `~/Library/Application Support/Thock/Soundpacks/` holding a
`config.json` and the sound files it names (`.wav` or `.mp3`, next to `config.json`).
Open the folder from Settings → Soundpacks → Soundpack directory, drop a pack in, and pick it.

Packs made for Mechvibes, WayClick and LeanType can be imported directly, see
[Importing packs from other apps](#importing-packs-from-other-apps). MechVibes "multi"
packs can also be converted by hand with [`scripts/mechvibes2thock.py`](../scripts/mechvibes2thock.py).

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

## Importing packs from other apps

`SoundpackImporter` (`Thock/Services/Soundpack/`) takes a pack folder or a `.zip` and
installs it as a Thock pack in its own `Soundpacks/<UUID>/` folder. The pack is built in a
temporary folder and moved into place in one step, so a failed import leaves nothing behind.

| Source | Recognised by | Keys |
| ------ | ------------- | ---- |
| Thock, Clackety | `config.json` with `metadata` and `sounds` | copied as is; gets a new `id` if it has none or its `id` is taken |
| Mechvibes v2 | `config.json` with `definition_method` | browser key codes (`KeyA`, `Digit1`, `Space`, `ShiftLeft`, `ArrowUp`, `Numpad1`, `F5`…) |
| Mechvibes v1 | `config.json` with `key_define_type` | numeric libuiohook keycodes |
| WayClick | `config.json` with `defaults` and `mappings` | Linux evdev keycodes (libuiohook's extended codes are read too) |
| LeanType | `pack.json` with `schemaVersion` | `keypress.default`, `.space`, `.delete` → `backspace`, `.return` → `enter`, `.shift` → `shift`, `.symbol` → the punctuation keys |

For every format but Thock's own:

- Each sound is decoded (WAV, MP3, FLAC, M4A, AIFF, CAF, and Ogg where macOS can) and
  written as 16-bit PCM WAV at its own sample rate and channel count, so playback never
  depends on the OS decoding the original. Files that can't be decoded, are missing, or
  point outside the pack are skipped and reported.
- Mechvibes "single" packs cut one sprite file by each key's `timing`: v2 gives
  `[[start, end]]` in milliseconds, v1 `[start, duration]` (a second value not past the
  first is read as a duration either way). A second range is the key's release. Each slice
  gets 2 ms fades at its edges; leading silence is trimmed to 2 ms before the onset;
  silent slices are dropped.
- Identical sounds are written once. Keys with no Thock name (Context Menu, mouse
  buttons…) are listed as a warning and play the pack's `default`, which is the samples
  the letter keys use most (up to six, picked at random on each press).
- Numpad keys, numpad Enter and Insert share a name with a main key and only fill in when
  the pack has no sound for it. Print Screen, Scroll Lock and Pause become F13–F15.
- The licence is the one the pack declares, else one read from a `LICENSE`, `LICENSE.txt`,
  `LICENSE.md`, `LICENCE` or `COPYING` next to it or, failing that, in the nearest folder
  above it inside the archive or chosen folder (pack repositories often keep one licence at
  their root). It is copied into the pack as `LICENSE.txt`. GNU licences are told apart by
  version (GPL-2.0, GPL-3.0, LGPL, AGPL); one whose version can't be read is recorded by its
  first line. With no licence at all it is `Unknown`.
- `config.json` gets an optional `source` object, which Thock ignores when playing:

  ```json
  "source": { "format": "mechvibes", "originalName": "Wooting 60HE V2", "url": "https://…" }
  ```

### Duplicates

An import is refused, naming the installed pack, when an installed pack of the same category
(keyboard or mouse) has the same audio files, or sounds the same. Packs of other categories
are never compared. Each pack's fingerprint is up to 40 key-down samples, each cut to 100 ms
of 16 kHz mono from just before its onset. A sample has a twin when its peak normalised
cross-correlation with one in the other pack is 0.8 or more; the same recording re-encoded
scores about 0.87, different switches about 0.44. Two packs are duplicates when the twins
found make up at least half of the smaller pack, counted as no fewer than 6 samples, so at
least 3 twins are needed and a pack of one or two samples is only ever a duplicate of an
exact copy. Fingerprints are cached in each pack's `fingerprint.json` and recomputed when its
`config.json` changes or any audio file it plays changes name, size or modification date.
Every import, from Settings, the menu bar or `thock-cli`, checks for duplicates and moves its
pack into place under one lock, so two imports running at once can't both get past the check.
An import can be forced past it.

### From the command line

`thock-cli import <path>... [--force] [--json]` runs the same importer in the running app,
off the main thread. The CLI sends `import <request-id> [--force] <path>...` over
`~/Library/Application Support/thock/thock.pipe`. Commands end at a line feed and nothing
else; each token is double-quoted, with `\"`, `\\`, `\n`, `\r`, `\t` and `\uXXXX` escapes,
and every control character and line separator in a token is escaped. The CLI holds an
exclusive lock on `thock.pipe.lock` while it writes, so commands from parallel CLIs never
interleave. When the app reads a request it writes
`~/Library/Application Support/Thock/cli-results/<request-id>.progress` and rewrites it every
2 s while the request is queued or running; the CLI waits as long as that file stays fresh
(failing if it isn't seen within 10 s, or goes 15 s without an update), so bulk imports and
requests queued behind another are never cut short. The result is
`cli-results/<request-id>.json`, a report with one `imported`, `duplicate` or `skipped` entry
(with a `reason` code) per path. The request id
must be a UUID, and paths are refused unless they resolve, links included, to somewhere
inside the home folder or `/Volumes`. The pipe only runs the commands it knows
(`PipeCommandParser.allowedCommands`).

Limits: archives may hold at most 2,000 files and 200 MB uncompressed; entries with absolute
paths, `..` or symbolic links are refused before anything is extracted. Thock extracts zips
itself (stored and deflated entries; encrypted ones are refused): each entry's local header
must name the same path, method and sizes as its central directory entry, and each entry is
inflated with a cap at the size it declares, so an archive that lies about its sizes stops
as soon as it writes more than it declared and can never write past the limits.

## Managing the library

`SoundpackLibraryStore` lists every installed pack with the user's state for it, kept in
UserDefaults under `soundpackLibraryState` and keyed by pack UUID (`SoundpackUserStateStore`):
`favorite`, `hidden`, `displayName` (a rename; the pack's own name is untouched) and
`lastUsed` (set whenever a pack is applied). Every field is optional, so packs without an
entry, and entries from older or newer versions, read back with defaults.

- Hidden packs are left out of the menu bar (except the one in use) and skipped by the
  next/previous soundpack shortcuts, but stay listed and selectable in settings.
- Each pack has a source: `registry` (its id is in the registry manifest; the ids of the
  last manifest fetched are cached in `registry-manifest-ids.json` so this works offline),
  `imported` (its `config.json` has a `source`) or `custom` (a folder added by hand).
- Deleting a registry pack uninstalls it (the registry can install it again) and clears
  its state; any other pack is moved to the Trash and keeps its state, so putting it back
  restores its favourite, hidden flag, rename and place in Recent. `thock-cli remove` does
  the same.
- Preview plays one key-down sample of a pack without making it current.
- The menu bar has one picker per category (`SoundpackMenuModel`), titled with the pack in
  use: favourites, the last 5 packs used (favourites left out), then every pack by source
  (Registry, Imported, Folder), split into brand submenus when a source has more than 12.
  Holding Option turns each pack item into a preview. Next/Previous (with the keyboard
  shortcuts shown), Import Soundpack… and Manage Soundpacks… (Settings → Soundpacks) follow.
  Next/Previous step through the packs in exactly the order of that list: by source, then
  branded packs by brand (author, name) before unbranded ones (`SoundpackCycle.menuOrder`).
  The pickers are rebuilt only when the library, the packs' state, the current pack or the
  language changes.

`thock-cli packs` shows the same state: source (with the import format), favourite, hidden
and last used. `--json` gives `source` (`registry`, `imported` or `custom`), `format`,
`displayName`, `favorite`, `hidden` and `lastUsed` (ISO 8601, UTC) for each pack.
