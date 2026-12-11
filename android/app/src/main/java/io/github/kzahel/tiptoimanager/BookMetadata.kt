package io.github.kzahel.tiptoimanager

import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.nio.ByteBuffer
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
    val audioFiles: List<AudioReference>, val categories: List<String> = emptyList(), val shopUrl: String? = null) {
    val publisherUrl: String? get() = shopUrl
}

data class CatalogV1Payload(
    val locale: String,
    val updatedAt: String?,
    val sourceUpdatedAt: String?,
    val entries: List<CatalogEntry>,
    val books: List<BookInfo>,
)
data class PublisherDetails(val isbn: String?, val pages: Int?, val coverUrl: String?, val fetchedAt: Long)

object PublisherUrls {
    private const val CATALOG_HOST = "api.tiptoi.ravensburger.com"
    private const val CATALOG_PATH = "/api/v2/catalog/de_DE"
    private const val INDEX_HOST = "tiptoi.graehlarts.com"
    private const val INDEX_PATH = "/v1/catalog/"
    private val imageHosts = setOf("cdn.ravensburger.de", "ravensburger.cloud")
    private val pagePrefixes = mapOf(
        "www.ravensburger.de" to "/de-DE/pdp/",
        "www.ravensburger.fr" to "/fr-FR/pdp/",
        "www.ravensburger.it" to "/it-IT/pdp/",
        "www.ravensburger.nl" to "/nl-NL/pdp/",
    )
    private val legacyGermanPage = Regex("/[0-9]+/product\\.html")

    /** Anonymous German fallback. */
    const val CATALOG = "https://$CATALOG_HOST$CATALOG_PATH"

    fun catalogUrl(language: CatalogLanguage): String? = CATALOG.takeIf { language == CatalogLanguage.DE }

    fun catalog(value: String): Boolean = valid(value) { uri ->
        uri.host == CATALOG_HOST && uri.rawQuery == null && uri.rawPath == CATALOG_PATH
    }

    fun catalogIndexUrl(language: CatalogLanguage): String = "https://$INDEX_HOST$INDEX_PATH${language.code}.json"

    fun catalogIndex(value: String): Boolean = valid(value) { uri ->
        uri.host == INDEX_HOST && uri.rawQuery == null &&
            CatalogLanguage.entries.any { it.liveSupported && uri.rawPath == "$INDEX_PATH${it.code}.json" }
    }

    fun image(value: String): Boolean = valid(value) { uri ->
        uri.host in imageHosts && uri.rawPath.startsWith("/images/") && uri.hasSafePublisherPath()
    }

    fun page(value: String): Boolean = valid(value) { uri ->
        val prefix = pagePrefixes[uri.host] ?: return@valid false
        uri.rawQuery == null && uri.hasSafePublisherPath() &&
            ((uri.rawPath.startsWith(prefix) && uri.rawPath.length > prefix.length) ||
                (uri.host == "www.ravensburger.de" && legacyGermanPage.matches(uri.rawPath)))
    }

    private fun valid(value: String, predicate: (URI) -> Boolean): Boolean = runCatching {
        val uri = URI(value)
        uri.hasAllowedHttpsAuthority() && predicate(uri)
    }.getOrDefault(false)
}

object BookMetadataParser {
    private val articlePattern = Regex("[0-9]{1,8}")
    private val percentEncodedBytes = Regex("(?:%[0-9a-fA-F]{2})+")

    private fun JSONObject.string(key: String): String? = opt(key) as? String

