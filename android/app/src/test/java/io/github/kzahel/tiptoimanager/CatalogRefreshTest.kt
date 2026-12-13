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
        // Active-language request sequences are asserted exactly here; background caching has its own tests.
        cacheInactive: Boolean = false,
    ) = LibraryStore(root, BookMetadataStore(File(root, "book-metadata"), fetcher = direct),
        nowMs = { now }, hostedFetcher = hosted, csvFetcher = csv, cacheInactiveLanguages = cacheInactive)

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

    @Test fun perFeedEntryListsKeepCompanionsThatCrossFeedDeduplicationHides() {
        val root = temporary.newFolder()
        fun file(name: String) = """{"audioId":274,"filename":"$name","version":"1","sizeBytes":64,
            "url":"https://files.tiptoi.ravensburger.cloud/applications/$name"}"""
        fun feed(language: CatalogLanguage, vararg names: String) =
            """{"schemaVersion":1,"locale":"${language.code}","files":[${names.joinToString(",") { file(it) }}],"products":[]}"""
        hostedFile(root, de).writeText(feed(de, "A.gme"))
        hostedFile(root, fr).writeText(feed(fr, "A.gme", "B.gme"))
        val library = store(root).apply { load(setOf(de)) }

        // The shared file appears once in the deduplicated views but in both feeds' own lists.
        assertEquals(listOf("A.gme", "B.gme"), library.cachedCatalog.map { it.filename })
        assertEquals(listOf(de, fr), library.cachedEntryLanguages.values.toList())
        assertEquals(listOf("A.gme"), library.cachedCatalogsByLanguage.getValue(de).map { it.filename })
        assertEquals(listOf("A.gme", "B.gme"), library.cachedCatalogsByLanguage.getValue(fr).map { it.filename })
        // So ID 274 is rejected as a multi-file set rather than offered as DE `A` / FR `B`.
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(274, library.cachedCatalogsByLanguage))
    }

    @Test fun anInactiveFeedCachedInTheBackgroundClearsItsStaleUnavailableBanner() {
        val root = temporary.newFolder()
        var frenchOnline = false
        val library = store(root, HostedCatalogFetcher { url, _, _ ->
            when (url) {
                deUrl -> PublisherResponse(false, hosted(de, "Deutsch.gme"), null)
                frUrl -> if (frenchOnline) PublisherResponse(false, hosted(fr, "Francais.gme"), null) else throw IOException("offline")
                else -> throw IOException("inactive offline")
            }
        }, cacheInactive = true).apply { load(setOf(de, fr)) }

        assertEquals(setOf(fr), library.refresh(force = true).unavailable)
        assertEquals(setOf(fr), library.state.value.unavailableCatalogs)

        // French is turned off, then its feed is cached by a background check of inactive feeds.
        library.setActiveLanguages(setOf(de))
        frenchOnline = true
        now += LibraryStore.CATALOG_TTL_MS
        assertEquals(CatalogRefresh(setOf(de), emptySet()), library.refreshIfStale())
        assertTrue(fr in library.cachedCatalogsByLanguage)
        assertTrue(library.state.value.unavailableCatalogs.isEmpty())

        // Re-enabling it shows the fresh cache without a stale "unavailable" banner.
        library.setActiveLanguages(setOf(de, fr))
        assertTrue(library.state.value.unavailableCatalogs.isEmpty())
        assertEquals(listOf("Deutsch.gme", "Francais.gme"), library.catalog.map { it.filename })
    }

    @Test fun refreshAlsoCachesStaleInactiveLiveCatalogsSilentlyWithoutChangingBrowseOrTaps() {
        val root = temporary.newFolder()
        val requests = mutableListOf<String>()
        var failInactive = true
        val payloads = mapOf(
            deUrl to hosted(de, "Wir_entdecken.gme"),
            frUrl to hosted(fr, "Decouvrons.gme"),
            itUrl to hosted(it, "Scopriamo.gme"),
            PublisherUrls.catalogIndexUrl(CatalogLanguage.NL) to hosted(CatalogLanguage.NL, "Ontdekken.gme"),
            PublisherUrls.catalogIndexUrl(CatalogLanguage.RU) to hosted(CatalogLanguage.RU, "Otkryvaem.gme"),
        )
        val library = store(root, HostedCatalogFetcher { url, _, tag ->
            requests += url
            when {
                tag != null -> PublisherResponse(true, byteArrayOf(), null, tag)
                url != deUrl && failInactive -> throw IOException("inactive offline")
                else -> PublisherResponse(false, payloads.getValue(url), null, etag)
            }
        }, cacheInactive = true).apply { load(setOf(de)) }

        // Inactive failures never reach unavailableCatalogs, the result or the active refresh.
        assertEquals(CatalogRefresh(setOf(de), emptySet()), library.refresh(force = true))
        assertEquals(listOf(deUrl) + CatalogLanguage.entries.drop(1).map(PublisherUrls::catalogIndexUrl), requests)
        assertTrue(library.state.value.unavailableCatalogs.isEmpty())
        assertEquals(listOf("Wir_entdecken.gme"), library.catalog.map { it.filename })
        assertTrue(library.cachedEntryLanguages.values.all { it == de })

        failInactive = false
        requests.clear()
        now += LibraryStore.CATALOG_TTL_MS
        assertEquals(CatalogRefresh(setOf(de), emptySet()), library.refreshIfStale())
        assertEquals(CatalogLanguage.entries.map(PublisherUrls::catalogIndexUrl), requests)
        // Browse, active languages and tap resolution stay German; every cached feed is known for variants.
        assertEquals(setOf(de), library.activeLanguages)
        assertEquals(listOf("Wir_entdecken.gme"), library.catalog.map { it.filename })
        assertEquals(setOf(de), library.entryLanguages.values.toSet())
        assertEquals(CatalogLanguage.entries.toSet(), library.cachedEntryLanguages.values.toSet())
        assertEquals(5, library.cachedCatalog.size)
        val german = library.catalog.single()
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)),
            resolveTapRequests(listOf(274), library.catalog, emptyList(), "FRENCH", library.entryLanguages))
        assertEquals(5, CatalogLanguageVariants.forAudioId(274, library.cachedCatalogsByLanguage).size)

        // Fresh inactive feeds are not requested again; a forced manual refresh checks only active ones.
        requests.clear()
        assertTrue(library.refresh(force = true).unavailable.isEmpty())
        assertEquals(listOf(deUrl), requests)

        // Inactive caches survive a restart and stay out of Browse; demo mode makes no request.
        val restarted = store(root, cacheInactive = true).apply { load(setOf(de)) }
        assertEquals(listOf("Wir_entdecken.gme"), restarted.catalog.map { it.filename })
        assertEquals(5, restarted.cachedEntryLanguages.size)
        restarted.setDemo(true)
        now += LibraryStore.CATALOG_TTL_MS
        assertEquals(CatalogRefresh(emptySet(), emptySet()), restarted.refreshIfStale())
    }
}
