package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.BookActions
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.CatalogLanguageVariants
import io.github.kzahel.tiptoimanager.DemoLibrary
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.MultiPenDisclosure
import io.github.kzahel.tiptoimanager.PenPlan
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.PenStorageSummary
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.PublisherDetails
import io.github.kzahel.tiptoimanager.ResolvedTapRequest
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.classifyProductKind
import io.github.kzahel.tiptoimanager.summarizePenStorage

/*
 * Immutable inputs for the Pen Home and Pen Storage screens. No Compose imports: the builder is
 * JVM-tested, and the screens render these snapshots without reaching into stores.
 */

/** Artwork source: a user's local cover photo, a cached publisher image, or a bundled demo drawable. */
sealed interface CoverArt {
    data class Remote(val url: String) : CoverArt
    data class Resource(val drawable: Int) : CoverArt

    /** An app-private cover override ([io.github.kzahel.tiptoimanager.CoverOverrides]); [stamp] changes on replace. */
    data class Local(val path: String, val stamp: Long) : CoverArt
}

/** One installed file, keyed by filename and audio ID together. */
data class PenTitle(
    val filename: String,
    val audioId: Int?,
    val title: String,
    val kind: ProductKind,
    val sizeBytes: Long,
    /** Filesystem modified date: never install or playback history. */
    val modifiedAt: Long?,
    val cover: CoverArt?,
    /** False for the shared support file (`WissenManage.gme` / ID 14999) and unsafe names. */
    val removable: Boolean,
    /** Another installed file uses the same audio ID (companion content may depend on it). */
    val sharesAudioId: Boolean,
    val variantSearchText: String = "",
) {
    val route: AppRoute.TitleDetail get() = AppRoute.TitleDetail(filename, audioId)
    val coverSeed: Int get() = audioId ?: filename.lowercase().hashCode()

    private val searchText = "$title\n$filename\n$variantSearchText".foldForSearch()

    fun matches(query: String): Boolean {
        val q = query.trim().foldForSearch()
        return q.isEmpty() || q in searchText || audioId?.toString() == q
    }
}

data class PenSummary(
    val profileId: String,
    val name: String,
    val connected: Boolean,
    val lastSeen: Long,
    val freeBytes: Long?,
    val percentFree: Int?,
    /** Firmware language from the pen's `.tiptoi.log` (for example `GERMAN`), when known. */
    val language: String? = null,
)

/** A missing title the child tapped on the connected pen (`system/download.log`, read-only). */
data class TapPrompt(
    val request: ResolvedTapRequest,
    val title: String?,
    val sizeBytes: Long?,
    val kind: ProductKind,
    val cover: CoverArt?,
    val transfer: TransferItem? = null,
)

/** Planned additions for the viewed pen that are not on it yet. */
data class WaitingTitles(
    val titles: List<String>,
    val bytes: Long,
    val conflicts: Int,
    /** Connected, conflict-free, recognized serial, and enough free space (+1 MiB margin). */
    val canInstallNow: Boolean,
    val syncing: Boolean = false,
) {
    val count: Int get() = titles.size
}

data class PenScreenModel(
    val pens: List<PenSummary> = emptyList(),
    val viewed: PenSummary? = null,
    val storage: PenStorageSummary? = null,
    val titles: List<PenTitle> = emptyList(),
    val tapPrompts: List<TapPrompt> = emptyList(),
    val autoInstallTapped: Boolean = true,
    val waiting: WaitingTitles? = null,
) {
    val connected: Boolean get() = viewed?.connected == true
    val showMultiPenControls: Boolean get() = MultiPenDisclosure.showMultiPenControls(pens.size)
    /** No known pen and nothing connected: show the welcome hero instead of an empty pen. */
    val firstRun: Boolean get() = viewed == null
}

/** Catalog and metadata lookups, supplied by [ManagerApp] or by tests. */
interface TitleLookup {
    fun catalogEntry(filename: String, id: Int?): CatalogEntry?
    fun book(filename: String, id: Int?): BookInfo?
    fun coverBook(filename: String, id: Int?): BookInfo?
    fun cover(book: BookInfo): CoverArt?

    /** Every publisher edition sharing this file (see `LibraryStore.books`). */
    fun books(filename: String, id: Int?): List<BookInfo> = listOfNotNull(book(filename, id))

    /** The user's local cover photo for this filename, which wins over publisher artwork. */
    fun coverOverride(filename: String): CoverArt? = null

    fun publisherDetails(book: BookInfo): PublisherDetails? = null
    fun publisherDetailsPending(book: BookInfo): Boolean = false
}

/** Local override first, then the publisher (or demo) cover of [book], else `null` for fallback art. */
fun TitleLookup.resolveCover(filename: String, book: BookInfo?): CoverArt? =
    coverOverride(filename) ?: book?.let(::cover)

private const val INSTALL_MARGIN_BYTES = 1_048_576L

