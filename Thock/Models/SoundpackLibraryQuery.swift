// SoundpackLibraryItem and SoundpackLibraryQuery: an installed pack with its user state, and
// the search, filters and sort the soundpack library UI applies to them.
//
// Pure values (no file system, no singletons) so ThockTests can cover filtering and sorting.
// SoundpackLibraryStore builds the items and owns the query.

import Foundation

// MARK: - Item

/// An installed pack as the library shows it
struct SoundpackLibraryItem: Identifiable, Equatable {
    let soundpack: Soundpack
    /// The pack's folder in the Soundpacks library
    let folder: URL
    let source: SoundpackSourceKind
    /// The app an imported pack was converted from (`mechvibes`, `wayclick`, …), nil otherwise
    let importFormat: String?
    var state: SoundpackUserState

    var id: UUID { soundpack.id }
    /// The user's name for the pack, or its own
    var displayName: String { state.displayName ?? soundpack.name }
    var isRenamed: Bool { state.displayName != nil }
    var category: String { soundpack.category }
    var brand: String { soundpack.brand }
    var author: String { soundpack.author }
    var isFavorite: Bool { state.isFavorite }
    var isHidden: Bool { state.isHidden }
    var lastUsed: Date? { state.lastUsed }

    /// Compares every field: `Soundpack`'s own `==` only compares ids
    static func == (lhs: SoundpackLibraryItem, rhs: SoundpackLibraryItem) -> Bool {
        lhs.soundpack.id == rhs.soundpack.id
            && lhs.soundpack.name == rhs.soundpack.name
            && lhs.soundpack.brand == rhs.soundpack.brand
            && lhs.soundpack.author == rhs.soundpack.author
            && lhs.soundpack.category == rhs.soundpack.category
            && lhs.soundpack.path == rhs.soundpack.path
            && lhs.folder == rhs.folder
            && lhs.source == rhs.source
            && lhs.importFormat == rhs.importFormat
            && lhs.state == rhs.state
    }
}

// MARK: - Query

struct SoundpackLibraryQuery: Equatable {
    enum CategoryFilter: String, CaseIterable {
        case all
        case keyboard
        case mouse
    }

    enum Sort: String, CaseIterable {
        /// By display name
        case name
        /// Most recently used first; never-used packs last, by name
        case recentlyUsed
        /// By brand, then author, then display name, like the menu bar
        case brand
    }

    /// Words that must each appear in the display name, original name, brand or author
    var searchText = ""
    var category: CategoryFilter = .all
    /// nil shows every source
    var source: SoundpackSourceKind?
    var favoritesOnly = false
    /// Settings shows hidden packs so they can be unhidden; the menu does not
    var includeHidden = true
    var sort: Sort = .name
    /// Only hidden packs, so settings can list what is hidden from the menu
    var hiddenOnly = false

    var isFiltering: Bool {
        !searchTerms.isEmpty || category != .all || source != nil || favoritesOnly || !includeHidden || hiddenOnly
    }

    func apply(to items: [SoundpackLibraryItem]) -> [SoundpackLibraryItem] {
        let terms = searchTerms
        let filtered = items.filter { item in
            if !includeHidden && item.isHidden { return false }
            if hiddenOnly && !item.isHidden { return false }
            if favoritesOnly && !item.isFavorite { return false }
            if let source, item.source != source { return false }
            switch category {
            case .all: break
            case .keyboard: if item.category != "keyboard" { return false }
            case .mouse: if item.category != "mouse" { return false }
            }
            return terms.allSatisfy { Self.item(item, matches: $0) }
        }
        return Self.sorted(filtered, by: sort)
    }

    private var searchTerms: [String] {
        searchText.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func item(_ item: SoundpackLibraryItem, matches term: String) -> Bool {
        [item.displayName, item.soundpack.name, item.brand, item.author].contains {
            $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    static func sorted(_ items: [SoundpackLibraryItem], by sort: Sort) -> [SoundpackLibraryItem] {
        items.sorted { lhs, rhs in
            switch sort {
            case .name:
                break
            case .recentlyUsed:
                switch (lhs.lastUsed, rhs.lastUsed) {
                case let (l?, r?) where l != r: return l > r
                case (.some, nil): return true
                case (nil, .some): return false
                default: break
                }
            case .brand:
                if let order = compare(lhs.brand, rhs.brand) { return order }
                if let order = compare(lhs.author, rhs.author) { return order }
            }
            if let order = compare(lhs.displayName, rhs.displayName) { return order }
            // Stable for equal names
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Finder-like order (numbers by value, case-insensitive); nil when equal
    private static func compare(_ lhs: String, _ rhs: String) -> Bool? {
        switch lhs.localizedStandardCompare(rhs) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return nil
        }
    }

    /// Packs used before, most recent first
    static func recent(_ items: [SoundpackLibraryItem], limit: Int) -> [SoundpackLibraryItem] {
        Array(sorted(items.filter { $0.lastUsed != nil }, by: .recentlyUsed).prefix(max(limit, 0)))
    }
}
