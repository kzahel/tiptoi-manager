package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.catalogLanguageName

/** Stable semantics tags for the Library and Title Details Compose UI tests. */
object LibraryTags {
    const val LIBRARY = "library"
    const val LANGUAGE_NOTE = "title-language-note"
    const val AUDIO_LANGUAGE = "title-audio-language"
    const val COVER_PAGER = "title-cover-pager"
    const val COVER_LANGUAGE = "title-cover-language"
    fun languageVariant(lang: CatalogLanguage) = "title-audio-language-${lang.name.lowercase()}"
    const val SWITCH_LANGUAGE_CARD = "title-switch-language-card"
    const val SWITCH_LANGUAGE = "title-switch-language"
    fun languageTag(key: String) = "library-language-tag-$key"
    const val LANGUAGE_WARNING = "title-language-warning"
    const val LANGUAGE_PILL = "library-language-pill"
    const val REFRESH = "library-refresh"
    const val REFRESH_BUSY = "library-refresh-busy"
    const val VIEW_TOGGLE = "library-view-toggle"
    const val SEARCH = "library-search"
    const val CLEAR_SEARCH = "library-clear-search"
    const val GRID = "library-grid"
    const val LIST = "library-list"
    const val EMPTY = "library-empty"
    const val LOAD_CATALOG = "library-load-catalog"
    const val NO_MATCHES = "library-no-matches"
    const val LANGUAGE_NOTICE = "library-language-notice"
    const val RESULT_COUNT = "library-result-count"
    fun filter(filter: LibraryFilter) = "library-filter-${filter.name.lowercase()}"
    fun card(key: String) = "library-card-$key"
    fun quickAction(key: String) = "library-quick-$key"
    fun badge(key: String) = "library-badge-$key"

    const val LANGUAGES_SHEET = "catalog-languages-sheet"
    const val LANGUAGES_DONE = "catalog-languages-done"
    fun language(lang: CatalogLanguage) = "catalog-language-${lang.name.lowercase()}"

    const val TITLE_DETAIL = "title-detail"
    const val DETAIL_TITLE = "title-detail-title"
    const val DETAIL_INFO = "title-detail-info"
    const val EDITIONS_BUTTON = "title-editions"
    const val LOCAL_PHOTO_BUTTON = "title-local-photo"
    const val PUT_ON_PEN = "title-put-on-pen"
    const val NOT_IN_CATALOG = "title-not-in-catalog"
    const val SPACE_WARNING = "title-space-warning"
    const val INLINE_PROGRESS = "title-inline-progress"
    const val INLINE_CANCEL = "title-inline-cancel"
    const val INSTALLED_CARD = "title-installed"
    const val REMOVE_BUTTON = "title-remove"
    const val PROTECTED = "title-protected"
    const val UNPLUGGED_CARD = "title-unplugged"
    const val QUEUE_BUTTON = "title-queue"
    const val QUEUED_CARD = "title-queued"
    const val UNQUEUE_BUTTON = "title-unqueue"
    const val RESTORE_BUTTON = "title-restore-offline"
    const val DESCRIPTION = "title-description"
    const val MULTI_PEN_CARD = "title-multi-pen"
    const val ALL_PENS = "title-all-pens"
    fun pen(profileId: String) = "title-pen-$profileId"
    const val FILE_DETAILS_BUTTON = "title-file-details"
    const val PHONE_COPIES_BUTTON = "title-phone-copies"

    const val FILE_DETAILS_SHEET = "file-details-sheet"
    const val PHONE_COPIES_SHEET = "phone-copies-sheet"
    const val EDITIONS_SHEET = "editions-sheet"
    fun edition(index: Int) = "edition-$index"
    const val COVER_PHOTO_SHEET = "cover-photo-sheet"
    const val CHOOSE_PHOTO = "cover-photo-choose"
    const val REMOVE_PHOTO = "cover-photo-remove"
    const val SAVE_COPY = "phone-copy-save"
    const val RESTORE_COPY = "phone-copy-restore"
    const val DELETE_DOWNLOAD = "phone-copy-delete-download"
    const val DELETE_BACKUPS = "phone-copy-delete-backups"
}

/** Saves the hoisted browse state across configuration changes and process death. */
val LibraryBrowseStateSaver: Saver<LibraryBrowseState, Any> = Saver(
    save = { listOf(it.query, it.filter.name, it.viewMode.name) },
    restore = { saved ->
        val values = saved as List<*>
        LibraryBrowseState(
            query = values[0] as String,
            filter = LibraryFilter.valueOf(values[1] as String),
            viewMode = LibraryViewMode.valueOf(values[2] as String),
        )
    },
)

