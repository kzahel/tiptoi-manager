package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AudioReference
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenPlan
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.ResolvedTapRequest
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.TransferState
import io.github.kzahel.tiptoimanager.SavedPenFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PenScreenModelTest {
    private val mb = 1_000_000L
    private fun entry(name: String, id: Int, size: Long = 40 * mb, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int?, size: Long = 40 * mb, problem: String? = null) =
        SavedPenFile(name, size, id, problem, 1_700_000_000_000)
    private fun profile(
        id: String, name: String, files: List<SavedPenFile> = emptyList(), free: Long? = 2_000 * mb,
        total: Long? = 4_000 * mb, additions: List<CatalogEntry> = emptyList(), serial: Boolean = true,
        autoTapped: Boolean = false,
    ) = PenProfile(
        id, PenIdentity(if (serial) "serial:$id" else "metadata:$id", null, null, null, null), name, 1_700_000_000_000,
        "f-$id", "tree", files, free, useFamily = false, additions = additions, totalBytes = total, autoInstallTapped = autoTapped,
    )

    private val farm = entry("Bauernhof.gme", 101)
    private val game = entry("Hexenwald.gme", 202)
    private val books = mapOf(
        "bauernhof.gme" to BookInfo("1", "Farm life", null, "", "", null, null, "https://media.ravensburger.de/farm.jpg", null,
            listOf(AudioReference("Bauernhof.gme")), listOf("Bücher")),
        "hexenwald.gme" to BookInfo("2", "Witch forest", null, "", "", null, null, null, null,
            listOf(AudioReference("Hexenwald.gme")), listOf("Spiele")),
    )
    private val catalog = listOf(farm, game, entry("WissenManage.gme", 14999))
    private val lookup = object : TitleLookup {
        override fun catalogEntry(filename: String, id: Int?) = catalog.find { it.filename.equals(filename, true) }
        override fun book(filename: String, id: Int?) = books[filename.lowercase()]
        override fun coverBook(filename: String, id: Int?) = books[filename.lowercase()]
        override fun cover(book: BookInfo) = book.thumbUrl?.let(CoverArt::Remote)
    }

    private fun build(
        profiles: List<PenProfile>, viewed: String?, connectedKey: String?,
        taps: List<ResolvedTapRequest> = emptyList(), dismissed: Set<Int> = emptySet(),
    ) = buildPenScreenModel(
        profiles, viewed, connectedKey,
        profiles.find { it.id == viewed }?.let { PenPlan.create(it, it.additions) }, taps, dismissed, lookup,
    )

    @Test fun noKnownPenIsTheFirstRunWithoutMultiPenControls() {
        val model = build(emptyList(), null, null)
        assertTrue(model.firstRun)
        assertFalse(model.connected)
        assertFalse(model.showMultiPenControls)
        assertNull(model.storage)
    }

    @Test fun installedTitlesCarryKindsCoversAndProtectSupportFiles() {
        val pen = profile("a", "Blue", listOf(
            file("Bauernhof.gme", 101),
            file("Bauernhof_Figur.gme", 101, size = 5 * mb),
            file("Hexenwald.gme", 202, size = 300 * mb),
            file("WissenManage.gme", 14999),
            file("Eigenes.gme", 7),
            file("Kaputt.gme", null, problem = "header"),
        ))
        val model = build(listOf(pen), "a", "serial:a")
        assertTrue(model.connected)
        assertFalse(model.showMultiPenControls)
        val byName = model.titles.associateBy { it.filename }
        with(byName.getValue("Bauernhof.gme")) {
            assertEquals("Farm life", title)
            assertEquals(ProductKind.BOOK, kind)
            assertEquals(CoverArt.Remote("https://media.ravensburger.de/farm.jpg"), cover)
            assertTrue(removable)
            assertTrue(sharesAudioId)
            assertEquals(AppRoute.TitleDetail("Bauernhof.gme", 101), route)
        }
        assertEquals(ProductKind.GAME, byName.getValue("Hexenwald.gme").kind)
        assertFalse(byName.getValue("Hexenwald.gme").sharesAudioId)
        assertFalse(byName.getValue("WissenManage.gme").removable)
        assertEquals(ProductKind.CUSTOM, byName.getValue("Eigenes.gme").kind)
        assertEquals("Eigenes", byName.getValue("Eigenes.gme").title)
        assertNull(byName.getValue("Kaputt.gme").cover)
        assertEquals(50, model.storage!!.percentFree)
        assertEquals(42, model.storage!!.estimatedTitlesRemaining)
    }

    @Test fun installedSearchFoldsAccentsInQueriesFilenamesAndSiblingTitles() {
        val german = entry("Wir_entdecken_die_Musik.gme", 274)
        val french = entry("A_la_decouverte_de_la_musique.gme", 274)
        val accentedFilename = "Écouter.gme"
        val pen = profile("a", "Blue", listOf(file(french.filename, french.id), file(accentedFilename, 275)))
        val model = buildPenScreenModel(listOf(pen), pen.id, pen.identity.key, null, emptyList(), emptySet(), lookup,
            cachedCatalogsByLanguage = mapOf(CatalogLanguage.DE to listOf(german), CatalogLanguage.FR to listOf(french)))

        val frenchTitle = model.titles.single { it.audioId == 274 }
        assertTrue(frenchTitle.matches("découverte"))
        assertTrue(frenchTitle.matches("de\u0301couverte"))
        assertTrue(frenchTitle.matches("MÚSIK"))
        assertFalse(frenchTitle.matches("275"))
        assertTrue(model.titles.single { it.audioId == 275 }.matches("ecouter"))
    }

    @Test fun twoPensShowMultiPenControlsAndOnlyTheLivePenIsConnected() {
        val model = build(listOf(profile("a", "Blue"), profile("b", "Green", free = null)), "b", "serial:a")
        assertTrue(model.showMultiPenControls)
        assertEquals("Green", model.viewed!!.name)
        assertFalse(model.connected)
        assertEquals(listOf(true, false), model.pens.map { it.connected })
        assertEquals(listOf(50, null), model.pens.map { it.percentFree })
    }

    @Test fun tapPromptsNeedTheViewedPenConnectedAndHonorSessionDismissals() {
        val pen = profile("a", "Blue")
        val taps = listOf(ResolvedTapRequest.Ready(202, game), ResolvedTapRequest.Unknown(9))
        val live = build(listOf(pen), "a", "serial:a", taps)
        assertEquals(2, live.tapPrompts.size)
        with(live.tapPrompts.first()) {
            assertEquals("Witch forest", title)
            assertEquals(game.size, sizeBytes)
            assertEquals(ProductKind.GAME, kind)
        }
        assertNull(live.tapPrompts.last().title)
        assertEquals(listOf(9), build(listOf(pen), "a", "serial:a", taps, dismissed = setOf(202)).tapPrompts.map { it.request.audioId })
        assertTrue(build(listOf(pen), "a", null, taps).tapPrompts.isEmpty())
    }

    @Test fun waitingTitlesInstallOnlyWhenConnectedConflictFreeRecognizedAndFitting() {
        val pen = profile("a", "Blue", additions = listOf(farm, game))
        val live = build(listOf(pen), "a", "serial:a").waiting!!
        assertEquals(listOf("Farm life", "Witch forest"), live.titles)
        assertEquals(80 * mb, live.bytes)
        assertEquals(0, live.conflicts)
        assertTrue(live.canInstallNow)

        assertFalse(build(listOf(pen), "a", null).waiting!!.canInstallNow)
        assertFalse(build(listOf(pen.copy(free = 50 * mb)), "a", "serial:a").waiting!!.canInstallNow)
        val unrecognized = profile("a", "Blue", additions = listOf(farm), serial = false)
        assertFalse(build(listOf(unrecognized), "a", "metadata:a").waiting!!.canInstallNow)

        val conflicting = profile("a", "Blue", additions = listOf(farm, game, game.copy(version = "2", url = game.url + "?v2")))
        val waiting = build(listOf(conflicting), "a", "serial:a").waiting!!
        assertEquals(2, waiting.conflicts)
        assertFalse(waiting.canInstallNow)

        assertNull(build(listOf(profile("a", "Blue", files = listOf(file("Bauernhof.gme", 101)), additions = listOf(farm))), "a", "serial:a").waiting)
    }

    @Test fun activeTransfersAttachToTapPromptsAndWaitingSync() {
        val pen = profile("a", "Blue", additions = listOf(farm))
        val tapTransfer = TransferItem(1L, "Install", null, game.filename, "Witch forest", "Blue",
            TransferState.RUNNING, "Copying to pen", percent = 45, audioId = game.id)
        val syncTransfer = TransferItem(2L, "Sync", null, "@selection", "Selected books", "Blue",
            TransferState.QUEUED, "Queued")
        val model = buildPenScreenModel(
            profiles = listOf(pen), viewedProfileId = "a", connectedIdentityKey = "serial:a",
            plan = PenPlan.create(pen, pen.additions), tapRequests = listOf(ResolvedTapRequest.Ready(202, game)),
            dismissedTapIds = emptySet(), lookup = lookup,
            transfers = TransferQueueSnapshot(active = tapTransfer, queued = listOf(syncTransfer)),
        )
        assertEquals(tapTransfer, model.tapPrompts.single().transfer)
        assertTrue(model.waiting!!.syncing)
    }

    @Test fun penSummaryCarriesTheFirmwareLanguageFromTiptoiLog() {
        val german = profile("a", "Blue").let { it.copy(identity = it.identity.copy(language = "GERMAN")) }
        val unknown = profile("b", "Red").let { it.copy(identity = it.identity.copy(language = " ")) }
        val model = buildPenScreenModel(listOf(german, unknown), "a", german.identity.key, null, emptyList(), emptySet(), lookup)
        assertEquals("GERMAN", model.viewed?.language)
        assertEquals(listOf("GERMAN", null), model.pens.map { it.language })
        assertNull(buildPenScreenModel(listOf(unknown), "b", null, null, emptyList(), emptySet(), lookup).viewed?.language)
    }
}