    private fun JSONObject.integer(key: String): Long? = when (val value = opt(key)) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    fun parseCatalogV1(json: String, expectedLocale: String? = null): CatalogV1Payload {
        val payload = JSONObject(json)
        val locale = payload.string("locale")
        require(payload.integer("schemaVersion") == 1L && !locale.isNullOrBlank() &&
            (expectedLocale == null || expectedLocale == locale)) {
            t(R.string.error_publisher_catalog_has_an_unexpected_size)
        }
        val files = payload.optJSONArray("files")
        val products = payload.optJSONArray("products")
        require(files != null && files.length() in 1..10_000 && products != null && products.length() <= 10_000) {
            t(R.string.error_publisher_catalog_has_an_unexpected_size)
        }
        val entries = files.objects().mapNotNull(::parseV1File).distinctBy(CatalogEntry::fileKey)
            .sortedWith(compareBy(
                { it.title.lowercase(Locale.ROOT) }, { it.filename.lowercase(Locale.ROOT) },
                { it.filename }, { it.id }, { it.version }, { it.url },
            ))
        require(entries.isNotEmpty()) { t(R.string.error_the_catalog_contained_no_supported_content) }
        return CatalogV1Payload(locale, payload.string("updatedAt"), payload.string("sourceUpdatedAt"),
            entries, products.objects().mapNotNull(::parseV1Product))
    }

    private fun parseV1File(file: JSONObject): CatalogEntry? {
        val id = file.integer("audioId")?.takeIf { it in 1..999 || it == 14999L } ?: return null
        val size = file.integer("sizeBytes")?.takeIf { it in 28..2_000_000_000L } ?: return null
        val filename = file.string("filename")?.takeIf(Catalog::safeFilename) ?: return null
        val url = file.string("url")?.takeIf(Catalog::allowedGmeUrl) ?: return null
        if (filename != basename(url)) return null
        val version = file.string("version") ?: return null
        return CatalogEntry(id.toInt(), version, url, filename, size)
    }

    private fun parseV1Product(product: JSONObject): BookInfo? {
        val article = product.string("article")?.takeIf(articlePattern::matches) ?: return null
        val title = plain(product.string("title")).takeIf { it.isNotBlank() } ?: return null
        val files = product.optJSONArray("files")?.objects().orEmpty().mapNotNull { file ->
            val filename = file.string("filename")?.takeIf(Catalog::safeFilename) ?: return@mapNotNull null
            AudioReference(filename, file.string("catalogFileId")?.takeIf { it.isNotBlank() && it.length <= 64 })
        }.distinctBy { it.filename.lowercase(Locale.ROOT) }
        if (files.isEmpty()) return null
        val categories = product.optJSONArray("categories")?.let { array ->
            (0 until array.length()).asSequence().mapNotNull { array.opt(it) as? String }
                .map(::plain).filter { it.isNotBlank() && it.length <= 64 }.distinct().take(16).toList()
        }.orEmpty()
        fun age(key: String): Int? = product.integer(key)?.takeIf { it in 1..Int.MAX_VALUE.toLong() }?.toInt()
        return BookInfo(
            article, title, plain(product.string("series")).ifBlank { null }, plain(product.string("description")),
            plain(product.string("shortDescription")), age("ageFrom"), age("ageTo"),
            product.string("thumbUrl")?.takeIf(PublisherUrls::image), product.string("coverUrl")?.takeIf(PublisherUrls::image),
            files, categories, product.string("shopUrl")?.takeIf(PublisherUrls::page),
        )
    }

    fun parseCatalog(json: String): List<BookInfo> {
        val products = JSONObject(json).getJSONArray("products")
        require(products.length() in 1..10_000) { t(R.string.error_publisher_catalog_has_an_unexpected_size) }
        return products.objects().mapNotNull { product ->
            val article = product.text("id")?.takeIf { articlePattern.matches(it) } ?: return@mapNotNull null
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
                product.optInt("ageTo").takeIf { it > 0 }, thumb, images.lastOrNull()?.second, files, categories,
                shopUrl = "https://www.ravensburger.de/de-DE/pdp/$article")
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
        percentEncodedBytes.replace(raw) { encoded ->
            val bytes = encoded.value.split('%').drop(1).map { it.toInt(16).toByte() }.toByteArray()
            Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
        }
    }.getOrNull()