internal fun LibraryFilter.label(): String = when (this) {
    LibraryFilter.ALL -> LibraryCopy.FILTER_ALL
    LibraryFilter.ON_PEN -> LibraryCopy.FILTER_ON_PEN
    LibraryFilter.GAMES -> LibraryCopy.FILTER_GAMES
    LibraryFilter.BOOKS -> LibraryCopy.FILTER_BOOKS
    LibraryFilter.QUEUED -> LibraryCopy.FILTER_QUEUED
    LibraryFilter.BACKUPS -> LibraryCopy.FILTER_BACKUPS
}

/**
 * The cover-forward Library: a fixed header (catalog languages pill, refresh, grid/list
 * toggle), instant search and filter chips above a 2-column [LazyVerticalGrid] or a
 * [LazyColumn]. Every matching title is reachable by scrolling; there is no item cap.
 */
@Composable
fun LibraryScreen(
    model: LibraryScreenModel,
    browse: LibraryBrowseState,
    onBrowseChange: (LibraryBrowseState) -> Unit,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onQuickAction: (LibraryItem, QuickAction) -> Unit,
    onRefreshCatalog: () -> Unit,
    onCatalogLanguagesChange: (Set<CatalogLanguage>) -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    gridState: LazyGridState = rememberLazyGridState(),
    listState: LazyListState = rememberLazyListState(),
) {
    var showLanguages by rememberSaveable { mutableStateOf(false) }
    val visible = remember(model, browse.query, browse.filter) { model.visible(browse) }

    Column(modifier.fillMaxSize().testTag(LibraryTags.LIBRARY)) {
        PenScreenHeader(title = AppCopy.TAB_LIBRARY) {
            FilledTonalButton(
                onClick = { showLanguages = true },
                contentPadding = PaddingValues(horizontal = 12.dp),
                modifier = Modifier
                    .heightIn(min = MinTouchTarget)
                    .semantics { contentDescription = LibraryCopy.catalogLanguagesDescription(model.catalogLanguages) }
                    .testTag(LibraryTags.LANGUAGE_PILL),
            ) { Text(catalogPillText(model.catalogLanguages), maxLines = 1) }
            Box(Modifier.size(MinTouchTarget), contentAlignment = Alignment.Center) {
                if (model.refreshing) {
                    CircularProgressIndicator(Modifier.size(20.dp).testTag(LibraryTags.REFRESH_BUSY), strokeWidth = 2.dp)
                } else {
                    IconButton(onClick = onRefreshCatalog, modifier = Modifier.testTag(LibraryTags.REFRESH)) {
                        Icon(PenIcons.Refresh, contentDescription = stringResource(R.string.ui_refresh_catalog))
                    }
                }
            }
            val toList = browse.viewMode == LibraryViewMode.GRID
            IconButton(
                onClick = { onBrowseChange(browse.copy(viewMode = browse.viewMode.toggled())) },
                modifier = Modifier.testTag(LibraryTags.VIEW_TOGGLE),
            ) {
                Icon(
                    if (toList) PenIcons.ListView else PenIcons.Grid,
                    contentDescription = if (toList) LibraryCopy.LIST_VIEW else LibraryCopy.GRID_VIEW,
                )
            }
        }
        LibrarySearch(browse.query, { onBrowseChange(browse.copy(query = it)) }, Modifier.padding(horizontal = 16.dp))
        Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            LibraryFilter.entries.forEach { filter ->
                val count = if (filter == LibraryFilter.QUEUED || filter == LibraryFilter.BACKUPS) model.count(filter) else 0
                val label = if (count > 0) LibraryCopy.withCount(filter.label(), count) else filter.label()
                FilterChip(
                    selected = browse.filter == filter,
                    onClick = { onBrowseChange(browse.copy(filter = filter)) },
                    label = { Text(label, maxLines = 1) },
                    leadingIcon = if (browse.filter == filter) {
                        { Icon(PenIcons.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                    } else null,
                    modifier = Modifier.heightIn(min = MinTouchTarget).testTag(LibraryTags.filter(filter)),
                )
            }
        }
        if (model.unavailableCatalogs.isNotEmpty()) {
            NoticeBanner(
                text = LibraryCopy.catalogFailure(model.unavailableCatalogs),
                actionLabel = stringResource(R.string.ui_refresh_catalog).takeUnless { model.refreshing },
                onAction = onRefreshCatalog,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp).testTag(LibraryTags.LANGUAGE_NOTICE),
                warning = true,
            )
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                !model.catalogLoaded && model.items.isEmpty() -> EmptyLibrary(model.refreshing, onRefreshCatalog, contentPadding)
                visible.isEmpty() -> NoMatches(browse, onBrowseChange, contentPadding)
                browse.viewMode == LibraryViewMode.GRID -> LibraryGrid(visible, model.showLanguageTags, gridState, onOpenTitle, onQuickAction, contentPadding)
                else -> LibraryList(visible, model.showLanguageTags, listState, onOpenTitle, onQuickAction, contentPadding)
            }
        }
    }

    if (showLanguages) {
        CatalogLanguagesSheet(
            selected = model.catalogLanguages,
            onChange = { if (it.isNotEmpty()) onCatalogLanguagesChange(it) },
            onDismiss = { showLanguages = false },
        )
    }
}

