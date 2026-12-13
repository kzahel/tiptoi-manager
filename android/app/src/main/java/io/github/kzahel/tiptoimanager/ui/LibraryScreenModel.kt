package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AppLocales
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.BookActions
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.CatalogLanguageVariants
import io.github.kzahel.tiptoimanager.GmeLanguage
import io.github.kzahel.tiptoimanager.MultiPenDisclosure
import io.github.kzahel.tiptoimanager.OtherLanguageOnPen
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.PrimaryTitleAction
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.classifyProductKind
import io.github.kzahel.tiptoimanager.latestBackup
import io.github.kzahel.tiptoimanager.resolvePrimaryTitleAction
import io.github.kzahel.tiptoimanager.sameSelection
import java.text.Normalizer
import java.util.Locale

/*
 * Immutable inputs for the Library and Title Details screens. No Compose imports: the builders,
 * search and filters are JVM-tested, and the screens only render these snapshots. There is no
 * item cap anywhere; the lazy grid/list renders every catalog entry on demand.
 */

enum class LibraryViewMode {
    GRID, LIST;

    fun toggled(): LibraryViewMode = if (this == GRID) LIST else GRID
}

enum class LibraryFilter { ALL, ON_PEN, GAMES, BOOKS, QUEUED, BACKUPS }

/** Query, filter chip and layout. Hoisted by the caller so they survive navigation. */
data class LibraryBrowseState(
    val query: String = "",
    val filter: LibraryFilter = LibraryFilter.ALL,
    val viewMode: LibraryViewMode = LibraryViewMode.GRID,
)

/** One badge per card, in priority order. */
enum class LibraryStatus { ON_PEN, QUEUED, BACKUP, NONE }

/** The card's `+` button: install on the connected pen, or queue for the viewed pen's next connect. */
enum class QuickAction { INSTALL, QUEUE }

/** A catalog entry, a custom/unlisted file on the viewed pen, or an unlisted phone backup. */
data class LibraryItem(
    /** Unique and stable across recompositions (lazy list key). */
    val key: String,
    val filename: String,
    val audioId: Int?,
    val title: String,
    val series: String?,
    val kind: ProductKind,
    val sizeBytes: Long,
    val cover: CoverArt?,
    val entry: CatalogEntry?,
    /** Display feed; `null` for files shown independently of the active catalog languages. */
    val language: CatalogLanguage?,
    val onPen: Boolean,
    val queued: Boolean,
    val hasBackup: Boolean,
    val downloaded: Boolean,
    val transferring: Boolean,
    val quickAction: QuickAction?,
    /** Searchable title, series, editions and filenames, folded for case and diacritics. */
    val searchText: String,
    val installedLanguage: CatalogLanguage? = null,
    val representedLanguages: Set<CatalogLanguage> = setOfNotNull(language),
    val route: AppRoute.TitleDetail = AppRoute.TitleDetail(filename, audioId),
) {
    val status: LibraryStatus
        get() = when {
            onPen -> LibraryStatus.ON_PEN
            queued -> LibraryStatus.QUEUED
            hasBackup -> LibraryStatus.BACKUP
            else -> LibraryStatus.NONE
        }
    val coverSeed: Int get() = audioId ?: filename.lowercase().hashCode()
}

data class LibraryScreenModel(
    val items: List<LibraryItem> = emptyList(),
    val catalogLoaded: Boolean = false,
    val refreshing: Boolean = false,
    val catalogLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
    val penConnected: Boolean = false,
    val penName: String? = null,
    val unavailableCatalogs: Set<CatalogLanguage> = emptySet(),
) {
    /** Cards and rows show their feed code (`DE`, `FR`, …) once more than one language is browsed. */
    val showLanguageTags: Boolean get() = catalogLanguages.size > 1

    fun visible(browse: LibraryBrowseState): List<LibraryItem> =
        filterLibraryItems(items, browse.query, browse.filter, catalogLanguages)

    /** Chip counts over the language-visible items (before search). */
    fun count(filter: LibraryFilter): Int = filterLibraryItems(items, "", filter, catalogLanguages).size
}

/**
 * Language first (custom/unlisted files always pass), then [filter], then every whitespace
 * token of [query] must appear in the item's search text. An all-digit token also matches the
 * audio ID exactly, so `209` finds ID 209 without matching every title containing "209".
 */
