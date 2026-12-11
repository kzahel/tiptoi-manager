package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.R

/**
 * Publisher editions sharing one `.gme` file. The pen cannot tell them apart, so the choice only
 * changes the cover, description and ISBN shown on Title Details.
 */
@Composable
fun EditionSwitcherSheet(
    editions: List<EditionInfo>,
    selected: Int,
    kind: ProductKind,
    onSelect: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(onDismiss = onDismiss, title = LibraryCopy.EDITIONS_TITLE, modifier = Modifier.testTag(LibraryTags.EDITIONS_SHEET)) {
        Text(LibraryCopy.EDITIONS_BODY, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        Column {
            editions.forEachIndexed { index, edition ->
                if (index > 0) HorizontalDivider(color = colors.outlineVariant)
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 72.dp)
                        .selectable(selected = index == selected, role = Role.RadioButton) { onSelect(index) }
                        .padding(vertical = 6.dp)
                        .testTag(LibraryTags.edition(index)),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    RadioButton(selected = index == selected, onClick = null)
                    BookCover(edition.title, kind, edition.article.hashCode(), edition.cover, Modifier.width(44.dp))
                    Column(Modifier.weight(1f)) {
                        Text(edition.title, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(
                            listOfNotNull(edition.series, LibraryCopy.article(edition.article)).joinToString(" · "),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

/** Raw file identity and publisher facts, kept out of the main screen. Dates are honest. */
@Composable
fun FileDetailsSheet(model: TitleDetailModel, onOpenPublisherPage: ((String) -> Unit)?, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(
        onDismiss = onDismiss,
        title = stringResource(R.string.ui_book_file_details),
        modifier = Modifier.testTag(LibraryTags.FILE_DETAILS_SHEET),
    ) {
        Surface(shape = MaterialTheme.shapes.large, color = colors.surfaceContainerHigh, modifier = Modifier.fillMaxWidth()) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                DetailRow(LibraryCopy.FILENAME, model.filename)
                DetailRow(LibraryCopy.AUDIO_ID, model.audioId?.toString() ?: LibraryCopy.NOT_AVAILABLE)
                DetailRow(LibraryCopy.CATALOG_VERSION, model.catalogVersion ?: LibraryCopy.NOT_IN_CATALOG_SHORT)
                DetailRow(LibraryCopy.PRODUCT_TYPE, model.kind.label())
                DetailRow(LibraryCopy.FILE_MODIFIED, if (model.installedFile != null) dateText(model.modifiedAt) else LibraryCopy.NOT_AVAILABLE)
                model.phoneCopies.backup?.let { DetailRow(LibraryCopy.BACKUP_SAVED, dateText(it.savedAt)) }
                if (model.problem != null) DetailRow(LibraryCopy.UNREADABLE, model.problem, last = true)
            }
        }
        if (model.installedFile != null || model.phoneCopies.backup != null) {
            Text(
                stringResource(R.string.ui_file_dates_are_reported_by_storage_they_may_reflect_a_copy_or_publis),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
        }
        if (model.editions.size > 1) {
            Text(
                pluralStringResource(
                    R.plurals.ui_1_d_publisher_products_share_this_audio_the_pen_does_not_identify_yo,
                    model.editions.size, model.editions.size,
                ),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
        }
        model.editions.forEachIndexed { index, edition ->
            Surface(
                shape = MaterialTheme.shapes.large,
                color = if (index == model.selectedEdition && model.editions.size > 1) colors.secondaryContainer else colors.surfaceContainerHigh,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(edition.title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 6.dp).semantics { heading() })
                    DetailRow(LibraryCopy.PUBLISHER_ARTICLE, edition.article)
                    DetailRow(
                        LibraryCopy.ISBN,
                        edition.isbn ?: if (edition.detailsPending) LibraryCopy.LOADING else LibraryCopy.NOT_AVAILABLE,
                    )
                    val publisherUrl = edition.publisherUrl
                    DetailRow(
                        LibraryCopy.PAGES,
                        edition.pages?.let { pluralStringResource(R.plurals.ui_pages, it, it) }
                            ?: if (edition.detailsPending) LibraryCopy.LOADING else LibraryCopy.NOT_AVAILABLE,
                        last = onOpenPublisherPage == null || publisherUrl == null,
                    )
                    if (onOpenPublisherPage != null && publisherUrl != null) {
                        TextButton(onClick = { onOpenPublisherPage(publisherUrl) }) {
                            Text(stringResource(R.string.ui_publisher_page))
                        }
                    }
                }
            }
        }
        Button(onClick = onDismiss, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
            Text(stringResource(R.string.ui_done))
        }
    }
}

@Composable
private fun DetailRow(label: String, value: String, last: Boolean = false) {
    Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodyMedium)
    }
    if (!last) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
}

/**
 * Phone downloads and verified pen backups for this title, with filled (save), tonal (restore)
 * and destructive (delete) buttons. Deleting asks again in a destructive sheet first.
 */
@Composable
fun PhoneCopiesSheet(
    model: TitleDetailModel,
    onSaveCopy: () -> Unit,
    onRestore: () -> Unit,
    onDeleteDownload: () -> Unit,
    onDeleteBackups: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val copies = model.phoneCopies
    PenModalSheet(onDismiss = onDismiss, title = stringResource(R.string.ui_phone_copies), modifier = Modifier.testTag(LibraryTags.PHONE_COPIES_SHEET)) {
        Text(LibraryCopy.PHONE_COPIES_BODY, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        if (!copies.any) {
            Text(LibraryCopy.NO_PHONE_COPIES, style = MaterialTheme.typography.bodyLarge)
        }
        copies.downloadBytes?.let { bytes ->
            CopyCard(LibraryCopy.DOWNLOAD_COPY, LibraryCopy.savedSize(sizeText(bytes))) {
                DestructiveButton(LibraryCopy.DELETE_DOWNLOAD, LibraryTags.DELETE_DOWNLOAD, onDeleteDownload, enabled = model.transfer == null)
            }
        }
        copies.backup?.let { backup ->
            CopyCard(LibraryCopy.BACKUP_COPY, LibraryCopy.backupSaved(dateText(backup.savedAt), sizeText(backup.size))) {
                if (copies.canRestore) {
                    FilledTonalButton(
                        onClick = onRestore,
                        modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.RESTORE_COPY),
                    ) { Text(LibraryCopy.RESTORE_BACKUP) }
                }
                DestructiveButton(LibraryCopy.DELETE_BACKUPS, LibraryTags.DELETE_BACKUPS, onDeleteBackups, enabled = model.transfer == null)
            }
        }
        when {
            copies.canSaveDownload -> Button(
                onClick = onSaveCopy,
                modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.SAVE_COPY),
            ) { Text(LibraryCopy.SAVE_PHONE_COPY) }
            model.entry != null && copies.downloadBytes == null && !model.demoMode -> Text(
                LibraryCopy.TRANSFER_ONLY_NOTE,
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun CopyCard(title: String, detail: String, actions: @Composable () -> Unit) {
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerHigh, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            actions()
        }
    }
}

@Composable
private fun DestructiveButton(label: String, tag: String, onClick: () -> Unit, enabled: Boolean = true) {
    val colors = MaterialTheme.colorScheme
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
        modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(tag),
    ) {
        Icon(PenIcons.Warning, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(label)
    }
}

/** Add, change or remove the app-private local cover photo for a custom or unmatched title. */
@Composable
fun CoverPhotoSheet(hasLocalCover: Boolean, onChoose: () -> Unit, onRemove: () -> Unit, onDismiss: () -> Unit) {
    PenModalSheet(onDismiss = onDismiss, title = LibraryCopy.COVER_PHOTO_TITLE, modifier = Modifier.testTag(LibraryTags.COVER_PHOTO_SHEET)) {
        Text(LibraryCopy.COVER_PHOTO_BODY, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button(
            onClick = onChoose,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.CHOOSE_PHOTO),
        ) {
            Icon(PenIcons.Camera, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(LibraryCopy.CHOOSE_PHOTO)
        }
        if (hasLocalCover) DestructiveButton(LibraryCopy.REMOVE_PHOTO, LibraryTags.REMOVE_PHOTO, onRemove)
        OutlinedButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
            Text(stringResource(R.string.ui_cancel))
        }
    }
}
