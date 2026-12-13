package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.R

/** Stable semantics tags for the Sync Review, More and Help & about Compose UI tests. */
object AppTags {
    const val SYNC_REVIEW = "sync-review"
    const val SYNC_BUTTON = "sync-button"
    const val SYNC_BLOCKED = "sync-blocked"
    const val SYNC_ADDITIONS = "sync-additions"
    const val SYNC_CONFLICTS = "sync-conflicts"
    const val SYNC_EXTRA_SAFE = "sync-extra-safe"
    const val SYNC_ALL_PRESENT = "sync-all-present"
    fun syncAddition(filename: String) = "sync-add-$filename"
    fun syncConflict(filename: String) = "sync-conflict-$filename"

    const val MORE = "more-screen"
    const val AUTO_QUEUED = "more-auto-queued"
    const val AUTO_TAPPED = "more-auto-tapped"
    const val CATALOG_LANGUAGES = "more-catalog-languages"
    const val ADAPT_LANGUAGE = "more-adapt-language"
    const val APP_LANGUAGE = "more-app-language"
    const val APP_LANGUAGE_SHEET = "more-app-language-sheet"
    fun appLanguage(language: AppLanguage) = "more-app-language-${language.name.lowercase()}"
    const val THEME = "more-theme"
    fun theme(name: String) = "more-theme-${name.lowercase()}"
    const val RETENTION = "more-retention"
    const val RETENTION_SHEET = "more-retention-sheet"
    fun retention(name: String) = "more-retention-${name.lowercase()}"
    const val USAGE = "more-usage"
    const val BACKUPS = "more-backups"
    fun backupRestore(key: String) = "more-backup-restore-$key"
    fun backupDelete(key: String) = "more-backup-delete-$key"
    const val CLEAR_DOWNLOADS = "more-clear-downloads"
    const val CLEAR_ALL = "more-clear-all"
    const val CUSTOM_GME = "more-custom-gme"
    const val LOCAL_GME_SHEET = "more-local-gme-sheet"
    const val FORGET = "more-forget"
    const val DEMO = "more-demo"
    const val HELP = "more-help"
    const val DRIVE_SHEET = "drive-sheet"

    const val HELP_ABOUT = "help-about"
    const val VERSION = "help-version"
    const val LICENSES = "help-licenses"
    const val LICENSES_SHEET = "help-licenses-sheet"
    const val CONTENT = "app-content"
    const val DEMO_BANNER = "demo-banner"
    const val EXIT_DEMO = "demo-exit"
}

/**
 * Additive multi-pen diff for one pen: titles to add (total size), already-installed count, refused
 * filename and legacy-filename conflicts, and a note that extra files on the pen stay in place.
 * The filled **Sync N titles** button is enabled only when [model] says the live pen is this
 * verified profile with no conflicts and enough space; [onSync] receives the reviewed plan.
 */
