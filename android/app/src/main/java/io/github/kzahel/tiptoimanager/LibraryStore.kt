package io.github.kzahel.tiptoimanager

import java.io.File

data class LibraryState(
    val catalog: List<CatalogEntry> = emptyList(),
    val metadataNotice: String? = null,
    val pendingPublisherPages: Set<String> = emptySet(),
    val demoMode: Boolean = false,
)

class LibraryStore(private val directory: File, val metadata: BookMetadataStore) {
    val covers by lazy { CoverImages(File(directory, "covers")) }
    private var realCatalog = emptyList<CatalogEntry>()
    private val catalogFile get() = File(directory, "catalog.csv")
    val state = ObservableState(LibraryState())
    val catalog get() = state.value.catalog

    internal fun load() {
        metadata.loadCached()
        if (catalogFile.exists()) updateCatalog(Catalog.parse(catalogFile.readBytes()))
    }

    @Synchronized
    internal fun setDemo(enabled: Boolean) {
        state.publish(state.value.copy(catalog = if (enabled) DemoLibrary.entries else realCatalog, demoMode = enabled))
    }

    internal fun refresh() {
        val partial = File(directory, "catalog.part")
        try {
            Downloads.fetch(Catalog.URL, partial)
            val parsed = Catalog.parse(partial.readBytes())
            check(parsed.isNotEmpty()) { t(R.string.error_the_catalog_contained_no_supported_content) }
            check(partial.renameTo(catalogFile)) { t(R.string.error_could_not_save_the_catalog) }
            updateCatalog(parsed)
            val notice = runCatching { metadata.refresh() }.exceptionOrNull()?.message
            synchronized(this) { state.publish(state.value.copy(metadataNotice = notice)) }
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

    fun books(filename: String, id: Int?): List<BookInfo> {
        if (id == null || id == 14999) return emptyList()
        val metadataName = if ('\uFFFD' in filename) catalogEntry(filename, id)?.filename ?: filename else filename
        return metadata.forFile(metadataName, id)
    }

    fun book(filename: String, id: Int?): BookInfo? {
        if (state.value.demoMode) return DemoLibrary.book(filename)
        val candidates = books(filename, id)
        return candidates.firstOrNull()?.takeIf { candidates.map { book -> book.title }.distinct().size == 1 }
    }

    fun title(entry: CatalogEntry): String = book(entry.filename, entry.id)?.title ?: entry.title
}
