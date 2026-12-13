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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.PenProfiles
import io.github.kzahel.tiptoimanager.PenSort
import io.github.kzahel.tiptoimanager.PenStorageSummary
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.ResolvedTapRequest

/**
 * Everyday Pen home: pen identity and storage at a glance, 1-tap hero cards for child-tapped
 * and waiting titles, and the full searchable/sortable installed list (no item cap).
 *
 * Multi-pen controls (switcher pill and sheet) appear only with 2+ known pens. Typing in search
 * or the rename sheet stays local to Compose; nothing is written until a callback fires.
 * [onDismissTap] hides a tap request for this app session only; `system/download.log` is never
 * written.
 */
@Composable
fun PenHomeScreen(
    model: PenScreenModel,
    onConnect: () -> Unit,
    onSelectPen: (profileId: String) -> Unit,
    onRename: (profileId: String, name: String) -> Unit,
    onOpenStorage: () -> Unit,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onInstallTapped: (ResolvedTapRequest.Ready) -> Unit,
    onDismissTap: (audioId: Int) -> Unit,
    onAutoInstallTappedChange: (Boolean) -> Unit,
    onInstallWaiting: () -> Unit,
    onReviewWaiting: () -> Unit,
    onOpenLibrary: () -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    listState: LazyListState = rememberLazyListState(),
) {
    var query by rememberSaveable { mutableStateOf("") }
    var sort by rememberSaveable { mutableStateOf(PenSort.TITLE) }
    var renamingProfileId by rememberSaveable { mutableStateOf<String?>(null) }
    var switching by rememberSaveable { mutableStateOf(false) }
    val viewed = model.viewed

    Column(modifier.fillMaxSize().padding(contentPadding).testTag(PenScreenTags.PEN_HOME)) {
        PenScreenHeader(
            title = PenCopy.MY_PEN,
            titleContent = if (model.showMultiPenControls && viewed != null) {
                { PenSwitcherPill(viewed, onClick = { switching = true }) }
            } else null,
            actions = {
                IconButton(onClick = onConnect, modifier = Modifier.testTag(PenScreenTags.CONNECTION_GUIDE)) {
                    Icon(PenIcons.Usb, contentDescription = PenCopy.CONNECTION_GUIDE)
                }
            },
        )
        if (viewed == null) {
            FirstRunHero(onConnect, Modifier.padding(16.dp))
            return@Column
        }
        val filtered = model.titles.filter { it.matches(query) }.sortedFor(sort)
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            state = listState,
            contentPadding = PaddingValues(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            item(key = "hero") {
                PenHeroCard(
                    viewed, model.storage, model.titles.size,
                    onRename = { renamingProfileId = viewed.profileId }, onOpenStorage = onOpenStorage,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
            }
            items(model.tapPrompts, key = { "tap-${it.request.audioId}" }) { prompt ->
                val cardModifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)
                when (val request = prompt.request) {
                    is ResolvedTapRequest.Ready -> TapReadyCard(
                        prompt, request, model.autoInstallTapped, onAutoInstallTappedChange,
                        onInstall = { onInstallTapped(request) }, onCancel = { onDismissTap(request.audioId) }, modifier = cardModifier,
                    )
                    else -> TapReviewCard(request, onDismiss = { onDismissTap(request.audioId) }, onOpenLibrary, cardModifier)
                }
            }
            model.waiting?.let { waiting ->
                item(key = "waiting") {
                    WaitingCard(
                        waiting, viewed, showReview = model.showMultiPenControls || waiting.conflicts > 0,
                        onInstall = onInstallWaiting, onReview = onReviewWaiting,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    )
                }
            }
            item(key = "installed-header") {
                Text(
                    PenCopy.installedTitles(model.titles.size),
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp).semantics { heading() },
                )
            }
            item(key = "search") { InstalledSearch(query, { query = it }, Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }
            item(key = "sort") {
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SortChips(
                        listOf(
                            PenSort.TITLE to stringResource(R.string.label_title),
                            PenSort.LARGEST to PenCopy.SORT_LARGEST,
                            PenSort.NEWEST to PenCopy.SORT_NEWEST,
                            PenSort.OLDEST to PenCopy.SORT_OLDEST,
                        ),
                        selected = sort, onSelect = { sort = it },
                    )
                    if (sort.isDateSort) {
                        Text(
                            stringResource(R.string.ui_file_modified_date_not_last_played),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
            if (filtered.isEmpty()) {
                item(key = "empty") {
                    Text(
                        if (model.titles.isEmpty()) PenCopy.NO_TITLES else stringResource(R.string.ui_no_matches),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth().padding(24.dp),
                    )
                }
            }
            items(filtered, key = { "title-${it.filename}-${it.audioId}" }) { title ->
                PenTitleRow(title, showDate = sort.isDateSort, onClick = { onOpenTitle(title.route) })
            }
        }
    }

    if (viewed != null && viewed.profileId == renamingProfileId) {
        val nameError = stringResource(R.string.error_use_a_name_with_1_40_characters)
        TextInputSheet(
            title = stringResource(R.string.ui_rename_pen),
            label = stringResource(R.string.ui_pen_name),
            initialValue = viewed.name,
            onSave = { name -> renamingProfileId = null; onRename(viewed.profileId, name) },
            onDismiss = { renamingProfileId = null },
            validate = { name -> if (runCatching { PenProfiles.validName(name) }.isSuccess) null else nameError },
        )
    }
    if (switching && model.showMultiPenControls) {
        PenSwitcherSheet(
            pens = model.pens,
            selectedId = viewed?.profileId,
            onSelect = { id -> switching = false; if (id != viewed?.profileId) onSelectPen(id) },
            onConnectAnother = { switching = false; onConnect() },
            onDismiss = { switching = false },
        )
    }
}

private fun PenTitle.matches(query: String): Boolean {
    val q = query.trim()
    return q.isEmpty() || title.contains(q, true) || filename.contains(q, true) || audioId?.toString() == q
}

@Composable
private fun StatusDot(connected: Boolean, modifier: Modifier = Modifier) {
    val color = if (connected) LocalPenStatusColors.current.success else MaterialTheme.colorScheme.outline
    Box(modifier.size(10.dp).background(color, CircleShape))
}

@Composable
private fun PenSwitcherPill(viewed: PenSummary, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(50),
        color = colors.secondaryContainer,
        contentColor = colors.onSecondaryContainer,
        modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.PEN_SWITCHER_PILL),
    ) {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            PenAvatar(size = 28.dp)
            Text(viewed.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false))
            StatusDot(viewed.connected)
            Text(if (viewed.connected) PenCopy.CONNECTED else PenCopy.OFFLINE, style = MaterialTheme.typography.labelLarge)
            Icon(PenIcons.ChevronDown, contentDescription = PenCopy.SWITCH_PEN, modifier = Modifier.size(18.dp))
        }
    }
}

