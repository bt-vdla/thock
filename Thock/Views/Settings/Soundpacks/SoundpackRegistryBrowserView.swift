import SwiftUI

/// "Get more": the Thock registry's packs of one category, installed ones first and marked,
/// with install and uninstall
struct SoundpackRegistryBrowserView: View {
    @ObservedObject var service: SoundpackRegistryService
    let category: SoundpackLibraryQuery.CategoryFilter

    private var isMouse: Bool { category == .mouse }

    private var entries: [SoundpackRegistryEntry] {
        let all = isMouse ? service.mouseEntries : service.keyboardEntries
        let installed = all.filter { service.installedIds.contains($0.id) }
        let available = all.filter { !service.installedIds.contains($0.id) }
        return installed + available
    }

    var body: some View {
        SettingsSectionView(title: L10n.soundpackGetMore, trailing: {
            Button { Task { await service.fetchManifest() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(isMouse ? L10n.refreshMouseSoundpacks : L10n.refreshKeyboardSoundpacks))
            .help(isMouse ? L10n.refreshMouseSoundpacks : L10n.refreshKeyboardSoundpacks)
            .disabled(service.isLoading)
        }) {
            let entries = entries
            if entries.isEmpty {
                statusRow
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    SoundpackRegistryRowView(
                        entry: entry,
                        isInstalled: service.installedIds.contains(entry.id),
                        isDownloading: service.downloadingIds.contains(entry.id),
                        isLast: index == entries.count - 1,
                        onInstall: { Task { await service.install(entry) } },
                        onUninstall: { service.uninstall(entry) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        if service.isLoading {
            SettingsRowView(
                title: L10n.soundpackFetching,
                subtitle: nil,
                control: AnyView(ProgressView().controlSize(.small).scaleEffect(0.8)),
                isLast: true
            )
        } else if service.errorMessage != nil {
            SettingsRowView(
                title: L10n.soundpackFetchFailed,
                subtitle: nil,
                control: AnyView(
                    Button(L10n.soundpackRetry) { Task { await service.fetchManifest() } }
                        .controlSize(.small)
                        .accessibilityLabel(Text(isMouse ? L10n.retryLoadingMouseSoundpacks : L10n.retryLoadingKeyboardSoundpacks))
                ),
                isLast: true
            )
        } else {
            SettingsRowView(
                title: L10n.soundpackNoneAvailable,
                subtitle: nil,
                control: AnyView(EmptyView()),
                isLast: true
            )
        }
    }
}

// MARK: - Row View

private struct SoundpackRegistryRowView: View {
    let entry: SoundpackRegistryEntry
    let isInstalled: Bool
    let isDownloading: Bool
    let isLast: Bool
    let onInstall: () -> Void
    let onUninstall: () -> Void

    var body: some View {
        SettingsRowView(
            title: entry.metadata.name,
            subtitle: "\(entry.metadata.brand) · \(L10n.soundpackByAuthor(entry.metadata.author)) · \(formattedSize)",
            control: AnyView(actionControl),
            isLast: isLast
        )
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(entry.download.size), countStyle: .file)
    }

    @ViewBuilder
    private var actionControl: some View {
        if isDownloading {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .frame(width: 22, height: 22)
        } else if isInstalled {
            HStack(spacing: 8) {
                Label(L10n.soundpackInstalled, systemImage: "checkmark")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Button(action: onUninstall) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.secondary.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.removeSoundpack(entry.metadata.name)))
                .help(L10n.removeSoundpack(entry.metadata.name))
            }
        } else {
            Button(action: onInstall) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 20))
                    .foregroundColor(.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.installSoundpack(entry.metadata.name)))
            .help(L10n.installSoundpack(entry.metadata.name))
        }
    }
}
