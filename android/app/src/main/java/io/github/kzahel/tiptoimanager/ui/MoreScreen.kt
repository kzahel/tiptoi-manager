package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.ThemePreference

/** More tab callbacks; every write goes through the app's usual checks. Defaults are no-ops for tests. */
data class MoreActions(
    val onAutoInstallQueued: (Boolean) -> Unit = {},
    val onAutoInstallTapped: (Boolean) -> Unit = {},
    val onCatalogLanguages: (Set<CatalogLanguage>) -> Unit = {},
    val onAdaptForeignLanguage: (Boolean) -> Unit = {},
    val onAppLanguage: (AppLanguage) -> Unit = {},
    val onTheme: (ThemePreference) -> Unit = {},
    val onRetention: (AudioRetention) -> Unit = {},
    /** One tap: restores the verified backup to the connected pen (never overwriting). */
    val onRestoreBackup: (RemovalBackup) -> Unit = {},
    /** Called only after the destructive confirmation. */
    val onDeleteBackup: (RemovalBackup) -> Unit = {},
    /** Called only after confirmation; keeps removal backups. */
    val onClearDownloads: () -> Unit = {},
    /** Called only after the destructive confirmation; erases backups too. */
    val onClearAll: () -> Unit = {},
    val onInstallCustomGme: () -> Unit = {},
    /** Called only after the destructive confirmation; deletes the local profile only. */
    val onForgetPen: (profileId: String) -> Unit = {},
    val onDemo: (Boolean) -> Unit = {},
    val onHelp: () -> Unit = {},
)

private object MoreSheet {
    const val CATALOG = "catalog"
    const val LANGUAGE = "language"
    const val RETENTION = "retention"
    const val CLEAR_DOWNLOADS = "clear-downloads"
    const val CLEAR_ALL = "clear-all"
    const val FORGET = "forget"
    const val DELETE_BACKUP = "delete:"
}

/**
 * Settings, storage and support: per-pen opt-in automatic loading, catalog and app languages,
 * appearance, phone audio retention and backups with destructive confirmations, custom `.gme`
 * install, Forget pen, demo mode and Help & about. Destructive sheets re-resolve their subject
 * from the current model on confirm, so a change underneath cancels instead of acting stale.
 */