fun filterLibraryItems(
    items: List<LibraryItem>,
    query: String,
    filter: LibraryFilter,
    languages: Set<CatalogLanguage>,
): List<LibraryItem> {
    val tokens = query.trim().foldForSearch().split(Regex("\\s+")).filter { it.isNotEmpty() }
    return items.filter { item ->
        (item.language == null || item.representedLanguages.any { it in languages }) &&
            when (filter) {
                LibraryFilter.ALL -> true
                LibraryFilter.ON_PEN -> item.onPen
                LibraryFilter.GAMES -> item.kind == ProductKind.GAME
                LibraryFilter.BOOKS -> item.kind == ProductKind.BOOK
                LibraryFilter.QUEUED -> item.queued && !item.onPen
                LibraryFilter.BACKUPS -> item.hasBackup
            } &&
            tokens.all { token ->
                token in item.searchText || (token.all(Char::isDigit) && token.toIntOrNull() == item.audioId)
            }
    }
}

/** Everything the Library and Title Details builders read, captured once per change. */
data class LibrarySnapshot(
    val catalog: List<CatalogEntry> = emptyList(),
    val profiles: List<PenProfile> = emptyList(),
    val viewedProfileId: String? = null,
    /** The viewed pen is plugged in and scanned right now. */
    val penConnected: Boolean = false,
    val family: List<CatalogEntry> = emptyList(),
    /** Verified removal backups, newest first. */
    val backups: List<RemovalBackup> = emptyList(),
    /** Phone download file names (cache keys) to their byte length. */
    val cachedDownloads: Map<String, Long> = emptyMap(),
    /** Optional verified GME header product ID per cached download file name. */
    val cachedDownloadIds: Map<String, Int?> = emptyMap(),
    val transfers: TransferQueueSnapshot = TransferQueueSnapshot(),
    val catalogLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
    val audioRetention: AudioRetention = AudioRetention.TRANSFER_ONLY,
    /** More → Play books in any language (D22). */
    val adaptForeignLanguageAudio: Boolean = true,
    val refreshing: Boolean = false,
    val demoMode: Boolean = false,
    val entryLanguages: Map<CatalogEntry, CatalogLanguage> = emptyMap(),
    val cachedCatalog: List<CatalogEntry> = catalog,
    val unavailableCatalogs: Set<CatalogLanguage> = emptySet(),
    /** Feed language of every cached entry, including inactive languages (per-book language variants). */
    val cachedEntryLanguages: Map<CatalogEntry, CatalogLanguage> = entryLanguages,
    /**
     * Each cached feed's own entry list before cross-feed deduplication, so per-book language
     * variants count companions per language ([CatalogLanguageVariants.forAudioId]).
     */
    val cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> =
        cachedEntryLanguages.entries.groupBy({ it.value }, { it.key }),
    /** App UI locale used to choose a display variant. */
    val uiLanguageTag: String? = null,
) {
    val viewed: PenProfile? get() = profiles.find { it.id == viewedProfileId }

    /** Same as `PenProfiles.targets`: the family selection (when used) plus this pen's additions. */
    fun targets(profile: PenProfile): List<CatalogEntry> =
        ((if (profile.useFamily) family else emptyList()) + profile.additions)
            .distinctBy { Triple(it.filename.lowercase(), it.id, it.cacheKey) }

    fun cached(entry: CatalogEntry): Boolean {
        if (demoMode || cachedDownloads[entry.cacheKey] != entry.size) return false
        return if (entry.cacheKey in cachedDownloadIds) cachedDownloadIds[entry.cacheKey] == entry.id else true
    }

    /** 1-to-1 language variants of [audioId] across all cached catalogs ([CatalogLanguageVariants]). */
    fun languageVariants(audioId: Int?): List<Pair<CatalogLanguage, CatalogEntry>> =
        if (demoMode) emptyList() else CatalogLanguageVariants.forAudioId(audioId, cachedCatalogsByLanguage)

    fun backup(filename: String, audioId: Int?, entry: CatalogEntry?): RemovalBackup? {
        if (demoMode) return null
        val profile = viewed
        return latestBackup(backups.filter { it.audioId == audioId }, filename,
            profile?.fingerprint, profile?.identity?.key, profile?.fingerprints.orEmpty(), entry)
    }
}

private fun filenameTitle(filename: String) = filename.removeSuffix(".gme").removeSuffix(".GME").replace('_', ' ')

