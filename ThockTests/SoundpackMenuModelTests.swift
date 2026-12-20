// Tests for SoundpackMenuModel: what the menu bar's soundpack pickers list (favourites,
// recent, source groups split by brand, hidden packs) and that its order matches the
// next/previous shortcuts in SoundpackCycle. Pure values, no audio.

import Foundation
import Testing
@testable import Thock

private func item(_ name: String, brand: String = "Brand", author: String = "Author",
                  category: String = "keyboard", source: SoundpackSourceKind = .custom,
                  favorite: Bool = false, hidden: Bool = false, displayName: String? = nil,
                  lastUsed: Date? = nil) -> SoundpackLibraryItem {
    let id = UUID()
    let pack = Soundpack(id: id, name: name, brand: brand, author: author, category: category,
                         path: "Soundpacks/\(id.uuidString)/")
    return SoundpackLibraryItem(
        soundpack: pack,
        folder: URL(fileURLWithPath: "/tmp/\(id.uuidString)"),
        source: source,
        importFormat: nil,
        state: SoundpackUserState(isFavorite: favorite, isHidden: hidden, displayName: displayName, lastUsed: lastUsed)
    )
}

struct SoundpackMenuModelTests {
    @Test func listsOnlyTheRequestedCategory() {
        let keyboard = item("Keys")
        let mouse = item("Clicks", category: "mouse")
        let model = SoundpackMenuModel(items: [keyboard, mouse], category: "mouse", currentId: nil)

        #expect(model.groups.flatMap(\.allItems).map(\.id) == [mouse.id])
        #expect(model.current == nil)
    }

    @Test func favouritesAreSortedByDisplayName() {
        let b = item("Bravo", favorite: true)
        let a = item("Zulu", favorite: true, displayName: "Alpha")
        let plain = item("Charlie")
        let model = SoundpackMenuModel(items: [b, plain, a], category: "keyboard", currentId: nil)

        #expect(model.favorites.map(\.id) == [a.id, b.id])
    }

    @Test func recentLeavesOutFavouritesAndHiddenAndIsCapped() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let used = (0..<7).map { item("Pack \($0)", lastUsed: base.addingTimeInterval(Double($0))) }
        let favorite = item("Fav", favorite: true, lastUsed: base.addingTimeInterval(100))
        let hidden = item("Hidden", hidden: true, lastUsed: base.addingTimeInterval(200))
        let never = item("Never")
        let model = SoundpackMenuModel(items: used + [favorite, hidden, never], category: "keyboard", currentId: nil)

        #expect(model.recent.count == SoundpackMenuModel.recentLimit)
        // Most recent first
        #expect(model.recent.map(\.id) == used.reversed().prefix(5).map(\.id))
        #expect(!model.recent.contains { $0.id == favorite.id || $0.id == hidden.id || $0.id == never.id })
    }

    @Test func hiddenPacksAreLeftOutExceptTheCurrentOne() {
        let hidden = item("Hidden", favorite: true, hidden: true)
        let hiddenCurrent = item("Current", hidden: true)
        let shown = item("Shown")
        let model = SoundpackMenuModel(items: [hidden, hiddenCurrent, shown], category: "keyboard",
                                       currentId: hiddenCurrent.id)
        let listed = Set(model.groups.flatMap(\.allItems).map(\.id))

        #expect(listed == [hiddenCurrent.id, shown.id])
        #expect(model.favorites.isEmpty)
        #expect(model.current?.id == hiddenCurrent.id)
    }

    @Test func groupsFollowSourceOrderAndSkipEmptyOnes() {
        let custom = item("Folder pack", source: .custom)
        let registry = item("Registry pack", source: .registry)
        let model = SoundpackMenuModel(items: [custom, registry], category: "keyboard", currentId: nil)

        #expect(model.groups.map(\.source) == [.registry, .custom])
    }

    @Test func smallGroupsAreFlatAndLargeOnesSplitByBrand() {
        let small = (0..<3).map { item("Small \($0)", brand: "B\($0)", source: .registry) }
        let large = (0..<6).map { item("Large \($0)", brand: $0.isMultiple(of: 2) ? "Even" : "Odd", source: .imported) }
            + [item("No brand", brand: "", source: .imported)]
        let model = SoundpackMenuModel(items: small + large, category: "keyboard", currentId: nil,
                                       brandGroupingThreshold: 4)
        let registry = model.groups.first { $0.source == .registry }!
        let imported = model.groups.first { $0.source == .imported }!

        #expect(registry.brands.isEmpty)
        #expect(registry.items.count == 3)
        #expect(imported.brands.map(\.name) == ["Even", "Odd"])
        #expect(imported.brands.allSatisfy { $0.items.count == 3 })
        #expect(imported.items.map(\.soundpack.name) == ["No brand"])
        #expect(imported.count == 7)
    }

    @Test func groupsAreInTheShortcutsOrder() {
        let packs = [
            item("Zed", brand: "Alpha", author: "B"),
            item("Amp", brand: "Beta", author: "A"),
            item("Yak", brand: "Alpha", author: "A", displayName: "Bee"),
            item("Cat", brand: "Alpha", author: "A"),
        ]
        let model = SoundpackMenuModel(items: packs, category: "keyboard", currentId: nil)
        let listed = model.groups.flatMap(\.allItems).map(\.soundpack)
        let displayNames = Dictionary(uniqueKeysWithValues: packs.compactMap { p in p.state.displayName.map { (p.id, $0) } })

        #expect(listed == SoundpackCycle.menuOrder(packs.map(\.soundpack), displayNames: displayNames))
        #expect(listed.map(\.name) == ["Yak", "Cat", "Zed", "Amp"])
    }

    @Test func marksTheGroupAndBrandHoldingTheCurrentPack() {
        let packs = (0..<4).map { item("P\($0)", brand: $0 < 2 ? "One" : "Two", source: .registry) }
        let other = item("Other", source: .custom)
        let model = SoundpackMenuModel(items: packs + [other], category: "keyboard", currentId: packs[3].id,
                                       brandGroupingThreshold: 2)
        let registry = model.groups.first { $0.source == .registry }!
        let custom = model.groups.first { $0.source == .custom }!

        #expect(model.contains(current: registry))
        #expect(!model.contains(current: custom))
        #expect(registry.brands.map { model.contains(current: $0) } == [false, true])
        #expect(model.isCurrent(packs[3]))
        #expect(!model.isCurrent(other))
    }

    @Test func emptyLibraryHasNoGroups() {
        let model = SoundpackMenuModel(items: [], category: "keyboard", currentId: UUID())
        #expect(model.isEmpty)
        #expect(model.current == nil)
        #expect(model.favorites.isEmpty && model.recent.isEmpty)
    }
}