@Composable
fun MoreScreen(
    model: MoreScreenModel,
    actions: MoreActions,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    scrollState: ScrollState = rememberScrollState(),
) {
    var sheet by rememberSaveable { mutableStateOf<String?>(null) }
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxSize().testTag(AppTags.MORE)) {
        PenScreenHeader(title = MoreCopy.TITLE)
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(scrollState)
                .padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            if (model.busy) {
                Text(MoreCopy.BUSY_NOTE, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            }
            Section(MoreCopy.SECTION_AUTO) {
                if (model.autoLoadingAvailable) {
                    Text(MoreCopy.autoForPen(model.penName.orEmpty()), style = MaterialTheme.typography.labelLarge, color = colors.primary)
                    SwitchRow(MoreCopy.AUTO_QUEUED, model.autoInstallQueued, model.canEditSettings, actions.onAutoInstallQueued, AppTags.AUTO_QUEUED)
                    SwitchRow(MoreCopy.AUTO_TAPPED, model.autoInstallTapped, model.canEditSettings, actions.onAutoInstallTapped, AppTags.AUTO_TAPPED)
                } else {
                    Text(MoreCopy.AUTO_NO_PEN, style = MaterialTheme.typography.bodyLarge)
                }
                Text(MoreCopy.AUTO_EXPLAINER, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            Section(MoreCopy.SECTION_CATALOG) {
                NavRow(PenIcons.Books, MoreCopy.CATALOG_LANGUAGES, LibraryCopy.catalogLanguagesPill(model.catalogLanguages), AppTags.CATALOG_LANGUAGES) {
                    sheet = MoreSheet.CATALOG
                }
                SwitchRow(
                    MoreCopy.ADAPT_LANGUAGE, model.adaptForeignLanguageAudio, model.canChangeLanguageAdaptation,
                    actions.onAdaptForeignLanguage, AppTags.ADAPT_LANGUAGE, subtitle = MoreCopy.ADAPT_LANGUAGE_NOTE,
                )
                NavRow(PenIcons.Info, stringResource(R.string.ui_language), model.appLanguage.label(), AppTags.APP_LANGUAGE) {
                    sheet = MoreSheet.LANGUAGE
                }
                Text(MoreCopy.APPEARANCE, style = MaterialTheme.typography.bodyLarge)
                ThemeSelector(model.theme, actions.onTheme)
            }
            Section(MoreCopy.SECTION_STORAGE) {
                NavRow(
                    PenIcons.Storage, stringResource(R.string.ui_download_storage), model.retention.copyLabel(), AppTags.RETENTION,
                    enabled = model.canEditSettings,
                ) { sheet = MoreSheet.RETENTION }
                Surface(shape = MaterialTheme.shapes.medium, color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth().testTag(AppTags.USAGE)) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(stringResource(R.string.ui_audio_on_this_phone), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
                        Text(sizeText(model.usage.total), style = MaterialTheme.typography.headlineSmall)
                        Text(MoreCopy.usageLine(sizeText(model.usage.downloads), sizeText(model.usage.backups)), style = MaterialTheme.typography.bodyMedium)
                        if (model.usage.temporary > 0) {
                            Text(stringResource(R.string.ui_temporary_audio_1_s, sizeText(model.usage.temporary)), style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
                Text(MoreCopy.BACKUPS, style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
                Column(Modifier.fillMaxWidth().testTag(AppTags.BACKUPS)) {
                    if (model.backups.isEmpty()) {
                        Text(MoreCopy.NO_BACKUPS, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    }
                    model.backups.forEachIndexed { index, row ->
                        if (index > 0) HorizontalDivider(color = colors.outlineVariant)
                        BackupRowView(row, model.canEditSettings, onRestore = { actions.onRestoreBackup(row.backup) }, onDelete = {
                            sheet = MoreSheet.DELETE_BACKUP + row.key
                        })
                    }
                }
                OutlinedButton(
                    onClick = { sheet = MoreSheet.CLEAR_DOWNLOADS },
                    enabled = model.canClearDownloads,
                    modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(AppTags.CLEAR_DOWNLOADS),
                ) { Text(stringResource(R.string.ui_clear_downloads) + " · " + MoreCopy.CLEAR_DOWNLOADS_NOTE) }
                OutlinedButton(
                    onClick = { sheet = MoreSheet.CLEAR_ALL },
                    enabled = model.canClearAll,
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
                    modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(AppTags.CLEAR_ALL),
                ) { Text(stringResource(R.string.ui_delete_all_phone_audio)) }
            }
            Section(MoreCopy.SECTION_TOOLS) {
                NavRow(
                    PenIcons.File, MoreCopy.CUSTOM_GME,
                    if (model.canInstallCustom) stringResource(R.string.ui_install_gme) else MoreCopy.CUSTOM_GME_NEEDS_PEN,
                    AppTags.CUSTOM_GME, enabled = model.canInstallCustom, onClick = actions.onInstallCustomGme,
                )
                if (model.penProfileId != null && !model.demoMode) {
                    NavRow(
                        PenIcons.Close, MoreCopy.FORGET_PEN,
                        if (model.canForget) MoreCopy.FORGET_NOTE else MoreCopy.FORGET_NEEDS_DISCONNECT,
                        AppTags.FORGET, enabled = model.canForget, destructive = true,
                    ) { sheet = MoreSheet.FORGET }
                }
                SwitchRow(MoreCopy.DEMO_MODE, model.demoMode, !model.busy, actions.onDemo, AppTags.DEMO, subtitle = MoreCopy.DEMO_NOTE)
                NavRow(PenIcons.Info, stringResource(R.string.label_help_about), null, AppTags.HELP, onClick = actions.onHelp)
            }
        }
    }

    val current = sheet
    when {
        current == MoreSheet.CATALOG -> CatalogLanguagesSheet(model.catalogLanguages, actions.onCatalogLanguages, onDismiss = { sheet = null })
        current == MoreSheet.LANGUAGE -> ChoiceSheet(
            title = stringResource(R.string.ui_language),
            body = MoreCopy.LANGUAGE_SHEET_BODY,
            options = AppLanguage.entries.map { it to it.label() },
            selected = model.appLanguage,
            tag = AppTags.APP_LANGUAGE_SHEET,
            optionTag = AppTags::appLanguage,
            onSelect = { sheet = null; if (it != model.appLanguage) actions.onAppLanguage(it) },
            onDismiss = { sheet = null },
        )
        current == MoreSheet.RETENTION -> ChoiceSheet(
            title = stringResource(R.string.ui_download_storage),
            body = MoreCopy.RETENTION_SHEET_BODY,
            options = listOf(AudioRetention.TRANSFER_ONLY, AudioRetention.KEEP).map { it to it.copyLabel() },
            selected = model.retention,
            tag = AppTags.RETENTION_SHEET,
            optionTag = { AppTags.retention(it.name) },
            onSelect = { sheet = null; if (it != model.retention && model.canEditSettings) actions.onRetention(it) },
            onDismiss = { sheet = null },
        )
        current == MoreSheet.CLEAR_DOWNLOADS -> ActionConfirmSheet(
            title = stringResource(R.string.ui_clear_downloads_e81a1d),
            body = stringResource(R.string.ui_deletes_downloaded_and_temporary_audio_on_this_phone_pen_removal_bac),
            confirmLabel = stringResource(R.string.ui_delete),
            destructive = true,
            onConfirm = { sheet = null; if (model.canClearDownloads) actions.onClearDownloads() },
            onDismiss = { sheet = null },
        )
        current == MoreSheet.CLEAR_ALL -> ActionConfirmSheet(
            title = stringResource(R.string.ui_delete_all_phone_audio_1e6a6f),
            body = stringResource(R.string.ui_deletes_all_downloaded_audio_temporary_files_and_all_pen_backups_on),
            confirmLabel = stringResource(R.string.ui_delete),
            destructive = true,
            onConfirm = { sheet = null; if (model.canClearAll) actions.onClearAll() },
            onDismiss = { sheet = null },
        )
        current == MoreSheet.FORGET -> {
            val id = model.penProfileId
            if (id == null || !model.canForget) {
                LaunchedEffect(Unit) { sheet = null }
            } else {
                ActionConfirmSheet(
                    title = stringResource(R.string.ui_forget_1_s, model.penName.orEmpty()),
                    body = stringResource(R.string.ui_removes_this_phone_s_name_saved_inventory_and_individual_selection_b) + "\n\n" + MoreCopy.FORGET_NOTE,
                    confirmLabel = stringResource(R.string.ui_forget),
                    destructive = true,
                    onConfirm = { sheet = null; if (model.canForget && model.penProfileId == id) actions.onForgetPen(id) },
                    onDismiss = { sheet = null },
                )
            }
        }
        current != null && current.startsWith(MoreSheet.DELETE_BACKUP) -> {
            val row = model.backups.find { it.key == current.removePrefix(MoreSheet.DELETE_BACKUP) }
            if (row == null || !model.canEditSettings) {
                LaunchedEffect(Unit) { sheet = null }
            } else {
                ActionConfirmSheet(
                    title = stringResource(R.string.ui_delete_phone_backups),
                    body = pluralStringResource(
                        R.plurals.ui_1_s_2_d_backups_3_s_these_backups_cannot_be_restored_after_deletion,
                        row.revisions, backupTitleWithId(row), row.revisions, sizeText(row.totalBytes),
                    ),
                    confirmLabel = stringResource(R.string.ui_delete),
                    destructive = true,
                    onConfirm = { sheet = null; actions.onDeleteBackup(row.backup) },
                    onDismiss = { sheet = null },
                )
            }
        }
    }
}

@Composable
internal fun AppLanguage.label(): String = when (this) {
    AppLanguage.SYSTEM -> stringResource(R.string.ui_device_language)
    // Language names are shown in their own language, as Android does.
    AppLanguage.ENGLISH -> "English"
    AppLanguage.GERMAN -> "Deutsch"
    AppLanguage.FRENCH -> "Français"
    AppLanguage.ITALIAN -> "Italiano"
    AppLanguage.DUTCH -> "Nederlands"
    AppLanguage.RUSSIAN -> "Русский"
}

internal fun AudioRetention.copyLabel(): String = when (this) {
    AudioRetention.TRANSFER_ONLY -> MoreCopy.RETENTION_TRANSFER_ONLY
    AudioRetention.KEEP -> MoreCopy.RETENTION_KEEP
}

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.semantics { heading() })
        content()
    }
}

@Composable
private fun SwitchRow(title: String, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit, tag: String, subtitle: String? = null) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = MinTouchTarget)
            .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.width(12.dp))
        Switch(checked = checked, onCheckedChange = null, enabled = enabled)
    }
}