private fun TransferItem.concerns(filename: String, audioId: Int?, entry: CatalogEntry?): Boolean =
    this.audioId == audioId &&
        (this.filename.equals(filename, true) || entry?.matchesFile(this.filename, audioId) == true)

/** The running or waiting transfer for this title, if any (never a finished one). */
internal fun TransferQueueSnapshot.forTitle(filename: String, audioId: Int?, entry: CatalogEntry?): TransferItem? =
    active?.takeIf { it.concerns(filename, audioId, entry) } ?: queued.firstOrNull { it.concerns(filename, audioId, entry) }

private val combiningMarks = Regex("\\p{M}+")

internal fun String.foldForSearch(): String =
    Normalizer.normalize(lowercase(Locale.ROOT), Normalizer.Form.NFD).replace(combiningMarks, "")

private fun searchText(vararg parts: String?, editions: List<BookInfo> = emptyList()): String =
    (parts.toList() + editions.flatMap { listOf(it.title, it.series) }).filterNotNull().filter { it.isNotBlank() }
        .distinct().joinToString("\n").foldForSearch()

internal fun catalogSearchText(
    entry: CatalogEntry,
    lookup: TitleLookup,
    book: BookInfo? = lookup.book(entry.filename, entry.id),
): String = searchText(book?.title, book?.series, entry.title, filenameTitle(entry.filename), entry.filename,
    editions = lookup.books(entry.filename, entry.id))

