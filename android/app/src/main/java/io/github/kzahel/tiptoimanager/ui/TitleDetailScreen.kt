package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.PrimaryTitleAction
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.taskText
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/**
 * Title Details callbacks. Every write is the caller's to queue (with its usual destination and
 * identity checks); the screen only reports intent. Defaults are no-ops for previews and tests.
 */
data class TitleDetailActions(
    val onBack: () -> Unit = {},
    /** Download (per retention) and install on the connected, viewed pen. */
    val onPutOnPen: () -> Unit = {},
    /** Select the title for the viewed pen's next connect (`PenProfiles.setPenSelection`). */
    val onQueueForPen: () -> Unit = {},
    val onRemoveFromQueue: () -> Unit = {},
    val onCancelTransfer: (Long) -> Unit = {},
    /** Called only after the destructive verified-backup confirmation. */
    val onRemoveFromPen: () -> Unit = {},
    /** Restore the verified phone backup to the connected pen without a download. */
    val onRestoreBackup: () -> Unit = {},
    val onSelectEdition: (Int) -> Unit = {},
    val onSetPenSelection: (profileId: String, selected: Boolean) -> Unit = { _, _ -> },
    val onSetAllPens: (Boolean) -> Unit = {},
    /** File details opened: request on-demand publisher pages (ISBN, pages) for the editions. */
    val onOpenFileDetails: () -> Unit = {},
    val onOpenPublisherPage: ((String) -> Unit)? = null,
    val onSavePhoneCopy: () -> Unit = {},
    /** Called only after the destructive confirmation. */
    val onDeleteDownload: (CatalogEntry) -> Unit = {},
    /** Called only after the destructive confirmation. */
    val onDeleteBackups: (RemovalBackup, CatalogEntry?) -> Unit = { _, _ -> },
    /** Open the system photo picker; the result goes to `ManagerApp.setCoverOverride`. */
    val onChooseCoverPhoto: (String) -> Unit = {},
    val onRemoveCoverPhoto: (String) -> Unit = {},
    /** Show another audio language of this book (replaces this Title Details route). */
    val onSelectLanguage: (AppRoute.TitleDetail) -> Unit = {},
    /** Called only after the destructive Switch-language confirmation. */
    val onSwitchLanguage: () -> Unit = {},
)

private enum class DetailSheet { NONE, REMOVE, FILE_DETAILS, PHONE_COPIES, DELETE_DOWNLOAD, DELETE_BACKUPS, EDITIONS, COVER_PHOTO, SWITCH_LANGUAGE }

