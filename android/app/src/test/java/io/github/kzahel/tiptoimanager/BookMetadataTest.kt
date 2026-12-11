package io.github.kzahel.tiptoimanager

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.json.JSONObject
import java.io.File

class BookMetadataTest {
    @get:Rule val temporary = TemporaryFolder()
    private val catalog = """{"products":[
        {"id":"10001","name":"Horse","description":"<script>bad()</script><p>A story.</p>","images":[
            {"dimension":"70","url":"https://cdn.ravensburger.de/images/70/horse.jpg"},
            {"dimension":"210","url":"https://ravensburger.cloud/images/210/horse.jpg"},
            {"dimension":"360","url":"https://ravensburger.cloud/images/360/horse.jpg"}],
            "gameFiles":[{"id":"53","fileName":"Horse.gme"}]},
        {"id":"10002","name":"Dog","images":[{"url":"https://evil.invalid/images/dog.jpg"}],
            "gameFiles":[{"id":"53","fileName":"Dog.gme"}]},
        {"id":"10003","name":"Horse","gameFiles":[{"id":"53","fileName":"Horse.gme"}]}
    ]}"""

    /** Shape of `api.tiptoi.ravensburger.com`: `gameFiles[].id` is a backend record, not audio ID 248. */
    private val liveShape = """{"products":[
        {"id":"49230","name":"Die Jahreszeiten","images":[
            {"tags":["thumb"],"dimension":"210","url":"https://ravensburger.cloud/images/produktseiten/210/49230.jpg"}],
            "gameFiles":[{"id":"459","url":"https://files.tiptoi.ravensburger.cloud/applications/Suchen_und_Entdecken_Die_Jahreszeiten.gme",
                "version":"20250813","fileName":"Suchen_und_Entdecken_Die_Jahreszeiten.gme"}]},
        {"id":"00510","name":"Fallback","gameFiles":[
            {"url":"https://files.tiptoi.ravensburger.cloud/applications/Englisch-Detektive.gme"},
            {"id":"x-1","fileName":"","url":"https://files.tiptoi.ravensburger.cloud/applications/Englisch-Detektive.gme"},
            {"id":"7","fileName":"../escape.gme"},
            {"id":"9","url":"https://files.tiptoi.ravensburger.cloud/applications/evil%2F..%2FEscape.gme"},
            {"id":"10","url":"https://files.tiptoi.ravensburger.cloud/applications/evil%5cEscape2.gme"},
            {"id":"11","url":"https://files.tiptoi.ravensburger.cloud/applications/WWW%20Bauernhof.gme"}]},
        {"id":"00511","name":"Unsafe only","gameFiles":[{"id":"8","url":"https://files.tiptoi.ravensburger.cloud/applications/.hidden.gme"}]}
    ]}"""

    @Test fun parsesLiveShapeWithOpaqueCatalogFileIdAndUrlFallback() {
        val books = BookMetadataParser.parseCatalog(liveShape)
        assertEquals(listOf("49230", "00510"), books.map { it.article })
        val seasons = books.first().audioFiles.single()
        assertEquals("Suchen_und_Entdecken_Die_Jahreszeiten.gme", seasons.filename)
        assertEquals("459", seasons.catalogFileId)
        // The CSV/GME audio ID 248 never comes from the publisher JSON; filename is the only join key.
        assertEquals(listOf("49230"), BookMetadataParser.matching(books, "suchen_und_entdecken_die_jahreszeiten.GME").map { it.article })
        // Encoded separators in the raw URL segment are rejected before decoding; plain escapes decode.
        assertEquals(listOf(AudioReference("Englisch-Detektive.gme", null), AudioReference("WWW Bauernhof.gme", "11")),
            books[1].audioFiles)
        assertTrue(BookMetadataParser.matching(books, "escape.gme").isEmpty())
        assertTrue(BookMetadataParser.matching(books, "Escape2.gme").isEmpty())
    }

