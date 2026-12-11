package io.github.kzahel.tiptoimanager

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream

/**
 * Verifies Kotlin's production domain code against the cross-platform JSON fixtures in
 * `shared/test-vectors/`. The Swift package (`ios/PenLibraryCore`) runs the exact same files.
 */
class SharedTestVectorsTest {
    private fun vectorsDir(): File = listOf(
        File("../shared/test-vectors"),
        File("../../shared/test-vectors"),
        File("shared/test-vectors"),
    ).first { it.isDirectory }

    private fun loadJson(name: String): JSONObject =
        JSONObject(File(vectorsDir(), name).readText(Charsets.UTF_8))

    private fun hexToBytes(hex: String): ByteArray {
        require(hex.length % 2 == 0)
        return ByteArray(hex.length / 2) { i ->
            hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    private fun JSONObject.optStringOrNull(key: String): String? =
        if (!has(key) || isNull(key)) null else getString(key)

    private fun JSONObject.optIntOrNull(key: String): Int? =
        if (!has(key) || isNull(key)) null else getInt(key)

    private fun JSONObject.optLongOrNull(key: String): Long? =
        if (!has(key) || isNull(key)) null else getLong(key)

    private fun JSONArray.objects(): List<JSONObject> =
        (0 until length()).map { getJSONObject(it) }

    private fun JSONArray.strings(): List<String> =
        (0 until length()).map { getString(it) }

    private fun JSONArray.ints(): List<Int> =
        (0 until length()).map { getInt(it) }

    private fun parseEntry(json: JSONObject) = CatalogEntry(
        id = json.getInt("id"),
        version = json.getString("version"),
        url = json.getString("url"),
        filename = json.getString("filename"),
        size = json.getLong("size"),
    )

    private fun parseSavedFile(json: JSONObject) = SavedPenFile(
        name = json.getString("name"),
        size = json.getLong("size"),
        id = json.optIntOrNull("id"),
        problem = json.optStringOrNull("problem"),
        modifiedAt = json.optLongOrNull("modifiedAt"),
    )

    @Test fun tiptoiLogVectors() {
        val root = loadJson("tiptoi_log.json")
        val byName = mutableMapOf<String, Pair<PenIdentity, String>>()
        for (case in root.getJSONArray("valid").objects()) {
            val name = case.getString("name")
            val bytes = hexToBytes(case.getString("hex"))
            val identity = PenIdentity.parse(bytes)
            val fingerprint = sha256(bytes)
            assertEquals("$name: hasSerial", case.getBoolean("hasSerial"), identity.hasSerial)
            assertEquals("$name: key", case.getString("key"), identity.key)
            assertEquals("$name: serialSuffix", case.optStringOrNull("serialSuffix"), identity.serialSuffix)
            assertEquals("$name: firmware", case.optStringOrNull("firmware"), identity.firmware)
            assertEquals("$name: language", case.optStringOrNull("language"), identity.language)
            assertEquals("$name: processor", case.optStringOrNull("processor"), identity.processor)
            assertEquals("$name: fingerprint", case.getString("fingerprint"), fingerprint)
            byName[name] = identity to fingerprint
        }

        for (case in root.getJSONArray("invalidLength").objects()) {
            val bytes = hexToBytes(case.getString("hex"))
            assertThrows(case.getString("name"), IllegalArgumentException::class.java) {
                PenIdentity.parse(bytes)
            }
        }

        for (group in root.getJSONArray("stabilityGroups").objects()) {
            val cases = group.getJSONArray("cases").strings().map { byName.getValue(it) }
            if (group.getBoolean("sameKey")) {
                assertEquals(group.getString("name"), 1, cases.map { it.first.key }.toSet().size)
            }
            if (group.getBoolean("distinctFingerprints")) {
                assertEquals(group.getString("name"), cases.size, cases.map { it.second }.toSet().size)
            }
        }
    }

    @Test fun gmeFormatVectors() {
        val root = loadJson("gme_format.json")
        for (case in root.getJSONArray("valid").objects()) {
            val name = case.getString("name")
            val bytes = hexToBytes(case.getString("hex"))
            val expectedId = case.getInt("expectedId")
            val expectedSize = case.getLong("expectedSize")
            assertEquals("$name: productId", expectedId, Gme.productId(bytes))
            val result = Gme.inspect(ByteArrayInputStream(bytes), expectedSize, expectedId)
            assertEquals("$name: inspect.id", expectedId, result.id)
            assertEquals("$name: inspect.size", expectedSize, result.size)
            assertEquals("$name: inspect.sha256", case.getString("sha256"), result.sha256)
        }

        for (case in root.getJSONArray("invalid").objects()) {
            val name = case.getString("name")
            val reason = case.getString("reason")
            val bytes = hexToBytes(case.getString("hex"))
            if (case.getBoolean("headerValid")) {
                assertEquals("$name: headerId", case.getInt("headerId"), Gme.productId(bytes))
            } else {
                val headerFailure = assertThrows("$name: header rejected", IllegalArgumentException::class.java) {
                    Gme.productId(bytes)
                }
                val expectedHeaderMsg = when (reason) {
                    "header_incomplete" -> t(R.string.error_gme_header_is_incomplete)
                    "bad_magic" -> t(R.string.error_not_a_recognized_gme_file)
                    "unsupported_product_id" -> t(R.string.error_unsupported_product_id)
                    else -> error("Unexpected header failure reason $reason for $name")
                }
                assertEquals("$name: header reason", expectedHeaderMsg, headerFailure.message)
            }
            val expectedSize = case.optLongOrNull("expectedSize")
            val expectedId = case.optIntOrNull("expectedId")
            val inspectFailure = assertThrows("$name: inspect rejected", IllegalArgumentException::class.java) {
                Gme.inspect(ByteArrayInputStream(bytes), expectedSize, expectedId)
            }
            val expectedInspectMsg = when (reason) {
                "header_incomplete", "file_incomplete" -> t(R.string.error_gme_file_is_incomplete)
                "bad_magic" -> t(R.string.error_not_a_recognized_gme_file)
                "unsupported_product_id" -> t(R.string.error_unsupported_product_id)
                "id_mismatch" -> t(R.string.error_product_id_does_not_match_the_catalog)
                "size_larger" -> t(R.string.error_file_is_larger_than_advertised)
                "size_smaller" -> t(R.string.error_file_size_does_not_match_the_catalog)
                "checksum_mismatch" -> t(R.string.error_gme_checksum_failed_file_may_be_incomplete_or_corrupt)
                else -> error("Unknown inspect failure reason $reason for $name")
            }
            assertEquals("$name: inspect reason", expectedInspectMsg, inspectFailure.message)
        }

        for (case in root.getJSONArray("checksumWrap").objects()) {
            val name = case.getString("name")
            val header = hexToBytes(case.getString("headerHex"))
            val repeatByte = case.getInt("repeatByte").toByte()
            val repeatCount = case.getInt("repeatCount")
            val trailer = hexToBytes(case.getString("trailerHex"))
            val corruptTrailer = hexToBytes(case.getString("corruptTrailerHex"))
            val expectedId = case.getInt("expectedId")
            val expectedSize = case.getLong("expectedSize")
            val expectedSha = case.getString("sha256")

            fun syntheticStream(trailerBytes: ByteArray): InputStream = object : InputStream() {
                private var stage = 0
                private var offset = 0
                private var remaining = repeatCount
                override fun read(): Int {
                    val buf = ByteArray(1)
                    val n = read(buf, 0, 1)
                    return if (n < 0) -1 else buf[0].toInt() and 0xFF
                }
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    if (len == 0) return 0
                    return when (stage) {
                        0 -> {
                            val n = minOf(len, header.size - offset)
                            System.arraycopy(header, offset, b, off, n)
                            offset += n
                            if (offset == header.size) { stage = 1; offset = 0 }
                            n
                        }
                        1 -> {
                            if (remaining <= 0) {
                                stage = 2
                                return read(b, off, len)
                            }
                            val n = minOf(len, remaining)
                            b.fill(repeatByte, off, off + n)
                            remaining -= n
                            if (remaining == 0) stage = 2
                            n
                        }
                        2 -> {
                            val n = minOf(len, trailerBytes.size - offset)
                            if (n <= 0) { stage = 3; return -1 }
                            System.arraycopy(trailerBytes, offset, b, off, n)
                            offset += n
                            if (offset == trailerBytes.size) stage = 3
                            n
                        }
                        else -> -1
                    }
                }
            }

            val ok = Gme.inspect(syntheticStream(trailer), expectedSize, expectedId)
            assertEquals("$name: id", expectedId, ok.id)
            assertEquals("$name: size", expectedSize, ok.size)
            assertEquals("$name: sha256", expectedSha, ok.sha256)

            val corruptFailure = assertThrows("$name: corrupt trailer", IllegalArgumentException::class.java) {
                Gme.inspect(syntheticStream(corruptTrailer), expectedSize, expectedId)
            }
            assertEquals(t(R.string.error_gme_checksum_failed_file_may_be_incomplete_or_corrupt), corruptFailure.message)
        }
    }

    @Test fun csvAndCatalogVectors() {
        val root = loadJson("csv_and_catalog.json")

        val csv = root.getJSONObject("csv")
        val utf8Entries = Catalog.parse(hexToBytes(csv.getString("utf8Hex")))
        val latin1Entries = Catalog.parse(hexToBytes(csv.getString("latin1Hex")))
        assertEquals("UTF-8 and Latin-1 CSV parse identically", utf8Entries, latin1Entries)
        val expectedEntries = csv.getJSONArray("expectedEntries").objects()
        assertEquals(expectedEntries.size, utf8Entries.size)
        for ((index, expected) in expectedEntries.withIndex()) {
            val actual = utf8Entries[index]
            assertEquals("entry[$index].id", expected.getInt("id"), actual.id)
            assertEquals("entry[$index].version", expected.getString("version"), actual.version)
            assertEquals("entry[$index].url", expected.getString("url"), actual.url)
            assertEquals("entry[$index].filename", expected.getString("filename"), actual.filename)
            assertEquals("entry[$index].size", expected.getLong("size"), actual.size)
            assertEquals("entry[$index].title", expected.getString("title"), actual.title)
            assertEquals("entry[$index].cacheKey", expected.getString("cacheKey"), actual.cacheKey)
            assertEquals("entry[$index].legacyFilename", expected.optStringOrNull("legacyFilename"), actual.legacyFilename)
        }
        assertThrows(IllegalArgumentException::class.java) {
            Catalog.parse(csv.getString("invalidUnclosedQuote"))
        }

        for (case in root.getJSONArray("legacyMatching").objects()) {
            val name = case.getString("name")
            val entry = parseEntry(case.getJSONObject("entry"))
            assertEquals("$name: legacyFilename", case.optStringOrNull("expectedLegacyFilename"), entry.legacyFilename)
            for (check in case.getJSONArray("checks").objects()) {
                val file = check.getString("name")
                val audioId = check.optIntOrNull("audioId")
                assertEquals("$name/$file/$audioId matchesFile", check.getBoolean("matchesFile"), entry.matchesFile(file, audioId))
                assertEquals("$name/$file/$audioId matchesTitleFile", check.getBoolean("matchesTitleFile"), entry.matchesTitleFile(file, audioId))
                assertEquals("$name/$file/$audioId conflictsWithFile", check.getBoolean("conflictsWithFile"), entry.conflictsWithFile(file, audioId))
                assertEquals("$name/$file/$audioId occupiesDestination", check.getBoolean("occupiesDestination"), entry.occupiesDestination(file))
            }
            val legacyName = case.getJSONArray("checks").objects().firstOrNull { '\uFFFD' in it.getString("name") }?.getString("name")
            if (legacyName != null) {
                val repaired = entry.copy(filename = legacyName).repairSavedFilename()
                assertEquals("$name: repairSavedFilename", case.getString("repairFromLegacy"), repaired.filename)
            }
        }

        val pub = root.getJSONObject("publisherCatalog")
        val books = BookMetadataParser.parseCatalog(pub.getString("json"))
        assertEquals(pub.getJSONArray("expectedArticles").strings(), books.map { it.article })
        assertEquals(pub.getJSONArray("expectedBooks").objects().map(::parseBook), books)
        for (join in pub.getJSONArray("filenameJoins").objects()) {
            val matched = BookMetadataParser.matching(books, join.getString("filename")).map { it.article }
            assertEquals(join.getString("filename"), join.getJSONArray("expectedArticles").strings(), matched)
        }
        assertThrows(IllegalArgumentException::class.java) {
            BookMetadataParser.parseCatalog(pub.getString("emptyCatalogJson"))
        }

        for (case in root.getJSONArray("isbn").objects()) {
            assertEquals(case.getString("value"), case.getBoolean("valid"), BookMetadataParser.validIsbn(case.getString("value")))
        }

        val page = root.getJSONObject("publisherPage")
        val article = page.getString("article")
        for (label in page.getJSONArray("labels").strings()) {
            val html = """<script type="application/ld+json">{"@type":"Product","mpn":"$article"}</script>
                <div>$label:</div><div>${page.getInt("pages")}</div>"""
            assertEquals(label, page.getInt("pages"), BookMetadataParser.parsePage(html, article).pages)
        }

        val allow = root.getJSONObject("urlAllowlists")
        val checks = mapOf(
            "catalogDownload" to Catalog::allowedUrl,
            "csvDownload" to Catalog::allowedCsvUrl,
            "gmeDownload" to Catalog::allowedGmeUrl,
            "hostedCatalog" to PublisherUrls::catalogIndex,
            "publisherCatalog" to PublisherUrls::catalog,
            "publisherImage" to PublisherUrls::image,
            "publisherPage" to PublisherUrls::page,
        )
        for ((kind, check) in checks) {
            for (case in allow.getJSONArray(kind).objects()) {
                val url = case.getString("url")
                assertEquals("$kind: $url", case.getBoolean("allowed"), check(url))
            }
        }

        val unicode = root.getJSONObject("unicodeParity")
        for (case in unicode.getJSONArray("safeFilenameCases").objects()) {
            assertEquals(case.getString("name"), case.getBoolean("safe"), Catalog.safeFilename(case.getString("filename")))
        }
        for (case in unicode.getJSONArray("nfcVsNfdCorroboration").objects()) {
            val entry = parseEntry(case.getJSONObject("entry"))
            assertEquals(case.getString("name"), case.optStringOrNull("expectedLegacyFilename"), entry.legacyFilename)
        }
        for (case in unicode.getJSONArray("caseInsensitiveOccupancy").objects()) {
            val entry = parseEntry(case.getJSONObject("entry"))
            assertEquals(
                case.getString("name"),
                case.getBoolean("occupies"),
                entry.occupiesDestination(case.getString("candidate")),
            )
        }
        val distinctIds = unicode.getJSONObject("csvDistinctAudioIdsSameFile")
        val parsedDistinct = Catalog.parse(distinctIds.getString("csv"))
        assertEquals(distinctIds.getJSONArray("expectedIds").ints(), parsedDistinct.map { it.id })
    }

    private fun parseBook(expected: JSONObject) = BookInfo(
        article = expected.getString("article"),
        title = expected.getString("title"),
        series = expected.optStringOrNull("series"),
        description = expected.getString("description"),
        shortDescription = expected.getString("shortDescription"),
        ageFrom = expected.optIntOrNull("ageFrom"),
        ageTo = expected.optIntOrNull("ageTo"),
        thumbUrl = expected.optStringOrNull("thumbUrl"),
        coverUrl = expected.optStringOrNull("coverUrl"),
        audioFiles = expected.getJSONArray("audioFiles").objects().map {
            AudioReference(it.getString("filename"), it.optStringOrNull("catalogFileId"))
        },
        categories = expected.getJSONArray("categories").strings(),
        shopUrl = expected.optStringOrNull("shopUrl"),
    )

    @Test fun hostedCatalogV1Vectors() {
        val vector = loadJson("csv_and_catalog.json").getJSONObject("catalogV1")
        val payload = vector.getJSONObject("payload")
        val parsed = BookMetadataParser.parseCatalogV1(payload.toString(), vector.getString("expectedLocale"))
        assertEquals(payload.getString("locale"), parsed.locale)
        assertEquals(payload.getString("updatedAt"), parsed.updatedAt)
        assertEquals(payload.getString("sourceUpdatedAt"), parsed.sourceUpdatedAt)
        assertEquals(vector.getJSONArray("expectedFiles").objects().map(::parseEntry), parsed.entries)
        val expectedBooks = vector.getJSONArray("expectedBooks").objects()
        assertEquals(expectedBooks.map(::parseBook), parsed.books)
        assertEquals(expectedBooks.map { it.optStringOrNull("publisherUrl") }, parsed.books.map { it.publisherUrl })
        for (case in vector.getJSONArray("invalid").objects()) {
            assertThrows(case.getString("name"), IllegalArgumentException::class.java) {
                BookMetadataParser.parseCatalogV1(case.getJSONObject("payload").toString(), case.getString("expectedLocale"))
            }
        }
    }

    @Test fun downloadLogVectors() {
        val root = loadJson("download_log.json")

        for (case in root.getJSONArray("parseCases").objects()) {
            val parsed = PendingTapRequests.parseDownloadLog(hexToBytes(case.getString("hex")))
            assertEquals(case.getString("name"), case.getJSONArray("expectedIds").ints(), parsed)
        }

        for (case in root.getJSONArray("resolveCases").objects()) {
            val name = case.getString("name")
            val audioIds = case.getJSONArray("audioIds").ints()
            val catalog = case.getJSONArray("catalog").objects().map(::parseEntry)
            val installed = case.getJSONArray("installedFiles").objects().map(::parseSavedFile)
            val resolved = resolveTapRequests(audioIds, catalog, installed)
            val expected = case.getJSONArray("expected").objects()
            assertEquals("$name: size", expected.size, resolved.size)
            for ((index, exp) in expected.withIndex()) {
                val actual = resolved[index]
                assertEquals("$name[$index]: audioId", exp.getInt("audioId"), actual.audioId)
                when (exp.getString("kind")) {
                    "ready" -> {
                        assertTrue("$name[$index] Ready", actual is ResolvedTapRequest.Ready)
                        assertEquals(exp.getString("filename"), (actual as ResolvedTapRequest.Ready).entry.filename)
                    }
                    "ambiguous" -> {
                        assertTrue("$name[$index] Ambiguous", actual is ResolvedTapRequest.Ambiguous)
                        assertEquals(exp.getJSONArray("filenames").strings(), (actual as ResolvedTapRequest.Ambiguous).candidates.map { it.filename })
                    }
                    "unknown" -> assertTrue("$name[$index] Unknown", actual is ResolvedTapRequest.Unknown)
                    else -> error("Unexpected kind ${exp.getString("kind")}")
                }
            }
        }

        for (case in root.getJSONArray("autoInstallCases").objects()) {
            val name = case.getString("name")
            val entry = parseEntry(case.getJSONObject("entry"))
            val candidates = case.getJSONArray("matchingCandidates").objects().map(::parseEntry)
            val installed = case.getJSONArray("installedFiles").objects().map(::parseSavedFile)
            val free = case.optLongOrNull("freeBytes")
            val enabled = case.getBoolean("autoEnabled")
            assertEquals(name, case.getBoolean("expected"), canAutoInstallEntry(entry, candidates, installed, free, enabled))
        }
    }

    @Test fun syncAndCleanupVectors() {
        val root = loadJson("sync_and_cleanup.json")

        for (case in root.getJSONArray("penPlans").objects()) {
            val name = case.getString("name")
            val files = case.getJSONArray("installedFiles").objects().map(::parseSavedFile)
            val targets = case.getJSONArray("targets").objects().map(::parseEntry)
            val profile = PenProfile(
                id = "00000000-0000-4000-8000-000000000001",
                identity = PenIdentity("serial:" + "a".repeat(64), "1234", null, null, null),
                name = "Test Pen",
                lastSeen = 1000L,
                fingerprint = "b".repeat(64),
                tree = "fixture://tree",
                files = files,
                free = 100_000_000L,
            )
            val plan = PenPlan.create(profile, targets)
            assertEquals("$name: states", case.getJSONArray("expectedStates").strings(), plan.items.map { it.state.name })
            assertEquals("$name: bytes", case.getLong("expectedAddBytes"), plan.bytes)
            assertEquals("$name: conflicts", case.getInt("expectedConflicts"), plan.conflicts)
        }

        for (case in root.getJSONArray("installSpace").objects()) {
            val name = case.getString("name")
            val result = hasInstallSpace(
                free = case.optLongOrNull("free"),
                size = case.getLong("size"),
                requiredReserve = case.optLongOrNull("requiredReserve"),
            )
            assertEquals(name, case.getBoolean("expected"), result)
        }

        for (case in root.getJSONArray("removalProtection").objects()) {
            val filename = case.getString("filename")
            val id = case.optIntOrNull("id")
            assertEquals("$filename/$id", case.getBoolean("removable"), BookActions.removable(filename, id))
        }

        val sorting = root.getJSONObject("fileSorting")
        data class SortItem(val title: String, val size: Long, val date: Long?)
        val items = sorting.getJSONArray("items").objects().map {
            SortItem(it.getString("title"), it.getLong("size"), it.optLongOrNull("date"))
        }
        val expectedSorting = sorting.getJSONObject("expected")
        for (sort in PenSort.entries) {
            val ordered = sort.order(items, { it.title }, { it.size }, { it.date }).map { it.title }
            assertEquals(sort.name, expectedSorting.getJSONArray(sort.name).strings(), ordered)
        }

        for (case in root.getJSONArray("bookPrimaryActions").objects()) {
            val action = BookActions.primary(
                onPen = case.getBoolean("onPen"),
                removable = case.getBoolean("removable"),
                backup = case.getBoolean("backup"),
                downloaded = case.getBoolean("downloaded"),
                connected = case.getBoolean("connected"),
                inCatalog = case.getBoolean("inCatalog"),
                free = case.optLongOrNull("free"),
                bytes = case.getLong("bytes"),
                transferOnly = case.getBoolean("transferOnly"),
            )
            assertEquals(case.getString("name"), case.getString("expected"), action.name)
        }

        for (case in root.getJSONArray("retentionDefaults").objects()) {
            val result = resolveInitialAudioRetention(
                savedPreference = case.optStringOrNull("savedPreference"),
                hasExistingUserState = case.getBoolean("hasExistingUserState"),
            )
            assertEquals(case.getString("expected"), result.name)
        }

        val backupSection = root.getJSONObject("latestBackupSelection")
        val backups = backupSection.getJSONArray("backups").objects().map { json ->
            RemovalBackup(
                directory = File(json.getString("id")),
                filename = json.getString("filename"),
                size = json.getLong("size"),
                audioId = json.optIntOrNull("audioId"),
                sourceDate = json.optLongOrNull("sourceDate"),
                fingerprint = json.getString("fingerprint"),
                sha256 = json.getString("sha256"),
                savedAt = json.getLong("savedAt"),
                identityKey = json.optStringOrNull("identityKey"),
            )
        }
        for (query in backupSection.getJSONArray("queries").objects()) {
            val entry = if (query.isNull("catalogEntry")) null else parseEntry(query.getJSONObject("catalogEntry"))
            val selected = latestBackup(
                backups = backups,
                filename = query.getString("filename"),
                fingerprint = query.optStringOrNull("fingerprint"),
                identityKey = query.optStringOrNull("identityKey"),
                fingerprints = query.getJSONArray("fingerprints").strings().toSet(),
                catalogEntry = entry,
            )
            assertEquals(query.getString("name"), query.optStringOrNull("expectedId"), selected?.directory?.name)
        }
    }
}