/**
 * Title Details: a large cover and facts, one smart primary action area with transfer progress
 * inline (the user is never sent to a separate Transfers screen), pen checkboxes only once a
 * second pen is known, and styled bottom sheets for file details, phone copies, editions and
 * local cover photos.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun TitleDetailScreen(
    model: TitleDetailModel,
    actions: TitleDetailActions,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    connectionId: String? = null,
    canWriteToPen: Boolean = model.penConnected,
) {
    // A replacement file, a different pen, or a changed copy requires a fresh confirmation.
    var sheet by remember(
        model.route, model.viewedProfileId, model.viewedPenFingerprint, connectionId, canWriteToPen, model.demoMode,
        model.installedFile, model.phoneCopies.backup, model.phoneCopies.downloadBytes, model.entry?.cacheKey,
        model.languageSwitch?.from,
    ) { mutableStateOf(DetailSheet.NONE) }
    fun submit(expected: DetailSheet, next: DetailSheet = DetailSheet.NONE, action: () -> Unit = {}) {
        if (sheet == expected) {
            sheet = next
            action()
        }
    }
    val variants = model.languageVariants
    val pager = if (variants.size > 1) rememberLanguageCoverPager(variants, actions.onSelectLanguage) else null
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxSize().testTag(LibraryTags.TITLE_DETAIL)) {
        PenScreenHeader(title = model.kind.label(), onBack = actions.onBack) {
            IconButton(
                onClick = { actions.onOpenFileDetails(); sheet = DetailSheet.FILE_DETAILS },
                modifier = Modifier.testTag(LibraryTags.DETAIL_INFO),
            ) { Icon(PenIcons.Info, contentDescription = LibraryCopy.FILE_DETAILS) }
        }
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // Hero: cover beside title, tags, editions and local photo actions.
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                if (pager != null) {
                    LanguageCoverCarousel(variants, pager, model.coverSeed, Modifier.width(132.dp))
                } else {
                    BookCover(model.title, model.kind, model.coverSeed, model.cover, Modifier.width(132.dp))
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        model.title,
                        style = MaterialTheme.typography.headlineSmall,
                        modifier = Modifier.semantics { heading() }.testTag(LibraryTags.DETAIL_TITLE),
                    )
                    model.series?.takeIf { it != model.title }?.let {
                        Text(it, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        KindTag(model.kind)
                        ageText(model.ageFrom, model.ageTo)?.let { MetaTag(it) }
                        MetaTag(sizeText(model.sizeBytes))
                    }
                    if (model.hasMultipleEditions) {
                        FilledTonalButton(
                            onClick = { sheet = DetailSheet.EDITIONS },
                            contentPadding = PaddingValues(horizontal = 12.dp),
                            modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.EDITIONS_BUTTON),
                        ) {
                            Text("${LibraryCopy.editions(model.editions.size)} ▾", maxLines = 1)
                        }
                    }
                    if (model.canChooseLocalCover) {
                        FilledTonalButton(
                            onClick = { sheet = DetailSheet.COVER_PHOTO },
                            contentPadding = PaddingValues(horizontal = 12.dp),
                            modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.LOCAL_PHOTO_BUTTON),
                        ) {
                            Icon(PenIcons.Camera, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(if (model.hasLocalCover) LibraryCopy.CHANGE_LOCAL_PHOTO else LibraryCopy.ADD_LOCAL_PHOTO)
                        }
                    }
                }
            }

            if (pager != null) {
                AudioLanguageSection(variants) { index -> scope.launch { pager.animateScrollToPage(index) } }
            }
            PrimaryActionArea(model, actions, canWriteToPen, onRemove = { sheet = DetailSheet.REMOVE },
                onSwitchLanguage = { sheet = DetailSheet.SWITCH_LANGUAGE })
            model.languageNote?.let { LanguageNoteCard(it) }
            if (model.penConnected && !canWriteToPen && !model.demoMode) {
                Text(stringResource(R.string.ui_serial_unavailable_identity_unverified), style = MaterialTheme.typography.bodySmall)
            }

            if (model.problem != null) {
                Text(stringResource(R.string.msg_unreadable_header), style = MaterialTheme.typography.bodyMedium, color = colors.error)
            }

            when {
                model.description != null -> Surface(
                    shape = MaterialTheme.shapes.large,
                    color = colors.surfaceContainer,
                    modifier = Modifier.fillMaxWidth().testTag(LibraryTags.DESCRIPTION),
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(LibraryCopy.ABOUT, style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
                        Text(model.description, style = MaterialTheme.typography.bodyMedium)
                    }
                }
                model.editionTitlesDisagree -> Text(
                    LibraryCopy.EDITION_NOT_CHOSEN,
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                )
            }

            if (model.showMultiPenControls) MultiPenCard(model, actions)

            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(
                    onClick = { actions.onOpenFileDetails(); sheet = DetailSheet.FILE_DETAILS },
                    modifier = Modifier.weight(1f).heightIn(min = MinTouchTarget).testTag(LibraryTags.FILE_DETAILS_BUTTON),
                ) {
                    Icon(PenIcons.File, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(LibraryCopy.FILE_DETAILS)
                }
                OutlinedButton(
                    onClick = { sheet = DetailSheet.PHONE_COPIES },
                    modifier = Modifier.weight(1f).heightIn(min = MinTouchTarget).testTag(LibraryTags.PHONE_COPIES_BUTTON),
                ) {
                    Icon(PenIcons.Phone, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(LibraryCopy.PHONE_COPIES)
                }
            }
        }
    }

    val close = { sheet = DetailSheet.NONE }
    when (sheet) {
        DetailSheet.NONE -> Unit
        DetailSheet.REMOVE -> {
            val shared = if (model.sharesAudioId) {
                stringResource(R.string.ui_other_files_share_this_audio_id_and_will_stay_on_the_pen_related_con)
            } else ""
            if (model.removable && canWriteToPen && model.transfer == null) {
                ActionConfirmSheet(
                    title = LibraryCopy.removeTitle(model.penName),
                    body = PenCopy.removeBody(model.title, sizeText(model.sizeBytes), if (shared.isEmpty()) "" else "\n\n$shared"),
                    confirmLabel = stringResource(R.string.ui_remove_from_pen),
                    destructive = true,
                    onConfirm = { submit(DetailSheet.REMOVE, action = actions.onRemoveFromPen) },
                    onDismiss = close,
                )
            } else {
                // The pen disconnected or the file became protected while the sheet was pending.
                LaunchedEffect(Unit) { close() }
            }
        }
        DetailSheet.SWITCH_LANGUAGE -> {
            val offer = model.languageSwitch
            if (offer != null && canWriteToPen && model.transfer == null) {
                ActionConfirmSheet(
                    title = LibraryCopy.switchConfirmTitle(offer.to),
                    body = LibraryCopy.switchConfirmBody(offer, model.penName, sizeText(model.sizeBytes)),
                    confirmLabel = LibraryCopy.SWITCH_CONFIRM,
                    destructive = true,
                    onConfirm = { submit(DetailSheet.SWITCH_LANGUAGE, action = actions.onSwitchLanguage) },
                    onDismiss = close,
                )
            } else {
                // The pen, its files or the transfer state changed while the sheet was pending.
                LaunchedEffect(Unit) { close() }
            }
        }
        DetailSheet.FILE_DETAILS -> FileDetailsSheet(model, actions.onOpenPublisherPage, onDismiss = close)
        DetailSheet.PHONE_COPIES -> PhoneCopiesSheet(
            model = model.copy(phoneCopies = model.phoneCopies.copy(canRestore = model.phoneCopies.canRestore && canWriteToPen)),
            onSaveCopy = { submit(DetailSheet.PHONE_COPIES, action = actions.onSavePhoneCopy) },
            onRestore = { submit(DetailSheet.PHONE_COPIES, action = actions.onRestoreBackup) },
            onDeleteDownload = { submit(DetailSheet.PHONE_COPIES, DetailSheet.DELETE_DOWNLOAD) },
            onDeleteBackups = { submit(DetailSheet.PHONE_COPIES, DetailSheet.DELETE_BACKUPS) },
            onDismiss = { submit(DetailSheet.PHONE_COPIES) },
        )
        DetailSheet.DELETE_DOWNLOAD -> {
            val bytes = model.phoneCopies.downloadBytes
            val entry = model.entry
            if (bytes != null && entry != null && model.transfer == null && !model.demoMode) {
                ActionConfirmSheet(
                    title = "${LibraryCopy.DELETE_DOWNLOAD}?",
                    body = LibraryCopy.deleteDownloadBody(model.title, sizeText(bytes)),
                    confirmLabel = stringResource(R.string.ui_delete),
                    destructive = true,
                    onConfirm = { submit(DetailSheet.DELETE_DOWNLOAD) { actions.onDeleteDownload(entry) } },
                    onDismiss = close,
                )
            } else LaunchedEffect(Unit) { close() }
        }
        DetailSheet.DELETE_BACKUPS -> {
            val backup = model.phoneCopies.backup
            if (backup != null && model.transfer == null && !model.demoMode) {
                ActionConfirmSheet(
                    title = "${LibraryCopy.DELETE_BACKUPS}?",
                    body = LibraryCopy.deleteBackupsBody(model.title),
                    confirmLabel = stringResource(R.string.ui_delete),
                    destructive = true,
                    onConfirm = { submit(DetailSheet.DELETE_BACKUPS) { actions.onDeleteBackups(backup, model.entry) } },
                    onDismiss = close,
                )
            } else LaunchedEffect(Unit) { close() }
        }
        DetailSheet.EDITIONS -> EditionSwitcherSheet(
            editions = model.editions,
            selected = model.selectedEdition,
            kind = model.kind,
            onSelect = { close(); actions.onSelectEdition(it) },
            onDismiss = close,
        )
        DetailSheet.COVER_PHOTO -> CoverPhotoSheet(
            hasLocalCover = model.hasLocalCover,
            onChoose = { submit(DetailSheet.COVER_PHOTO) { actions.onChooseCoverPhoto(model.coverFilename) } },
            onRemove = { submit(DetailSheet.COVER_PHOTO) { actions.onRemoveCoverPhoto(model.coverFilename) } },
            onDismiss = close,
        )
    }
}

@Composable
internal fun ageText(from: Int?, to: Int?): String? = when {
    from == null -> null
    to != null && to != from -> stringResource(R.string.ui_age_range, from, to)
    else -> stringResource(R.string.ui_age_min, from)
}

@Composable
private fun MetaTag(text: String) {
    Surface(shape = RoundedCornerShape(6.dp), color = MaterialTheme.colorScheme.surfaceContainerHighest) {
        Text(text, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

@Composable
private fun ActionCard(
    container: androidx.compose.ui.graphics.Color,
    content: androidx.compose.ui.graphics.Color,
    tag: String,
    body: @Composable () -> Unit,
) {
    Surface(
        shape = MaterialTheme.shapes.large,
        color = container,
        contentColor = content,
        modifier = Modifier.fillMaxWidth().testTag(tag),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) { body() }
    }
}

@Composable
private fun CardHeadline(icon: ImageVector, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
        Text(text, style = MaterialTheme.typography.titleMedium)
    }
}

@Composable
private fun PrimaryActionArea(
    model: TitleDetailModel,
    actions: TitleDetailActions,
    canWriteToPen: Boolean,
    onRemove: () -> Unit,
    onSwitchLanguage: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val status = LocalPenStatusColors.current
    val offer = model.languageSwitch
    // Another language of this book is on the pen: a plain install would leave two files with one
    // audio ID, so the only write offered is the confirmed, backup-first switch.
    if (offer != null && (model.primaryAction == PrimaryTitleAction.INSTALL_NOW || model.primaryAction == PrimaryTitleAction.RESTORE_OFFLINE)) {
        ActionCard(colors.surfaceContainerHigh, colors.onSurface, LibraryTags.SWITCH_LANGUAGE_CARD) {
            CardHeadline(PenIcons.Info, LibraryCopy.AUDIO_LANGUAGE)
            Text(LibraryCopy.switchNotice(offer, model.penName), style = MaterialTheme.typography.bodyMedium)
            Button(
                onClick = onSwitchLanguage,
                enabled = canWriteToPen && offer.fits != false,
                modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag(LibraryTags.SWITCH_LANGUAGE),
            ) {
                Icon(PenIcons.Transfer, contentDescription = null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(10.dp))
                Text(LibraryCopy.switchTo(offer.to), style = MaterialTheme.typography.titleSmall)
            }
            if (offer.fits == false) {
                Text(
                    LibraryCopy.notEnoughSpace(model.penName),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.error,
                    modifier = Modifier.testTag(LibraryTags.SPACE_WARNING),
                )
            }
        }
        return
    }
    when (model.primaryAction) {
        PrimaryTitleAction.TRANSFERRING -> {
            val transfer = model.transfer ?: return
            ActionCard(colors.primaryContainer, colors.onPrimaryContainer, LibraryTags.INLINE_PROGRESS) {
                val headline = when {
                    transfer.waiting -> LibraryCopy.transferAction(taskText(transfer.action), transfer.target)
                    transfer.action.startsWith("Install") -> LibraryCopy.installingOn(transfer.target ?: model.penName)
                    else -> LibraryCopy.transferAction(taskText(transfer.action), transfer.target)
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(headline, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                    transfer.percent?.takeIf { !transfer.waiting }?.let {
                        Text("$it%", style = MaterialTheme.typography.titleMedium)
                    }
                }
                when {
                    transfer.waiting -> Unit
                    transfer.percent != null -> LinearProgressIndicator(progress = { transfer.percent / 100f }, modifier = Modifier.fillMaxWidth())
                    else -> LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        if (transfer.waiting) LibraryCopy.waitingInQueue(transfer.position) else transfer.stage,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.weight(1f),
                    )
                    key(transfer.id) {
                        OutlinedButton(
                            onClick = { actions.onCancelTransfer(transfer.id) },
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
                            modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.INLINE_CANCEL),
                        ) { Text(stringResource(R.string.ui_cancel)) }
                    }
                }
                if (!transfer.waiting && transfer.target != null) {
                    Text(stringResource(R.string.ui_keep_the_pen_connected_until_done), style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        PrimaryTitleAction.INSTALLED -> ActionCard(status.successContainer, status.onSuccessContainer, LibraryTags.INSTALLED_CARD) {
            CardHeadline(PenIcons.Check, LibraryCopy.installedOn(model.penName))
            Text(
                if (model.penConnected) LibraryCopy.INSTALLED_DETAIL else LibraryCopy.installedOffline(model.penName),
                style = MaterialTheme.typography.bodySmall,
            )
            when {
                model.protectedFile -> Text(
                    LibraryCopy.SHARED_SUPPORT,
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.testTag(LibraryTags.PROTECTED),
                )
                model.removable -> OutlinedButton(
                    onClick = onRemove,
                    enabled = canWriteToPen,
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.REMOVE_BUTTON),
                ) { Text(LibraryCopy.REMOVE_ELLIPSIS) }
            }
        }
        PrimaryTitleAction.INSTALL_NOW -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (model.filenameConflict) {
                FilenameConflict()
            } else if (model.canInstall) {
                Button(
                    onClick = actions.onPutOnPen,
                    // Never beside another language of this book; that write is the confirmed switch only.
                    enabled = canWriteToPen && model.otherLanguageOnPen == null,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag(LibraryTags.PUT_ON_PEN),
                ) {
                    Icon(PenIcons.Transfer, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(10.dp))
                    Text(LibraryCopy.putOnPenSize(sizeText(model.sizeBytes)), style = MaterialTheme.typography.titleSmall)
                }
                Text(
                    LibraryCopy.retentionSubtitle(model.audioRetention, model.phoneCopies.downloadBytes != null),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (model.fitsOnPen == false) {
                    Text(
                        LibraryCopy.notEnoughSpace(model.penName),
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.error,
                        modifier = Modifier.testTag(LibraryTags.SPACE_WARNING),
                    )
                }
            } else {
                NotInCatalog()
            }
        }
        PrimaryTitleAction.QUEUE_FOR_PEN -> ActionCard(colors.surfaceContainerHigh, colors.onSurface, LibraryTags.UNPLUGGED_CARD) {
            CardHeadline(PenIcons.Usb, LibraryCopy.UNPLUGGED_TITLE)
            when {
                model.filenameConflict -> FilenameConflict()
                !model.canInstall -> Text(LibraryCopy.NOT_IN_CATALOG, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                model.penName == null -> Text(LibraryCopy.NO_PEN_BODY, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                else -> {
                    Text(LibraryCopy.unpluggedBody(model.penName), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    Button(
                        onClick = actions.onQueueForPen,
                        modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.QUEUE_BUTTON),
                    ) { Text(LibraryCopy.QUEUE_FOR_NEXT_CONNECT) }
                }
            }
        }
        PrimaryTitleAction.QUEUED_FOR_PEN -> ActionCard(colors.secondaryContainer, colors.onSecondaryContainer, LibraryTags.QUEUED_CARD) {
            CardHeadline(PenIcons.Transfer, LibraryCopy.queuedFor(model.penName))
            Text(LibraryCopy.queuedBody(model.penName), style = MaterialTheme.typography.bodyMedium)
            OutlinedButton(
                onClick = actions.onRemoveFromQueue,
                modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.UNQUEUE_BUTTON),
            ) { Text(LibraryCopy.REMOVE_FROM_QUEUE) }
        }
        PrimaryTitleAction.RESTORE_OFFLINE -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (model.filenameConflict) {
                FilenameConflict()
            } else {
                Button(
                    onClick = actions.onRestoreBackup,
                    enabled = canWriteToPen && model.otherLanguageOnPen == null,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag(LibraryTags.RESTORE_BUTTON),
                ) { Text(LibraryCopy.RESTORE_OFFLINE, style = MaterialTheme.typography.titleSmall) }
                Text(LibraryCopy.RESTORE_OFFLINE_BODY, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
        }
    }
}

/** Keeps the cover page and the Title Details route in sync after a swipe or chip tap. */
@Composable
private fun rememberLanguageCoverPager(
    variants: List<TitleLanguageVariant>,
    onSelect: (AppRoute.TitleDetail) -> Unit,
): PagerState {
    val currentPage = variants.indexOfFirst { it.current }.coerceAtLeast(0)
    val pager = rememberPagerState(initialPage = currentPage) { variants.size }
    val latestVariants by rememberUpdatedState(variants)
    val select by rememberUpdatedState(onSelect)

    LaunchedEffect(pager, currentPage) {
        // A route change (including restored navigation) determines which cover is shown.
        if (pager.settledPage != currentPage) pager.scrollToPage(currentPage)
    }
    LaunchedEffect(pager) {
        // Both swipes and chip animations navigate once, after they reach the new cover.
        snapshotFlow { pager.settledPage }.drop(1).collect { index ->
            latestVariants.getOrNull(index)?.takeUnless { it.current }?.let { select(it.route) }
        }
    }
    return pager
}

