// SoundpackCycle: picks the next or previous soundpack for the
// "next/previous keyboard soundpack" global shortcuts.
//
// Called by GlobalShortcutManager. Pure functions only (no file system, no
// singletons) so ThockTests can cover the ordering.
//
// The order must match the menu bar list (SoundpackMenuModel): source group (registry,
// imported, folder), then branded packs by brand before unbranded ones, then author, then
// display name, so a shortcut press moves to the item the user sees next in the menu. If
// you change the menu's layout or sort, change menuOrder too.
//
// Hidden packs (SoundpackUserState.isHidden) are left out of the menu, so the shortcuts
// skip them too. A hidden pack that is in use still has its place in the order, so the
// next press moves on from where it would be.

import Foundation

enum SoundpackCycle {
    enum Direction {
        case next
        case previous
    }

    /// Sorts soundpacks the same way the menu bar's "All" section lists them
    /// (SoundpackMenuModel): by source (registry, imported, folder, in
    /// `SoundpackSourceKind.allCases` order), then branded packs by brand before unbranded
    /// ones (a large source group shows brand submenus first, then packs with no brand),
    /// then author, then name. `displayNames` holds the user's renames
    /// (SoundpackUserState.displayName), which the menu shows and sorts by. A pack missing
    /// from `sources` counts as `.custom`.
    static func menuOrder(_ soundpacks: [Soundpack], displayNames: [UUID: String] = [:],
                          sources: [UUID: SoundpackSourceKind] = [:]) -> [Soundpack] {
        func rank(_ pack: Soundpack) -> Int {
            let source = sources[pack.id] ?? .custom
            return SoundpackSourceKind.allCases.firstIndex(of: source) ?? SoundpackSourceKind.allCases.count
        }
        return soundpacks.sorted {
            let lhsName = displayNames[$0.id] ?? $0.name
            let rhsName = displayNames[$1.id] ?? $1.name
            return (rank($0), $0.brand.isEmpty ? 1 : 0, $0.brand, $0.author, lhsName)
                < (rank($1), $1.brand.isEmpty ? 1 : 0, $1.brand, $1.author, rhsName)
        }
    }

    /// Returns the soundpack after (or before) `current` in menu order, wrapping
    /// at both ends and skipping `hidden` packs. Returns the first visible pack when
    /// `current` is nil or no longer installed. Returns nil when every pack is hidden
    /// or none is installed.
    static func step(from current: Soundpack?, in soundpacks: [Soundpack], direction: Direction,
                     hidden: Set<UUID> = [], displayNames: [UUID: String] = [:],
                     sources: [UUID: SoundpackSourceKind] = [:]) -> Soundpack? {
        let ordered = menuOrder(soundpacks, displayNames: displayNames, sources: sources)
        guard ordered.contains(where: { !hidden.contains($0.id) }) else { return nil }

        guard let current, let index = ordered.firstIndex(of: current) else {
            return ordered.first { !hidden.contains($0.id) }
        }

        let offset = direction == .next ? 1 : -1
        var nextIndex = index
        repeat {
            nextIndex = (nextIndex + offset + ordered.count) % ordered.count
        } while hidden.contains(ordered[nextIndex].id) && nextIndex != index
        return ordered[nextIndex]
    }

    /// The pack to fall back to when the current one is gone: the first visible one in menu
    /// order, or the first hidden one when all are hidden
    static func fallback(in soundpacks: [Soundpack], hidden: Set<UUID> = [],
                         displayNames: [UUID: String] = [:],
                         sources: [UUID: SoundpackSourceKind] = [:]) -> Soundpack? {
        let ordered = menuOrder(soundpacks, displayNames: displayNames, sources: sources)
        return ordered.first { !hidden.contains($0.id) } ?? ordered.first
    }
}
