import SwiftUI

/// Settings → Soundpacks: the installed library (search, filter, sort, import, and per-pack
/// use, preview, favourite, hide, rename, reveal, licence and delete), then "Get more" from
/// the registry and the soundpack folder links.
struct SoundpacksSettingsView: View {
    @StateObject private var library = SoundpackLibraryStore()
    @StateObject private var service = SoundpackRegistryService()

    @State private var category: SoundpackLibraryQuery.CategoryFilter = .keyboard
    @State private var searchText = ""
    @State private var filter: SoundpackLibraryFilter = .all
    @State private var sort: SoundpackLibraryQuery.Sort = .name

    @State private var importSummary: SoundpackImportSummary?
    @State private var isDropTargeted = false

    @State private var renaming: SoundpackLibraryItem?
    @State private var renameText = ""
    @State private var deleting: SoundpackLibraryItem?
    @State private var licenseItem: SoundpackLibraryItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SoundpackLibraryToolbarView(
                    category: $category,
                    searchText: $searchText,
                    filter: $filter,
                    sort: $sort,
                    isImporting: library.isImporting,
                    onImport: { importURLs(SoundpackImportPicker.chooseURLs()) }
                )

                SoundpackImportBannerView(
                    progress: library.importProgress,
                    summary: importSummary,
                    displayName: { library.item(id: $0)?.displayName },
                    onImportAnyway: importDuplicatesAnyway,
                    onDismiss: { importSummary = nil }
                )

                librarySection

                SoundpackRegistryBrowserView(service: service, category: category)

