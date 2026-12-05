package io.github.kzahel.tiptoimanager

import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import javax.net.ssl.HttpsURLConnection

private fun JSONArray.objects(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }
private fun JSONObject.text(key: String): String? = optString(key).takeIf { it.isNotBlank() && it != "null" }
private fun plain(value: String?): String = value?.let { Jsoup.parse(it).text().trim() }.orEmpty()

/**
 * A publisher `gameFiles` entry. [catalogFileId] is an opaque backend record ID on
 * `api.tiptoi.ravensburger.com`, not the pen's GME audio product ID; the station CSV and
 * GME headers stay authoritative for audio IDs. Metadata joins on [filename] only.
 */
data class AudioReference(val filename: String, val catalogFileId: String? = null)
data class BookInfo(val article: String, val title: String, val series: String?, val description: String,
    val shortDescription: String, val ageFrom: Int?, val ageTo: Int?, val thumbUrl: String?, val coverUrl: String?,
    val audioFiles: List<AudioReference>, val categories: List<String> = emptyList()) {
    val publisherUrl: String get() = "https://www.ravensburger.de/de-DE/pdp/$article"
}
data class PublisherDetails(val isbn: String?, val pages: Int?, val coverUrl: String?, val fetchedAt: Long)

object PublisherUrls {
    private const val CATALOG_HOST = "api.tiptoi.ravensburger.com"
    private const val CATALOG_PATH = "/api/v2/catalog/"
    /** Anonymous German catalog used by the official tiptoi Manager 5.3; no OAuth is required. */
    const val CATALOG = "https://$CATALOG_HOST$CATALOG_PATH" + "de_DE"

    /**
     * Endpoint for one catalog language, or `null` while that regional feed has no anonymous,
     * publisher-supported source ([CatalogLanguage.liveSupported]). Only `de_DE` is live today;
     * `fr_FR`/`it_IT` answer HTTP 401 without credentials and are never requested.
     */
    fun catalogUrl(language: CatalogLanguage): String? =
        if (language.liveSupported) "https://$CATALOG_HOST$CATALOG_PATH${language.code}" else null

    /** Strict allowlist: exactly a live language's catalog address, without query or credentials. */
    fun catalog(value: String): Boolean = valid(value) { uri ->
        uri.host == CATALOG_HOST && uri.rawQuery == null &&
            CatalogLanguage.entries.any { it.liveSupported && uri.rawPath == CATALOG_PATH + it.code }
    }
    fun image(value: String): Boolean = valid(value) { uri ->
        uri.host in setOf("cdn.ravensburger.de", "ravensburger.cloud") && uri.path.startsWith("/images/")
    }
    fun page(value: String): Boolean = valid(value) { uri ->
        uri.host == "www.ravensburger.de" &&
            (uri.path.startsWith("/de-DE/pdp/") || Regex("/[0-9]+/product\\.html").matches(uri.path))
    }
    private fun valid(value: String, predicate: (URI) -> Boolean): Boolean = runCatching {
        val uri = URI(value)
        uri.scheme == "https" && uri.userInfo == null && uri.fragment == null &&
            (uri.port == -1 || uri.port == 443) && predicate(uri)
    }.getOrDefault(false)
}

object BookMetadataParser {
    fun parseCatalog(json: String): List<BookInfo> {
        val products = JSONObject(json).getJSONArray("products")
        require(products.length() in 1..10_000) { t(R.string.error_publisher_catalog_has_an_unexpected_size) }
        return products.objects().mapNotNull { product ->
            val article = product.text("id")?.takeIf { it.matches(Regex("[0-9]{1,8}")) } ?: return@mapNotNull null
            val title = plain(product.text("name")).takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val files = product.optJSONArray("gameFiles")?.objects().orEmpty().mapNotNull { file ->
                val filename = (file.text("fileName") ?: file.text("url")?.let(::basename))
                    ?.takeIf(Catalog::safeFilename) ?: return@mapNotNull null
                AudioReference(filename, file.text("id")?.take(64))
            }.distinctBy { it.filename.lowercase(Locale.ROOT) }
            if (files.isEmpty()) return@mapNotNull null
            val images = product.optJSONArray("images")?.objects().orEmpty().mapNotNull { item ->
                item.text("url")?.takeIf(PublisherUrls::image)?.let { Pair(item.optString("dimension").toIntOrNull() ?: 0, it) }
            }.sortedBy { it.first }
            val thumb = images.firstOrNull { it.first >= 210 }?.second ?: images.lastOrNull()?.second
            // Optional publisher product types (for example `Bücher`, `Spiele`); absent in older payloads.
            val categories = product.optJSONArray("categories")?.let { array ->
                (0 until array.length()).mapNotNull { array.opt(it) as? String }
            }.orEmpty().map { plain(it).take(64) }.filter { it.isNotBlank() }.distinct().take(16)
            BookInfo(article, title, plain(product.text("series")).ifBlank { null }, plain(product.text("description")),
                plain(product.text("shortDescription")), product.optInt("ageFrom").takeIf { it > 0 },
                product.optInt("ageTo").takeIf { it > 0 }, thumb, images.lastOrNull()?.second, files, categories)
        }
    }

