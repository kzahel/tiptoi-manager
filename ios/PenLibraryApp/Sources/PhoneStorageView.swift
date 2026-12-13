import PenLibraryCore
import SwiftUI

public struct PhoneStorageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    private struct PendingBackupRestore: Identifiable, Sendable {
        let id: String
        let backup: RemovalBackup
        let title: String
        let target: PenConfirmationTarget
    }

    @State private var confirmClearDownloads = false
    @State private var confirmClearAll = false
    @State private var pendingDeleteBackup: IdentifiableBox<RemovalBackup>?
    @State private var pendingRestoreBackup: PendingBackupRestore?

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let phoneState = model.phoneState
        let sessionState = model.sessionState
        let busy = model.transferSnapshot.isBusy
        let writablePen = sessionState.writablePen

        Form {
            // Retention policy (defaults to Transfer only)
            Section {
                Picker(l10n.s("ios_audio_retention"), selection: Binding(
                    get: { phoneState.audioRetention },
                    set: { model.setAudioRetention($0) }
                )) {
                    Text(l10n.s("label_transfer_only")).tag(AudioRetention.transferOnly)
                    Text(l10n.s("label_keep_downloads")).tag(AudioRetention.keep)
                }
                .pickerStyle(.segmented)
                .disabled(busy)
                .accessibilityIdentifier("phoneStorage.retentionPicker")

                Text(l10n.s("more_retention_sheet_body"))
                    .font(.caption)
                    .foregroundStyle(palette.onSurfaceVariant)
            } header: {
                Text(l10n.s("ios_audio_retention"))
            }

            // Usage summary & cleanup actions
            Section {
                HStack {
                    Text(l10n.s("ui_audio_on_this_phone"))
                    Spacer()
                    Text(l10n.formatBytes(phoneState.audioUsage.total))
                        .fontWeight(.semibold)
                }
                Text(l10n.f(
                    "more_usage_1_s_2_s",
                    l10n.formatBytes(phoneState.audioUsage.downloads),
                    l10n.formatBytes(phoneState.audioUsage.backups)
                ))
                .font(.caption)
                .foregroundStyle(palette.onSurfaceVariant)

                Button {
                    model.clearCoverCache()
                } label: {
                    Label(l10n.s("ios_storage_clear_cache"), systemImage: "photo.stack")
                }
                .disabled(busy)
                .accessibilityIdentifier("phoneStorage.clearCoverCache")

                VStack(alignment: .leading, spacing: 2) {
                    Button(role: .destructive) {
                        confirmClearDownloads = true
                    } label: {
                        Label(l10n.s("ios_clear_downloads"), systemImage: "arrow.down.circle")
                    }
                    .disabled(busy || sessionState.demoMode || phoneState.audioUsage.downloads == 0)
                    .accessibilityIdentifier("phoneStorage.clearDownloads")

                    Text(l10n.s("more_clear_downloads_note"))
                        .font(.caption2)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Button(role: .destructive) {
                        confirmClearAll = true
                    } label: {
                        Label(l10n.s("ios_delete_all_phone_audio"), systemImage: "trash")
                    }
                    .disabled(busy || sessionState.demoMode || phoneState.audioUsage.total == 0)
                    .accessibilityIdentifier("phoneStorage.clearAll")

                    Text(l10n.s("more_clear_all_note"))
                        .font(.caption2)
                        .foregroundStyle(palette.onSurfaceVariant)
                }
            } header: {
                Text(l10n.s("label_phone_storage"))
            }

            // Verified backups list
            Section {
                if phoneState.backups.isEmpty {
                    Text(l10n.s("more_no_backups"))
                        .foregroundStyle(palette.onSurfaceVariant)
                } else {
                    ForEach(phoneState.backups, id: \.directory) { backup in
                        let entry = model.library.catalogEntry(filename: backup.filename, id: backup.audioId)
                        let title = model.displayTitle(filename: backup.filename, audioId: backup.audioId, entry: entry)
                        let alreadyOnPen = writablePen?.files.contains(where: {
                            entry?.occupiesDestination(name: $0.name) ?? ($0.name.lowercased() == backup.filename.lowercased())
                        }) ?? false
                        let languageCollision = model.backupHasLanguageCollision(backup)
                        let canRestore = writablePen != nil && !alreadyOnPen && !languageCollision && !busy && !sessionState.demoMode

                        VStack(alignment: .leading, spacing: 6) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                            Text(l10n.f("more_backup_line_1_s_2_s", l10n.formatBytes(backup.size), l10n.formatDate(backup.savedAt)))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                            if languageCollision {
                                Text(l10n.s("ios_other_audio_language_on_pen"))
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurfaceVariant)
                            }
                            HStack(spacing: 10) {
                                if canRestore {
                                    Button {
                                        if let target = model.capturePenTarget() {
                                            pendingRestoreBackup = PendingBackupRestore(
                                                id: backup.directory.path,
                                                backup: backup,
                                                title: title,
                                                target: target
                                            )
                                        }
                                    } label: {
                                        Text(l10n.s("ios_restore_button"))
                                            .fontWeight(.semibold)
                                            .foregroundStyle(palette.onPrimary)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(palette.primary)
                                    .controlSize(.small)
                                }
                                Button(l10n.s("more_delete_backup"), role: .destructive) {
                                    pendingDeleteBackup = IdentifiableBox(id: backup.directory.path, value: backup)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(busy || sessionState.demoMode)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text(l10n.s("more_backups"))
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.background)
        .navigationTitle(l10n.s("label_phone_storage"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $confirmClearDownloads) {
            DestructiveConfirmSheet(
                title: l10n.s("ios_clear_downloads_confirm_title"),
                message: l10n.s("more_clear_downloads_note"),
                confirmLabel: l10n.s("ios_delete_button"),
                confirmIdentifier: "phoneStorage.confirmClearDownloads"
            ) {
                model.clearPhoneDownloads()
            }
        }
        .sheet(isPresented: $confirmClearAll) {
            DestructiveConfirmSheet(
                title: l10n.s("ios_clear_all_confirm_title"),
                message: l10n.s("more_clear_all_note"),
                confirmLabel: l10n.s("ios_delete_button"),
                confirmIdentifier: "phoneStorage.confirmClearAll"
            ) {
                model.clearAllPhoneAudio()
            }
        }
        .sheet(item: $pendingDeleteBackup) { box in
            let backup = box.value
            let entry = model.library.catalogEntry(filename: backup.filename, id: backup.audioId)
            let title = model.displayTitle(filename: backup.filename, audioId: backup.audioId, entry: entry)
            let detailLine = l10n.f("more_backup_line_1_s_2_s", l10n.formatBytes(backup.size), l10n.formatDate(backup.savedAt))
            DestructiveConfirmSheet(
                title: l10n.s("ios_delete_backup_confirm_title"),
                message: l10n.f("lib_delete_backups_body_1_s", "\(title) (\(detailLine))"),
                confirmLabel: l10n.s("ios_delete_button")
            ) {
                model.deleteBackup(backup)
            }
        }
        .sheet(item: $pendingRestoreBackup) { pending in
            DestructiveConfirmSheet(
                title: l10n.f("ios_backup_restore_confirm_title_1_s", pending.target.profileDisplayName),
                message: l10n.f("ui_1_s_2_s_from_this_phone_s_backup_existing_filenames_are_preserved", pending.title, l10n.formatBytes(pending.backup.size)),
                confirmLabel: l10n.s("ios_restore_button")
            ) {
                model.restoreBackup(pending.backup, target: pending.target)
            }
        }
        .onChange(of: model.sessionState.connectionEpoch) { _, _ in
            if let pending = pendingRestoreBackup, !model.isConfirmationTargetValid(pending.target) {
                pendingRestoreBackup = nil
            }
        }
        .onChange(of: model.sessionState.selectedProfileId) { _, _ in
            if let pending = pendingRestoreBackup, !model.isConfirmationTargetValid(pending.target) {
                pendingRestoreBackup = nil
            }
        }
        .onChange(of: model.sessionState.demoMode) { _, _ in
            if let pending = pendingRestoreBackup, !model.isConfirmationTargetValid(pending.target) {
                pendingRestoreBackup = nil
            }
        }
    }
}
