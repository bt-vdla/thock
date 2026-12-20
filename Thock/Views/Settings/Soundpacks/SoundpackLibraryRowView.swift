import SwiftUI

/// What a library row can ask for; the settings view owns the dialogs and the store
struct SoundpackLibraryRowActions {
    var use: (SoundpackLibraryItem) -> Void
    var preview: (SoundpackLibraryItem) -> Void
    var toggleFavorite: (SoundpackLibraryItem) -> Void
    var setHidden: (Bool, SoundpackLibraryItem) -> Void
    var rename: (SoundpackLibraryItem) -> Void
    var reveal: (SoundpackLibraryItem) -> Void
    var showLicense: (SoundpackLibraryItem) -> Void
    var delete: (SoundpackLibraryItem) -> Void
}

/// One installed pack: use/selected state, name, brand · author, source badge, preview and
/// favourite buttons, licence tooltip and a context menu with everything else.
/// Double-click uses the pack.
struct SoundpackLibraryRowView: View {
    let item: SoundpackLibraryItem
    let isCurrent: Bool
    let license: License?
    let isLast: Bool
    let actions: SoundpackLibraryRowActions

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                useButton
                details
                Spacer(minLength: 4)
                previewButton
                favoriteButton
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isCurrent ? Color.accentColor.opacity(0.1) : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { actions.use(item) }
            .help(Self.licenseText(license))
            .contextMenu { contextMenu }

            if !isLast {
                Divider().padding(.horizontal, 10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: - Parts

    private var useButton: some View {
        Button { actions.use(item) } label: {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundColor(isCurrent ? .accentColor : .secondary.opacity(0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(isCurrent ? L10n.soundpackInUse(item.displayName) : L10n.soundpackUseNamed(item.displayName)))
        .help(isCurrent ? L10n.soundpackInUse(item.displayName) : L10n.soundpackUse)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(item.displayName)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(item.isHidden ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                SoundpackSourceBadge(source: item.source)
                if item.isHidden {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .help(L10n.soundpackFilterHidden)
                        .accessibilityLabel(Text(L10n.soundpackFilterHidden))
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var previewButton: some View {
        Button { actions.preview(item) } label: {
            Image(systemName: "play.circle")
                .font(.system(size: 16))
                .foregroundColor(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L10n.soundpackPreviewNamed(item.displayName)))
        .help(L10n.soundpackPreview)
    }

    private var favoriteButton: some View {
        Button { actions.toggleFavorite(item) } label: {
            Image(systemName: item.isFavorite ? "star.fill" : "star")
                .font(.system(size: 14))
                .foregroundColor(item.isFavorite ? .yellow : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.isFavorite ? L10n.soundpackUnfavorite : L10n.soundpackFavorite))
        .accessibilityValue(Text(item.displayName))
        .help(item.isFavorite ? L10n.soundpackUnfavorite : L10n.soundpackFavorite)
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button(L10n.soundpackUse) { actions.use(item) }
            .disabled(isCurrent)
        Button(L10n.soundpackPreview) { actions.preview(item) }
        Divider()
        Button(item.isFavorite ? L10n.soundpackUnfavorite : L10n.soundpackFavorite) { actions.toggleFavorite(item) }
        Button(item.isHidden ? L10n.soundpackUnhide : L10n.soundpackHide) { actions.setHidden(!item.isHidden, item) }
        Button(L10n.soundpackRenameEllipsis) { actions.rename(item) }
        Divider()
        Button(L10n.soundpackShowInFinder) { actions.reveal(item) }
        Button(L10n.soundpackShowLicense) { actions.showLicense(item) }
        Divider()
        Button(L10n.soundpackDeleteEllipsis) { actions.delete(item) }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !item.brand.isEmpty { parts.append(item.brand) }
        if !item.author.isEmpty { parts.append(L10n.soundpackByAuthor(item.author)) }
        if item.isRenamed { parts.append(item.soundpack.name) }
        return parts.joined(separator: " · ")
    }

    static func licenseText(_ license: License?) -> String {
        let type = license?.type.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return L10n.soundpackLicense(type.isEmpty ? L10n.soundpackLicenseUnknown : type)
    }
}

/// Where a pack came from: the registry, an import from another app, or the Soundpacks folder
struct SoundpackSourceBadge: View {
    let source: SoundpackSourceKind

    var body: some View {
        Text(Self.title(for: source))
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
            .fixedSize()
    }

    static func title(for source: SoundpackSourceKind) -> String {
        switch source {
        case .registry: return L10n.soundpackFilterRegistry
        case .imported: return L10n.soundpackFilterImported
        case .custom: return L10n.soundpackFilterFolder
        }
    }
}
