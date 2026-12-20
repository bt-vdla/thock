import SwiftUI

/// Keyboard / Mouse switch, search, filter and sort menus and the Import button above the
/// soundpack library
struct SoundpackLibraryToolbarView: View {
    @Binding var category: SoundpackLibraryQuery.CategoryFilter
    @Binding var searchText: String
    @Binding var filter: SoundpackLibraryFilter
    @Binding var sort: SoundpackLibraryQuery.Sort
    let isImporting: Bool
    let onImport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L10n.soundpacks, selection: $category) {
                Text(L10n.keyboard).tag(SoundpackLibraryQuery.CategoryFilter.keyboard)
                Text(L10n.mouse).tag(SoundpackLibraryQuery.CategoryFilter.mouse)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                searchField
                filterMenu
                sortMenu
                Button(L10n.soundpackImportButton, action: onImport)
                    .controlSize(.small)
                    .disabled(isImporting)
            }
        }
        .padding(.top, 20)
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            TextField(L10n.soundpackSearch, text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .accessibilityLabel(Text(L10n.soundpackSearch))
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.soundpackClearSearch))
                .help(L10n.soundpackClearSearch)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }

    private var filterMenu: some View {
        Menu {
            Picker(L10n.soundpackFilter, selection: $filter) {
                ForEach(SoundpackLibraryFilter.allCases) { filter in
                    Text(Self.title(for: filter)).tag(filter)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: filter == .all
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(L10n.soundpackFilter))
        .accessibilityValue(Text(Self.title(for: filter)))
        .help("\(L10n.soundpackFilter): \(Self.title(for: filter))")
    }

    private var sortMenu: some View {
        Menu {
            Picker(L10n.soundpackSort, selection: $sort) {
                ForEach(SoundpackLibraryQuery.Sort.allCases, id: \.self) { sort in
                    Text(Self.title(for: sort)).tag(sort)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(L10n.soundpackSort))
        .accessibilityValue(Text(Self.title(for: sort)))
        .help("\(L10n.soundpackSort): \(Self.title(for: sort))")
    }

    static func title(for filter: SoundpackLibraryFilter) -> String {
        switch filter {
        case .all: return L10n.soundpackFilterAll
        case .favorites: return L10n.soundpackFilterFavorites
        case .registry: return L10n.soundpackFilterRegistry
        case .imported: return L10n.soundpackFilterImported
        case .folder: return L10n.soundpackFilterFolder
        case .hidden: return L10n.soundpackFilterHidden
        }
    }

    static func title(for sort: SoundpackLibraryQuery.Sort) -> String {
        switch sort {
        case .name: return L10n.soundpackSortName
        case .recentlyUsed: return L10n.soundpackSortRecent
        case .brand: return L10n.soundpackSortBrand
        }
    }
}