fun buildLibraryScreenModel(snapshot: LibrarySnapshot, lookup: TitleLookup): LibraryScreenModel {
    val viewed = snapshot.viewed
    val files = viewed?.files.orEmpty()
    val targets = viewed?.let(snapshot::targets).orEmpty()
    val connected = snapshot.penConnected && viewed != null

    fun quick(entry: CatalogEntry?, onPen: Boolean, queued: Boolean, transferring: Boolean): QuickAction? = when {
        entry == null || onPen || transferring -> null
        connected -> QuickAction.INSTALL
        viewed != null && !queued -> QuickAction.QUEUE
        else -> null
    }

    val cacheKeyCounts = snapshot.catalog.groupingBy { it.cacheKey }.eachCount()
    val filesById = files.groupBy { it.id }
    val backupsById = snapshot.backups.groupBy { it.audioId }
    val catalogById = snapshot.catalog.groupBy { it.id }
    val cachedFeeds = if (snapshot.demoMode) emptyMap() else snapshot.cachedCatalogsByLanguage
    val cachedFeedsById = cachedFeeds.flatMap { (language, entries) -> entries.map { language to it } }
        .groupBy { (_, entry) -> entry.id }
    val uiLanguage = AppLocales.primary(snapshot.uiLanguageTag)
    val penLanguage = CatalogLanguage.fromPenLanguage(viewed?.identity?.language)
    val activeLanguages = snapshot.catalogLanguages.ifEmpty { CatalogLanguage.DEFAULT }

    val unifiedVariants = mutableMapOf<Int, List<CatalogEntry>>()
    val idsWithMultipleVariantsOnPen = mutableSetOf<Int>()
    val unifiedItems = (catalogById.keys + filesById.keys + backupsById.keys).filterNotNull().mapNotNull { id ->
        val feeds = cachedFeedsById[id]?.groupBy({ it.first }, { it.second }) ?: return@mapNotNull null
        val variants = CatalogLanguageVariants.forAudioId(id, feeds)
        if (variants.isEmpty()) return@mapNotNull null
        val installedVariants = variants.filter { (_, entry) ->
            filesById[id].orEmpty().any { entry.matchesTitleFile(it.name, it.id) }
        }
        // Each installed filename needs its own card when an inventory contains multiple variants.
        if (installedVariants.size > 1) {
            idsWithMultipleVariantsOnPen += id
            return@mapNotNull null
        }
        val installed = installedVariants.singleOrNull()
        val backedUp = variants.firstOrNull { (_, entry) ->
            snapshot.backup(entry.filename, entry.id, entry) != null
        }
        val browsed = variants.filter { (language, _) -> language in activeLanguages }
        val inCatalog = variants.any { (_, variant) ->
            catalogById[id].orEmpty().any { variant.matchesTitleFile(it.filename, it.id) }
        }
        if (!inCatalog && installed == null && backedUp == null) return@mapNotNull null

        // forAudioId returns DE first, then the remaining feed order.
        val (displayLanguage, display) = browsed.firstOrNull { (language, _) -> language.code.substringBefore('_') == uiLanguage }
            ?: browsed.firstOrNull { (language, _) -> language == penLanguage }
            ?: browsed.firstOrNull() ?: installed ?: backedUp ?: return@mapNotNull null
        val entries = variants.map { it.second }
        unifiedVariants[display.id] = entries
        val queued = entries.filter { variant -> targets.any { sameSelection(it, variant) } }
        val onPen = installed != null
        val transferring = entries.any { snapshot.transfers.forTitle(it.filename, it.id, it) != null }
        val nameInUse = files.any { display.occupiesDestination(it.name) }
        val routeEntry = installed?.second ?: queued.singleOrNull() ?: display
        val book = lookup.book(display.filename, display.id)
        val coverBook = lookup.coverBook(display.filename, display.id)
        LibraryItem(
            key = "catalog:language-variants:${display.id}",
            filename = display.filename,
            audioId = display.id,
            title = book?.title ?: display.title,
            series = book?.series,
            kind = classifyProductKind(book ?: coverBook, display.filename, display.id, inCatalog = true),
            sizeBytes = display.size,
            cover = lookup.resolveCover(display.filename, coverBook),
            entry = display,
            language = displayLanguage.takeIf { it in activeLanguages },
            onPen = onPen,
            queued = !onPen && queued.isNotEmpty(),
            hasBackup = backedUp != null,
            downloaded = snapshot.cached(display),
            transferring = transferring,
            quickAction = if (nameInUse) null else quick(display, onPen, queued.isNotEmpty(), transferring),
            searchText = entries.joinToString("\n") { catalogSearchText(it, lookup) },
            installedLanguage = installed?.first,
            representedLanguages = variants.map { it.first }.toSet(),
            route = AppRoute.TitleDetail(routeEntry.filename, routeEntry.id),
        )
    }

    fun representedVariant(name: String, id: Int?) =
        unifiedVariants[id].orEmpty().any { it.matchesTitleFile(name, id) }

    val catalogItems = snapshot.catalog.filterNot { representedVariant(it.filename, it.id) }.map { entry ->
        val book = lookup.book(entry.filename, entry.id)
        val coverBook = lookup.coverBook(entry.filename, entry.id)
        val onPen = filesById[entry.id].orEmpty().any { entry.matchesTitleFile(it.name, it.id) }
        val nameInUse = files.any { entry.conflictsWithFile(it.name, it.id) }
        val queued = !onPen && targets.any { sameSelection(it, entry) }
        val transferring = snapshot.transfers.forTitle(entry.filename, entry.id, entry) != null
        val cacheKey = entry.cacheKey
        val rowKey = if (cacheKeyCounts.getValue(cacheKey) == 1) cacheKey else "$cacheKey:${entry.id}:${entry.filename}"
        LibraryItem(
            key = "catalog:$rowKey",
            filename = entry.filename,
            audioId = entry.id,
            title = book?.title ?: entry.title,
            series = book?.series,
            kind = classifyProductKind(book ?: coverBook, entry.filename, entry.id, inCatalog = true),
            sizeBytes = entry.size,
            cover = lookup.resolveCover(entry.filename, coverBook),
            entry = entry,
            language = snapshot.entryLanguages[entry],
            onPen = onPen,
            queued = queued,
            hasBackup = snapshot.backup(entry.filename, entry.id, entry) != null,
            downloaded = snapshot.cached(entry),
            transferring = transferring,
            quickAction = if (nameInUse || entry.id in idsWithMultipleVariantsOnPen) null
                else quick(entry, onPen, queued, transferring),
            searchText = catalogSearchText(entry, lookup, book),
        )
    }

    fun unlisted(name: String, id: Int?) =
        !representedVariant(name, id) && catalogById[id].orEmpty().none { it.matchesTitleFile(name, id) }
    val penItems = files.filter { unlisted(it.name, it.id) }.map { file ->
        val readable = file.problem == null
        val book = if (readable) lookup.book(file.name, file.id) else null
        val coverBook = if (readable) lookup.coverBook(file.name, file.id) else null
        LibraryItem(
            key = "pen:${file.name.lowercase(Locale.ROOT)}#${file.id}",
            filename = file.name,
            audioId = file.id,
            title = book?.title ?: filenameTitle(file.name),
            series = book?.series,
            kind = classifyProductKind(book ?: coverBook, file.name, file.id, inCatalog = false),
            sizeBytes = file.size,
            cover = lookup.resolveCover(file.name, coverBook),
            entry = null,
            language = null,
            onPen = true,
            queued = false,
            hasBackup = snapshot.backup(file.name, file.id, null) != null,
            downloaded = false,
            transferring = snapshot.transfers.forTitle(file.name, file.id, null) != null,
            quickAction = null,
            searchText = searchText(book?.title, book?.series, filenameTitle(file.name), file.name),
        )
    }

    val penKeys = penItems.map { it.filename.lowercase(Locale.ROOT) to it.audioId }.toSet()
    val backupItems = (if (snapshot.demoMode) emptyList() else snapshot.backups)
        .distinctBy { it.filename.lowercase(Locale.ROOT) to it.audioId }
        .filter { unlisted(it.filename, it.audioId) && (it.filename.lowercase(Locale.ROOT) to it.audioId) !in penKeys }
        .map { backup ->
            val book = lookup.book(backup.filename, backup.audioId)
            val coverBook = lookup.coverBook(backup.filename, backup.audioId)
            LibraryItem(
                key = "backup:${backup.filename.lowercase(Locale.ROOT)}#${backup.audioId}",
                filename = backup.filename,
                audioId = backup.audioId,
                title = book?.title ?: filenameTitle(backup.filename),
                series = book?.series,
                kind = classifyProductKind(book ?: coverBook, backup.filename, backup.audioId, inCatalog = false),
                sizeBytes = backup.size,
                cover = lookup.resolveCover(backup.filename, coverBook),
                entry = null,
                language = null,
                onPen = false,
                queued = false,
                hasBackup = true,
                downloaded = false,
                transferring = snapshot.transfers.forTitle(backup.filename, backup.audioId, null) != null,
                quickAction = null,
                searchText = searchText(book?.title, book?.series, filenameTitle(backup.filename), backup.filename),
            )
        }

    val items = (unifiedItems + catalogItems + penItems + backupItems).sortedWith(compareBy({ it.title.lowercase(Locale.ROOT) }, { it.key }))
    return LibraryScreenModel(
        items = items,
        catalogLoaded = snapshot.catalog.isNotEmpty(),
        refreshing = snapshot.refreshing,
        catalogLanguages = activeLanguages,
        penConnected = connected,
        penName = viewed?.name,
        unavailableCatalogs = if (snapshot.demoMode) emptySet() else snapshot.unavailableCatalogs.intersect(snapshot.catalogLanguages),
    )
}