    @Test fun joinsByFilenameWithoutLosingEditions() {
        val books = BookMetadataParser.parseCatalog(catalog)
        assertEquals(listOf("10001", "10003"), BookMetadataParser.matching(books, "horse.gme").map { it.article })
        assertEquals(listOf("10002"), BookMetadataParser.matching(books, "DOG.GME").map { it.article })
        assertTrue(BookMetadataParser.matching(books, "Cat.gme").isEmpty())
        assertEquals("A story.", books.first().description)
        assertTrue(books.first().thumbUrl!!.contains("/210/"))
        assertTrue(books.first().coverUrl!!.contains("/360/"))
        assertNull(books[1].coverUrl)
    }

    @Test fun extractsOnlyPublisherConfirmedIsbnForMatchingArticle() {
        val html = """<script type="application/ld+json">{"@type":"Product","mpn":"49230","image":"https://ravensburger.cloud/images/book.webp"}</script>
            <div><div class="subtitle-1">ISBN:</div><div>978-3-473-49230-5</div></div>
            <div><div>Anzahl der Seiten:</div><div>16</div></div>"""
        val page = BookMetadataParser.parsePage(html, "49230", 123)
        assertEquals("978-3-473-49230-5", page.isbn)
        assertEquals(16, page.pages)
        assertEquals(123L, page.fetchedAt)
        assertThrows(IllegalArgumentException::class.java) { BookMetadataParser.parsePage(html, "32918") }
        assertNull(BookMetadataParser.parsePage(html.replace("49230-5", "49230-6"), "49230").isbn)
    }

    @Test fun cachesMetadataAndPublisherDetailsWithoutAnyNetwork() {
        val directory = temporary.newFolder()
        File(directory, "catalog.json").writeText(catalog)
        File(directory, "page-10001.json").writeText("""{"isbn":"978-3-473-49230-5","pages":16,"fetchedAt":123}""")
        val store = BookMetadataStore(directory, "", "") { _, _ -> error("No network expected") }
        store.loadCached()
        assertEquals(3, store.books.size)
        assertEquals("978-3-473-49230-5", store.page("10001")?.isbn)
        assertEquals(2, store.forFile("Horse.gme", 53).size)
        assertEquals(2, store.forFile("Horse.gme", null).size)
    }

    private class FakeCatalog(vararg responses: PublisherResponse) : CatalogFetcher {
        val responses = ArrayDeque(responses.toList())
        val requests = mutableListOf<Pair<String, String?>>()
        override fun fetch(url: String, ifModifiedSince: String?): PublisherResponse {
            requests.add(url to ifModifiedSince)
            return responses.removeFirst()
        }
    }

    @Test fun refreshesAnonymouslyAndHonorsNotModified() {
        val directory = temporary.newFolder()
        val stamp = "Fri, 04 Dec 2026 13:56:22 GMT"
        val fetcher = FakeCatalog(PublisherResponse(false, catalog.toByteArray(), stamp),
            PublisherResponse(true, ByteArray(0), stamp))
        val store = BookMetadataStore(directory, fetcher = fetcher)
        store.loadCached()
        store.refresh()
        assertEquals(listOf(PublisherUrls.CATALOG to null), fetcher.requests)
        assertEquals(3, store.books.size)
        assertEquals(catalog, File(directory, "catalog.json").readText())

        store.attemptedPages.add("10001")
        store.refresh()
        assertEquals(PublisherUrls.CATALOG to stamp, fetcher.requests.last())
        assertEquals(3, store.books.size)
        assertEquals(catalog, File(directory, "catalog.json").readText())
        assertTrue(store.attemptedPages.isEmpty())

        // A fresh process reuses the stored validator after loading the cache from disk.
        val restarted = FakeCatalog(PublisherResponse(true, ByteArray(0), null))
        BookMetadataStore(directory, fetcher = restarted).apply { loadCached(); refresh() }
        assertEquals(listOf(PublisherUrls.CATALOG to stamp), restarted.requests)
    }

