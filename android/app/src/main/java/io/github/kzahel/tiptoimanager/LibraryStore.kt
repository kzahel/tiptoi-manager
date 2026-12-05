package io.github.kzahel.tiptoimanager

import java.io.File

data class LibraryState(
    val catalog: List<CatalogEntry> = emptyList(),
    val metadataNotice: String? = null,
    /** Selected catalog languages skipped by the last refresh because no anonymous feed exists yet. */
    val unavailableCatalogs: Set<CatalogLanguage> = emptySet(),
    val pendingPublisherPages: Set<String> = emptySet(),
    val demoMode: Boolean = false,
)

class LibraryStore(private val directory: File, val metadata: BookMetadataStore) {
    val covers by lazy { CoverImages(File(directory, "covers")) }
    /** User-chosen local cover photos; separate from the publisher cover cache and all audio. */
    val coverOverrides by lazy { CoverOverrides(File(directory, "cover-overrides"), AndroidCoverPhotoCodec) }
    private var realCatalog = emptyList<CatalogEntry>()
    private val catalogFile get() = File(directory, "catalog.csv")
    val state = ObservableState(LibraryState())
    val catalog get() = state.value.catalog

    internal fun load() {
        coverOverrides.load()
        metadata.loadCached()
        if (catalogFile.exists()) updateCatalog(Catalog.parse(catalogFile.readBytes()))
    }

    @Synchronized
    internal fun setDemo(enabled: Boolean) {
        state.publish(state.value.copy(catalog = if (enabled) DemoLibrary.entries else realCatalog, demoMode = enabled))
    }

    /**
     * Refreshes the station audio catalog, then publisher metadata for each selected live
     * [CatalogLanguage]. Selected languages without an anonymous feed are never requested; they
     * are returned (and kept in [LibraryState.unavailableCatalogs]) so the UI can say so honestly.
     */
    internal fun refresh(languages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT): Set<CatalogLanguage> {
        val partial = File(directory, "catalog.part")
        try {
            Downloads.fetch(Catalog.URL, partial)
            val parsed = Catalog.parse(partial.readBytes())
            check(parsed.isNotEmpty()) { t(R.string.error_the_catalog_contained_no_supported_content) }
            check(partial.renameTo(catalogFile)) { t(R.string.error_could_not_save_the_catalog) }
            updateCatalog(parsed)
            val unavailable = languages.filterNot { it.liveSupported }.toSet()
            val notice = runCatching { metadata.refresh(languages) }.exceptionOrNull()?.message
            synchronized(this) { state.publish(state.value.copy(metadataNotice = notice, unavailableCatalogs = unavailable)) }
            return unavailable
        } finally { partial.delete() }
    }

    @Synchronized
    private fun updateCatalog(entries: List<CatalogEntry>) {
        realCatalog = entries
        if (!state.value.demoMode) state.publish(state.value.copy(catalog = entries))
    }

    @Synchronized
    internal fun beginPublisherDetails(book: BookInfo): Boolean {
        val current = state.value
        if (current.demoMode || metadata.pageFresh(book.article) || book.article in current.pendingPublisherPages ||
            !metadata.attemptedPages.add(book.article)) return false
        state.publish(current.copy(pendingPublisherPages = current.pendingPublisherPages + book.article))
        return true
    }

    @Synchronized
    internal fun endPublisherDetails(book: BookInfo) {
        state.publish(state.value.copy(pendingPublisherPages = state.value.pendingPublisherPages - book.article))
    }

    fun catalogEntry(filename: String, id: Int?): CatalogEntry? {
        val entries = catalog
        return entries.find { it.filename.equals(filename, true) } ?: entries.find { it.matchesLegacyFile(filename, id) }
    }

    /**
     * All publisher editions sharing this filename. [id] is the observed audio ID (pen header or
     * backup) when known. Shared support content never matches, and neither does a file whose
     * observed ID contradicts the CSV entry with that filename (for example a custom file reusing
     * a known filename): the filename join would otherwise attach another book's metadata.
     */
    fun books(filename: String, id: Int?): List<BookInfo> {
        if (support(filename, id)) return emptyList()
        val entry = catalogEntry(filename, id)
        if (id != null && entry != null && entry.id != id) return emptyList()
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

    private companion object {
        const val SUPPORT_ID = 14999
        fun support(filename: String, id: Int?) = id == SUPPORT_ID || filename.equals("WissenManage.gme", true)
        fun hasCover(book: BookInfo) = book.thumbUrl != null || book.coverUrl != null
        fun ordered(books: List<BookInfo>) = books.sortedWith(compareBy({ it.article.toLongOrNull() ?: Long.MAX_VALUE }, { it.article }))
        fun representative(books: List<BookInfo>) = ordered(books).let { sorted -> sorted.firstOrNull(::hasCover) ?: sorted.firstOrNull() }
    }
}