                folderSection
            }
            .padding([.leading, .trailing, .bottom], 20)
        }
        .ignoresSafeArea(edges: .top)
        .task {
            await service.fetchManifest()
        }
        .onReceive(NotificationCenter.default.publisher(for: .soundpackLibraryDidChange)) { _ in
            service.refreshInstalledIds()
            service.refreshCustomSoundpacks()
        }
        .onAppear(perform: handleImportRequest)
        .onReceive(NotificationCenter.default.publisher(for: .soundpackImportRequested)) { _ in
            handleImportRequest()
        }
        .alert(L10n.soundpackRename, isPresented: isPresented($renaming)) {
            TextField(renaming?.soundpack.name ?? "", text: $renameText)
            Button(L10n.soundpackRename) {
                if let item = renaming { library.rename(item, to: renameText) }
                renaming = nil
            }
            Button(L10n.cancel, role: .cancel) { renaming = nil }
        } message: {
            Text(L10n.soundpackRenameMessage(renaming?.soundpack.name ?? ""))
        }
        .alert(deleting.map { L10n.soundpackDeleteTitle($0.displayName) } ?? "", isPresented: isPresented($deleting)) {
            Button(L10n.soundpackDelete, role: .destructive) {
                if let item = deleting { Task { await library.delete(item) } }
                deleting = nil
            }
            Button(L10n.cancel, role: .cancel) { deleting = nil }
        } message: {
            Text(deleting?.source == .registry ? L10n.soundpackDeleteRegistryMessage : L10n.soundpackDeleteTrashMessage)
        }
        .alert(licenseItem?.displayName ?? "", isPresented: isPresented($licenseItem)) {
            if let url = licenseURL {
                Button(L10n.soundpackOpenLicense) {
                    NSWorkspace.shared.open(url)
                    licenseItem = nil
                }
            }
            Button(L10n.soundpackDismiss, role: .cancel) { licenseItem = nil }
        } message: {
            Text(SoundpackLibraryRowView.licenseText(licenseItem.flatMap(library.license(for:))))
        }
        .alert(library.lastError ?? "", isPresented: Binding(
            get: { library.lastError != nil && !library.isImporting },
            set: { if !$0 { library.lastError = nil } }
        )) {
            Button(L10n.soundpackDismiss, role: .cancel) { library.lastError = nil }
        }
    }

    // MARK: - Library

    private var visibleItems: [SoundpackLibraryItem] {
        let query = SoundpackLibraryQuery(searchText: searchText, category: category, sort: sort)
        return filter.applied(to: query).apply(to: library.items)
    }

    private var librarySection: some View {
        let items = visibleItems
        return SettingsSectionView(title: L10n.soundpackLibrary) {
            if items.isEmpty {
                SettingsRowView(
                    title: library.items.contains { $0.category == category.rawValue }
                        ? L10n.soundpackNoMatches
                        : L10n.soundpackLibraryEmpty,
                    subtitle: L10n.soundpackDropHint,
                    control: AnyView(EmptyView()),
                    isLast: true
                )
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    SoundpackLibraryRowView(
                        item: item,
                        isCurrent: library.isCurrent(item),
                        license: library.license(for: item),
                        isLast: index == items.count - 1,
                        actions: rowActions
                    )
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor, lineWidth: 2)
                .opacity(isDropTargeted ? 1 : 0)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            Task {
                let urls = await SoundpackImportPicker.fileURLs(from: providers)
                importURLs(urls)
            }
            return true
        }
    }

    private var rowActions: SoundpackLibraryRowActions {
        SoundpackLibraryRowActions(
            use: { library.select($0) },
            preview: { library.preview($0) },
            toggleFavorite: { library.toggleFavorite($0) },
            setHidden: { library.setHidden($0, for: $1) },
            rename: { item in
                renameText = item.displayName
                renaming = item
            },
            reveal: { library.revealInFinder($0) },
            showLicense: { licenseItem = $0 },
            delete: { deleting = $0 }
        )
    }

    private var folderSection: some View {
        SettingsSectionView(title: L10n.explore) {
            SettingsRowView(
                title: L10n.soundpackDirectory,
                subtitle: nil,
                control: AnyView(
                    Button(action: {
                        CustomSoundpackHelper.openCustomSoundpackDirectory()
                    }) {
                        HStack(spacing: 4) {
                            Text(L10n.open)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)

                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(L10n.open) \(L10n.soundpackDirectory)"))
                ),
                isLast: false
            )
            SettingsLinkRowView(
                title: L10n.soundpackCreationGuide,
                url: "https://thockapp.com/docs/\(AppInfoHelper.appVersion)/features/custom-soundpacks",
                showDivider: false
            )
        }
    }

    // MARK: - Import

    private func importURLs(_ urls: [URL], force: Bool = false, completion: ((SoundpackImportSummary) -> Void)? = nil) {
        guard !urls.isEmpty, !library.isImporting else { return }
        let candidates = SoundpackImportCandidates(urls)
        Task {
            var results: [Result<SoundpackImportResult, Error>] = []
            if !candidates.accepted.isEmpty {
                results = await library.importPacks(from: candidates.accepted, force: force)
            }
            // Failures are listed in the summary, not in a separate alert
            library.lastError = nil
            let summary = SoundpackImportSummary(urls: candidates.accepted, results: results, rejected: candidates.rejected)
            if let completion {
                completion(summary)
            } else {
                importSummary = summary
            }
        }
    }

    /// Runs an import asked for from the menu bar. Deferred a turn so the open panel does
    /// not run modally inside a view update.
    private func handleImportRequest() {
        guard SoundpackImportRequest.take() else { return }
        DispatchQueue.main.async {
            importURLs(SoundpackImportPicker.chooseURLs())
        }
    }

    private func importDuplicatesAnyway() {
        guard let current = importSummary else { return }
        importURLs(current.duplicates.map(\.url), force: true) { forced in
            importSummary = current.resolvingDuplicates(with: forced)
        }
    }

    private var licenseURL: URL? {
        guard let item = licenseItem,
              let string = library.license(for: item)?.url.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }

    /// A Bool binding that is true while `item` is set and clears it when dismissed
    private func isPresented<Item>(_ item: Binding<Item?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

#Preview("Settings/Soundpacks") {
    SoundpacksSettingsView()
        .frame(width: 500, height: 500)
}