@Composable
fun SyncReviewScreen(
    model: SyncReviewModel,
    onBack: () -> Unit,
    onSync: (SyncReviewModel) -> Unit,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onConnect: () -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxSize().testTag(AppTags.SYNC_REVIEW)) {
        PenScreenHeader(
            title = SyncCopy.title(model.penName),
            onBack = onBack,
            subtitle = if (model.connected) PenCopy.CONNECTED else PenCopy.OFFLINE,
        )
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (model.additions.isEmpty() && model.conflicts.isEmpty()) {
                NoticeCard(
                    PenIcons.Check, stringResource(R.string.ui_all_selected_books_are_present), null,
                    LocalPenStatusColors.current.successContainer, LocalPenStatusColors.current.onSuccessContainer,
                    Modifier.testTag(AppTags.SYNC_ALL_PRESENT),
                )
            }
            if (model.additions.isNotEmpty()) {
                Surface(shape = MaterialTheme.shapes.large, color = colors.surfaceContainerLow, modifier = Modifier.fillMaxWidth().testTag(AppTags.SYNC_ADDITIONS)) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(SyncCopy.ADDITIONS, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
                        Text(
                            SyncCopy.additionsSummary(model.additions.size, sizeText(model.totalBytes)),
                            style = MaterialTheme.typography.bodyLarge, color = colors.primary,
                        )
                        model.additions.forEachIndexed { index, addition ->
                            if (index > 0) HorizontalDivider(color = colors.outlineVariant)
                            SyncRow(
                                title = addition.title,
                                detail = listOfNotNull(
                                    sizeText(addition.sizeBytes),
                                    if (addition.readyOffline) SyncCopy.READY_OFFLINE_SHORT else stringResource(R.string.ui_download_needed),
                                    SyncCopy.SHARED_ID.takeIf { addition.sharesAudioId },
                                ).joinToString(" · "),
                                icon = PenIcons.Plus,
                                tint = colors.primary,
                                onClick = { onOpenTitle(AppRoute.TitleDetail(addition.filename, addition.audioId)) },
                                modifier = Modifier.testTag(AppTags.syncAddition(addition.filename)),
                            )
                        }
                        if (model.additions.any { it.sharesAudioId }) {
                            Text(
                                stringResource(R.string.ui_some_audio_shares_an_id_with_other_files_select_any_required_compani),
                                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
            if (model.presentCount > 0) {
                Text(SyncCopy.alreadyInstalled(model.presentCount), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            }
            if (model.conflicts.isNotEmpty()) {
                Surface(shape = MaterialTheme.shapes.large, color = colors.errorContainer, contentColor = colors.onErrorContainer, modifier = Modifier.fillMaxWidth().testTag(AppTags.SYNC_CONFLICTS)) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(PenIcons.Warning, contentDescription = null)
                            Text(SyncCopy.CONFLICTS, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
                        }
                        model.conflicts.forEach { conflict ->
                            Column(Modifier.fillMaxWidth().testTag(AppTags.syncConflict(conflict.filename))) {
                                Text(conflict.title, style = MaterialTheme.typography.titleSmall)
                                Text(conflict.filename, style = MaterialTheme.typography.bodySmall)
                                Text(
                                    when (conflict.reason) {
                                        SyncConflictReason.FILENAME_ON_PEN -> SyncCopy.CONFLICT_FILENAME
                                        SyncConflictReason.LEGACY_FILENAME_ON_PEN -> SyncCopy.CONFLICT_LEGACY
                                        SyncConflictReason.COMPETING_SELECTION -> SyncCopy.CONFLICT_SELECTION
                                    },
                                    style = MaterialTheme.typography.bodyMedium,
                                )
                            }
                        }
                    }
                }
            }
            NoticeCard(
                PenIcons.Check, SyncCopy.EXTRA_SAFE_TITLE, SyncCopy.extraSafe(model.extraFileCount),
                colors.surfaceContainerHigh, colors.onSurface, Modifier.testTag(AppTags.SYNC_EXTRA_SAFE),
            )
            if (model.additions.isNotEmpty()) {
                Text(
                    SyncCopy.spaceLine(model.freeBytes?.let { sizeText(it) }, sizeText(model.totalBytes)) + "\n" +
                        SyncCopy.downloadsNeeded(model.missingDownloads),
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (model.fits) colors.onSurfaceVariant else colors.error,
                )
            }
            SyncCopy.blocked(model.block, model.penName)?.let { reason ->
                NoticeCard(PenIcons.Info, reason, null, colors.secondaryContainer, colors.onSecondaryContainer, Modifier.testTag(AppTags.SYNC_BLOCKED))
            }
            if (model.additions.isNotEmpty()) {
                Button(
                    onClick = { if (model.canSync) onSync(model) },
                    enabled = model.canSync,
                    modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(AppTags.SYNC_BUTTON),
                ) { Text(SyncCopy.syncButton(model.additions.size)) }
            }
            if (model.block == SyncBlock.OFFLINE || model.block == SyncBlock.OTHER_PEN_CONNECTED) {
                OutlinedButton(onClick = onConnect, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
                    Text(stringResource(R.string.ui_connect_1_s, model.penName))
                }
            }
        }
    }
}

@Composable
private fun SyncRow(title: String, detail: String, icon: ImageVector, tint: Color, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Surface(onClick = onClick, color = Color.Transparent, modifier = modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
        Row(Modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.bodyLarge)
                Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(PenIcons.Chevron, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
internal fun NoticeCard(
    icon: ImageVector,
    title: String,
    body: String?,
    container: Color,
    content: Color,
    modifier: Modifier = Modifier,
) {
    Surface(shape = MaterialTheme.shapes.medium, color = container, contentColor = content, modifier = modifier.fillMaxWidth()) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall)
                if (body != null) Text(body, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}
