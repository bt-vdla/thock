// SoundpackMenuModel: what the menu bar's Keyboard and Mouse soundpack submenus list, so a
// pack is a couple of clicks away even with ~70 installed.
//
// Favourites first, then the last few packs used (favourites left out), then every pack
// grouped by where it came from (registry, imported, folder) and, in a large group, by brand.
// Hidden packs are left out everywhere, except the current one in its group so its check
// mark stays visible.
//
// Pure values (no file system, no singletons) so ThockTests can cover it.
// MenuBarController turns it into NSMenus.

import Foundation

struct SoundpackMenuModel: Equatable {
    /// One source's packs: a flat list, or brand submenus when there are many
    struct Group: Equatable {
        let source: SoundpackSourceKind
        /// Packs listed directly in the group: all of them when the group is small, else
        /// those with no brand
        let items: [SoundpackLibraryItem]
        let brands: [Brand]

        var count: Int { items.count + brands.reduce(0) { $0 + $1.items.count } }
        /// Every pack in the order the menu lists them: brand submenus, then unbranded packs
        var allItems: [SoundpackLibraryItem] { brands.flatMap(\.items) + items }
    }

    struct Brand: Equatable {
        let name: String
        let items: [SoundpackLibraryItem]
    }

    /// How many recently used packs are listed
    static let recentLimit = 5
    /// A group with more packs than this is split into brand submenus
    static let brandGroupingThreshold = 12

    let category: String
    let current: SoundpackLibraryItem?
    let favorites: [SoundpackLibraryItem]
    let recent: [SoundpackLibraryItem]
    /// In `SoundpackSourceKind.allCases` order, empty groups left out
    let groups: [Group]

    var isEmpty: Bool { groups.isEmpty }

    /// - Parameters:
    ///   - items: installed packs of every category, hidden ones included
    ///   - currentId: the pack in use for `category`
    init(items: [SoundpackLibraryItem], category: String, currentId: UUID?,
         recentLimit: Int = SoundpackMenuModel.recentLimit,
         brandGroupingThreshold: Int = SoundpackMenuModel.brandGroupingThreshold) {
        self.category = category
        let inCategory = items.filter { $0.category == category }
        current = inCategory.first { $0.id == currentId }
        let visible = inCategory.filter { !$0.isHidden }

        let favorites = SoundpackLibraryQuery.sorted(visible.filter(\.isFavorite), by: .name)
        self.favorites = favorites
        recent = SoundpackLibraryQuery.recent(visible.filter { !$0.isFavorite }, limit: recentLimit)

        // The current pack keeps its place even when hidden, as the menu always did
        let listed = inCategory.filter { !$0.isHidden || $0.id == currentId }
        groups = SoundpackSourceKind.allCases.compactMap { source in
            let packs = Self.menuOrder(listed.filter { $0.source == source })
            guard !packs.isEmpty else { return nil }
            guard packs.count > brandGroupingThreshold else {
                return Group(source: source, items: packs, brands: [])
            }
            let unbranded = packs.filter { $0.brand.isEmpty }
            // menuOrder sorts branded packs by brand, so each brand's packs stay in order
            var brands: [Brand] = []
            for pack in packs where !pack.brand.isEmpty {
                if brands.last?.name == pack.brand {
                    brands[brands.count - 1] = Brand(name: pack.brand, items: brands[brands.count - 1].items + [pack])
                } else {
                    brands.append(Brand(name: pack.brand, items: [pack]))
                }
            }
            return Group(source: source, items: unbranded, brands: brands)
        }
    }

    /// The order SoundpackCycle steps through (source, branded before unbranded, brand,
    /// author, display name), so the next/previous items and shortcuts move to the pack
    /// listed next. Flattening `groups` with `allItems` gives this order exactly.
    static func menuOrder(_ items: [SoundpackLibraryItem]) -> [SoundpackLibraryItem] {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let displayNames = Dictionary(items.compactMap { item in item.state.displayName.map { (item.id, $0) } },
                                      uniquingKeysWith: { first, _ in first })
        let sources = Dictionary(items.map { ($0.id, $0.source) }, uniquingKeysWith: { first, _ in first })
        return SoundpackCycle.menuOrder(items.map(\.soundpack), displayNames: displayNames, sources: sources)
            .compactMap { byId[$0.id] }
    }

    /// Whether `item` is the pack in use, for its check mark
    func isCurrent(_ item: SoundpackLibraryItem) -> Bool {
        item.id == current?.id
    }

    func contains(current group: Group) -> Bool {
        guard let current else { return false }
        return group.allItems.contains { $0.id == current.id }
    }

    func contains(current brand: Brand) -> Bool {
        guard let current else { return false }
        return brand.items.contains { $0.id == current.id }
    }
}
