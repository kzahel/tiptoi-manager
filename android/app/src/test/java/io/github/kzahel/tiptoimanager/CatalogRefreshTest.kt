package io.github.kzahel.tiptoimanager

import java.io.File
import java.io.IOException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class CatalogRefreshTest {
    @get:Rule val temporary = TemporaryFolder()

    private val de = CatalogLanguage.DE
    private val fr = CatalogLanguage.FR
    private val it = CatalogLanguage.IT
    private val deUrl = PublisherUrls.catalogIndexUrl(de)
    private val frUrl = PublisherUrls.catalogIndexUrl(fr)
    private val itUrl = PublisherUrls.catalogIndexUrl(it)
    private val etag = "W/\"snapshot\""
    private val modified = "Fri, 11 Dec 2026 08:00:00 GMT"
    private var now = 100L

    private fun hostedFile(root: File, language: CatalogLanguage) = File(root, "catalog-v1-${language.code}.json")
    private fun validator(root: File, language: CatalogLanguage) =
        JSONObject(File(root, "catalog-v1-meta-${language.code}.json").readText())

    private fun hosted(language: CatalogLanguage, filename: String, id: Int = 274, title: String = filename) =
        """{"schemaVersion":1,"locale":"${language.code}","files":[
          {"audioId":$id,"filename":"$filename","version":"1","sizeBytes":64,
           "url":"https://files.tiptoi.ravensburger.cloud/applications/$filename"}
        ],"products":[{"article":"00027","title":"$title","files":[{"filename":"$filename"}]}]}""".toByteArray()

    private fun store(
        root: File,
        hosted: HostedCatalogFetcher = HostedCatalogFetcher { _, _, _ -> throw AssertionError("Unexpected hosted request") },
        csv: () -> ByteArray = { throw AssertionError("Unexpected CSV request") },
        direct: CatalogFetcher = CatalogFetcher { _, _ -> throw AssertionError("Unexpected direct metadata request") },
    ) = LibraryStore(root, BookMetadataStore(File(root, "book-metadata"), fetcher = direct),
        nowMs = { now }, hostedFetcher = hosted, csvFetcher = csv)

    @Test fun diskLoadAndLanguageChangesAreOfflineAndTapRequestsNeverGuessAcrossLocales() {
        val root = temporary.newFolder()
        hostedFile(root, de).writeBytes(hosted(de, "Deutsch.gme", title = "Deutsches Buch"))
        hostedFile(root, fr).writeBytes(hosted(fr, "Francais.gme", title = "Livre français"))
        val library = store(root).apply { load(setOf(fr)) }
        val french = library.catalog.single()
        assertEquals("Francais.gme", french.filename)
        assertEquals(fr, library.entryLanguage(french))
        assertEquals("Deutsches Buch", library.book("Deutsch.gme", 274)?.title)
        assertNull(library.catalogEntry("Deutsch.gme", 275))
        assertNull(library.catalogEntry("Unknown.gme", 274))

        library.setActiveLanguages(setOf(fr, de))
        val german = library.catalog.first()
        assertEquals("Deutsch.gme", german.filename)
        assertEquals(de, library.entryLanguage(german))
        assertEquals(listOf(german, french), library.catalog)
        library.setActiveLanguages(setOf(de))
        assertEquals(listOf(german), library.catalog)
        assertEquals(french, library.catalogEntry("francais.GME", 274))
        assertEquals(listOf(ResolvedTapRequest.Ambiguous(274, listOf(german, french))),
            resolveTapRequests(listOf(274), library.cachedCatalog, emptyList()))
    }

    @Test fun forcedRefreshSendsBothValidatorsAndStaleRefreshChecksEachLocaleAtTheTtlBoundary() {
        val root = temporary.newFolder()
        val requests = mutableListOf<Triple<String, String?, String?>>()
        val fetcher = HostedCatalogFetcher { url, since, tag ->
            requests += Triple(url, since, tag)
            if (tag != null) PublisherResponse(true, byteArrayOf(), null)
            else when (url) {
                deUrl -> PublisherResponse(false, hosted(de, "Deutsch.gme"), modified, etag)
                frUrl -> PublisherResponse(false, hosted(fr, "Francais.gme"), null, etag)
                else -> throw AssertionError("Unexpected locale")
            }
        }
        val library = store(root, fetcher).apply { load() }
        assertTrue(library.refreshIfStale(setOf(de)).unavailable.isEmpty())
        now += 1
        library.setActiveLanguages(setOf(de, fr))
        assertTrue(library.refreshIfStale(setOf(fr)).unavailable.isEmpty())
        assertEquals(listOf(Triple(deUrl, null, null), Triple(frUrl, null, null)), requests)
        val savedBytes = hostedFile(root, de).readBytes()
        val savedTime = hostedFile(root, de).lastModified()

        val selected = setOf(de, fr)
        now = 99 + LibraryStore.CATALOG_TTL_MS
        val restarted = store(root, fetcher).apply { load(selected) }
        assertFalse(restarted.hasStaleCatalog(selected))
        assertTrue(restarted.refreshIfStale(selected).unavailable.isEmpty())
        assertEquals(2, requests.size)

        now += 1
        assertTrue(restarted.hasStaleCatalog(selected))
        assertTrue(restarted.refreshIfStale(selected).unavailable.isEmpty())
        assertEquals(listOf(Triple(deUrl, modified, etag)), requests.drop(2))
        assertArrayEquals(savedBytes, hostedFile(root, de).readBytes())
        assertEquals(savedTime, hostedFile(root, de).lastModified())
        assertEquals(now, validator(root, de).getLong("checkedAtMs"))
        assertEquals(deUrl, validator(root, de).getString("url"))
        assertEquals(sha256(savedBytes), validator(root, de).getString("sha256"))

        assertTrue(restarted.refresh(selected).unavailable.isEmpty())
        assertEquals(listOf(Triple(deUrl, modified, etag), Triple(frUrl, null, etag)), requests.drop(3))
        now -= 1
        assertTrue("A timestamp in the future cannot suppress a refresh", restarted.hasStaleCatalog(selected))
    }

    @Test fun backgroundChecksStaySilentAndUseOnlyTheirStillActiveLanguages() {
        val root = temporary.newFolder()
        hostedFile(root, fr).writeBytes(hosted(fr, "Francais.gme"))
        val requests = mutableListOf<String>()
        val library = store(root, HostedCatalogFetcher { url, _, _ ->
            requests += url
            throw IOException("offline")
        }).apply { load(setOf(fr, it)) }

        assertTrue(library.hasCachedCatalog)
        assertTrue(library.hasStaleCatalog())
        assertEquals(setOf(fr), library.refreshIfStale(setOf(fr)).unavailable)
        assertTrue(library.state.value.unavailableCatalogs.isEmpty())
        assertEquals("Francais.gme", library.catalog.single().filename)
        assertEquals(setOf(fr, it), library.activeLanguages)

        library.setActiveLanguages(setOf(it))
        assertEquals(CatalogRefresh(emptySet(), emptySet()), library.refreshIfStale(setOf(fr)))
        library.setDemo(true)
        assertEquals(CatalogRefresh(emptySet(), emptySet()), library.refreshIfStale())
        assertEquals(listOf(frUrl), requests)

        library.setDemo(false)
        assertEquals(setOf(it), library.refresh(force = true).unavailable)
        assertEquals(setOf(it), library.state.value.unavailableCatalogs)
        assertEquals(listOf(frUrl, itUrl), requests)
    }

    @Test fun corruptDiskPayloadForcesAnUnconditionalRequestAndUnsolicited304KeepsMemory() {
        val root = temporary.newFolder()
        val calls = mutableListOf<Pair<String?, String?>>()
        val library = store(root, HostedCatalogFetcher { _, since, tag ->
            calls += since to tag
            if (calls.size == 1) PublisherResponse(false, hosted(fr, "Francais.gme"), modified, etag)
            else PublisherResponse(true, byteArrayOf(), null)
        })
        assertTrue(library.refresh(setOf(fr)).unavailable.isEmpty())
        hostedFile(root, fr).writeText("{")
        assertEquals(setOf(fr), library.refresh(setOf(fr)).unavailable)
        assertEquals(listOf(null to null, null to null), calls)
        assertEquals("Francais.gme", library.catalog.single().filename)
    }

    @Test fun failedRegionalRefreshKeepsItsCacheAndContinuesWithOtherSelectedLocales() {
        val root = temporary.newFolder()
        hostedFile(root, fr).writeBytes(hosted(fr, "Francais.gme"))
        val requests = mutableListOf<String>()
        val library = store(root, HostedCatalogFetcher { url, _, _ ->
            requests += url
            if (url == frUrl) throw IOException("offline")
            PublisherResponse(false, hosted(it, "Italiano.gme"), null)
        }).apply { load(setOf(fr)) }

        assertEquals(setOf(fr), library.refresh(setOf(it, fr)).unavailable)
        assertEquals(listOf(frUrl, itUrl), requests)
        assertEquals(setOf(fr), library.state.value.unavailableCatalogs)
        assertEquals(listOf("Francais.gme", "Italiano.gme"), library.catalog.map { it.filename })
        assertEquals(listOf("Francais.gme", "Italiano.gme"), store(root).apply { load(setOf(fr, it)) }.catalog.map { it.filename })
    }

    @Test fun germanFallbackReplacesHostedCacheOnlyOnceBothDirectSourcesSucceed() {
        val root = temporary.newFolder()
        val initial = hosted(de, "Hosted.gme", title = "Hosted")
        hostedFile(root, de).writeBytes(initial)
        val csv = "53,1,https://cdn.ravensburger.de/db/applications/Horse.gme,Horse,64"
        val direct = """{"products":[{"id":"10001","name":"Horse","gameFiles":[{"fileName":"Horse.gme"}]}]}"""
        val sequence = mutableListOf<String>()
        var directFails = true
        val library = store(
            root,
            hosted = HostedCatalogFetcher { url, _, _ ->
                sequence += url
                PublisherResponse(false, """{"schemaVersion":1,"locale":"de_DE","files":[],"products":[]}""".toByteArray(), null)
            },
            csv = { sequence += Catalog.URL; csv.toByteArray() },
            direct = CatalogFetcher { url, _ ->
                sequence += url
                if (directFails) throw IOException("metadata unavailable")
                PublisherResponse(false, direct.toByteArray(), modified)
            },
        ).apply { load() }

        assertEquals(setOf(de), library.refresh().unavailable)
        assertArrayEquals(initial, hostedFile(root, de).readBytes())
        assertEquals("Hosted.gme", library.catalog.single().filename)
        assertEquals("Hosted", library.book("Hosted.gme", 274)?.title)

        directFails = false
        assertTrue(library.refresh().unavailable.isEmpty())
        assertEquals(List(2) { listOf(deUrl, Catalog.URL, PublisherUrls.CATALOG) }.flatten(), sequence)
        assertFalse(hostedFile(root, de).exists())
        assertEquals(csv, File(root, "catalog.csv").readText())
        assertEquals(direct, File(root, "book-metadata/catalog.json").readText())
        assertEquals("Horse", library.book("Horse.gme", 53)?.title)

        val restarted = store(root).apply { load() }
        assertEquals("Horse.gme", restarted.catalog.single().filename)
        assertEquals("Horse", restarted.book("Horse.gme", 53)?.title)
        assertTrue(restarted.refreshIfStale().unavailable.isEmpty())
    }
}