    fun parsePage(html: String, article: String, now: Long = System.currentTimeMillis()): PublisherDetails {
        val document = Jsoup.parse(html)
        val product = document.select("script[type=application/ld+json]").mapNotNull { script ->
            runCatching { JSONObject(script.data()) }.getOrNull()
        }.firstOrNull { it.optString("@type") == "Product" && it.optString("mpn") == article }
        require(product != null) { t(R.string.error_the_publisher_page_did_not_match_this_edition) }
        fun field(vararg labels: String): String? = document.getElementsByTag("div").firstOrNull { div ->
            val text = div.ownText().trim().removeSuffix(":").trimEnd()
            labels.any { text.equals(it, ignoreCase = true) }
        }?.nextElementSibling()?.text()
        val isbn = (product.text("isbn") ?: field("ISBN"))?.takeIf(::validIsbn)
        val pages = field("Anzahl der Seiten", "Nombre de pages", "Numero di pagine",
            "Aantal pagina's", "Aantal pagina’s", "Aantal bladzijden")?.toIntOrNull()?.takeIf { it in 1..10_000 }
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
class PublisherResponse(
    val notModified: Boolean,
    val body: ByteArray,
    val lastModified: String?,
    val etag: String? = null,
)

/** Fetches the publisher catalog, optionally conditionally. Injectable for tests. */
fun interface CatalogFetcher {
    fun fetch(url: String, ifModifiedSince: String?): PublisherResponse
}

/** Each request and redirect must pass the caller's allowlist. */
object PublisherHttp {
    const val AGENT = "PenLibrary/0.1 (+https://github.com/kzahel/tiptoi-manager)"
    fun get(url: String, limit: Int, allowed: (String) -> Boolean, authorization: String? = null,
            form: String? = null): ByteArray = request(url, limit, allowed, authorization, form, null, null).body

    fun conditionalGet(url: String, limit: Int, allowed: (String) -> Boolean, ifModifiedSince: String? = null,
                       ifNoneMatch: String? = null): PublisherResponse =
        request(url, limit, allowed, null, null, ifModifiedSince?.takeIf(::validHttpDate), ifNoneMatch?.takeIf(::validEtag))

    internal fun validHttpDate(value: String): Boolean = value.length in 1..64 && value.all { it in ' '..'~' }

    internal fun validEtag(value: String): Boolean = value.length in 1..128 && value.all { it in ' '..'~' }

    private fun request(url: String, limit: Int, allowed: (String) -> Boolean, authorization: String?,
                        form: String?, ifModifiedSince: String?, ifNoneMatch: String?): PublisherResponse {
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
            if (ifNoneMatch != null) connection.setRequestProperty("If-None-Match", ifNoneMatch)
            try {
                if (form != null) {
                    connection.requestMethod = "POST"; connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                    connection.outputStream.use { output -> output.write(form.toByteArray(Charsets.UTF_8)) }
                }
                val code = connection.responseCode
                val lastModified = connection.getHeaderField("Last-Modified")?.trim()?.takeIf(::validHttpDate)
                val etag = connection.getHeaderField("ETag")?.takeIf(::validEtag)
                if (code in listOf(301, 302, 303, 307, 308)) {
                    check(authorization == null && form == null) { t(R.string.error_publisher_authentication_redirected_unexpectedly) }
                    val next = connection.getHeaderField("Location") ?: error(t(R.string.error_missing_redirect_address))
                    current = URI(current).resolve(next).toString()
                } else if (code == 304 && (ifModifiedSince != null || ifNoneMatch != null)) {
                    return PublisherResponse(true, ByteArray(0), lastModified, etag)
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
                    return PublisherResponse(false, output.toByteArray(), lastModified, etag)
                }
            } finally { connection.disconnect() }
        }
        error(t(R.string.error_too_many_publisher_redirects))
    }
}

/** Locales checked successfully and locales that were unavailable during a refresh. */
data class CatalogRefresh(val refreshed: Set<CatalogLanguage>, val unavailable: Set<CatalogLanguage>)

/**
 * Publisher metadata across cached locales. German can also use the original anonymous catalog
 * and cache names. [clientId] and [clientSecret] remain for source compatibility.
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
    private val catalogFile = File(directory, "catalog.json")
    private val catalogMetaFile = File(directory, "catalog-meta.json")
    private var germanFallback = emptyList<BookInfo>()

    @Synchronized
    internal fun publish(language: CatalogLanguage, parsed: List<BookInfo>) {
        byLanguage = byLanguage + (language to parsed)
        books = CatalogLanguage.entries.flatMap { byLanguage[it].orEmpty() }
    }

    fun loadCached(publishGerman: Boolean = true) {
        directory.mkdirs()
        germanFallback = runCatching { BookMetadataParser.parseCatalog(catalogFile.readText()) }.getOrDefault(emptyList())
        if (publishGerman) publish(CatalogLanguage.DE, germanFallback)
        directory.listFiles()?.filter { it.name.startsWith("page-") && it.extension == "json" }?.forEach { file ->
            runCatching {
                val value = JSONObject(file.readText())
                pages[file.name.removePrefix("page-").removeSuffix(".json")] = PublisherDetails(value.text("isbn"),
                    value.optInt("pages").takeIf { it > 0 }, value.text("cover")?.takeIf(PublisherUrls::image), value.optLong("fetchedAt"))
            }
        }
    }

    /** Refresh the direct German feed when selected; no other direct feed is available. */
    fun refresh(languages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT): CatalogRefresh {
        val selected = CatalogLanguage.DE in languages
        if (selected) publish(CatalogLanguage.DE, refreshGerman())
        return CatalogRefresh(if (selected) CatalogLanguage.DEFAULT else emptySet(), languages - CatalogLanguage.DE)
    }

