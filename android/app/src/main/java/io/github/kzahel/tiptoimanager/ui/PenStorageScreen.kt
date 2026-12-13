package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.BookActions
import io.github.kzahel.tiptoimanager.PenSort
import io.github.kzahel.tiptoimanager.PenStorageSummary
import io.github.kzahel.tiptoimanager.R

/**
 * Storage for the viewed pen: a large free-space breakdown, an honest note on file dates, and a
 * sortable file list with Remove. Removal always goes through a destructive confirmation that
 * states the freed size and the verified phone backup; [onRemove] is called only after Confirm,
 * only while connected, and never for the shared support file (`WissenManage.gme` / ID 14999).
 */
@Composable
fun PenStorageScreen(
    model: PenScreenModel,
    onBack: () -> Unit,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onRemove: (PenTitle) -> Unit,
    onConnect: () -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    canRemove: Boolean = model.connected,
    connectionId: String? = null,
    listState: LazyListState = rememberLazyListState(),
) {
    var sort by rememberSaveable { mutableStateOf(PenSort.LARGEST) }
    val viewed = model.viewed
    val connected = model.connected
    // A pen swap or a changed inventory invalidates the original confirmation.
    var confirmKey by remember(viewed?.profileId, connectionId, canRemove, model.titles) { mutableStateOf<String?>(null) }
    val titles = remember(model.titles, sort) { model.titles.sortedFor(sort) }

    Column(modifier.fillMaxSize().padding(contentPadding).testTag(PenScreenTags.PEN_STORAGE)) {
        PenScreenHeader(title = stringResource(R.string.ui_storage), subtitle = viewed?.name, onBack = onBack)
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            state = listState,
            contentPadding = PaddingValues(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            model.storage?.let { storage ->
                item(key = "summary") { StorageBreakdown(storage, connected, viewed?.language, Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }
            }
            item(key = "honest-dates") { HonestDatesCard(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }
            if (viewed != null && !connected) {
                item(key = "disconnected") {
                    DisconnectedRemovalNotice(viewed.name, onConnect, Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
                }
            }
            item(key = "list-header") {
                Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            PenCopy.titlesOn(viewed?.name.orEmpty()),
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f).semantics { heading() },
                        )
                        Text(PenCopy.filesCount(titles.size), style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    SortChips(
                        listOf(
                            PenSort.LARGEST to PenCopy.SORT_LARGEST,
                            PenSort.OLDEST to PenCopy.SORT_OLDEST_LONG,
                            PenSort.TITLE to stringResource(R.string.label_title),
                        ),
                        selected = sort, onSelect = { sort = it },
                    )
                }
            }
            items(titles, key = { it.key }) { title ->
                PenTitleRow(
                    title,
                    showDate = true,
                    emphasizeSize = true,
                    onClick = { onOpenTitle(title.route) },
                ) {
                    if (title.isRemovable) {
                        RemoveButton(enabled = canRemove, onClick = { confirmKey = title.key }, tag = PenScreenTags.removeButton(title.filename))
                    } else {
                        ProtectedLabel(Modifier.testTag(PenScreenTags.protectedLabel(title.filename)))
                    }
                }
            }
        }
    }

    val pending = confirmKey?.let { key -> model.titles.find { it.key == key } }
        ?.takeIf { it.isRemovable && canRemove && viewed != null }
    if (confirmKey != null && pending == null) {
        // The file vanished, became protected, or the pen disconnected while the sheet was open.
        LaunchedEffect(confirmKey) { confirmKey = null }
    }
    if (pending != null && viewed != null) {
        val sharedWarning = if (pending.sharesAudioId) {
            stringResource(R.string.ui_other_files_share_this_audio_id_and_will_stay_on_the_pen_related_con)
        } else ""
        ActionConfirmSheet(
            title = stringResource(R.string.ui_remove_from_1_s, viewed.name),
            body = PenCopy.removeBody(pending.title, sizeText(pending.sizeBytes), sharedWarning),
            confirmLabel = stringResource(R.string.ui_remove_from_pen),
            destructive = true,
            onConfirm = {
                confirmKey = null
                if (pending.isRemovable && canRemove) onRemove(pending)
            },
            onDismiss = { confirmKey = null },
        )
    }
}

private val PenTitle.key: String get() = "$filename#${audioId ?: ""}"

/** Defense in depth: the model flag and the hard support-file rule must both allow removal. */
private val PenTitle.isRemovable: Boolean get() = removable && BookActions.removable(filename, audioId)

@Composable
private fun StorageBreakdown(storage: PenStorageSummary, connected: Boolean, language: String?, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.surfaceContainerLow,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.STORAGE_SUMMARY),
    ) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            val free = storage.freeBytes
            Row(verticalAlignment = Alignment.Bottom) {
                Text(
                    if (free != null) stringResource(R.string.ui_1_s_free, sizeText(free))
                    else stringResource(R.string.ui_free_space_is_unavailable).trim(),
                    style = MaterialTheme.typography.headlineMedium,
                    modifier = Modifier.weight(1f),
                )
                storage.totalBytes?.let {
                    Text(PenCopy.ofTotal(sizeText(it)), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
            }
            if (storage.percentFree != null) {
                StorageMeter(storage, height = 14.dp)
            } else if (free != null) {
                Text(PenCopy.CAPACITY_UNKNOWN, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            Row {
                Text(
                    storage.percentFree?.let { PenCopy.percentAvailable(it) }.orEmpty(),
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
                storage.estimatedTitlesRemaining?.let {
                    Text(PenCopy.moreTitlesFit(it), style = MaterialTheme.typography.titleSmall, color = colors.primary)
                }
            }
            Text(
                stringResource(R.string.ui_audio_files) + " · " + sizeText(storage.audioBytes) +
                    if (!connected && free != null) " · " + stringResource(R.string.ui_last_observed_free_space_1_s, sizeText(free)) else "",
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
            PenCopy.penLanguage(language)?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.testTag(PenScreenTags.STORAGE_PEN_LANGUAGE),
                )
            }
        }
    }
}

@Composable
private fun HonestDatesCard(modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.large,
        color = colors.tertiaryContainer,
        contentColor = colors.onTertiaryContainer,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.HONEST_DATES),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(PenCopy.HONEST_DATES_TITLE, style = MaterialTheme.typography.titleSmall)
            Text(PenCopy.HONEST_DATES, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun DisconnectedRemovalNotice(penName: String, onConnect: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerHigh,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.REMOVE_DISABLED),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(PenIcons.Usb, contentDescription = null, tint = colors.primary)
                Text(PenCopy.connectToRemove(penName), style = MaterialTheme.typography.bodyMedium)
            }
            Button(onClick = onConnect, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
                Text(stringResource(R.string.ui_connect_1_s, penName))
            }
        }
    }
}

@Composable
private fun RemoveButton(enabled: Boolean, onClick: () -> Unit, tag: String) {
    val colors = MaterialTheme.colorScheme
    FilledTonalButton(
        onClick = onClick,
        enabled = enabled,
        colors = ButtonDefaults.filledTonalButtonColors(containerColor = colors.errorContainer, contentColor = colors.onErrorContainer),
        modifier = Modifier.heightIn(min = MinTouchTarget).testTag(tag),
    ) { Text(stringResource(R.string.ui_remove)) }
}

@Composable
private fun ProtectedLabel(modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(shape = MaterialTheme.shapes.small, color = colors.surfaceContainerHighest, modifier = modifier) {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(PenCopy.PROTECTED, style = MaterialTheme.typography.labelMedium)
            Text(stringResource(R.string.ui_shared_support_file), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
        }
    }
}
