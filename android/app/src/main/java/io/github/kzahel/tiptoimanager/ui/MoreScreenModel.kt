package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AppLocales
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.AudioUsage
import io.github.kzahel.tiptoimanager.Catalog
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.ThemePreference
import java.util.Locale

/*
 * Immutable input for the More tab. No Compose imports (JVM-tested by MoreScreenModelTest).
 */

/** In-app display language (`UiText` override), independent of the catalog languages. */
enum class AppLanguage(val tag: String) {
    SYSTEM(""), ENGLISH("en"), GERMAN("de"), FRENCH("fr"), ITALIAN("it"), DUTCH("nl"), RUSSIAN("ru");

    companion object {
        /** Accepts `""`, `it`, `it-IT`, or a comma-separated locale list; unknown tags read as [SYSTEM]. */
        fun fromTag(tag: String?): AppLanguage {
            val primary = AppLocales.primary(tag)
            return entries.firstOrNull { it.tag == primary } ?: SYSTEM
        }
    }
}

/** The newest verified backup of one filename and audio ID, with its total revision count. */
data class BackupRow(
    val backup: RemovalBackup,
    val title: String,
    val revisions: Int,
    val totalBytes: Long,
    /** A file with this name is on the connected pen already; restoring would never overwrite it. */
    val onPen: Boolean,
    val canRestore: Boolean,
) {
    val key: String get() = "${backup.filename.lowercase(Locale.ROOT)}#${backup.audioId ?: ""}"
}

data class MoreScreenModel(
    val penProfileId: String? = null,
    val penName: String? = null,
    val penConnected: Boolean = false,
    val autoInstallQueued: Boolean = false,
    val autoInstallTapped: Boolean = true,
    val catalogLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
    /** Play books in any language: adapt foreign `.gme` header languages on install (D22). */
    val adaptForeignLanguageAudio: Boolean = true,
    val appLanguage: AppLanguage = AppLanguage.SYSTEM,
    val theme: ThemePreference = ThemePreference.SYSTEM,
    val retention: AudioRetention = AudioRetention.TRANSFER_ONLY,
    val usage: AudioUsage = AudioUsage(0, 0, 0),
    val backups: List<BackupRow> = emptyList(),
    val demoMode: Boolean = false,
    /** Saves and cleanup wait for running work (the app's single operation worker). */
    val busy: Boolean = false,
    val canInstallCustom: Boolean = false,
    val canForget: Boolean = false,
    val versionName: String = "",
) {
    /** Per-pen automatic loading needs a known (real) pen. */
    val autoLoadingAvailable: Boolean get() = penProfileId != null && !demoMode
    val canEditSettings: Boolean get() = !busy && !demoMode
    val canClearDownloads: Boolean get() = canEditSettings && usage.downloads + usage.temporary > 0
    val canClearAll: Boolean get() = canEditSettings && usage.total > 0
    /** A phone-wide preference; it only affects installs that start after the change. */
    val canChangeLanguageAdaptation: Boolean get() = !demoMode
}

fun buildMoreScreenModel(
    viewed: PenProfile?,
    penConnected: Boolean,
    liveFiles: List<SavedPenFile>,
    catalogLanguages: Set<CatalogLanguage>,
    appLanguageTag: String?,
    theme: ThemePreference,
    retention: AudioRetention,
    usage: AudioUsage,
    backups: List<RemovalBackup>,
    backupTitle: (RemovalBackup) -> String,
    demoMode: Boolean,
    busy: Boolean,
    canQueueTransfer: Boolean,
    versionName: String,
    adaptForeignLanguageAudio: Boolean = true,
): MoreScreenModel {
    val connected = penConnected && viewed != null
    val canWrite = connected && viewed?.identity?.hasSerial == true && !demoMode && canQueueTransfer
    // `backups` is newest first, so the first in each group is its latest revision.
    val rows = if (demoMode) emptyList() else backups.groupBy { it.filename.lowercase(Locale.ROOT) to it.audioId }.values.map { copies ->
        val latest = copies.first()
        val onPen = liveFiles.any { it.name.equals(latest.filename, true) }
        BackupRow(latest, backupTitle(latest), copies.size, copies.sumOf { it.size }, onPen, canWrite && !onPen)
    }.sortedBy { it.title.lowercase(Locale.ROOT) }
    return MoreScreenModel(
        penProfileId = viewed?.id,
        penName = viewed?.name,
        penConnected = connected,
        autoInstallQueued = viewed?.autoInstallQueued == true,
        autoInstallTapped = viewed?.autoInstallTapped == true,
        catalogLanguages = catalogLanguages,
        adaptForeignLanguageAudio = adaptForeignLanguageAudio,
        appLanguage = AppLanguage.fromTag(appLanguageTag),
        theme = theme,
        retention = retention,
        usage = usage,
        backups = rows,
        demoMode = demoMode,
        busy = busy,
        canInstallCustom = canWrite,
        canForget = viewed != null && !connected && !demoMode && !busy,
        versionName = versionName,
    )
}

/** A chosen local `.gme`, checked before the confirmation sheet; the install re-checks everything. */
data class LocalGmeReview(
    val destinationFilename: String?,
    val audioId: Int?,
    val sizeBytes: Long?,
    val error: String?,
    val nameValid: Boolean,
    /** The filename already exists on the pen (case-insensitive): it is never overwritten. */
    val existsOnPen: Boolean,
    /** Other installed files with the same audio ID (companions or another version). */
    val sameIdOnPen: List<String>,
    /** Free space covers the file plus 1 MiB; `null` when unknown. */
    val fits: Boolean?,
    val penConnected: Boolean,
) {
    val canInstall: Boolean
        get() = error == null && audioId != null && audioId in 0..999 && nameValid && !existsOnPen &&
            sameIdOnPen.isEmpty() && fits != false && penConnected
}

private const val LOCAL_MARGIN_BYTES = 1_048_576L

fun reviewLocalGme(
    displayName: String?,
    audioId: Int?,
    sizeBytes: Long?,
    error: String?,
    penFiles: List<SavedPenFile>,
    freeBytes: Long?,
    penConnected: Boolean,
): LocalGmeReview {
    val name = displayName
    val valid = name != null && Catalog.safeFilename(name) && name.none { it in ":*?\"<>|" || it.code == 127 }
    return LocalGmeReview(
        destinationFilename = name,
        audioId = audioId,
        sizeBytes = sizeBytes,
        error = error,
        nameValid = valid,
        existsOnPen = name != null && penFiles.any { it.name.equals(name, true) },
        sameIdOnPen = if (audioId == null) emptyList() else penFiles.filter { it.id == audioId && !it.name.equals(name, true) }.map { it.name },
        fits = if (freeBytes == null || sizeBytes == null) null else freeBytes >= sizeBytes + LOCAL_MARGIN_BYTES,
        penConnected = penConnected,
    )
}
