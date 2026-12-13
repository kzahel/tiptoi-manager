import PenLibraryCore
import SwiftUI

public struct PenStorageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    private struct PendingPenRemoval: Identifiable, Sendable {
        let id: String
        let file: PenVolumeFile
        let title: String
        let target: PenConfirmationTarget
    }

    @State private var sort: PenSort = .largest
    @State private var pendingRemoval: PendingPenRemoval?

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState
        let profile = state.viewedProfile
        let livePen = state.viewedPen
        let isConnected = livePen != nil
        let files: [SavedPenFile] = livePen?.files.map { $0.toSavedPenFile() } ?? profile?.files ?? []
        let free = livePen?.free ?? profile?.free
        let total = livePen?.total ?? profile?.totalBytes
        let summary = summarizePenStorage(freeBytes: free, audioBytes: files.reduce(0) { $0 + $1.size }, totalBytes: total)

        let sorted = sort.order(
            files,
            title: { file in
                let entry = model.library.catalogEntry(filename: file.name, id: file.id)
                return model.displayTitle(filename: file.name, audioId: file.id, entry: entry)
            },
            size: { $0.size },
            date: { $0.modifiedAt }
        )

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                // Storage summary card
                VStack(alignment: .leading, spacing: 10) {
                    if let free = summary.freeBytes {
                        Text(l10n.f("ui_1_s_free", l10n.formatBytes(free)))
                            .font(.title2.weight(.bold))
                            .foregroundStyle(palette.onSurface)
                    } else {
                        Text(l10n.s("pen_capacity_unknown"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.onSurface)
                    }
                    if let languageLabel = l10n.penLanguageLabel(livePen?.identity.language ?? profile?.identity.language) {
                        Text(languageLabel)
                            .font(.subheadline)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    if let free = summary.freeBytes, let total = summary.totalBytes, total > 0 {
                        ProgressView(value: Double(max(0, total - free)), total: Double(total))
                            .tint(palette.primary)
                        HStack {
                            if let pct = summary.percentFree {
                                Text(l10n.f("pen_percent_available_1_d", pct))
                            }
                            Spacer()
                            Text(l10n.f("pen_of_total_1_s", l10n.formatBytes(total)))
                        }
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .padding(16)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Honest file-dates note (HARD INVARIANT: never claim LRU playback history)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(palette.tertiary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.s("pen_honest_dates_title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                        Text(l10n.s("pen_honest_dates"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.tertiaryContainer.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("penStorage.honestDatesNote")

                if !isConnected, let profile {
                    Text(l10n.f("pen_connect_to_remove_1_s", model.displayName(for: profile)))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                // Sort Picker
                HStack {
                    if let profile {
                        Text(l10n.f("pen_titles_on_1_s", model.displayName(for: profile)))
                            .font(.headline)
                            .foregroundStyle(palette.onSurface)
                    }
                    Spacer()
                    Picker(l10n.s("ios_sort"), selection: $sort) {
                        Text(l10n.s("pen_sort_largest")).tag(PenSort.largest)
                        Text(l10n.s("pen_sort_oldest_long")).tag(PenSort.oldest)
                        Text(l10n.s("label_title")).tag(PenSort.title)
                    }
                    .pickerStyle(.menu)
                }

                ForEach(sorted, id: \.self) { file in
                    storageFileRow(file: file, livePen: livePen, palette: palette)
                }
            }
            .padding(16)
        }
        .background(palette.background)
        .navigationTitle(l10n.s("ios_pen_storage_title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pendingRemoval) { pending in
            DestructiveConfirmSheet(
                title: l10n.f("ios_remove_from_pen_title_1_s", pending.target.profileDisplayName),
                message: l10n.f("pen_remove_body_1_s_2_s_3_s", pending.title, l10n.formatBytes(pending.file.size), ""),
                confirmLabel: l10n.s("ios_remove_button"),
                confirmIdentifier: "penStorage.confirmRemove"
            ) {
                model.removeFromPen(file: pending.file, target: pending.target)
            }
        }
        .onChange(of: model.sessionState.connectionEpoch) { _, _ in
            if let pending = pendingRemoval, !model.isConfirmationTargetValid(pending.target) {
                pendingRemoval = nil
            }
        }
        .onChange(of: model.sessionState.selectedProfileId) { _, _ in
            if let pending = pendingRemoval, !model.isConfirmationTargetValid(pending.target) {
                pendingRemoval = nil
            }
        }
        .onChange(of: model.sessionState.demoMode) { _, _ in
            if let pending = pendingRemoval, !model.isConfirmationTargetValid(pending.target) {
                pendingRemoval = nil
            }
        }
    }

    private func storageFileRow(file: SavedPenFile, livePen: PenVolumeSnapshot?, palette: PenPalette) -> some View {
        let entry = model.library.catalogEntry(filename: file.name, id: file.id)
        let title = model.displayTitle(filename: file.name, audioId: file.id, entry: entry)
        let isRemovable = BookActions.removable(filename: file.name, id: file.id)
        let liveFile = livePen?.files.first(where: { $0.name == file.name && $0.id == file.id })

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onSurface)
                HStack(spacing: 6) {
                    Text(l10n.formatBytes(file.size))
                    if let mod = file.modifiedAt {
                        Text("·")
                        Text(l10n.f("pen_file_date_1_s", l10n.formatDate(mod)))
                    }
                }
                .font(.caption)
                .foregroundStyle(palette.onSurfaceVariant)
            }
            Spacer(minLength: 8)
            if !isRemovable {
                StatusBadge(l10n.s("pen_protected"), systemImage: "lock.shield.fill", tone: .neutral)
                    .accessibilityIdentifier("penStorage.protected.\(file.name)")
            } else {
                Button(l10n.s("ios_remove_button"), role: .destructive) {
                    if let liveFile, let target = model.capturePenTarget() {
                        pendingRemoval = PendingPenRemoval(
                            id: liveFile.docId,
                            file: liveFile,
                            title: title,
                            target: target
                        )
                    } else if model.sessionState.demoMode {
                        model.showDemoReadOnlyNotice()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(liveFile == nil)
                .accessibilityIdentifier("penStorage.remove.\(file.name)")
            }
        }
        .padding(12)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
