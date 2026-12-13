package io.github.kzahel.tiptoimanager

import java.io.File
import java.net.URI
import org.json.JSONObject

data class LibraryState(
    val catalog: List<CatalogEntry> = emptyList(),
    /** Catalogs whose last refresh failed. A previously cached copy can still be browsed. */
    val unavailableCatalogs: Set<CatalogLanguage> = emptySet(),
    val pendingPublisherPages: Set<String> = emptySet(),
    val demoMode: Boolean = false,
    val activeLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
    val entryLanguages: Map<CatalogEntry, CatalogLanguage> = emptyMap(),
    internal val cachedCatalog: List<CatalogEntry> = emptyList(),
    /**
     * Feed language of every cached entry, including inactive languages (first language wins for
     * a file listed twice). Drives per-book language variants only; Browse and tap resolution
     * stay on [catalog] and [entryLanguages].
     */
    internal val cachedEntryLanguages: Map<CatalogEntry, CatalogLanguage> = emptyMap(),
    /**
     * Every cached feed's own entry list, **before** cross-feed deduplication. Per-book language
     * variants count companions per language here ([CatalogLanguageVariants.forAudioId]).
     */
    internal val cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> = emptyMap(),
    internal val catalogRevision: Long = 0,
)

fun interface HostedCatalogFetcher {
    fun fetch(url: String, ifModifiedSince: String?, ifNoneMatch: String?): PublisherResponse
}