// ---------------------------------------------------------------------------------------------
// Title Details
// ---------------------------------------------------------------------------------------------

/** One publisher product sharing this audio file; ISBN and pages only when verified on its page. */
data class EditionInfo(
    val article: String,
    val title: String,
    val series: String?,
    val description: String,
    val ageFrom: Int?,
    val ageTo: Int?,
    val cover: CoverArt?,
    val isbn: String?,
    val pages: Int?,
    val detailsPending: Boolean,
    val publisherUrl: String?,
)

/** A running or waiting transfer, rendered inline on Title Details. */
data class InlineTransfer(
    val id: Long,
    val action: String,
    val stage: String,
    val percent: Int?,
    /** Waiting behind other work; [position] is 1-based among waiting items. */
    val waiting: Boolean,
    val position: Int,
    val target: String?,
)

data class PhoneCopies(
    /** Size of a verified phone download, or `null` when none is saved. */
    val downloadBytes: Long?,
    val backup: RemovalBackup?,
    /** Keep downloads is on and this catalog title has no phone copy yet. */
    val canSaveDownload: Boolean,
    /** A verified backup exists, the pen is connected, and the title is not on it. */
    val canRestore: Boolean,
) {
    val any: Boolean get() = downloadBytes != null || backup != null
}

/**
 * Catalog audio language versus the connected pen's firmware language. With [adapted] the install
 * writes a language-neutral copy (D22); otherwise the pen may ignore the file.
 */
data class TitleLanguageNote(val audioLanguage: CatalogLanguage, val penLanguage: String, val adapted: Boolean)