    /** Joins on case-insensitive filename; publisher `gameFiles[].id` is never an audio product ID. */
    fun matching(books: List<BookInfo>, filename: String): List<BookInfo> = books.filter { book ->
        book.audioFiles.any { it.filename.equals(filename, true) }
    }

    /**
     * Last path segment of [url], taken from the raw path so an encoded separator (`%2F`, `%5C`)
     * cannot smuggle a different name through decoding. Callers still apply `Catalog.safeFilename`.
     */
    private fun basename(url: String): String? = runCatching {
        val uri = URI(url)
        val raw = uri.rawPath?.substringAfterLast('/')?.takeIf { it.isNotEmpty() } ?: return@runCatching null
        if (raw.contains("%2f", true) || raw.contains("%5c", true)) return@runCatching null
        URI("file:///$raw").path.removePrefix("/") // decodes only the already-isolated raw segment
    }.getOrNull()

    fun parsePage(html: String, article: String, now: Long = System.currentTimeMillis()): PublisherDetails {
        val document = Jsoup.parse(html)
        val product = document.select("script[type=application/ld+json]").mapNotNull { script ->
            runCatching { JSONObject(script.data()) }.getOrNull()
        }.firstOrNull { it.optString("@type") == "Product" && it.optString("mpn") == article }
        require(product != null) { t(R.string.error_the_publisher_page_did_not_match_this_edition) }
        fun field(label: String): String? = document.getElementsByTag("div")
            .firstOrNull { it.ownText().trim().removeSuffix(":").equals(label, true) }?.nextElementSibling()?.text()
        val isbn = (product.text("isbn") ?: field("ISBN"))?.takeIf(::validIsbn)
        val pages = field("Anzahl der Seiten")?.toIntOrNull()?.takeIf { it in 1..10_000 }
        val cover = product.text("image")?.takeIf(PublisherUrls::image)
        return PublisherDetails(isbn, pages, cover, now)
    }

    fun validIsbn(value: String): Boolean {
        val digits = value.filterNot { it == '-' || it.isWhitespace() }.uppercase()
        return when {
            digits.matches(Regex("97[89][0-9]{10}")) -> digits.mapIndexed { i, c -> c.digitToInt() * if (i % 2 == 0) 1 else 3 }.sum() % 10 == 0
            digits.matches(Regex("[0-9]{9}[0-9X]")) -> digits.mapIndexed { i, c -> (if (c == 'X') 10 else c.digitToInt()) * (10 - i) }.sum() % 11 == 0
            else -> false
        }
    }
}

/** A publisher response; [notModified] is only possible for a conditional request. */
class PublisherResponse(val notModified: Boolean, val body: ByteArray, val lastModified: String?)

/** Fetches the publisher catalog, optionally conditionally. Injectable for tests. */
fun interface CatalogFetcher {
    fun fetch(url: String, ifModifiedSince: String?): PublisherResponse
}

/** Requests are direct to the publisher. Authentication never follows a redirect. */
object PublisherHttp {
    const val AGENT = "PenLibrary/0.1 (+https://github.com/kzahel/tiptoi-manager)"
    fun get(url: String, limit: Int, allowed: (String) -> Boolean, authorization: String? = null,
            form: String? = null): ByteArray = request(url, limit, allowed, authorization, form, null).body

    /** `GET` with `If-Modified-Since`; returns [PublisherResponse.notModified] on HTTP 304. */
    fun conditionalGet(url: String, limit: Int, allowed: (String) -> Boolean, ifModifiedSince: String?): PublisherResponse =
        request(url, limit, allowed, null, null, ifModifiedSince?.takeIf(::validHttpDate))

    internal fun validHttpDate(value: String): Boolean = value.length in 1..64 && value.all { it in ' '..'~' }

