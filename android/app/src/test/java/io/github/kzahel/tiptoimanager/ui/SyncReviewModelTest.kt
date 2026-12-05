package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.SavedPenFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncReviewModelTest {
    private val mb = 1_000_000L
    private fun entry(name: String, id: Int, size: Long = 40 * mb, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int?, size: Long = 40 * mb) = SavedPenFile(name, size, id, null, null)
    private fun profile(files: List<SavedPenFile> = emptyList(), free: Long? = 2_000 * mb, serial: Boolean = true) =
        PenProfile("blue", PenIdentity(if (serial) "serial:blue" else "metadata:blue", null, null, null, null), "Blue pen", 0,
            "fp-blue", "tree", files, free)

    private val farm = entry("Farm.gme", 1)
    private val witch = entry("Witch.gme", 2)
    private val logic = entry("Logic.gme", 3)
    private val live = LivePen("serial:blue", "fp-blue", 2_000 * mb)

    private fun build(
        profile: PenProfile = profile(listOf(file("Farm.gme", 1), file("Custom.gme", 900))),
        targets: List<CatalogEntry> = listOf(farm, witch, logic),
        selected: String? = "blue",
        pen: LivePen? = live,
        catalog: List<CatalogEntry> = listOf(farm, witch, logic),
        cached: (CatalogEntry) -> Boolean = { it == witch },
        canQueue: Boolean = true,
        demo: Boolean = false,
    ) = buildSyncReviewModel(profile, targets, selected, pen, catalog, cached, { it.title }, canQueue, demo)

    @Test fun additiveDiffListsAdditionsPresentTitlesAndExtraFiles() {
        val model = build()
        assertEquals(listOf("Witch.gme", "Logic.gme"), model.additions.map { it.filename })
        assertEquals(80 * mb, model.totalBytes)
        assertEquals(1, model.presentCount)
        assertEquals(1, model.extraFileCount) // Custom.gme stays on the pen.
        assertEquals(listOf(true, false), model.additions.map { it.readyOffline })
        assertEquals(1, model.missingDownloads)
        assertTrue(model.conflicts.isEmpty())
        assertEquals(SyncBlock.NONE, model.block)
        assertTrue(model.canSync)
    }

    @Test fun conflictsAreListedWithReasonsAndBlockSync() {
        val farmV2 = entry("Farm.gme", 1, version = "2")
        // A different file with the same name on the pen (another size) and two competing versions of one name.
        val pen = profile(listOf(file("Witch.gme", 2, size = 12 * mb)))
        val model = build(profile = pen, targets = listOf(witch, farm, farmV2, logic))
        assertEquals(SyncBlock.CONFLICTS, model.block)
        assertFalse(model.canSync)
        assertEquals(
            listOf("Witch.gme" to SyncConflictReason.FILENAME_ON_PEN, "Farm.gme" to SyncConflictReason.COMPETING_SELECTION,
                "Farm.gme" to SyncConflictReason.COMPETING_SELECTION),
            model.conflicts.map { it.filename to it.reason },
        )
        assertEquals(listOf("Logic.gme"), model.additions.map { it.filename })
    }

    @Test fun legacySpellingOnThePenIsAConflictNotAnOverwrite() {
        val umlaut = CatalogEntry(209, "2", "https://cdn.ravensburger.de/db/applications/Mein_gro%C3%9Fer_Adventskalender_RL.gme",
            "Mein_großer_Adventskalender_RL.gme", 40 * mb)
        val legacy = requireNotNull(umlaut.legacyFilename)
        val model = build(profile = profile(listOf(file(legacy, 209, size = 10 * mb))), targets = listOf(umlaut))
        assertEquals(listOf(SyncConflictReason.LEGACY_FILENAME_ON_PEN), model.conflicts.map { it.reason })
        assertEquals(SyncBlock.CONFLICTS, model.block)
    }

    @Test fun onlyTheVerifiedLivePenOfThisSelectedProfileCanSync() {
        assertEquals(SyncBlock.OFFLINE, build(pen = null).block)
        assertEquals(SyncBlock.OTHER_PEN_CONNECTED, build(pen = live.copy(identityKey = "serial:green")).block)
        assertEquals(SyncBlock.NOT_SELECTED, build(selected = "green").block)
        assertEquals(SyncBlock.UNVERIFIED_SERIAL, build(profile = profile(serial = false), pen = live.copy(identityKey = "metadata:blue")).block)
        assertEquals(SyncBlock.SESSION_CHANGED, build(pen = live.copy(fingerprint = "fp-other")).block)
        assertEquals(SyncBlock.BUSY, build(canQueue = false).block)
        assertEquals(SyncBlock.DEMO, build(demo = true).block)
        val offline = build(pen = null)
        assertFalse(offline.connected)
        assertFalse(offline.canSync)
    }

    @Test fun spaceUsesTheLivePenAndKeepsTheWriteMargin() {
        // 80 MB of additions need 80 MB + 1 MiB.
        assertEquals(SyncBlock.NOT_ENOUGH_SPACE, build(pen = live.copy(freeBytes = 80 * mb)).block)
        assertEquals(SyncBlock.NONE, build(pen = live.copy(freeBytes = 80 * mb + 1_048_576)).block)
        // Unknown free space is left to the transfer's own recheck.
        assertEquals(SyncBlock.NONE, build(pen = live.copy(freeBytes = null)).block)
        // Offline reviews show the last observed space.
        assertEquals(2_000 * mb, build(pen = null).freeBytes)
    }

    @Test fun nothingToAddAndSharedAudioIdsAreReported() {
        val done = build(profile = profile(listOf(file("Farm.gme", 1))), targets = listOf(farm))
        assertEquals(SyncBlock.NOTHING_TO_ADD, done.block)
        assertTrue(done.additions.isEmpty())
        val companion = entry("Companion.gme", 2)
        val shared = build(catalog = listOf(farm, witch, logic, companion))
        assertEquals(listOf(true, false), shared.additions.map { it.sharesAudioId })
    }
}
