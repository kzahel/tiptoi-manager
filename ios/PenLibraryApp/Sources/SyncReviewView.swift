import PenLibraryCore
import SwiftUI

public struct SyncReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public let profileId: String

    public init(profileId: String) {
        self.profileId = profileId
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState
        let profile = state.knownProfiles.first(where: { $0.id == profileId })

        ScrollView {
            if let profile {
                let plan = model.currentPlan(for: profile)
                let presentCount = plan.items.filter { $0.state == .present }.count
                let conflicts = plan.items.filter { $0.state == .conflict }
                let downloadsNeeded = plan.additions.filter { !model.phone.isCached($0, demoMode: state.demoMode) }.count
                let blockedReason = resolveBlockedReason(profile: profile, plan: plan, state: state)
                let canSync = blockedReason == nil && !plan.additions.isEmpty

                VStack(alignment: .leading, spacing: 14) {
                    // Summary card
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.plural("sync_additions_summary", plan.additions.count, l10n.formatBytes(plan.bytes)))
                            .font(.headline)
                            .foregroundStyle(palette.onSurface)
                        if let free = state.viewedPen?.free ?? profile.free {
                            Text(l10n.f("sync_space_line_1_s_2_s", l10n.formatBytes(plan.bytes), l10n.formatBytes(free)))
                                .font(.subheadline)
                                .foregroundStyle(palette.onSurfaceVariant)
                        } else {
                            Text(l10n.f("sync_space_unknown_1_s", l10n.formatBytes(plan.bytes)))
                                .font(.subheadline)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                        if downloadsNeeded == 0 && !plan.additions.isEmpty {
                            Text(l10n.s("sync_ready_offline_all"))
                                .font(.caption)
                                .foregroundStyle(palette.success)
                        } else if downloadsNeeded > 0 {
                            Text(l10n.plural("sync_downloads_needed", downloadsNeeded))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if let blockedReason {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "hand.raised.fill")
                                .foregroundStyle(palette.onSecondaryContainer)
                            Text(blockedReason)
                                .font(.subheadline)
                                .foregroundStyle(palette.onSecondaryContainer)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.secondaryContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityIdentifier("sync.blockedCard")
                    }

                    // Primary Sync button
                    if !plan.additions.isEmpty {
                        Button {
                            if let target = model.capturePenTarget() {
                                _ = model.syncPen(plan: plan, target: target)
                            } else {
                                _ = model.syncPen(plan: plan)
                            }
                        } label: {
                            Text(l10n.plural("sync_button", plan.additions.count))
                                .fontWeight(.semibold)
                                .foregroundStyle(canSync ? palette.onPrimary : palette.onSurfaceVariant)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                        .controlSize(.large)
                        .disabled(!canSync)
                        .accessibilityIdentifier("sync.confirmButton")
                    }

                    // Additions list
                    if !plan.additions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l10n.s("sync_additions"))
                                .font(.headline)
                                .foregroundStyle(palette.onSurface)
                            ForEach(plan.additions, id: \.cacheKey) { entry in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.displayTitle(filename: entry.filename, audioId: entry.id, entry: entry))
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(palette.onSurface)
                                        Text(l10n.formatBytes(entry.size))
                                            .font(.caption)
                                            .foregroundStyle(palette.onSurfaceVariant)
                                    }
                                    Spacer()
                                    if model.phone.isCached(entry, demoMode: state.demoMode) {
                                        StatusBadge(l10n.s("lib_badge_backup"), tone: .success)
                                    }
                                }
                                .padding(10)
                                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }

                    // Conflicts (refused, never overwritten)
                    if !conflicts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l10n.s("sync_conflicts"))
                                .font(.headline)
                                .foregroundStyle(palette.error)
                            ForEach(conflicts, id: \.entry.cacheKey) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(model.displayTitle(filename: item.entry.filename, audioId: item.entry.id, entry: item.entry))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.onErrorContainer)
                                    Text(l10n.s(item.languageConflict ? "ios_sync_audio_language_conflict" : "sync_conflict_filename"))
                                        .font(.caption)
                                        .foregroundStyle(palette.onErrorContainer)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.errorContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }

                    if presentCount > 0 {
                        Text(l10n.plural("sync_already_installed", presentCount))
                            .font(.footnote)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }

                    // Additive safety note
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.s("sync_extra_safe_title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                        Text(l10n.s("sync_extra_safe_none"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
            }
        }
        .background(palette.background)
        .navigationTitle(l10n.s("ios_sync_review_title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func resolveBlockedReason(profile: PenProfile, plan: PenPlan, state: PenSessionState) -> String? {
        let name = model.displayName(for: profile)
        if state.demoMode {
            return l10n.s("sync_blocked_demo")
        }
        if model.transferSnapshot.isBusy {
            return l10n.s("sync_blocked_busy")
        }
        if state.selectedProfileId != profile.id {
            return l10n.f("sync_blocked_not_selected_1_s", name)
        }
        guard let live = state.displayConnection else {
            return l10n.f("sync_blocked_offline_1_s", name)
        }
        if live.identity.key != profile.identity.key {
            return l10n.f("sync_blocked_other_pen_1_s", name)
        }
        if !live.identity.hasSerial {
            return l10n.s("sync_blocked_unverified")
        }
        if live.fingerprint != profile.fingerprint {
            return l10n.s("sync_blocked_session_changed")
        }
        if plan.conflicts > 0 {
            return l10n.s("sync_blocked_conflicts")
        }
        if !hasInstallSpace(free: live.free, size: plan.bytes) {
            return l10n.f("sync_blocked_space_1_s", name)
        }
        return nil
    }
}