    private fun request(url: String, limit: Int, allowed: (String) -> Boolean, authorization: String?,
                        form: String?, ifModifiedSince: String?): PublisherResponse {
        var current = url
        repeat(5) {
            require(allowed(current)) { t(R.string.error_unexpected_publisher_address) }
            val connection = URI(current).toURL().openConnection() as HttpsURLConnection
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 15_000; connection.readTimeout = 20_000
            connection.setRequestProperty("User-Agent", AGENT)
            if (authorization != null) connection.setRequestProperty("Authorization", authorization)
            if (ifModifiedSince != null) connection.setRequestProperty("If-Modified-Since", ifModifiedSince)
            try {
                if (form != null) {
                    connection.requestMethod = "POST"; connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                    connection.outputStream.use { output -> output.write(form.toByteArray(Charsets.UTF_8)) }
                }
                val code = connection.responseCode
                val lastModified = connection.getHeaderField("Last-Modified")?.trim()?.takeIf(::validHttpDate)
                if (code in listOf(301, 302, 303, 307, 308)) {
                    check(authorization == null && form == null) { t(R.string.error_publisher_authentication_redirected_unexpectedly) }
                    val next = connection.getHeaderField("Location") ?: error(t(R.string.error_missing_redirect_address))
                    current = URI(current).resolve(next).toString()
                } else if (code == 304 && ifModifiedSince != null) {
                    return PublisherResponse(true, ByteArray(0), lastModified)
                } else {
                    check(code == 200) { t(R.string.error_publisher_data_unavailable_http_1_d, code) }
                    val output = ByteArrayOutputStream()
                    connection.inputStream.use { input ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            check(output.size() + n <= limit) { t(R.string.error_publisher_response_was_too_large) }
                            output.write(buffer, 0, n)
                        }
                    }
                    return PublisherResponse(false, output.toByteArray(), lastModified)
                }
            } finally { connection.disconnect() }
        }
        error(t(R.string.error_too_many_publisher_redirects))
    }
}

/** Outcome of [BookMetadataStore.refresh]: which selected catalogs were fetched and which were skipped. */
data class CatalogRefresh(val refreshed: Set<CatalogLanguage>, val unavailable: Set<CatalogLanguage>)

/**
 * Publisher metadata per [CatalogLanguage]. Each live language has its own cached catalog and
 * `If-Modified-Since` validator; German keeps the original `catalog.json`/`catalog-meta.json`
 * names so existing caches stay valid. Languages without an anonymous feed are reported as
 * unavailable and never requested. [clientId] and [clientSecret] are retained only for source
 * compatibility with existing build configuration; no OAuth is used.
 */