    @Synchronized
    internal fun refreshGerman(): List<BookInfo> {
        val url = PublisherUrls.CATALOG
        // The validator only counts if the cache still holds exactly the bytes it was saved with.
        val since = if (germanFallback.isNotEmpty() && catalogFile.isFile)
            cachedLastModified(catalogMetaFile, url, sha256(catalogFile.readBytes())) else null
        val response = fetcher.fetch(url, since)
        if (response.notModified) {
            check(since != null) { t(R.string.error_publisher_data_unavailable_http_1_d, 304) }
        } else {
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
            germanFallback = parsed
        }
        attemptedPages.clear()
        return germanFallback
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
    fun page(book: BookInfo): PublisherDetails? = pageKey(book)?.let(pages::get)

    internal fun pageKey(book: BookInfo): String? {
        val url = book.publisherUrl ?: return null
        val germanPdp = "https://www.ravensburger.de/de-DE/pdp/${book.article}"
        return if (url == germanPdp) book.article else sha256("${book.article}|$url".toByteArray(Charsets.UTF_8))
    }

    fun pageFresh(book: BookInfo): Boolean =
        page(book)?.let { System.currentTimeMillis() - it.fetchedAt < 7 * 86_400_000L } == true

    companion object { const val CATALOG_LIMIT = 20_000_000 }

    fun fetchPage(book: BookInfo): PublisherDetails {
        val url = requireNotNull(book.publisherUrl) { t(R.string.error_unexpected_publisher_address) }
        val key = checkNotNull(pageKey(book))
        val html = PublisherHttp.get(url, 3_000_000, PublisherUrls::page).toString(Charsets.UTF_8)
        val details = BookMetadataParser.parsePage(html, book.article)
        val json = JSONObject().put("isbn", details.isbn).put("pages", details.pages)
            .put("cover", details.coverUrl).put("fetchedAt", details.fetchedAt)
        atomicWrite(File(directory, "page-$key.json"), json.toString().toByteArray(Charsets.UTF_8))
        pages[key] = details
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