class LibraryStore(
    private val directory: File,
    val metadata: BookMetadataStore,
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val hostedFetcher: HostedCatalogFetcher = HostedCatalogFetcher { url, since, etag ->
        val path = URI(url).rawPath
        PublisherHttp.conditionalGet(url, BookMetadataStore.CATALOG_LIMIT, { candidate ->
            PublisherUrls.catalogIndex(candidate) && URI(candidate).rawPath == path
        }, since, etag)
    },
    private val csvFetcher: () -> ByteArray = { PublisherHttp.get(Catalog.URL, CSV_LIMIT, Catalog::allowedCsvUrl) },
    /**
     * Also best-effort refresh stale *inactive* live feeds (all five are about 124 KB together)
     * after the active ones, so per-book language variants can be offered.
     */
    private val cacheInactiveLanguages: Boolean = true,
) {
    val covers by lazy { CoverImages(File(directory, "covers")) }
    /** User-chosen local cover photos; separate from the publisher cover cache and all audio. */
    val coverOverrides by lazy { CoverOverrides(File(directory, "cover-overrides"), AndroidCoverPhotoCodec) }
    private val refreshLock = Any()
    private val catalogFile = File(directory, "catalog.csv")
    @Volatile private var cachedByLanguage = emptyMap<CatalogLanguage, CachedCatalog>()

    val state = ObservableState(LibraryState())
    val catalog get() = state.value.catalog
    val activeLanguages get() = state.value.activeLanguages
    val entryLanguages get() = state.value.entryLanguages
    fun entryLanguage(entry: CatalogEntry): CatalogLanguage? = entryLanguages[entry]

    /** All known files, including inactive languages, for pen matching. Tap requests use [catalog]. */
    internal val cachedCatalog get() = state.value.cachedCatalog
    internal val cachedEntryLanguages get() = state.value.cachedEntryLanguages
    internal val cachedCatalogsByLanguage get() = state.value.cachedCatalogsByLanguage
    internal val hasCachedCatalog get() = cachedCatalog.isNotEmpty()

    private fun catalogChanged(): LibraryState {
        val current = state.value
        val languages = linkedMapOf<CatalogEntry, CatalogLanguage>()
        val seen = mutableSetOf<CatalogFileKey>()
        for (language in CatalogLanguage.entries) {
            for (entry in cachedByLanguage[language]?.entries.orEmpty()) {
                if (seen.add(entry.fileKey())) languages[entry] = language
            }
        }
        val byLanguage = CatalogLanguage.entries.mapNotNull { language ->
            cachedByLanguage[language]?.entries?.takeIf { it.isNotEmpty() }?.let { language to it }
        }.toMap()
        return current.copy(cachedCatalog = languages.keys.toList(), cachedEntryLanguages = languages,
            cachedCatalogsByLanguage = byLanguage, catalogRevision = current.catalogRevision + 1)
    }

    private fun hostedFile(language: CatalogLanguage) = File(directory, "catalog-v1-${language.code}.json")
    private fun validatorFile(language: CatalogLanguage) = File(directory, "catalog-v1-meta-${language.code}.json")

    internal fun load(selectedLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT) = synchronized(refreshLock) {
        setActiveLanguages(selectedLanguages)
        coverOverrides.load()
        val loaded = mutableMapOf<CatalogLanguage, CachedCatalog>()
        val hostedBooks = mutableMapOf<CatalogLanguage, List<BookInfo>>()
        for (language in CatalogLanguage.entries) {
            val file = hostedFile(language)
            val bytes = readCache(file, BookMetadataStore.CATALOG_LIMIT) ?: continue
            val payload = runCatching { BookMetadataParser.parseCatalogV1(bytes.toString(Charsets.UTF_8), language.code) }
                .getOrNull() ?: continue
            val hash = sha256(bytes)
            val validator = readValidator(language, PublisherUrls.catalogIndexUrl(language), hash)
            loaded[language] = CachedCatalog(payload.entries, hash, validator?.checkedAtMs)
            hostedBooks[language] = payload.books
        }
        val hasHostedGerman = CatalogLanguage.DE in loaded
        metadata.loadCached(publishGerman = !hasHostedGerman)
        for ((language, books) in hostedBooks) metadata.publish(language, books)
        if (!hasHostedGerman) {
            val bytes = readCache(catalogFile, CSV_LIMIT)
            val entries = bytes?.let { runCatching { Catalog.parse(it) }.getOrNull() }.orEmpty()
            if (bytes != null && entries.isNotEmpty()) {
                val hash = sha256(bytes)
                val validator = readValidator(CatalogLanguage.DE, Catalog.URL, hash)
                loaded[CatalogLanguage.DE] = CachedCatalog(entries, hash, validator?.checkedAtMs)
            }
        }
        synchronized(this) {
            cachedByLanguage = loaded.toMap()
            publishProjection(catalogChanged())
        }
    }

    @Synchronized
    internal fun setDemo(enabled: Boolean) {
        publishProjection(state.value.copy(demoMode = enabled))
    }

    @Synchronized
    internal fun setActiveLanguages(languages: Set<CatalogLanguage>) {
        publishProjection(state.value.copy(activeLanguages = CatalogLanguage.onlySelectable(languages)))
    }

    private fun publishProjection(next: LibraryState) {
        val activeEntries = linkedMapOf<CatalogEntry, CatalogLanguage>()
        val seen = mutableSetOf<CatalogFileKey>()
        if (!next.demoMode) {
            for (language in CatalogLanguage.entries) {
                if (language !in next.activeLanguages) continue
                for (entry in cachedByLanguage[language]?.entries.orEmpty()) {
                    if (seen.add(entry.fileKey())) activeEntries[entry] = language
                }
            }
        }
        state.publish(next.copy(
            catalog = if (next.demoMode) DemoLibrary.entries else activeEntries.keys.toList(),
            entryLanguages = activeEntries,
        ))
    }

    internal fun hasStaleCatalog(languages: Set<CatalogLanguage> = activeLanguages): Boolean {
        val now = nowMs()
        return languages.any { !isFresh(it, now) }
    }

    private fun isFresh(language: CatalogLanguage, now: Long): Boolean {
        val checked = cachedByLanguage[language]?.checkedAtMs ?: return false
        return now >= checked && now - checked < CATALOG_TTL_MS
    }

    /** With no explicit selection, read the active languages when queued work starts. */
    internal fun refresh(languages: Set<CatalogLanguage>? = null, force: Boolean = true): CatalogRefresh {
        val selection = languages?.let(CatalogLanguage::onlySelectable)
        selection?.let(::setActiveLanguages)
        return refreshSelected(force, selection, reportFailures = true)
    }

    /** A silent check scopes the work to active languages without changing the selection. */
    internal fun refreshIfStale(languages: Set<CatalogLanguage>? = null): CatalogRefresh =
        refreshSelected(force = false, languages, reportFailures = false)

    private fun refreshSelected(
        force: Boolean, languages: Set<CatalogLanguage>?, reportFailures: Boolean,
    ): CatalogRefresh = synchronized(refreshLock) {
        val active = state.value.activeLanguages
        val selected = languages?.intersect(active) ?: active
        val refreshed = mutableSetOf<CatalogLanguage>()
        val failed = mutableSetOf<CatalogLanguage>()
        for (language in CatalogLanguage.entries) {
            if (state.value.demoMode) break
            if (language !in selected || (!force && isFresh(language, nowMs()))) continue
            try {
                try {
                    refreshHosted(language)
                } catch (error: Exception) {
                    if (language != CatalogLanguage.DE || state.value.demoMode) throw error
                    refreshGermanFallback()
                }
                refreshed += language
            } catch (_: Exception) {
                failed += language
            }
        }
        // A freshly cached inactive feed is no longer unavailable either: re-enabling it later must
        // not show a stale "unavailable" banner from an earlier failure.
        val inactiveRefreshed = refreshInactive()
        synchronized(this) {
            val latest = state.value
            val unavailable = (latest.unavailableCatalogs - refreshed - inactiveRefreshed) + if (reportFailures) failed else emptySet()
            if (unavailable != latest.unavailableCatalogs) state.publish(latest.copy(unavailableCatalogs = unavailable))
        }
        CatalogRefresh(refreshed, failed)
    }

    /**
     * Silent, best-effort check of stale live feeds that are not active, after the active ones.
     * Never uses the German direct fallback, never *adds* to `unavailableCatalogs`, and never
     * changes the active selection, Browse or tap resolution (those read active languages only).
     * Returns the languages refreshed successfully, which the caller clears from
     * `unavailableCatalogs`.
     */
    private fun refreshInactive(): Set<CatalogLanguage> {
        if (!cacheInactiveLanguages) return emptySet()
        val refreshed = mutableSetOf<CatalogLanguage>()
        for (language in CatalogLanguage.entries) {
            val current = state.value
            if (current.demoMode) break
            if (!language.liveSupported || language in current.activeLanguages || isFresh(language, nowMs())) continue
            try {
                refreshHosted(language)
                refreshed += language
            } catch (_: Exception) { /* Keep any cached copy; retried at the next check. */ }
        }
        return refreshed
    }

    private fun refreshHosted(language: CatalogLanguage) {
        val url = PublisherUrls.catalogIndexUrl(language)
        val file = hostedFile(language)
        val cached = cachedByLanguage[language]
        val validator = cached?.let {
            val hash = readCache(file, BookMetadataStore.CATALOG_LIMIT)?.let(::sha256)
            if (hash == it.sha256) readValidator(language, url, it.sha256) else null
        }
        val response = hostedFetcher.fetch(url, validator?.lastModified, validator?.etag)
        val etag = response.etag?.takeIf(PublisherHttp::validEtag)
        val lastModified = response.lastModified?.takeIf(PublisherHttp::validHttpDate)
        if (response.notModified) {
            check(validator != null && (validator.etag != null || validator.lastModified != null)) {
                t(R.string.error_publisher_data_unavailable_http_1_d, 304)
            }
            val checked = nowMs()
            saveValidator(language, validator.copy(
                etag = etag ?: validator.etag, lastModified = lastModified ?: validator.lastModified, checkedAtMs = checked,
            ))
            cachedByLanguage = cachedByLanguage + (language to checkNotNull(cached).copy(checkedAtMs = checked))
            metadata.attemptedPages.clear()
            return
        }
        check(response.body.size <= BookMetadataStore.CATALOG_LIMIT) { t(R.string.error_publisher_response_was_too_large) }
        val payload = BookMetadataParser.parseCatalogV1(response.body.toString(Charsets.UTF_8), language.code)
        removeCacheFile(validatorFile(language))
        atomicWrite(file, response.body)
        val checked = nowMs()
        val hash = sha256(response.body)
        saveValidator(language, Validator(url, etag, lastModified, hash, checked))
        publishCatalog(language, payload.entries, payload.books, hash, checked)
    }

    private fun refreshGermanFallback() {
        val language = CatalogLanguage.DE
        val bytes = csvFetcher()
        check(bytes.size <= CSV_LIMIT) { t(R.string.error_publisher_response_was_too_large) }
        val entries = Catalog.parse(bytes)
        check(entries.isNotEmpty()) { t(R.string.error_the_catalog_contained_no_supported_content) }
        val books = metadata.refreshGerman()
        removeCacheFile(validatorFile(language))
        atomicWrite(catalogFile, bytes)
        // The previous hosted payload stays on disk until both fallback sources are saved.
        removeCacheFile(hostedFile(language))
        val checked = nowMs()
        val hash = sha256(bytes)
        saveValidator(language, Validator(Catalog.URL, null, null, hash, checked))
        publishCatalog(language, entries, books, hash, checked)
    }

    @Synchronized
    private fun publishCatalog(
        language: CatalogLanguage, entries: List<CatalogEntry>, books: List<BookInfo>, hash: String, checked: Long,
    ) {
        cachedByLanguage = cachedByLanguage + (language to CachedCatalog(entries, hash, checked))
        metadata.publish(language, books)
        metadata.attemptedPages.clear()
        publishProjection(catalogChanged())
    }

    private data class CachedCatalog(val entries: List<CatalogEntry>, val sha256: String, val checkedAtMs: Long?)
    private data class Validator(val url: String, val etag: String?, val lastModified: String?, val sha256: String, val checkedAtMs: Long)

    private fun readCache(file: File, limit: Int): ByteArray? = runCatching {
        if (file.isFile && file.length() in 1..limit.toLong()) file.readBytes() else null
    }.getOrNull()

    private fun readValidator(language: CatalogLanguage, url: String, hash: String): Validator? = runCatching {
        val json = JSONObject(validatorFile(language).readText())
        if (json.optString("url") != url || json.optString("sha256") != hash) return@runCatching null
        val checked = json.optLong("checkedAtMs", -1L).takeIf { it >= 0 } ?: return@runCatching null
        Validator(url, (json.opt("etag") as? String)?.takeIf(PublisherHttp::validEtag),
            (json.opt("lastModified") as? String)?.takeIf(PublisherHttp::validHttpDate), hash, checked)
    }.getOrNull()

    private fun saveValidator(language: CatalogLanguage, value: Validator) {
        val json = JSONObject().put("url", value.url).put("etag", value.etag ?: JSONObject.NULL)
            .put("lastModified", value.lastModified ?: JSONObject.NULL).put("sha256", value.sha256)
            .put("checkedAtMs", value.checkedAtMs)
        // The payload is usable even if the validator cannot be saved. The next load will recheck it.
        runCatching { atomicWrite(validatorFile(language), json.toString().toByteArray(Charsets.UTF_8)) }
    }

    private fun removeCacheFile(file: File) {
        check(!file.exists() || file.delete()) { t(R.string.error_could_not_save_the_catalog) }
    }

    @Synchronized
    internal fun beginPublisherDetails(book: BookInfo): Boolean {
        val current = state.value
        val key = metadata.pageKey(book) ?: return false
        if (current.demoMode || metadata.pageFresh(book) || key in current.pendingPublisherPages ||
            !metadata.attemptedPages.add(key)) return false
        state.publish(current.copy(pendingPublisherPages = current.pendingPublisherPages + key))
        return true
    }

    @Synchronized
    internal fun endPublisherDetails(book: BookInfo) {
        val key = metadata.pageKey(book) ?: return
        state.publish(state.value.copy(pendingPublisherPages = state.value.pendingPublisherPages - key))
    }

    fun catalogEntry(filename: String, id: Int?): CatalogEntry? =
        findCatalogEntry(knownEntries(), filename, id)

    private fun knownEntries(): List<CatalogEntry> =
        state.value.let { if (it.demoMode) it.catalog else it.cachedCatalog }

    /**
     * All publisher editions sharing this filename. [id] is the observed audio ID (pen header or
     * backup) when known. Shared support content never matches, and neither does a file whose
     * observed ID contradicts the CSV entry with that filename (for example a custom file reusing
     * a known filename): the filename join would otherwise attach another book's metadata.
     */
    fun books(filename: String, id: Int?): List<BookInfo> {
        if (support(filename, id)) return emptyList()
        val entries = knownEntries()
        val entry = findCatalogEntry(entries, filename, id)
        if (id != null && entry == null && entries.any { it.filename.equals(filename, true) }) return emptyList()
        val metadataName = if ('\uFFFD' in filename) entry?.filename ?: filename else filename
        if (support(metadataName, entry?.id ?: id)) return emptyList()
        return metadata.forFile(metadataName, id)
    }

    /** Title, series, description and age only when every matching edition agrees on the title. */
    fun book(filename: String, id: Int?): BookInfo? {
        if (state.value.demoMode) return DemoLibrary.book(filename)
        val candidates = books(filename, id)
        if (candidates.map { it.title }.distinct().size != 1) return null
        return representative(candidates)
    }

    /**
     * Artwork for list rows and details. Uses [book] when unambiguous; otherwise the first
     * image-bearing edition by article number, while titles stay filename-derived.
     */
    fun coverBook(filename: String, id: Int?): BookInfo? {
        if (state.value.demoMode) return DemoLibrary.book(filename)
        val candidates = books(filename, id)
        if (candidates.map { it.title }.distinct().size == 1) return representative(candidates)
        return ordered(candidates).firstOrNull(::hasCover)
    }

    fun title(entry: CatalogEntry): String = book(entry.filename, entry.id)?.title ?: entry.title

    companion object {
        const val CATALOG_TTL_MS = 24L * 60 * 60 * 1000
        private const val CSV_LIMIT = 5_000_000
        private const val SUPPORT_ID = 14999
        private fun findCatalogEntry(entries: List<CatalogEntry>, filename: String, id: Int?): CatalogEntry? =
            entries.find { (id == null || it.id == id) && it.filename.equals(filename, true) }
                ?: entries.find { it.matchesLegacyFile(filename, id) }

        private fun support(filename: String, id: Int?) = id == SUPPORT_ID || filename.equals("WissenManage.gme", true)
        private fun hasCover(book: BookInfo) = book.thumbUrl != null || book.coverUrl != null
        private fun ordered(books: List<BookInfo>) = books.sortedWith(compareBy({ it.article.toLongOrNull() ?: Long.MAX_VALUE }, { it.article }))
        private fun representative(books: List<BookInfo>) = ordered(books).let { sorted -> sorted.firstOrNull(::hasCover) ?: sorted.firstOrNull() }
    }
}