/** One selectable audio language of a 1-to-1 book on Title Details. */
data class TitleLanguageVariant(
    val language: CatalogLanguage,
    val entry: CatalogEntry,
    /** The variant Title Details is showing. */
    val current: Boolean,
    /** This language's file is on the viewed pen (saved inventory). */
    val onPen: Boolean,
    val title: String,
    val cover: CoverArt?,
    val kind: ProductKind,
) {
    val route: AppRoute.TitleDetail get() = AppRoute.TitleDetail(entry.filename, entry.id)
}

/**
 * **Switch to <language>** replaces Put on pen: [from] (another language of this book) is on the
 * connected, writable pen, and this variant is not. Confirmed explicitly; the old file is backed
 * up and verified on the phone before it is removed.
 */
data class LanguageSwitchOffer(
    val from: OtherLanguageOnPen,
    val to: CatalogLanguage,
    /** D22: the new file will be adapted on install for the pen's known, different language. */
    val adapted: Boolean,
    /** Free space after removing [from] covers the new file plus a 1 MiB margin; `null` when unknown. */
    val fits: Boolean?,
)

data class TitleDetailModel(
    val filename: String,
    val audioId: Int?,
    val title: String,
    val series: String?,
    val description: String?,
    val kind: ProductKind,
    val sizeBytes: Long,
    val ageFrom: Int?,
    val ageTo: Int?,
    val cover: CoverArt?,
    val hasLocalCover: Boolean,
    /** Custom or unmatched titles (no publisher artwork), or one that already has a local photo. */
    val canChooseLocalCover: Boolean,
    val entry: CatalogEntry?,
    val primaryAction: PrimaryTitleAction,
    /** A catalog entry exists to download (custom files can only be restored from a backup). */
    val canInstall: Boolean,
    val transfer: InlineTransfer?,
    val viewedProfileId: String?,
    val viewedPenFingerprint: String?,
    val penName: String?,
    val penConnected: Boolean,
    val knownPenCount: Int,
    val installedFile: SavedPenFile?,
    val removable: Boolean,
    /** The shared support file (`WissenManage.gme` / ID 14999): never offered for removal. */
    val protectedFile: Boolean,
    /** Another file on the pen uses the same audio ID (companion content may depend on it). */
    val sharesAudioId: Boolean,
    val filenameConflict: Boolean,
    /** Free space on the viewed pen covers this title plus a 1 MiB margin; `null` when unknown. */
    val fitsOnPen: Boolean?,
    val editions: List<EditionInfo>,
    val selectedEdition: Int,
    val editionTitlesDisagree: Boolean,
    val penOptions: List<MultiPenDisclosure.PenSelectionOption>,
    val phoneCopies: PhoneCopies,
    val audioRetention: AudioRetention,
    val catalogVersion: String?,
    /** Filesystem modified date of the pen file: never install or playback history. */
    val modifiedAt: Long?,
    val problem: String?,
    val demoMode: Boolean = false,
    /** The connected pen's known language differs from this title's catalog language. */
    val languageNote: TitleLanguageNote? = null,
    /** Two or more 1-to-1 audio languages of this book, in catalog order; empty otherwise. */
    val languageVariants: List<TitleLanguageVariant> = emptyList(),
    /** Another language of this 1-to-1 book is on the viewed pen while this one is not. */
    val otherLanguageOnPen: OtherLanguageOnPen? = null,
    val languageSwitch: LanguageSwitchOffer? = null,
) {
    val route: AppRoute.TitleDetail get() = AppRoute.TitleDetail(filename, audioId)
    val coverSeed: Int get() = audioId ?: filename.lowercase().hashCode()
    val coverFilename: String get() = entry?.filename ?: filename
    val edition: EditionInfo? get() = editions.getOrNull(selectedEdition)
    val hasMultipleEditions: Boolean get() = editions.size > 1

    /** Progressive disclosure: pen checkboxes only once a second pen is known. */
    val showMultiPenControls: Boolean
        get() = MultiPenDisclosure.showMultiPenControls(knownPenCount) && penOptions.isNotEmpty()
    val allPensSelected: Boolean get() = MultiPenDisclosure.isSelectedForAllPens(penOptions)

    /** "All pens" reads as checked when every pen has the title selected or installed. */
    val allPensChecked: Boolean get() = penOptions.isNotEmpty() && penOptions.all { it.selected || it.installed }
}

private val articleOrder = compareBy<BookInfo>({ it.article.toLongOrNull() ?: Long.MAX_VALUE }, { it.article })
private const val INSTALL_MARGIN = 1_048_576L