/** Every known pen with its avatar, connection or last-seen status, and percent free. */
@Composable
fun PenSwitcherSheet(
    pens: List<PenSummary>,
    selectedId: String?,
    onSelect: (String) -> Unit,
    onConnectAnother: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(onDismiss = onDismiss, title = PenCopy.SWITCH_PEN, modifier = Modifier.testTag(PenScreenTags.PEN_SWITCHER_SHEET)) {
        pens.forEach { pen ->
            val selected = pen.profileId == selectedId
            Surface(
                onClick = { onSelect(pen.profileId) },
                shape = MaterialTheme.shapes.large,
                color = if (selected) colors.secondaryContainer else colors.surfaceContainerHigh,
                modifier = Modifier.fillMaxWidth().semantics { this.selected = selected }.testTag(PenScreenTags.penOption(pen.profileId)),
            ) {
                Row(
                    Modifier.heightIn(min = 64.dp).padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    PenAvatar(connected = pen.connected, size = 44.dp)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(pen.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(
                            if (pen.connected) stringResource(R.string.ui_connected_by_usb) else PenCopy.lastSeen(dateText(pen.lastSeen)),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant,
                        )
                    }
                    pen.percentFree?.let { Text(PenCopy.percentFree(it), style = MaterialTheme.typography.labelLarge) }
                    if (selected) Icon(PenIcons.Check, contentDescription = null, tint = colors.primary)
                }
            }
        }
        OutlinedButton(onClick = onConnectAnother, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
            Text(stringResource(R.string.ui_connect_another_pen))
        }
    }
}