@Composable
private fun NavRow(
    icon: ImageVector,
    title: String,
    subtitle: String?,
    tag: String,
    enabled: Boolean = true,
    destructive: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val tint = if (destructive && enabled) colors.error else colors.primary
    Surface(
        onClick = onClick,
        enabled = enabled,
        color = Color.Transparent,
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(tag),
    ) {
        Row(Modifier.padding(vertical = 10.dp, horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Icon(icon, contentDescription = null, tint = if (enabled) tint else colors.outline, modifier = Modifier.size(22.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.bodyLarge, color = if (enabled) (if (destructive) colors.error else colors.onSurface) else colors.outline)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            Icon(PenIcons.Chevron, contentDescription = null, tint = colors.onSurfaceVariant, modifier = Modifier.size(18.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ThemeSelector(selected: ThemePreference, onSelect: (ThemePreference) -> Unit) {
    val options = listOf(
        ThemePreference.SYSTEM to MoreCopy.THEME_SYSTEM,
        ThemePreference.LIGHT to MoreCopy.THEME_LIGHT,
        ThemePreference.DARK to MoreCopy.THEME_DARK,
    )
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().testTag(AppTags.THEME)) {
        options.forEachIndexed { index, (value, label) ->
            SegmentedButton(
                selected = value == selected,
                onClick = { if (value != selected) onSelect(value) },
                shape = SegmentedButtonDefaults.itemShape(index, options.size),
                modifier = Modifier.testTag(AppTags.theme(value.name)),
            ) { Text(label, maxLines = 1) }
        }
    }
}

@Composable
private fun BackupRowView(row: BackupRow, enabled: Boolean, onRestore: () -> Unit, onDelete: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(backupTitleWithId(row), style = MaterialTheme.typography.bodyLarge)
        Text(
            MoreCopy.backupLine(sizeText(row.backup.size), dateText(row.backup.savedAt), row.revisions) +
                if (row.onPen) " · ${MoreCopy.ON_PEN}" else "",
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (row.canRestore) {
                FilledTonalButton(
                    onClick = onRestore,
                    enabled = enabled,
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(AppTags.backupRestore(row.key)),
                ) { Text(MoreCopy.RESTORE_TO_PEN) }
            }
            OutlinedButton(
                onClick = onDelete,
                enabled = enabled,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
                modifier = Modifier.heightIn(min = MinTouchTarget).testTag(AppTags.backupDelete(row.key)),
            ) { Text(MoreCopy.DELETE_BACKUP) }
        }
    }
}

@Composable
private fun backupTitleWithId(row: BackupRow): String =
    row.backup.audioId?.let { "${row.title} · ${stringResource(R.string.ui_audio_id_1_s, it.toString())}" } ?: row.title

/** Single-choice Material 3 bottom sheet with radio rows; selecting an option applies it. */
@Composable
internal fun <T> ChoiceSheet(
    title: String,
    body: String?,
    options: List<Pair<T, String>>,
    selected: T,
    tag: String,
    optionTag: (T) -> String,
    onSelect: (T) -> Unit,
    onDismiss: () -> Unit,
) {
    PenModalSheet(onDismiss = onDismiss, title = title, modifier = Modifier.testTag(tag)) {
        if (body != null) Text(body, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.selectableGroup()) {
            options.forEach { (value, label) ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = MinTouchTarget)
                        .selectable(selected = value == selected, role = Role.RadioButton) { onSelect(value) }
                        .testTag(optionTag(value)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RadioButton(selected = value == selected, onClick = null)
                    Spacer(Modifier.width(16.dp))
                    Text(label, style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
    }
}

/**
 * Confirmation for a user-chosen `.gme`: detected audio ID, size, the destination filename and
 * the non-overwrite check. Install is enabled only when [review] allows it; the transfer itself
 * re-validates the header, destination absence and pen identity before the final rename.
 */
@Composable
fun LocalGmeSheet(review: LocalGmeReview, penName: String?, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(
        onDismiss = onDismiss,
        title = penName?.let { stringResource(R.string.ui_install_gme_on_1_s, it) } ?: MoreCopy.LOCAL_TITLE,
        modifier = Modifier.testTag(AppTags.LOCAL_GME_SHEET),
    ) {
        if (review.error != null || review.audioId == null) {
            Text(MoreCopy.LOCAL_FAILED, style = MaterialTheme.typography.bodyLarge, color = colors.error)
            review.error?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant) }
        } else {
            Fact(MoreCopy.LOCAL_DESTINATION, review.destinationFilename ?: MoreCopy.UNKNOWN)
            Fact(MoreCopy.LOCAL_AUDIO_ID, review.audioId.toString())
            Fact(MoreCopy.LOCAL_SIZE, review.sizeBytes?.let { sizeText(it) } ?: MoreCopy.UNKNOWN)
            val (icon, line, tint) = when {
                !review.nameValid -> Triple(PenIcons.Warning, MoreCopy.LOCAL_BAD_NAME, colors.error)
                review.existsOnPen -> Triple(PenIcons.Warning, MoreCopy.LOCAL_EXISTS, colors.error)
                review.audioId !in 0..999 -> Triple(PenIcons.Warning, stringResource(R.string.error_unsupported_custom_product_id), colors.error)
                review.sameIdOnPen.isNotEmpty() -> Triple(PenIcons.Warning,
                    stringResource(R.string.error_custom_product_in_use, review.audioId, review.sameIdOnPen.first()), colors.error)
                review.fits == false -> Triple(PenIcons.Warning, MoreCopy.LOCAL_NO_SPACE, colors.error)
                else -> Triple(PenIcons.Check, MoreCopy.LOCAL_NOT_OVERWRITE_OK, LocalPenStatusColors.current.success)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
                Text(line, style = MaterialTheme.typography.bodyMedium)
            }
            Text(MoreCopy.LOCAL_VERIFY_NOTE, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        androidx.compose.material3.Button(
            onClick = { if (review.canInstall) onConfirm() },
            enabled = review.canInstall,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenTags.CONFIRM_BUTTON),
        ) { Text(stringResource(R.string.ui_install_on_pen)) }
        OutlinedButton(
            onClick = onDismiss,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenTags.CANCEL_BUTTON),
        ) { Text(stringResource(R.string.ui_cancel)) }
    }
}

@Composable
private fun Fact(label: String, value: String) {
    Column {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodyLarge)
    }
}