/**
 * Resolves one title by filename and audio ID together. A route stays bound to this identity
 * even when a different file with the same name is present.
 * [selectedEdition] is the user's edition choice; `null` shows the representative edition.
 */
fun buildTitleDetailModel(
    route: AppRoute.TitleDetail,
    snapshot: LibrarySnapshot,
    lookup: TitleLookup,
    selectedEdition: Int? = null,
): TitleDetailModel {
    val viewed = snapshot.viewed
    val files = viewed?.files.orEmpty()
    val routeName = route.filename
    val audioId = route.audioId
    val entry = snapshot.catalog.find { it.matchesTitleFile(routeName, audioId) }
        ?: snapshot.cachedCatalog.find { it.matchesTitleFile(routeName, audioId) }
    val file = files.find { it.name.equals(routeName, true) && it.id == audioId }
        ?: entry?.let { e -> files.find { e.matchesTitleFile(it.name, it.id) } }
    val filename = file?.name ?: entry?.filename ?: routeName
    val backup = snapshot.backup(entry?.filename ?: filename, audioId, entry)
    val readable = file?.problem == null
    val filenameConflict = file == null && files.any {
        it.name.equals(filename, true) || entry?.conflictsWithFile(it.name, it.id) == true
    }

    val metadataName = entry?.filename ?: filename
    val editionBooks = if (readable) lookup.books(metadataName, audioId).sortedWith(articleOrder) else emptyList()
    val book = if (readable) lookup.book(metadataName, audioId) else null
    val coverBook = if (readable) lookup.coverBook(metadataName, audioId) else null
    val editions = editionBooks.map { info ->
        val page = lookup.publisherDetails(info)
        EditionInfo(
            article = info.article, title = info.title, series = info.series,
            description = info.description.ifBlank { info.shortDescription },
            ageFrom = info.ageFrom, ageTo = info.ageTo,
            cover = lookup.cover(info),
            isbn = page?.isbn, pages = page?.pages,
            detailsPending = page == null && lookup.publisherDetailsPending(info),
            publisherUrl = info.publisherUrl,
        )
    }
    val representative = editions.indexOfFirst { it.article == coverBook?.article }.coerceAtLeast(0)
    val chosen = selectedEdition?.takeIf { it in editions.indices }
    val shownIndex = chosen ?: representative
    val shown = editions.getOrNull(shownIndex)
    val disagree = editions.map { it.title }.distinct().size > 1
    // With disagreeing titles nothing is invented: details appear only for an edition the user chose.
    val describing = if (disagree) chosen?.let(editions::get) else shown

    val localCover = lookup.coverOverride(metadataName)
    // An edition the user chose without artwork shows fallback art, never another edition's cover.
    val publisherCover = if (shown != null) shown.cover else coverBook?.let(lookup::cover)

    val transferItem = snapshot.transfers.forTitle(filename, audioId, entry)
    val transfer = transferItem?.let { item ->
        val waiting = snapshot.transfers.active?.id != item.id
        InlineTransfer(
            id = item.id, action = item.action, stage = item.stage, percent = item.percent, waiting = waiting,
            position = if (waiting) snapshot.transfers.queued.indexOfFirst { it.id == item.id } + 1 else 0,
            target = item.target,
        )
    }
    val connected = snapshot.penConnected && viewed != null
    val installed = file != null
    val queued = entry != null && viewed != null && snapshot.targets(viewed).any { sameSelection(it, entry) }
    val action = resolvePrimaryTitleAction(
        installedOnPen = installed,
        queuedForPen = queued,
        isTransferring = transfer != null,
        penConnected = connected,
        hasOfflineBackup = backup != null,
    )
    val size = file?.size ?: backup?.size ?: entry?.size ?: 0L
    val cachedBytes = entry?.takeIf(snapshot::cached)?.size
    val audioLanguage = entry?.let { snapshot.entryLanguages[it] ?: snapshot.cachedEntryLanguages[it] }
    val penLanguage = viewed?.identity?.language?.takeIf { connected }
    val languageNote = if (audioLanguage != null && penLanguage != null && GmeLanguage.differsFromPen(audioLanguage, penLanguage)) {
        TitleLanguageNote(audioLanguage, penLanguage, snapshot.adaptForeignLanguageAudio)
    } else null
    val variants = entry?.let { current -> snapshot.languageVariants(current.id).takeIf { list -> list.any { it.second == current } } }.orEmpty()
    val languageVariants = variants.map { (language, variant) ->
        val current = variant == entry
        val variantBook = if (current) book else lookup.book(variant.filename, variant.id)
        val variantCoverBook = if (current) coverBook else lookup.coverBook(variant.filename, variant.id)
        TitleLanguageVariant(
            language = language,
            entry = variant,
            current = current,
            onPen = files.any { variant.matchesTitleFile(it.name, it.id) },
            title = variantBook?.title?.takeUnless { current && disagree } ?: variant.title,
            cover = if (current) localCover ?: publisherCover else lookup.resolveCover(variant.filename, variantCoverBook),
            kind = classifyProductKind(variantBook ?: variantCoverBook, variant.filename, variant.id, inCatalog = true),
        )
    }
    val otherLanguageOnPen = if (entry != null && !installed) CatalogLanguageVariants.otherLanguageOnPen(entry, variants, files) else null
    val languageSwitch = if (otherLanguageOnPen != null && entry != null && audioLanguage != null && connected &&
        transfer == null && !filenameConflict && !snapshot.demoMode) {
        LanguageSwitchOffer(
            from = otherLanguageOnPen,
            to = audioLanguage,
            adapted = snapshot.adaptForeignLanguageAudio && penLanguage != null && GmeLanguage.differsFromPen(audioLanguage, penLanguage),
            fits = viewed?.free?.let { it + otherLanguageOnPen.file.size >= entry.size + INSTALL_MARGIN },
        )
    } else null
    val penOptions = if (entry != null && MultiPenDisclosure.showMultiPenControls(snapshot.profiles.size)) {
        MultiPenDisclosure.penSelectionOptions(entry, snapshot.profiles, snapshot.family)
    } else emptyList()

    return TitleDetailModel(
        filename = filename,
        audioId = audioId,
        title = book?.title?.takeUnless { disagree } ?: entry?.title ?: filenameTitle(filename),
        series = describing?.series ?: book?.series?.takeUnless { disagree },
        description = describing?.description?.takeIf { it.isNotBlank() },
        kind = classifyProductKind(book ?: coverBook, filename, audioId, inCatalog = entry != null),
        sizeBytes = size,
        ageFrom = describing?.ageFrom,
        ageTo = describing?.ageTo,
        cover = localCover ?: publisherCover,
        hasLocalCover = localCover != null,
        canChooseLocalCover = !snapshot.demoMode && (localCover != null || publisherCover == null),
        entry = entry,
        primaryAction = action,
        canInstall = entry != null,
        transfer = transfer,
        viewedProfileId = viewed?.id,
        viewedPenFingerprint = viewed?.fingerprint,
        penName = viewed?.name,
        penConnected = connected,
        knownPenCount = snapshot.profiles.size,
        installedFile = file,
        removable = file != null && BookActions.removable(file.name, file.id),
        protectedFile = file != null && !BookActions.removable(file.name, file.id),
        sharesAudioId = file?.id != null && files.any { it.id == file.id && !it.name.equals(file.name, true) },
        filenameConflict = filenameConflict,
        fitsOnPen = viewed?.free?.let { it >= size + INSTALL_MARGIN },
        editions = editions,
        selectedEdition = shownIndex,
        editionTitlesDisagree = disagree,
        penOptions = penOptions,
        phoneCopies = PhoneCopies(
            downloadBytes = cachedBytes,
            backup = backup,
            canSaveDownload = !snapshot.demoMode && transfer == null && entry != null && cachedBytes == null &&
                snapshot.audioRetention == AudioRetention.KEEP,
            // Another language of this 1-to-1 book is on the pen: restoring this backup beside it would
            // leave two files with one audio ID, so only the confirmed Switch to <language> writes.
            canRestore = backup != null && connected && !installed && !filenameConflict && transfer == null &&
                otherLanguageOnPen == null,
        ),
        audioRetention = snapshot.audioRetention,
        catalogVersion = entry?.version,
        modifiedAt = file?.modifiedAt,
        problem = file?.problem,
        demoMode = snapshot.demoMode,
        languageNote = languageNote,
        languageVariants = languageVariants,
        otherLanguageOnPen = otherLanguageOnPen,
        languageSwitch = languageSwitch,
    )
}
