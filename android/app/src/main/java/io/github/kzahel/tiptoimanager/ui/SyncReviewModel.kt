package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.PenPlan
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.PlanState
import io.github.kzahel.tiptoimanager.hasInstallSpace
import io.github.kzahel.tiptoimanager.sameSelection

/*
 * Immutable input for the additive multi-pen Sync Review. No Compose imports (JVM-tested by
 * SyncReviewModelTest). The diff is `PenPlan.create(profile, targets)`; Sync is enabled only for
 * the verified live pen of this exact profile, with no conflicts and enough free space.
 */

/** The pen plugged in right now, as reported by the live session (never a saved inventory). */
data class LivePen(val identityKey: String, val fingerprint: String, val freeBytes: Long?)

/** Why Sync is disabled; [NONE] means the filled Sync button is enabled. */
enum class SyncBlock {
    NONE, DEMO, NOTHING_TO_ADD, OFFLINE, OTHER_PEN_CONNECTED, NOT_SELECTED, UNVERIFIED_SERIAL,
    SESSION_CHANGED, CONFLICTS, NOT_ENOUGH_SPACE, BUSY,
}

enum class SyncConflictReason {
    /** A different file with this name (other version, size or an unreadable header) is on the pen. */
    FILENAME_ON_PEN,
    /** The pen has this title under its older Latin-1 spelling with a different ID or size. */
    LEGACY_FILENAME_ON_PEN,
    /** Two selected versions want the same filename. */
    COMPETING_SELECTION,
}

data class SyncAddition(
    val filename: String,
    val audioId: Int,
    val title: String,
    val sizeBytes: Long,
    /** A verified phone copy exists, so no download is needed. */
    val readyOffline: Boolean,
    /** Other catalog files use this audio ID (companions need explicit selection). */
    val sharesAudioId: Boolean,
)

data class SyncConflict(val filename: String, val audioId: Int, val title: String, val reason: SyncConflictReason)

data class SyncReviewModel(
    val profileId: String,
    val penName: String,
    /** This profile's pen is the one plugged in right now. */
    val connected: Boolean,
    val lastSeen: Long,
    val additions: List<SyncAddition>,
    val presentCount: Int,
    val conflicts: List<SyncConflict>,
    /** Files on the pen that are not part of this selection; sync never touches them. */
    val extraFileCount: Int,
    val totalBytes: Long,
    val freeBytes: Long?,
    /** Free space covers the additions plus the 1 MiB write margin; `true` when free space is unknown. */
    val fits: Boolean,
    val block: SyncBlock,
    val plan: PenPlan,
) {
    val canSync: Boolean get() = block == SyncBlock.NONE
    val missingDownloads: Int get() = additions.count { !it.readyOffline }
}

/**
 * Builds the review for [profile]. [live] is the currently connected pen (any identity), and
 * [selectedProfileId] the app's viewed profile: writes are bound to the viewed profile, its serial
 * identity and the live session fingerprint, so any mismatch disables Sync with a reason.
 */
fun buildSyncReviewModel(
    profile: PenProfile,
    targets: List<CatalogEntry>,
    selectedProfileId: String?,
    live: LivePen?,
    catalog: List<CatalogEntry>,
    cached: (CatalogEntry) -> Boolean,
    title: (CatalogEntry) -> String,
    canQueueTransfer: Boolean,
    demoMode: Boolean,
): SyncReviewModel {
    val plan = PenPlan.create(profile, targets)
    val connected = live != null && live.identityKey == profile.identity.key
    val additions = plan.additions.map { entry ->
        SyncAddition(
            filename = entry.filename,
            audioId = entry.id,
            title = title(entry),
            sizeBytes = entry.size,
            readyOffline = cached(entry),
            sharesAudioId = catalog.any { it.id == entry.id && !it.filename.equals(entry.filename, true) },
        )
    }
    val conflicts = plan.items.filter { it.state == PlanState.CONFLICT }.map { item ->
        val entry = item.entry
        val reason = when {
            targets.any { !sameSelection(it, entry) && (entry.occupiesDestination(it.filename) || it.occupiesDestination(entry.filename)) } ->
                SyncConflictReason.COMPETING_SELECTION
            profile.files.any { it.name.equals(entry.filename, true) } -> SyncConflictReason.FILENAME_ON_PEN
            else -> SyncConflictReason.LEGACY_FILENAME_ON_PEN
        }
        SyncConflict(entry.filename, entry.id, title(entry), reason)
    }
    val extra = profile.files.count { file -> targets.none { it.matchesFile(file.name, file.id) } }
    val free = if (connected) live?.freeBytes else profile.free
    val fits = additions.isEmpty() || hasInstallSpace(free, plan.bytes)
    val block = when {
        demoMode -> SyncBlock.DEMO
        additions.isEmpty() && conflicts.isEmpty() -> SyncBlock.NOTHING_TO_ADD
        live == null -> SyncBlock.OFFLINE
        !connected -> SyncBlock.OTHER_PEN_CONNECTED
        selectedProfileId != profile.id -> SyncBlock.NOT_SELECTED
        !profile.identity.hasSerial -> SyncBlock.UNVERIFIED_SERIAL
        live.fingerprint != plan.fingerprint -> SyncBlock.SESSION_CHANGED
        conflicts.isNotEmpty() -> SyncBlock.CONFLICTS
        additions.isEmpty() -> SyncBlock.NOTHING_TO_ADD
        !fits -> SyncBlock.NOT_ENOUGH_SPACE
        !canQueueTransfer -> SyncBlock.BUSY
        else -> SyncBlock.NONE
    }
    return SyncReviewModel(
        profileId = profile.id,
        penName = profile.name,
        connected = connected,
        lastSeen = profile.lastSeen,
        additions = additions,
        presentCount = plan.items.count { it.state == PlanState.PRESENT },
        conflicts = conflicts,
        extraFileCount = extra,
        totalBytes = plan.bytes,
        freeBytes = free,
        fits = fits,
        block = block,
        plan = plan,
    )
}