    @Test fun truncatedCatalogForcesAnUnconditionalFetch() {
        val directory = temporary.newFolder()
        val stamp = "Fri, 04 Dec 2026 13:56:22 GMT"
        val fetcher = FakeCatalog(PublisherResponse(false, catalog.toByteArray(), stamp),
            PublisherResponse(false, catalog.toByteArray(), stamp), PublisherResponse(true, ByteArray(0), stamp))
        val store = BookMetadataStore(directory, fetcher = fetcher)
        store.refresh()
        val saved = File(directory, "catalog.json")
        assertEquals(sha256(catalog.toByteArray()), JSONObject(File(directory, "catalog-meta.json").readText()).getString("sha256"))

        // Corrupt the cache after it was loaded: the validator no longer describes these bytes.
        saved.writeText(catalog.take(40))
        store.refresh()
        assertEquals(listOf(PublisherUrls.CATALOG to null, PublisherUrls.CATALOG to null), fetcher.requests)
        assertEquals(catalog, saved.readText())

        // A missing file is never revalidated either; a 304 to the unconditional request is refused.
        saved.delete()
        assertThrows(IllegalStateException::class.java) { store.refresh() }
        assertEquals(PublisherUrls.CATALOG to null, fetcher.requests.last())
        assertEquals(3, store.books.size)
    }

    @Test fun withoutUsableCacheRequestsUnconditionallyAndRejectsUnsolicitedNotModified() {
        val directory = temporary.newFolder()
        File(directory, "catalog-meta.json").writeText("""{"url":"${PublisherUrls.CATALOG}","lastModified":"Fri, 04 Dec 2026 13:56:22 GMT"}""")
        val fetcher = FakeCatalog(PublisherResponse(true, ByteArray(0), null))
        val store = BookMetadataStore(directory, fetcher = fetcher)
        store.loadCached()
        assertThrows(IllegalStateException::class.java) { store.refresh() }
        assertEquals(listOf(PublisherUrls.CATALOG to null), fetcher.requests)
        assertTrue(store.books.isEmpty())
    }

    @Test fun emptyOrFailedRefreshPreservesCachedMetadata() {
        val directory = temporary.newFolder()
        File(directory, "catalog.json").writeText(catalog)
        val meta = """{"url":"${PublisherUrls.CATALOG}","lastModified":"Thu, 03 Dec 2026 10:00:00 GMT"}"""
        File(directory, "catalog-meta.json").writeText(meta)
        val fetcher = object : CatalogFetcher {
            var calls = 0
            override fun fetch(url: String, ifModifiedSince: String?): PublisherResponse = when (calls++) {
                0 -> PublisherResponse(false, """{"products":[]}""".toByteArray(), "Fri, 04 Dec 2026 13:56:22 GMT")
                1 -> PublisherResponse(false, """{"products":[{"id":"1","name":"No audio"}]}""".toByteArray(), null)
                else -> error("offline")
            }
        }
        val store = BookMetadataStore(directory, fetcher = fetcher)
        store.loadCached()
        assertThrows(IllegalArgumentException::class.java) { store.refresh() }
        assertThrows(IllegalStateException::class.java) { store.refresh() }
        assertThrows(IllegalStateException::class.java) { store.refresh() }
        assertEquals(3, store.books.size)
        assertEquals(catalog, File(directory, "catalog.json").readText())
        assertEquals(meta, File(directory, "catalog-meta.json").readText())
    }