@Composable
private fun LanguageCoverCarousel(
    variants: List<TitleLanguageVariant>,
    pager: PagerState,
    coverSeed: Int,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val shown = variants.getOrNull(pager.currentPage) ?: variants.first()
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        HorizontalPager(
            state = pager,
            pageSpacing = 8.dp,
            key = { variants[it].language },
            modifier = Modifier.fillMaxWidth().testTag(LibraryTags.COVER_PAGER),
        ) { index ->
            val variant = variants[index]
            BookCover(variant.title, variant.kind, coverSeed, variant.cover, Modifier.fillMaxWidth())
        }
        Surface(
            color = colors.surfaceContainerHighest,
            shape = MaterialTheme.shapes.small,
        ) {
            Text(
                shown.language.name,
                style = MaterialTheme.typography.labelSmall,
                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    .semantics { contentDescription = LibraryCopy.languageName(shown.language) }
                    .testTag(LibraryTags.COVER_LANGUAGE),
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            variants.indices.forEach { index ->
                val color = if (index == pager.currentPage) colors.primary else colors.outline
                Box(Modifier.size(6.dp).background(color, CircleShape))
            }
        }
    }
}

/**
 * There is one chip per audio language. The outline and selection semantics identify the language
 * shown in Title Details. The success color, check and spoken label identify installed files.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AudioLanguageSection(variants: List<TitleLanguageVariant>, onSelect: (Int) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val status = LocalPenStatusColors.current
    Surface(
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerLow,
        modifier = Modifier.fillMaxWidth().testTag(LibraryTags.AUDIO_LANGUAGE),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(LibraryCopy.AUDIO_LANGUAGE, style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
            Text(LibraryCopy.AUDIO_LANGUAGE_BODY, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                variants.forEachIndexed { index, variant ->
                    val description = LibraryCopy.languageVariantDescription(variant)
                    val containerColor = if (variant.onPen) status.successContainer else Color.Transparent
                    val labelColor = if (variant.onPen) status.onSuccessContainer else colors.onSurfaceVariant
                    FilterChip(
                        selected = variant.current,
                        onClick = { onSelect(index) },
                        colors = FilterChipDefaults.filterChipColors(
                            containerColor = containerColor,
                            labelColor = labelColor,
                            iconColor = labelColor,
                            selectedContainerColor = containerColor,
                            selectedLabelColor = labelColor,
                            selectedLeadingIconColor = labelColor,
                        ),
                        border = FilterChipDefaults.filterChipBorder(
                            enabled = true,
                            selected = variant.current,
                            borderColor = colors.outline,
                            borderWidth = if (variant.onPen) 0.dp else 1.dp,
                            selectedBorderColor = colors.primary,
                            selectedBorderWidth = 2.dp,
                        ),
                        label = { Text(variant.language.name, maxLines = 1) },
                        leadingIcon = if (variant.onPen) {
                            { Icon(PenIcons.Check, contentDescription = null, modifier = Modifier.size(16.dp)) }
                        } else null,
                        modifier = Modifier
                            .heightIn(min = MinTouchTarget)
                            .semantics { contentDescription = description }
                            .testTag(LibraryTags.languageVariant(variant.language)),
                    )
                }
            }
        }
    }
}

/** Pen-language mismatch: reassuring when adapted on install, amber when the pen may ignore the file. */
@Composable
private fun LanguageNoteCard(note: TitleLanguageNote) {
    val colors = MaterialTheme.colorScheme
    val status = LocalPenStatusColors.current
    val (container, content) = if (note.adapted) colors.secondaryContainer to colors.onSecondaryContainer
        else status.warningContainer to status.onWarningContainer
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = container,
        contentColor = content,
        modifier = Modifier.fillMaxWidth().testTag(if (note.adapted) LibraryTags.LANGUAGE_NOTE else LibraryTags.LANGUAGE_WARNING),
    ) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(if (note.adapted) PenIcons.Info else PenIcons.Warning, contentDescription = null, modifier = Modifier.size(20.dp))
            Text(LibraryCopy.languageNote(note), style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun FilenameConflict() {
    Text(
        stringResource(R.string.ui_conflicting_filenames_need_review_no_existing_file_will_be_overwritt),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.error,
    )
}

@Composable
private fun NotInCatalog() {
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = Modifier.fillMaxWidth().testTag(LibraryTags.NOT_IN_CATALOG),
    ) {
        Text(LibraryCopy.NOT_IN_CATALOG, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(16.dp))
    }
}