@Composable
private fun FirstRunHero(onConnect: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.primaryContainer,
        contentColor = colors.onPrimaryContainer,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.FIRST_RUN),
    ) {
        Column(
            Modifier.padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PenAvatar(size = 96.dp)
            Text(PenCopy.WELCOME_TITLE, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center,
                modifier = Modifier.semantics { heading() })
            Text(stringResource(R.string.ui_connect_by_usb_and_choose_its_folder), style = MaterialTheme.typography.bodyLarge,
                textAlign = TextAlign.Center)
            Button(
                onClick = onConnect,
                modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.CONNECT_CTA),
            ) { Text(stringResource(R.string.ui_connect_your_pen)) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PenHeroCard(
    viewed: PenSummary,
    storage: PenStorageSummary?,
    installedCount: Int,
    onRename: () -> Unit,
    onOpenStorage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.surfaceContainerLow,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.PEN_HERO),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            // Rename moves below the name when the name column would get narrower than 200dp (large
            // font or a narrow phone) instead of truncating the name and breaking words mid-way.
            FlowRow(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                itemVerticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    Modifier.weight(1f).widthIn(min = 200.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    PenAvatar(connected = viewed.connected, size = 60.dp)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(viewed.name, style = MaterialTheme.typography.titleLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            StatusDot(viewed.connected)
                            Text(
                                if (viewed.connected) stringResource(R.string.ui_connected_by_usb)
                                else PenCopy.disconnectedLastSeen(dateText(viewed.lastSeen)),
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.onSurfaceVariant,
                            )
                        }
                        PenCopy.penLanguage(viewed.language)?.let {
                            Text(
                                it,
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.onSurfaceVariant,
                                modifier = Modifier.testTag(PenScreenTags.PEN_LANGUAGE),
                            )
                        }
                    }
                }
                OutlinedButton(
                    onClick = onRename,
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.RENAME_BUTTON),
                ) { Text(PenCopy.RENAME) }
            }
            if (storage != null) StorageGlance(storage, viewed.connected, installedCount, onOpenStorage)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StorageGlance(storage: PenStorageSummary, connected: Boolean, installedCount: Int, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerHighest,
        modifier = Modifier.fillMaxWidth().testTag(PenScreenTags.STORAGE_BAR),
    ) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(PenIcons.Storage, contentDescription = null, tint = colors.primary, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(storageHeadline(storage, connected), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                Icon(PenIcons.Chevron, contentDescription = PenCopy.STORAGE_DETAILS, tint = colors.onSurfaceVariant, modifier = Modifier.size(20.dp))
            }
            if (storage.percentFree != null) {
                StorageMeter(storage)
            } else if (storage.freeBytes != null) {
                Text(PenCopy.CAPACITY_UNKNOWN, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            // Wraps onto a second line at large font sizes instead of squeezing either text into a
            // one-word column (an unweighted sibling would otherwise claim the whole width).
            FlowRow(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(PenCopy.installedCount(installedCount), style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant, modifier = Modifier.padding(end = 12.dp))
                storage.estimatedTitlesRemaining?.let {
                    Text(PenCopy.moreTitlesFit(it), style = MaterialTheme.typography.labelMedium, color = colors.primary)
                }
            }
        }
    }
}

@Composable
internal fun storageHeadline(storage: PenStorageSummary, connected: Boolean): String {
    val free = storage.freeBytes ?: return stringResource(R.string.ui_free_space_is_unavailable).trim()
    val bytes = if (connected) stringResource(R.string.ui_1_s_free, sizeText(free))
        else stringResource(R.string.ui_1_s_free_last_observed, sizeText(free))
    return storage.percentFree?.let { "${PenCopy.percentFree(it)} · $bytes" } ?: bytes
}

@Composable
private fun TapReadyCard(
    prompt: TapPrompt,
    request: ResolvedTapRequest.Ready,
    autoInstall: Boolean,
    onAutoInstallChange: (Boolean) -> Unit,
    onInstall: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val title = prompt.title ?: request.entry.title
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.secondaryContainer,
        contentColor = colors.onSecondaryContainer,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.TAP_CARD),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                BookCover(title, prompt.kind, request.audioId, prompt.cover, Modifier.width(56.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(PenCopy.TAP_HEADLINE, style = MaterialTheme.typography.labelLarge)
                    Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(
                        listOfNotNull(prompt.sizeBytes?.let { sizeText(it) }, prompt.kind.label()).joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
            val transfer = prompt.transfer
            val transferring = transfer != null
            if (transfer != null) {
                TransferProgress(transfer)
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = MinTouchTarget)
                    .toggleable(value = autoInstall, enabled = !transferring, role = Role.Checkbox, onValueChange = onAutoInstallChange)
                    .testTag(PenScreenTags.TAP_AUTO_INSTALL),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Checkbox(checked = autoInstall, enabled = !transferring, onCheckedChange = null)
                Text(PenCopy.AUTO_INSTALL_TAPPED, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(start = 12.dp))
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                OutlinedButton(
                    onClick = onCancel,
                    enabled = !transferring,
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.TAP_CANCEL),
                ) { Text(stringResource(R.string.ui_cancel)) }
                Button(
                    onClick = onInstall,
                    enabled = !transferring,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.secondary, contentColor = colors.onSecondary),
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.TAP_INSTALL),
                ) {
                    Text(
                        transfer?.stage?.takeIf { it.isNotBlank() }
                            ?: if (transferring) stringResource(R.string.lib_badge_queued) else PenCopy.PUT_ON_PEN,
                    )
                }
            }
        }
    }
}