    @Test fun allowsOnlyTheAnonymousGermanCatalogAddress() {
        assertTrue(PublisherUrls.catalog(PublisherUrls.CATALOG))
        assertTrue(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("https://ttapiv2.ravensburger.com/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("http://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com.evil.invalid/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("https://user@api.tiptoi.ravensburger.com/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com:8443/api/v2/catalog/de_DE"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/fr_FR"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE?x=1"))
        assertFalse(PublisherUrls.catalog("https://oauth.ravensburger.com/oauth/token"))
        assertTrue(PublisherHttp.validHttpDate("Fri, 04 Dec 2026 13:56:22 GMT"))
        assertFalse(PublisherHttp.validHttpDate("Fri\r\nX-Injected: 1"))
    }

    @Test fun keepsDirectFallbackGermanAndRoutesAllFiveHostedFeeds() {
        assertEquals(PublisherUrls.CATALOG, PublisherUrls.catalogUrl(CatalogLanguage.DE))
        assertEquals("https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE", PublisherUrls.catalogUrl(CatalogLanguage.DE))
        // FR/IT answer HTTP 401 anonymously: no endpoint is resolved and the allowlist refuses them.
        assertNull(PublisherUrls.catalogUrl(CatalogLanguage.FR))
        assertNull(PublisherUrls.catalogUrl(CatalogLanguage.IT))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/it_IT"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/fr_FR"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/"))
        assertFalse(PublisherUrls.catalog("https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE/"))
        CatalogLanguage.entries.forEach { language ->
            assertEquals(language == CatalogLanguage.DE, PublisherUrls.catalogUrl(language)?.let(PublisherUrls::catalog) == true)
            assertEquals("https://tiptoi.graehlarts.com/v1/catalog/${language.code}.json", PublisherUrls.catalogIndexUrl(language))
            assertTrue(PublisherUrls.catalogIndex(PublisherUrls.catalogIndexUrl(language)))
        }
    }

    @Test fun directRefreshFetchesOnlyGermanAndReportsOtherLanguages() {
        val directory = temporary.newFolder()
        val fetcher = FakeCatalog(PublisherResponse(false, catalog.toByteArray(), null))
        val store = BookMetadataStore(directory, fetcher = fetcher)

        val regionalOnly = store.refresh(setOf(CatalogLanguage.FR, CatalogLanguage.IT))
        assertTrue("No request to an unavailable regional feed", fetcher.requests.isEmpty())
        assertEquals(emptySet<CatalogLanguage>(), regionalOnly.refreshed)
        assertEquals(setOf(CatalogLanguage.FR, CatalogLanguage.IT), regionalOnly.unavailable)
        assertTrue(store.books.isEmpty())

        val all = store.refresh(CatalogLanguage.entries.toSet())
        assertEquals(listOf(PublisherUrls.CATALOG to null), fetcher.requests)
        assertEquals(setOf(CatalogLanguage.DE), all.refreshed)
        assertEquals(CatalogLanguage.entries.toSet() - CatalogLanguage.DE, all.unavailable)
        assertEquals(3, store.books.size)
        // German keeps the original cache names, so existing installs need no migration.
        assertEquals(catalog, File(directory, "catalog.json").readText())
        assertFalse(File(directory, "catalog-fr_FR.json").exists())
        assertFalse(File(directory, "catalog-it_IT.json").exists())

        val defaults = BookMetadataStore(directory) { _, _ -> error("No network expected") }.apply { loadCached() }
        assertEquals(3, defaults.books.size)
    }

    @Test fun restrictsImageAndPageAddresses() {
        assertTrue(PublisherUrls.image("https://cdn.ravensburger.de/images/book.jpg"))
        assertTrue(PublisherUrls.image("https://ravensburger.cloud/images/book.webp"))
        assertFalse(PublisherUrls.image("http://cdn.ravensburger.de/images/book.jpg"))
        assertFalse(PublisherUrls.image("https://cdn.ravensburger.de.evil.invalid/images/book.jpg"))
        assertFalse(PublisherUrls.image("https://user@ravensburger.cloud/images/book.jpg"))
        assertFalse(PublisherUrls.image("https://ravensburger.cloud/oauth/token"))
        assertFalse(PublisherUrls.page("https://evil.invalid/de-DE/pdp/49230"))
        assertTrue(PublisherUrls.page("https://www.ravensburger.de/de-DE/pdp/49230"))
        assertTrue(BookMetadataParser.validIsbn("9783473492305"))
        assertFalse(BookMetadataParser.validIsbn("9783473492306"))
    }
}
