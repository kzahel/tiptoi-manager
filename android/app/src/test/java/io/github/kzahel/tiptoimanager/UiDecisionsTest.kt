package io.github.kzahel.tiptoimanager

import io.github.kzahel.tiptoimanager.PrimaryTitleAction.INSTALLED
import io.github.kzahel.tiptoimanager.PrimaryTitleAction.INSTALL_NOW
import io.github.kzahel.tiptoimanager.PrimaryTitleAction.QUEUED_FOR_PEN
import io.github.kzahel.tiptoimanager.PrimaryTitleAction.QUEUE_FOR_PEN
import io.github.kzahel.tiptoimanager.PrimaryTitleAction.RESTORE_OFFLINE
import io.github.kzahel.tiptoimanager.PrimaryTitleAction.TRANSFERRING
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class UiDecisionsTest {
    private fun entry(name: String, id: Int = 77, size: Long = 1_000, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun book(title: String, series: String? = null, categories: List<String> = emptyList()) =
        BookInfo("12345", title, series, "", "", null, null, null, null, listOf(AudioReference("x.gme")), categories)
    private fun file(name: String, id: Int?, size: Long = 1_000) = SavedPenFile(name, size, id, null, null)
    private fun profile(id: String, name: String, files: List<SavedPenFile> = emptyList(), useFamily: Boolean = true,
                        additions: List<CatalogEntry> = emptyList()) =
        PenProfile(id, PenIdentity("serial:$id", null, null, null, null), name, 0, "f-$id", "tree", files, null, useFamily, additions)

    @Test fun themePreferenceParsesSafely() {
        assertEquals(ThemePreference.SYSTEM, ThemePreference.parse(null))
        assertEquals(ThemePreference.SYSTEM, ThemePreference.parse(""))
        assertEquals(ThemePreference.SYSTEM, ThemePreference.parse("purple"))
        assertEquals(ThemePreference.DARK, ThemePreference.parse("DARK"))
        assertEquals(ThemePreference.LIGHT, ThemePreference.parse(" light "))
        ThemePreference.entries.forEach { assertEquals(it, ThemePreference.parse(it.name)) }
    }

    @Test fun catalogLanguagesAreNeverEmptyAndRoundTrip() {
        assertEquals(setOf(CatalogLanguage.DE), CatalogLanguage.parseSet(null))
        assertEquals(setOf(CatalogLanguage.DE), CatalogLanguage.parseSet(""))
        assertEquals(setOf(CatalogLanguage.DE), CatalogLanguage.parseSet("xx_XX, ,"))
        assertEquals(setOf(CatalogLanguage.FR, CatalogLanguage.IT), CatalogLanguage.parseSet("it_IT, fr_fr,bogus"))
        assertEquals(setOf(CatalogLanguage.IT), CatalogLanguage.parseSet("IT"))
        assertEquals("de_DE,fr_FR,it_IT", CatalogLanguage.serializeSet(setOf(CatalogLanguage.IT, CatalogLanguage.DE, CatalogLanguage.FR)))
        assertEquals("de_DE", CatalogLanguage.serializeSet(emptySet()))
        val all = CatalogLanguage.entries.toSet()
        assertEquals(all, CatalogLanguage.parseSet(CatalogLanguage.serializeSet(all)))
        assertTrue(all.all { it.liveSupported })
        assertEquals(setOf(CatalogLanguage.FR, CatalogLanguage.RU), CatalogLanguage.onlySelectable(setOf(CatalogLanguage.FR, CatalogLanguage.RU)))
        assertEquals("de_DE,fr_FR,it_IT,nl_NL,ru_RU", CatalogLanguage.serializeSet(all))
    }

    @Test fun demoTitlesAreBooksWhateverTheLocalizedSeriesSays() {
        DemoLibrary.entries.forEach { entry ->
            val demo = DemoLibrary.book(entry.filename)!!
            assertEquals(ProductKind.BOOK, classifyProductKind(demo, entry.filename, entry.id, true))
            // French/Italian series text has no kind clue; only the publisher category decides.
            val french = demo.copy(series = "Livre d’exemple", title = "Musique et rythme")
            assertEquals(ProductKind.BOOK, classifyProductKind(french, entry.filename, entry.id, true))
        }
    }

    @Test fun productKindPrefersPublisherCategories() {
        val hexenwald = book("Wettstreit im Hexenwald", categories = listOf("Spiele"))
        assertEquals(ProductKind.GAME, classifyProductKind(hexenwald, "Wettstreit im Hexenwald.gme", 1, true))
        assertEquals(ProductKind.GAME, classifyProductKind(book("Spielwelt Polizei", categories = listOf("Spielwelten")), "Spielwelt Polizei.gme", 2, true))
        assertEquals(ProductKind.GAME, classifyProductKind(book("CREATE Sound-Quiz", categories = listOf("Spiele", "CREATE")), "a.gme", 3, true))
        assertEquals(ProductKind.BOOK, classifyProductKind(book("Spielplatz der Tiere", categories = listOf("Bücher")), "a.gme", 4, true))
        assertEquals(ProductKind.BOOK, classifyProductKind(book("Mein großer Adventskalender", categories = listOf("Bücher", "Adventskalender")), "a.gme", 209, true))
        assertEquals(ProductKind.AUDIO, classifyProductKind(book("TKKG 171", categories = listOf("Hörbücher")), "a.gme", 5, true))
        assertEquals(ProductKind.TITLE, classifyProductKind(book("Der interaktive Globus", categories = listOf("Globus")), "Globus.gme", 6, true))
    }

    @Test fun classifiesRegionalPublisherCategories() {
        for (category in listOf("Livres", "Boeken", "Libri", "Книги")) {
            assertEquals(category, ProductKind.BOOK,
                classifyProductKind(book("Title", categories = listOf(category)), "Title.gme", 77, true))
        }
        for (category in listOf("Jeux", "Figurines", "Puzzles", "Spellen", "Speelfiguren", "Puzzels", "Giochi", "Animali", "Игры", "Пазлы")) {
            assertEquals(category, ProductKind.GAME,
                classifyProductKind(book("Title", categories = listOf(category)), "Title.gme", 77, true))
        }
    }

    @Test fun productKindFallsBackToTitleClues() {
        // Without categories (older cached catalog or unmatched metadata), names still help.
        assertEquals(ProductKind.GAME, classifyProductKind(book("Wettstreit im Hexenwald"), "Wettstreit im Hexenwald.gme", 1, true))
        assertEquals(ProductKind.GAME, classifyProductKind(null, "Wettstreit im Hexenwald.gme", 1, true))
        assertEquals(ProductKind.GAME, classifyProductKind(null, "Quiz_Dinosaurier.gme", 1, true))
        assertEquals(ProductKind.GAME, classifyProductKind(book("Mein Lieder-Spiel"), "Mein_Lieder-Spiel.gme", 1, true))
        assertEquals(ProductKind.GAME, classifyProductKind(book("Party Game"), "x.gme", 1, true))
        assertEquals(ProductKind.AUDIO, classifyProductKind(book("Das Hörspiel"), "x.gme", 1, true))
        assertEquals(ProductKind.AUDIO, classifyProductKind(book("Meine schönsten Lieder"), "x.gme", 1, true))
        assertEquals(ProductKind.AUDIO, classifyProductKind(book("Ein Hörbuch"), "x.gme", 1, true))
        assertEquals(ProductKind.BOOK, classifyProductKind(book("Mein Wörter-Bilderbuch"), "x.gme", 1, true))
        assertEquals(ProductKind.TITLE, classifyProductKind(null, "Spielplatz_der_Tiere.GME", 4, true))
        assertEquals(ProductKind.BOOK, classifyProductKind(book("Mein Beispielbuch"), "x.gme", 4, true))
        assertEquals(ProductKind.TITLE, classifyProductKind(book("Die Ritterburg"), "Ritterburg.gme", 1, true))
        assertEquals(ProductKind.TITLE, classifyProductKind(null, "Ritterburg.gme", 1, true))
    }

    @Test fun productKindRecognizesCustomAndSupportFiles() {
        assertEquals(ProductKind.CUSTOM, classifyProductKind(null, "My_Own_Story.gme", 512, false))
        assertEquals(ProductKind.CUSTOM, classifyProductKind(null, "My_Quiz.gme", null, false))
        assertEquals(ProductKind.TITLE, classifyProductKind(null, "WissenManage.gme", 14999, true))
        assertEquals(ProductKind.TITLE, classifyProductKind(null, "wissenmanage.gme", null, false))
        assertEquals(ProductKind.TITLE, classifyProductKind(book("Spiele", categories = listOf("Spiele")), "x.gme", 14999, true))
    }

    @Test fun publisherCategoriesAreParsedOptionally() {
        val json = """{"products":[
            {"id":"528","name":"Wettstreit im Hexenwald","categories":["Spiele", "", 7],
             "gameFiles":[{"id":"9","fileName":"Wettstreit im Hexenwald.gme"}]},
            {"id":"49261","name":"Weihnachtsmärchen","gameFiles":[{"fileName":"Maerchen.gme"}]}]}"""
        val books = BookMetadataParser.parseCatalog(json)
        assertEquals(listOf("Spiele"), books.single { it.article == "528" }.categories)
        assertEquals(emptyList<String>(), books.single { it.article == "49261" }.categories)
    }

    @Test fun storageSummaryComputesPercentAndEstimateWithoutGuessing() {
        val mib = 1024L * 1024
        val full = summarizePenStorage(freeBytes = 900 * mib, audioBytes = 2_000 * mib, totalBytes = 3_000 * mib)
        assertEquals(30, full.percentFree)
        assertEquals(20, full.estimatedTitlesRemaining)
        assertEquals(3_000 * mib, full.totalBytes)
        assertEquals(2_000 * mib, full.audioBytes)

        val unknownTotal = summarizePenStorage(freeBytes = 100 * mib, audioBytes = 5)
        assertNull(unknownTotal.percentFree); assertNull(unknownTotal.totalBytes)
        assertEquals(2, unknownTotal.estimatedTitlesRemaining)

        val unknownFree = summarizePenStorage(freeBytes = null, audioBytes = 5, totalBytes = 1_000)
        assertNull(unknownFree.percentFree); assertNull(unknownFree.estimatedTitlesRemaining); assertNull(unknownFree.freeBytes)

        assertNull(summarizePenStorage(10, 0, totalBytes = 0).percentFree)
        assertEquals(100, summarizePenStorage(2_000, 0, totalBytes = 1_000).percentFree)
        assertEquals(100, summarizePenStorage(Long.MAX_VALUE, 0, totalBytes = Long.MAX_VALUE).percentFree)
        assertEquals(99, summarizePenStorage(Long.MAX_VALUE - 1, 0, totalBytes = Long.MAX_VALUE).percentFree)
        assertEquals(0, summarizePenStorage(-5, 0, totalBytes = 1_000).percentFree)
        assertEquals(0, summarizePenStorage(44 * mib, 0).estimatedTitlesRemaining)
        assertNull(summarizePenStorage(44 * mib, 0, typicalTitleBytes = 0).estimatedTitlesRemaining)
    }

    @Test fun primaryActionMatrix() {
        fun action(installed: Boolean = false, queued: Boolean = false, transferring: Boolean = false,
                   connected: Boolean = false, backup: Boolean = false) =
            resolvePrimaryTitleAction(installed, queued, transferring, connected, backup)
        assertEquals(TRANSFERRING, action(transferring = true))
        assertEquals(TRANSFERRING, action(installed = true, transferring = true, connected = true))
        assertEquals(INSTALLED, action(installed = true))
        assertEquals(INSTALLED, action(installed = true, connected = true, backup = true, queued = true))
        assertEquals(RESTORE_OFFLINE, action(connected = true, backup = true))
        assertEquals(INSTALL_NOW, action(connected = true))
        assertEquals(INSTALL_NOW, action(connected = true, queued = true))
        assertEquals(QUEUED_FOR_PEN, action(queued = true))
        assertEquals(QUEUED_FOR_PEN, action(queued = true, backup = true))
        assertEquals(QUEUE_FOR_PEN, action())
        assertEquals(QUEUE_FOR_PEN, action(backup = true))
    }

    @Test fun multiPenControlsStayHiddenForOnePen() {
        assertFalse(MultiPenDisclosure.showMultiPenControls(0))
        assertFalse(MultiPenDisclosure.showMultiPenControls(1))
        assertTrue(MultiPenDisclosure.showMultiPenControls(2))

        val a = entry("A.gme")
        val one = profile("1", "Bedroom", files = listOf(file("a.gme", 77)))
        val two = profile("2", "Travel", useFamily = false)
        val three = profile("3", "Grandma", useFamily = false, additions = listOf(a))
        val withFamily = MultiPenDisclosure.penSelectionOptions(a, listOf(one, two, three), listOf(a))
        assertEquals(listOf(
            MultiPenDisclosure.PenSelectionOption("1", "Bedroom", installed = true, selected = true),
            MultiPenDisclosure.PenSelectionOption("2", "Travel", installed = false, selected = false),
            MultiPenDisclosure.PenSelectionOption("3", "Grandma", installed = false, selected = true),
        ), withFamily)
        assertFalse(MultiPenDisclosure.isSelectedForAllPens(withFamily))
        assertTrue(MultiPenDisclosure.isSelectedForAllPens(withFamily.map { it.copy(selected = true) }))
        assertFalse(MultiPenDisclosure.isSelectedForAllPens(emptyList()))

        // Another version of the same filename is a different selection.
        val other = a.copy(version = "2")
        assertTrue(MultiPenDisclosure.penSelectionOptions(other, listOf(one, three), listOf(a)).none { it.selected })
        assertFalse(MultiPenDisclosure.penSelectionOptions(a.copy(id = 999), listOf(one), listOf(a)).single().installed)
    }

    @Test fun downloadLogParsesLittleEndianIdsReadOnly() {
        assertEquals(listOf(209), PendingTapRequests.parseDownloadLog(byteArrayOf(0xd1.toByte(), 0x00)))
        assertEquals(listOf(209, 300), PendingTapRequests.parseDownloadLog(bytes(0xd1, 0x00, 0x2c, 0x01, 0xd1, 0x00)))
        assertEquals(listOf(65534), PendingTapRequests.parseDownloadLog(bytes(0xfe, 0xff)))
        assertEquals(emptyList<Int>(), PendingTapRequests.parseDownloadLog(null))
        assertEquals(emptyList<Int>(), PendingTapRequests.parseDownloadLog(ByteArray(0)))
        assertEquals(emptyList<Int>(), PendingTapRequests.parseDownloadLog(bytes(0xd1)))
        assertEquals(emptyList<Int>(), PendingTapRequests.parseDownloadLog(bytes(0xd1, 0x00, 0x01)))
        // 0, 0xFFFF padding and support ID 14999 (0x3a97) are ignored.
        assertEquals(listOf(209), PendingTapRequests.parseDownloadLog(bytes(0x00, 0x00, 0xff, 0xff, 0x97, 0x3a, 0xd1, 0x00)))
        val max = ByteArray(PendingTapRequests.MAX_LOG_BYTES).also { it[0] = 0xd1.toByte() }
        assertEquals(listOf(209), PendingTapRequests.parseDownloadLog(max))
        assertEquals(emptyList<Int>(), PendingTapRequests.parseDownloadLog(ByteArray(PendingTapRequests.MAX_LOG_BYTES + 2) { 1 }))
    }

    @Test fun tapRequestsResolveOnlyUnambiguousMissingTitles() {
        val advent = entry("Mein_großer_Adventskalender_RL.gme", id = 209).copy(
            url = "https://cdn.ravensburger.de/db/applications/Mein_gro%C3%9Fer_Adventskalender_RL.gme")
        val figures = listOf(entry("Spielfiguren1.gme", id = 50), entry("Spielfiguren2.gme", id = 50))
        val versions = listOf(entry("Book.gme", id = 60), entry("Book.gme", id = 60, version = "2"))
        val support = entry("WissenManage.gme", id = 14999)
        val installed = entry("Installed.gme", id = 70)
        val catalog = listOf(advent, installed, support) + figures + versions
        val resolved = resolveTapRequests(listOf(209, 50, 60, 70, 14999, 404, 209, 0, -1, 65535, 65536),
            catalog + advent, listOf(file("Installed.gme", 70), file("Custom.gme", 209)))
        assertEquals(listOf(
            ResolvedTapRequest.Ready(209, advent),
            ResolvedTapRequest.Ambiguous(50, figures),
            ResolvedTapRequest.Ambiguous(60, versions),
            ResolvedTapRequest.Unknown(404),
        ), resolved)
        assertEquals(listOf(ResolvedTapRequest.Unknown(209)), resolveTapRequests(listOf(209), emptyList(), emptyList()))
        assertEquals(emptyList<ResolvedTapRequest>(), resolveTapRequests(emptyList(), catalog, emptyList()))
        val legacy = requireNotNull(advent.legacyFilename)
        assertTrue(resolveTapRequests(listOf(209), catalog, listOf(file(legacy, 209))).isEmpty())
        assertEquals(listOf(ResolvedTapRequest.Ready(209, advent)),
            resolveTapRequests(listOf(209), catalog, listOf(file(advent.filename, 999))))
        // Once any file with a multi-candidate ID is on the pen, the request is settled: no stale card.
        assertTrue(resolveTapRequests(listOf(50), catalog, listOf(file("Spielfiguren1.gme", 50))).isEmpty())
        assertTrue(resolveTapRequests(listOf(60), catalog, listOf(file("Older Book.gme", 60))).isEmpty())
    }

    @Test fun autoInstallRequiresOptInMissingDestinationAndSpaceMargin() {
        val margin = 4L * 1024 * 1024
        val book = entry("Book.gme", id = 80, size = 10_000_000)
        val enough = book.size + margin
        val candidates = listOf(book)
        assertTrue(canAutoInstallEntry(book, candidates, emptyList(), enough, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, emptyList(), emptyList(), enough, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates + entry("Companion.gme", id = 80), emptyList(), enough, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates + book.copy(version = "2"), emptyList(), enough, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates, emptyList(), enough, autoEnabled = false))
        assertFalse(canAutoInstallEntry(book, candidates, emptyList(), enough - 1, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates, emptyList(), null, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates, emptyList(), Long.MIN_VALUE, autoEnabled = true))
        assertFalse(canAutoInstallEntry(book, candidates, emptyList(), book.size - 1, autoEnabled = true, safetyMarginBytes = -1))
        assertTrue(canAutoInstallEntry(book, candidates, emptyList(), book.size, autoEnabled = true, safetyMarginBytes = 0))
        // Already installed, or the same filename holding other content (custom file, unreadable header).
        listOf(80, 999, null).forEach { id ->
            assertFalse(canAutoInstallEntry(book, candidates, listOf(file("book.GME", id)), enough, autoEnabled = true))
        }
        // Legacy Latin-1 spelling of the same edition already on the pen.
        val umlaut = CatalogEntry(209, "1", "https://cdn.ravensburger.de/db/applications/Mein_gro%C3%9Fer_Adventskalender_RL.gme",
            "Mein_großer_Adventskalender_RL.gme", 1_000)
        val legacy = requireNotNull(umlaut.legacyFilename)
        listOf(209, 999, null).forEach { id ->
            assertFalse(canAutoInstallEntry(umlaut, listOf(umlaut), listOf(file(legacy, id)), enough, autoEnabled = true))
        }
        val support = entry("WissenManage.gme", id = 14999)
        assertFalse(canAutoInstallEntry(support, listOf(support), emptyList(), enough, autoEnabled = true))
        // Another title sharing the audio ID does not block a distinct filename.
        assertTrue(canAutoInstallEntry(book, candidates, listOf(file("Companion.gme", 80)), enough, autoEnabled = true))
    }

    @Test fun newInstallsDefaultToTransferOnlyWhileUpgradesKeepDownloads() {
        assertEquals(AudioRetention.TRANSFER_ONLY, resolveInitialAudioRetention(null, hasExistingUserState = false))
        assertEquals(AudioRetention.KEEP, resolveInitialAudioRetention(null, hasExistingUserState = true))
        assertEquals(AudioRetention.KEEP, resolveInitialAudioRetention("KEEP", hasExistingUserState = false))
        assertEquals(AudioRetention.TRANSFER_ONLY, resolveInitialAudioRetention("TRANSFER_ONLY", hasExistingUserState = true))
        assertEquals(AudioRetention.KEEP, resolveInitialAudioRetention("garbage", hasExistingUserState = true))
        assertEquals(AudioRetention.TRANSFER_ONLY, resolveInitialAudioRetention("", hasExistingUserState = false))
    }

    @Test fun uiDecisionsStayFreeOfAndroidImports() {
        val source = listOf("src/main/java", "app/src/main/java", "android/app/src/main/java")
            .map { File(it, "io/github/kzahel/tiptoimanager/UiDecisions.kt") }.first { it.isFile }
        val imports = source.readLines().filter { it.trimStart().startsWith("import ") }
        assertTrue(imports.toString(), imports.none { it.contains(" android.") || it.contains(" androidx.") })
    }

    @Test fun connectStepFollowsMountReadAndRecognition() {
        assertEquals(ConnectStep.PLUG_IN, resolveConnectStep(volumeMounted = false, reading = false, needsRetry = false, penReady = false))
        assertEquals(ConnectStep.ALLOW_ACCESS, resolveConnectStep(volumeMounted = true, reading = false, needsRetry = false, penReady = false))
        assertEquals(ConnectStep.ALLOW_ACCESS, resolveConnectStep(volumeMounted = false, reading = true, needsRetry = false, penReady = false))
        // A canceled picker or a non-pen folder stays on the access step for a retry.
        assertEquals(ConnectStep.ALLOW_ACCESS, resolveConnectStep(volumeMounted = false, reading = false, needsRetry = true, penReady = false))
        assertEquals(ConnectStep.ALLOW_ACCESS, resolveConnectStep(volumeMounted = true, reading = false, needsRetry = true, penReady = true))
        assertEquals(ConnectStep.ALLOW_ACCESS, resolveConnectStep(volumeMounted = true, reading = true, needsRetry = false, penReady = true))
        assertEquals(ConnectStep.READY, resolveConnectStep(volumeMounted = true, reading = false, needsRetry = false, penReady = true))
        assertEquals(ConnectStep.READY, resolveConnectStep(volumeMounted = false, reading = false, needsRetry = false, penReady = true))
        assertEquals(listOf(1, 2, 3), ConnectStep.entries.map { it.number })
    }

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }
}