@Composable
private fun MultiPenCard(model: TitleDetailModel, actions: TitleDetailActions) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerLow,
        modifier = Modifier.fillMaxWidth().testTag(LibraryTags.MULTI_PEN_CARD),
    ) {
        Column(Modifier.padding(vertical = 12.dp)) {
            Text(
                LibraryCopy.WHICH_PENS,
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(horizontal = 16.dp).semantics { heading() },
            )
            Text(
                LibraryCopy.WHICH_PENS_BODY,
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            Spacer(Modifier.height(4.dp))
            PenCheckRow(
                label = LibraryCopy.ALL_PENS,
                detail = null,
                checked = model.allPensChecked,
                enabled = true,
                tag = LibraryTags.ALL_PENS,
                bold = true,
            ) { actions.onSetAllPens(it) }
            HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = colors.outlineVariant)
            model.penOptions.forEach { option ->
                PenCheckRow(
                    label = option.name,
                    detail = when {
                        option.installed -> LibraryCopy.PEN_ON
                        option.selected -> LibraryCopy.PEN_QUEUED
                        else -> LibraryCopy.PEN_NOT_SELECTED
                    },
                    checked = option.installed || option.selected,
                    // A pen that already has the file shows it as checked; removal happens on the pen.
                    enabled = !option.installed,
                    tag = LibraryTags.pen(option.profileId),
                ) { actions.onSetPenSelection(option.profileId, it) }
            }
        }
    }
}

@Composable
private fun PenCheckRow(
    label: String,
    detail: String?,
    checked: Boolean,
    enabled: Boolean,
    tag: String,
    bold: Boolean = false,
    onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .toggleable(value = checked, enabled = enabled, role = Role.Checkbox, onValueChange = onChange)
            .padding(horizontal = 16.dp)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Checkbox(checked = checked, onCheckedChange = null, enabled = enabled)
        Text(
            label,
            style = if (bold) MaterialTheme.typography.titleSmall else MaterialTheme.typography.bodyLarge,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(start = 12.dp),
        )
        if (detail != null) {
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
