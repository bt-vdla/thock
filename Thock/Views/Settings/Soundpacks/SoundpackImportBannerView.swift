import SwiftUI

/// Progress while packs import, then what happened: imported packs, duplicates (with
/// "Import anyway"), files that failed or aren't packs, and sounds left out of imported packs
struct SoundpackImportBannerView: View {
    let progress: SoundpackLibraryStore.ImportProgress?
    let summary: SoundpackImportSummary?
    /// The library's name for a pack, so duplicates show a renamed pack by its new name
    let displayName: (UUID) -> String?
    let onImportAnyway: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        if let progress {
            progressView(progress)
        } else if let summary, !summary.isEmpty {
            summaryView(summary)
        }
    }

    private func progressView(_ progress: SoundpackLibraryStore.ImportProgress) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
                .frame(maxWidth: 160)
            Text(L10n.soundpackImporting(min(progress.completed + 1, progress.total), of: progress.total))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.05)))
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }

    private func summaryView(_ summary: SoundpackImportSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    if !summary.imported.isEmpty {
                        group(L10n.soundpackFilterImported, icon: "checkmark.circle.fill", color: .green,
                              lines: summary.imported.map(\.name))
                    }
                    if !summary.duplicates.isEmpty {
                        group(L10n.soundpackImportSummaryDuplicates, icon: "square.on.square", color: .orange,
                              lines: summary.duplicates.map {
                                  L10n.soundpackDuplicateOf($0.file, existing: displayName($0.existingId) ?? $0.existingName)
                              })
                    }
                    if !summary.failed.isEmpty || !summary.unsupported.isEmpty {
                        group(L10n.soundpackImportSummaryFailed, icon: "exclamationmark.triangle.fill", color: .red,
                              lines: summary.failed.map(L10n.soundpackImportFailed)
                                  + summary.unsupported.map(L10n.soundpackImportUnsupported))
                    }
                    if !summary.skipped.isEmpty {
                        group(L10n.soundpackImportSummarySkipped, icon: "minus.circle", color: .secondary,
                              lines: summary.skipped.map { "\($0.packName): \($0.file.path) (\(Self.reasonText($0.file.reason)))" })
                    }
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.soundpackDismiss))
                .help(L10n.soundpackDismiss)
            }
            if !summary.duplicates.isEmpty {
                Button(L10n.soundpackImportAnyway, action: onImportAnyway)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.05)))
        .padding(.top, 10)
    }

    /// At most this many lines per group, then "…", so a big import can't fill the window
    private static let maxLines = 8

    private func group(_ title: String, icon: String, color: Color, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(title).font(.system(size: 12, weight: .semibold))
            } icon: {
                Image(systemName: icon).foregroundColor(color)
            }
            ForEach(Array(lines.prefix(Self.maxLines).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .padding(.leading, 20)
            }
            if lines.count > Self.maxLines {
                Text("…")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.leading, 20)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func reasonText(_ reason: SoundpackImportSkippedFile.Reason) -> String {
        switch reason {
        case .missing: return L10n.soundpackSkippedMissing
        case .undecodable: return L10n.soundpackSkippedUndecodable
        case .unsafePath: return L10n.soundpackSkippedUnsafePath
        case .silent: return L10n.soundpackSkippedSilent
        case .outOfRange: return L10n.soundpackSkippedOutOfRange
        }
    }
}