class BookMetadataStore(
    private val directory: File,
    @Suppress("UNUSED_PARAMETER") clientId: String = "",
    @Suppress("UNUSED_PARAMETER") clientSecret: String = "",
    private val fetcher: CatalogFetcher = CatalogFetcher { url, since ->
        PublisherHttp.conditionalGet(url, CATALOG_LIMIT, PublisherUrls::catalog, since)
    },
) {
    @Volatile private var byLanguage: Map<CatalogLanguage, List<BookInfo>> = emptyMap()
    /** Every cached edition, in [CatalogLanguage] order. Joins stay filename-based. */
    @Volatile var books: List<BookInfo> = emptyList()
        private set
    private val pages = ConcurrentHashMap<String, PublisherDetails>()
    val attemptedPages: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private fun catalogFile(language: CatalogLanguage) =
        File(directory, if (language == CatalogLanguage.DE) "catalog.json" else "catalog-${language.code}.json")
    private fun catalogMetaFile(language: CatalogLanguage) =
        File(directory, if (language == CatalogLanguage.DE) "catalog-meta.json" else "catalog-meta-${language.code}.json")

    @Synchronized
    private fun publish(language: CatalogLanguage, parsed: List<BookInfo>) {
        byLanguage = byLanguage + (language to parsed)
        books = CatalogLanguage.entries.flatMap { byLanguage[it].orEmpty() }
    }

    fun loadCached() {
        directory.mkdirs()
        CatalogLanguage.entries.forEach { language ->
            val file = catalogFile(language)
            if (file.exists()) runCatching { publish(language, BookMetadataParser.parseCatalog(file.readText())) }
        }
        directory.listFiles()?.filter { it.name.startsWith("page-") && it.extension == "json" }?.forEach { file ->
            runCatching {
                val value = JSONObject(file.readText())
                pages[file.name.removePrefix("page-").removeSuffix(".json")] = PublisherDetails(value.text("isbn"),
                    value.optInt("pages").takeIf { it > 0 }, value.text("cover")?.takeIf(PublisherUrls::image), value.optLong("fetchedAt"))
            }
        }
    }

    /**
     * Refreshes every selected live catalog with `If-Modified-Since` when a validated cached copy
     * exists. HTTP 304 keeps the cache; an empty, invalid or failed response leaves cached
     * metadata untouched and is rethrown after the other selected catalogs were tried. Selected
     * languages without an anonymous feed are returned as [CatalogRefresh.unavailable].
     */
    fun refresh(languages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT): CatalogRefresh {
        directory.mkdirs()
        val selected = languages.sortedBy { it.ordinal }
        val refreshed = mutableSetOf<CatalogLanguage>()
        var failure: Throwable? = null
        selected.forEach { language ->
            val url = PublisherUrls.catalogUrl(language) ?: return@forEach
            try { refresh(language, url); refreshed += language }
            catch (error: Exception) { if (failure == null) failure = error }
        }
        failure?.let { throw it }
        return CatalogRefresh(refreshed, selected.filter { PublisherUrls.catalogUrl(it) == null }.toSet())
    }

    private fun refresh(language: CatalogLanguage, url: String) {
        val catalogFile = catalogFile(language)
        val catalogMetaFile = catalogMetaFile(language)
        // The validator only counts if the cache still holds exactly the bytes it was saved with.
        val since = if (byLanguage[language].orEmpty().isNotEmpty() && catalogFile.isFile)
            cachedLastModified(catalogMetaFile, url, sha256(catalogFile.readBytes())) else null
        val response = fetcher.fetch(url, since)
        if (response.notModified) {
            check(since != null) { t(R.string.error_publisher_data_unavailable_http_1_d, 304) }
            attemptedPages.clear()
            return
        }
        check(response.body.size <= CATALOG_LIMIT) { t(R.string.error_publisher_response_was_too_large) }
        val parsed = BookMetadataParser.parseCatalog(response.body.toString(Charsets.UTF_8))
        check(parsed.isNotEmpty()) { t(R.string.error_publisher_catalog_contained_no_matching_content) }
        // Drop the old validator first so an interrupted save can only cause a full refetch.
        catalogMetaFile.delete()
        atomicWrite(catalogFile, response.body)
        response.lastModified?.takeIf(PublisherHttp::validHttpDate)?.let { value ->
            val meta = JSONObject().put("url", url).put("lastModified", value)
                .put("sha256", sha256(response.body))
            atomicWrite(catalogMetaFile, meta.toString().toByteArray(Charsets.UTF_8))
        }
        publish(language, parsed); attemptedPages.clear()
    }

    private fun cachedLastModified(metaFile: File, url: String, catalogSha256: String): String? = runCatching {
        val meta = JSONObject(metaFile.readText())
        meta.text("lastModified")?.takeIf {
            meta.optString("url") == url && meta.optString("sha256") == catalogSha256 &&
                PublisherHttp.validHttpDate(it)
        }
    }.getOrNull()

    /** [id] is accepted for call-site compatibility; publisher metadata is joined by filename only. */
    @Suppress("UNUSED_PARAMETER")
    fun forFile(filename: String, id: Int?): List<BookInfo> = BookMetadataParser.matching(books, filename)
    fun forEntry(entry: CatalogEntry): List<BookInfo> = forFile(entry.filename, entry.id)
    fun page(article: String): PublisherDetails? = pages[article]
    fun pageFresh(article: String): Boolean = pages[article]?.let { System.currentTimeMillis() - it.fetchedAt < 7 * 86_400_000L } == true

    companion object { const val CATALOG_LIMIT = 20_000_000 }

    fun fetchPage(book: BookInfo): PublisherDetails {
        val html = PublisherHttp.get(book.publisherUrl, 3_000_000, PublisherUrls::page).toString(Charsets.UTF_8)
        val details = BookMetadataParser.parsePage(html, book.article)
        val json = JSONObject().put("isbn", details.isbn).put("pages", details.pages)
            .put("cover", details.coverUrl).put("fetchedAt", details.fetchedAt)
        atomicWrite(File(directory, "page-${book.article}.json"), json.toString().toByteArray(Charsets.UTF_8))
        pages[book.article] = details
        return details
    }
}

internal fun atomicWrite(destination: File, bytes: ByteArray) {
    destination.parentFile?.mkdirs()
    val temporary = File(destination.parentFile, destination.name + ".part")
    try {
        temporary.outputStream().use { it.write(bytes); it.fd.sync() }
        check(temporary.renameTo(destination)) { t(R.string.error_could_not_save_downloaded_details) }
    } finally { temporary.delete() }
}