/** Ambiguous and unknown taps are never installed automatically; they only explain why. */
@Composable
private fun TapReviewCard(request: ResolvedTapRequest, onDismiss: () -> Unit, onOpenLibrary: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.surfaceContainerHigh,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.TAP_REVIEW_CARD),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(PenIcons.Warning, contentDescription = null, tint = colors.secondary)
                Text(PenCopy.TAP_REVIEW_HEADLINE, style = MaterialTheme.typography.titleSmall)
            }
            Text(
                when (request) {
                    is ResolvedTapRequest.Ambiguous -> PenCopy.tapAmbiguous(request.audioId, request.candidates.size)
                    else -> PenCopy.tapUnknown(request.audioId)
                },
                style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant,
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                TextButton(onClick = onDismiss, modifier = Modifier.heightIn(min = MinTouchTarget)) { Text(PenCopy.DISMISS) }
                OutlinedButton(onClick = onOpenLibrary, modifier = Modifier.heightIn(min = MinTouchTarget)) { Text(PenCopy.OPEN_LIBRARY) }
            }
        }
    }
}

@Composable
private fun WaitingCard(
    waiting: WaitingTitles,
    viewed: PenSummary,
    showReview: Boolean,
    onInstall: () -> Unit,
    onReview: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    if (!viewed.connected) {
        Surface(
            shape = MaterialTheme.shapes.extraLarge,
            color = colors.tertiaryContainer,
            contentColor = colors.onTertiaryContainer,
            modifier = modifier.fillMaxWidth().testTag(PenScreenTags.WAITING_OFFLINE),
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(PenCopy.waitingOffline(waiting.count), style = MaterialTheme.typography.titleSmall)
                Text(PenCopy.waitingOfflineDetail(viewed.name, waiting.titles), style = MaterialTheme.typography.bodyMedium)
            }
        }
        return
    }
    Surface(
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.primaryContainer,
        contentColor = colors.onPrimaryContainer,
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.WAITING_CARD),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(PenCopy.waitingHeadline(waiting.count, viewed.name), style = MaterialTheme.typography.titleMedium)
            Text(waiting.titles.joinToString(", "), style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
            Text(PenCopy.waitingDetail(sizeText(waiting.bytes), waiting.conflicts), style = MaterialTheme.typography.bodySmall)
            Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                if (showReview) {
                    OutlinedButton(
                        onClick = onReview,
                        modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.WAITING_REVIEW),
                    ) { Text(PenCopy.REVIEW) }
                }
                Button(
                    onClick = onInstall,
                    enabled = waiting.canInstallNow && !waiting.syncing,
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.WAITING_INSTALL),
                ) { Text(PenCopy.installWaiting(waiting.count)) }
            }
        }
    }
}

@Composable
private fun InstalledSearch(query: String, onQueryChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val focus = LocalFocusManager.current
    OutlinedTextField(
        value = query,
        onValueChange = onQueryChange,
        placeholder = { Text(stringResource(R.string.ui_search_titles_or_ids)) },
        leadingIcon = { Icon(PenIcons.Search, contentDescription = null) },
        trailingIcon = if (query.isNotEmpty()) {
            { IconButton(onClick = { onQueryChange("") }) { Icon(PenIcons.Close, contentDescription = stringResource(R.string.ui_cancel)) } }
        } else null,
        singleLine = true,
        shape = RoundedCornerShape(28.dp),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        modifier = modifier.fillMaxWidth().testTag(PenScreenTags.INSTALLED_SEARCH),
    )
}