fun buildPenScreenModel(
    profiles: List<PenProfile>,
    viewedProfileId: String?,
    connectedIdentityKey: String?,
    plan: PenPlan?,
    tapRequests: List<ResolvedTapRequest>,
    dismissedTapIds: Set<Int>,
    lookup: TitleLookup,
    transfers: TransferQueueSnapshot = TransferQueueSnapshot(),
    cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> = emptyMap(),
): PenScreenModel {
    fun summary(profile: PenProfile) = PenSummary(
        profile.id, profile.name, connectedIdentityKey != null && profile.identity.key == connectedIdentityKey,
        profile.lastSeen, profile.free, summarizePenStorage(profile.free, profile.bytes, profile.totalBytes).percentFree,
        profile.identity.language?.takeIf { it.isNotBlank() },
    )
    val pens = profiles.map(::summary)
    val profile = profiles.find { it.id == viewedProfileId } ?: return PenScreenModel(pens = pens)
    val viewed = summary(profile)

    val titles = profile.files.map { file ->
        val entry = lookup.catalogEntry(file.name, file.id)?.takeIf { it.matchesTitleFile(file.name, file.id) }
        // Observed headers win: an unreadable or conflicting file keeps a filename-derived title.
        val readable = file.problem == null
        val book = if (readable) lookup.book(file.name, file.id) else null
        val variants = if (readable) {
            CatalogLanguageVariants.forAudioId(file.id, cachedCatalogsByLanguage)
                .takeIf { list -> list.any { (_, variant) -> variant.matchesTitleFile(file.name, file.id) } }
                .orEmpty()
        } else emptyList()
        PenTitle(
            filename = file.name,
            audioId = file.id,
            title = book?.title ?: entry?.title ?: file.name.removeSuffix(".gme").replace('_', ' '),
            kind = classifyProductKind(book, file.name, file.id, inCatalog = entry != null),
            sizeBytes = file.size,
            modifiedAt = file.modifiedAt,
            cover = lookup.resolveCover(entry?.filename ?: file.name, if (readable) lookup.coverBook(file.name, file.id) else null),
            removable = BookActions.removable(file.name, file.id),
            sharesAudioId = file.id != null && profile.files.any { it.id == file.id && !it.name.equals(file.name, true) },
            variantSearchText = variants.joinToString("\n") { (_, variant) -> catalogSearchText(variant, lookup) },
        )
    }

    val tapPrompts = if (!viewed.connected) emptyList() else tapRequests
        .filter { it.audioId !in dismissedTapIds }
        .map { request ->
            val entry = (request as? ResolvedTapRequest.Ready)?.entry
            val book = entry?.let { lookup.book(it.filename, it.id) }
            TapPrompt(
                request = request,
                title = book?.title ?: entry?.title,
                sizeBytes = entry?.size,
                kind = entry?.let { classifyProductKind(book, it.filename, it.id, inCatalog = true) } ?: ProductKind.TITLE,
                cover = entry?.let { lookup.resolveCover(it.filename, lookup.coverBook(it.filename, it.id)) },
                transfer = entry?.let { transfers.forTitle(it.filename, it.id, it) },
            )
        }

    val syncingSelection = (listOfNotNull(transfers.active) + transfers.queued)
        .any { it.action == "Sync" && it.filename == "@selection" }
    val waiting = plan?.takeIf { it.profileId == profile.id && it.additions.isNotEmpty() }?.let { current ->
        val fits = profile.free == null || profile.free >= current.bytes + INSTALL_MARGIN_BYTES
        WaitingTitles(
            titles = current.additions.map { lookup.book(it.filename, it.id)?.title ?: it.title },
            bytes = current.bytes,
            conflicts = current.conflicts,
            canInstallNow = viewed.connected && current.conflicts == 0 && profile.identity.hasSerial && fits,
            syncing = syncingSelection,
        )
    }

    return PenScreenModel(
        pens = pens,
        viewed = viewed,
        storage = summarizePenStorage(profile.free, profile.bytes, profile.totalBytes),
        titles = titles,
        tapPrompts = tapPrompts,
        autoInstallTapped = profile.autoInstallTapped,
        waiting = waiting,
    )
}

/** Lookups backed by the app's library; demo mode uses the bundled sample covers. */
fun ManagerApp.titleLookup(): TitleLookup = object : TitleLookup {
    private val demo = demoMode
    override fun catalogEntry(filename: String, id: Int?) = this@titleLookup.catalogEntry(filename, id)
    override fun book(filename: String, id: Int?) = this@titleLookup.book(filename, id)
    override fun coverBook(filename: String, id: Int?) = this@titleLookup.coverBook(filename, id)
    override fun books(filename: String, id: Int?): List<BookInfo> =
        if (demo) listOfNotNull(DemoLibrary.book(filename)) else this@titleLookup.books(filename, id)
    override fun cover(book: BookInfo): CoverArt? =
        if (demo) CoverArt.Resource(DemoLibrary.cover(book.article))
        else (book.thumbUrl ?: book.coverUrl)?.let(CoverArt::Remote)
    // Demo mode never shows the household's own photos.
    override fun coverOverride(filename: String): CoverArt? = if (demo) null else
        coverOverrides.overridePhoto(filename)?.let { (file, stamp) -> CoverArt.Local(file.path, stamp) }
    override fun publisherDetails(book: BookInfo) = if (demo) null else metadata.page(book)
    override fun publisherDetailsPending(book: BookInfo) = metadata.pageKey(book)?.let { it in pendingPublisherPages } == true
}