@Composable
private fun LibrarySearch(query: String, onQueryChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val focus = LocalFocusManager.current
    OutlinedTextField(
        value = query,
        onValueChange = onQueryChange,
        placeholder = { Text(stringResource(R.string.ui_search_titles_or_ids), maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { Icon(PenIcons.Search, contentDescription = null) },
        trailingIcon = if (query.isNotEmpty()) {
            {
                IconButton(onClick = { onQueryChange("") }, modifier = Modifier.testTag(LibraryTags.CLEAR_SEARCH)) {
                    Icon(PenIcons.Close, contentDescription = LibraryCopy.CLEAR_SEARCH)
                }
            }
        } else null,
        singleLine = true,
        shape = RoundedCornerShape(28.dp),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        modifier = modifier.fillMaxWidth().testTag(LibraryTags.SEARCH),
    )
}

@Composable
private fun NoticeBanner(
    text: String,
    actionLabel: String?,
    onAction: () -> Unit,
    modifier: Modifier = Modifier,
    warning: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = if (warning) colors.surfaceContainerHighest else colors.tertiaryContainer,
        contentColor = if (warning) colors.onSurface else colors.onTertiaryContainer,
        modifier = modifier.fillMaxWidth(),
    ) {
        Row(Modifier.padding(start = 12.dp, top = 6.dp, bottom = 6.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (warning) PenIcons.Warning else PenIcons.Info, contentDescription = null, modifier = Modifier.size(18.dp))
            Text(text, style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f).padding(horizontal = 10.dp))
            if (actionLabel != null) TextButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

@Composable
private fun EmptyLibrary(refreshing: Boolean, onLoad: () -> Unit, contentPadding: PaddingValues) {
    Column(
        Modifier.fillMaxSize().padding(contentPadding).padding(24.dp).testTag(LibraryTags.EMPTY),
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Surface(shape = CircleShape, color = MaterialTheme.colorScheme.primaryContainer, modifier = Modifier.size(72.dp)) {
            Box(contentAlignment = Alignment.Center) {
                Icon(PenIcons.Books, contentDescription = null, tint = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size(36.dp))
            }
        }
        Text(LibraryCopy.EMPTY_LIBRARY_TITLE, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(
            LibraryCopy.EMPTY_LIBRARY_BODY,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Button(
            onClick = onLoad,
            enabled = !refreshing,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.LOAD_CATALOG),
        ) {
            if (refreshing) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                Spacer(Modifier.width(12.dp))
                Text(LibraryCopy.REFRESHING)
            } else {
                Text(stringResource(R.string.ui_load_catalog))
            }
        }
    }
}

@Composable
private fun NoMatches(browse: LibraryBrowseState, onBrowseChange: (LibraryBrowseState) -> Unit, contentPadding: PaddingValues) {
    Column(
        Modifier.fillMaxWidth().padding(contentPadding).padding(24.dp).testTag(LibraryTags.NO_MATCHES),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(LibraryCopy.NO_MATCHING_TITLES, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (browse.query.isNotEmpty() || browse.filter != LibraryFilter.ALL) {
            TextButton(onClick = { onBrowseChange(browse.copy(query = "", filter = LibraryFilter.ALL)) }) {
                Text(LibraryCopy.FILTER_ALL)
            }
        }
    }
}

@Composable
private fun LibraryGrid(
    items: List<LibraryItem>,
    showLanguage: Boolean,
    state: LazyGridState,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onQuickAction: (LibraryItem, QuickAction) -> Unit,
    contentPadding: PaddingValues,
) {
    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        state = state,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier.fillMaxSize().testTag(LibraryTags.GRID),
    ) {
        items(items, key = { it.key }) { item ->
            LibraryGridCard(item, showLanguage, onOpenTitle, onQuickAction)
        }
    }
}

@Composable
private fun LibraryList(
    items: List<LibraryItem>,
    showLanguage: Boolean,
    state: LazyListState,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onQuickAction: (LibraryItem, QuickAction) -> Unit,
    contentPadding: PaddingValues,
) {
    LazyColumn(
        state = state,
        contentPadding = PaddingValues(top = 4.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
        modifier = Modifier.fillMaxSize().testTag(LibraryTags.LIST),
    ) {
        items(items, key = { it.key }) { item ->
            LibraryListRow(item, showLanguage, onOpenTitle, onQuickAction)
        }
    }
}

@Composable
private fun LibraryGridCard(
    item: LibraryItem,
    showLanguage: Boolean,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onQuickAction: (LibraryItem, QuickAction) -> Unit,
) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .clickable { onOpenTitle(item.route) }
            .testTag(LibraryTags.card(item.key)),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box {
            BookCover(item.title, item.kind, item.coverSeed, item.cover, Modifier.fillMaxWidth())
            StatusBadge(item, showLanguage, Modifier.align(Alignment.TopStart).padding(6.dp))
            item.quickAction?.let { action ->
                QuickActionButton(item, action, Modifier.align(Alignment.BottomEnd).padding(6.dp), onQuickAction)
            }
        }
        Text(item.title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (showLanguage) item.language?.let { LanguageTag(it, item.key) }
            KindTag(item.kind)
            Text(sizeText(item.sizeBytes), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun LibraryListRow(
    item: LibraryItem,
    showLanguage: Boolean,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onQuickAction: (LibraryItem, QuickAction) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 80.dp)
            .clickable { onOpenTitle(item.route) }
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .testTag(LibraryTags.card(item.key)),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BookCover(item.title, item.kind, item.coverSeed, item.cover, Modifier.width(52.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(item.title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            item.series?.takeIf { it != item.title }?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (showLanguage) item.language?.let { LanguageTag(it, item.key) }
                KindTag(item.kind)
                Text(sizeText(item.sizeBytes), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        val action = item.quickAction
        if (action != null && item.status != LibraryStatus.QUEUED) {
            QuickActionButton(item, action, Modifier, onQuickAction)
        } else {
            StatusBadge(item, showLanguage)
        }
    }
}

@Composable
private fun QuickActionButton(item: LibraryItem, action: QuickAction, modifier: Modifier, onQuickAction: (LibraryItem, QuickAction) -> Unit) {
    val description = when (action) {
        QuickAction.INSTALL -> LibraryCopy.quickInstall(item.title)
        QuickAction.QUEUE -> LibraryCopy.quickQueue(item.title)
    }
    FilledTonalIconButton(
        onClick = { onQuickAction(item, action) },
        modifier = modifier.size(MinTouchTarget).testTag(LibraryTags.quickAction(item.key)),
    ) { Icon(PenIcons.Plus, contentDescription = description) }
}

/** Compact feed code (`DE`, `FR`, …) when several catalog languages are browsed; spoken as the language name. */
@Composable
private fun LanguageTag(language: CatalogLanguage, key: String) {
    val name = catalogLanguageName(language)
    Surface(
        shape = RoundedCornerShape(6.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHighest,
        modifier = Modifier.semantics { contentDescription = name }.testTag(LibraryTags.languageTag(key)),
    ) {
        Text(language.name, style = MaterialTheme.typography.labelSmall, maxLines = 1,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

/** On pen / Queued / Backup (or Transferring), with a text label so color is never the only cue. */
@Composable
private fun StatusBadge(item: LibraryItem, showLanguage: Boolean, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val status = LocalPenStatusColors.current
    val installedLanguage = item.installedLanguage?.takeIf {
        item.onPen && !item.transferring && (it != item.language || showLanguage)
    }
    val (label, container, content) = when {
        item.transferring -> Triple(LibraryCopy.BADGE_TRANSFERRING, colors.primaryContainer, colors.onPrimaryContainer)
        item.status == LibraryStatus.ON_PEN -> Triple(LibraryCopy.onPenBadge(installedLanguage), status.successContainer, status.onSuccessContainer)
        item.status == LibraryStatus.QUEUED -> Triple(LibraryCopy.BADGE_QUEUED, colors.secondaryContainer, colors.onSecondaryContainer)
        item.status == LibraryStatus.BACKUP -> Triple(LibraryCopy.BADGE_BACKUP, colors.tertiaryContainer, colors.onTertiaryContainer)
        else -> return
    }
    Surface(
        shape = RoundedCornerShape(8.dp),
        color = container,
        contentColor = content,
        shadowElevation = 1.dp,
        modifier = modifier.testTag(LibraryTags.badge(item.key)).semantics {
            if (installedLanguage != null) contentDescription = LibraryCopy.installedLanguageDescription(installedLanguage)
        },
    ) {
        Row(Modifier.padding(horizontal = 6.dp, vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
            if (item.status == LibraryStatus.ON_PEN && !item.transferring) {
                Icon(PenIcons.Check, contentDescription = null, modifier = Modifier.size(14.dp))
                Spacer(Modifier.width(3.dp))
            }
            Text(label, style = MaterialTheme.typography.labelSmall, maxLines = if (installedLanguage == null) 1 else 2)
        }
    }
}
