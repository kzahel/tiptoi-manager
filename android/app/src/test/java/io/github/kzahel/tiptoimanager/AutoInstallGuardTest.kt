package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoInstallGuardTest {
    private val mib = 1024L * 1024
    private fun entry(name: String, id: Int, size: Long = 10 * mib, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int?, size: Long = 10 * mib) = SavedPenFile(name, size, id, null, null)
    private fun profile(
        files: List<SavedPenFile> = emptyList(), additions: List<CatalogEntry> = emptyList(),
        queued: Boolean = true, tapped: Boolean = true, serial: Boolean = true,
    ) = PenProfile("p", PenIdentity(if (serial) "serial:p" else "metadata:p", null, null, null, null), "Blue", 0, "fp", "tree",
        files, 500 * mib, useFamily = false, additions = additions, autoInstallQueued = queued, autoInstallTapped = tapped)

    private fun plan(profile: PenProfile) = PenPlan.create(profile, profile.additions)

    @Test fun picksQueuedAndTappedTitlesThatPassEverySafetyCheck() {
        val farm = entry("Farm.gme", 1)
        val witch = entry("Witch.gme", 2)
        val advent = entry("Advent.gme", 209)
        val pen = profile(additions = listOf(farm, witch))
        val picks = planAutoInstalls(pen, emptyList(), 500 * mib, plan(pen), pen.additions,
            listOf(ResolvedTapRequest.Ready(209, advent)), listOf(farm, witch, advent))
        assertEquals(listOf(farm to AutoInstallSource.QUEUED, witch to AutoInstallSource.QUEUED, advent to AutoInstallSource.TAPPED),
            picks.map { it.entry to it.source })
    }

    @Test fun nothingIsPickedWhenOptInsAreOffOrTheSerialIsUnverified() {
        val farm = entry("Farm.gme", 1)
        val tap = listOf(ResolvedTapRequest.Ready(1, farm))
        listOf(profile(additions = listOf(farm), queued = false, tapped = false),
            profile(additions = listOf(farm), serial = false)).forEach { pen ->
            assertTrue(planAutoInstalls(pen, emptyList(), 500 * mib, plan(pen), pen.additions, tap, listOf(farm)).isEmpty())
        }
        val pen = profile(additions = listOf(farm))
        // Unknown free space is never assumed to fit.
        assertTrue(planAutoInstalls(pen, emptyList(), null, plan(pen), pen.additions, tap, listOf(farm)).isEmpty())
        // A plan for another profile is ignored.
        assertTrue(planAutoInstalls(pen.copy(autoInstallTapped = false), emptyList(), 500 * mib,
            plan(pen).copy(profileId = "other"), pen.additions, emptyList(), listOf(farm)).isEmpty())
    }

    @Test fun ambiguousTapsConflictsAndExistingFilenamesAreRefused() {
        val farm = entry("Farm.gme", 1)
        val farmV2 = entry("Farm.gme", 1, version = "2")
        val companion = entry("Companion.gme", 7)
        val figure = entry("Figure.gme", 7)
        // Two selected versions of one filename: the plan marks both as conflicts, nothing is picked.
        val competing = profile(additions = listOf(farm, farmV2), tapped = false)
        assertTrue(planAutoInstalls(competing, emptyList(), 500 * mib, plan(competing), competing.additions, emptyList(), emptyList()).isEmpty())
        // A tap whose audio ID has several catalog files is ambiguous even if resolved upstream.
        val tapped = profile(queued = false)
        assertTrue(planAutoInstalls(tapped, emptyList(), 500 * mib, null, emptyList(),
            listOf(ResolvedTapRequest.Ready(7, companion)), listOf(companion, figure)).isEmpty())
        // The same filename already on the live pen (other content) is never overwritten.
        assertTrue(planAutoInstalls(tapped, listOf(file("farm.GME", 999)), 500 * mib, null, emptyList(),
            listOf(ResolvedTapRequest.Ready(1, farm)), listOf(farm)).isEmpty())
        // Ambiguous and unknown requests are explanation-only.
        assertTrue(planAutoInstalls(tapped, emptyList(), 500 * mib, null, emptyList(),
            listOf(ResolvedTapRequest.Ambiguous(7, listOf(companion, figure)), ResolvedTapRequest.Unknown(5)), listOf(companion, figure)).isEmpty())
    }

    @Test fun anotherLanguageBlocksAutomaticInstallsEvenWhenATapIsReadyOrTheTitleIsQueued() {
        val german = entry("Wir_entdecken_die_Musik.gme", 274)
        val french = entry("A_la_decouverte_de_la_musique.gme", 274)
        val feeds = mapOf(CatalogLanguage.DE to listOf(german), CatalogLanguage.FR to listOf(french))
        val installed = file(french.filename, french.id)
        val staleTap = listOf(ResolvedTapRequest.Ready(274, german))
        for (sibling in listOf(installed, installed.copy(language = "FRENCH"))) {
            val pen = profile(files = listOf(sibling), additions = listOf(german))
            assertFalse(canAutoInstallEntry(german, listOf(german), pen.files, pen.free, true,
                cachedCatalogsByLanguage = feeds))
            assertTrue(planAutoInstalls(pen, pen.files, pen.free, plan(pen), pen.additions, staleTap, listOf(german),
                cachedCatalogsByLanguage = feeds).isEmpty())
        }

        val custom = installed.copy(name = "MyBook.gme")
        assertTrue(canAutoInstallEntry(german, listOf(german), listOf(custom), 50 * mib, true,
            cachedCatalogsByLanguage = feeds))
        val withCompanions = feeds + (CatalogLanguage.DE to listOf(german, entry("Companion.gme", 274)))
        assertTrue(canAutoInstallEntry(german, listOf(german), listOf(installed), 50 * mib, true,
            cachedCatalogsByLanguage = withCompanions))
    }

    @Test fun aBatchInstallsAtMostOneVariantOfAQueuedBook() {
        val german = entry("Wir_entdecken_die_Musik.gme", 274)
        val french = entry("A_la_decouverte_de_la_musique.gme", 274)
        val feeds = mapOf(CatalogLanguage.DE to listOf(german), CatalogLanguage.FR to listOf(french))
        val pen = profile(additions = listOf(german, french))
        assertEquals(listOf(AutoInstallPick(german, AutoInstallSource.QUEUED)),
            planAutoInstalls(pen, pen.files, pen.free, plan(pen), pen.additions, emptyList(), pen.additions,
                cachedCatalogsByLanguage = feeds))
    }

    @Test fun theBatchNeverOvercommitsFreeSpaceAndDeduplicatesQueuedAndTapped() {
        val a = entry("A.gme", 1, size = 40 * mib)
        val b = entry("B.gme", 2, size = 40 * mib)
        val pen = profile(additions = listOf(a, b))
        // 80 MiB free with the 4 MiB margin fits one 40 MiB title; the tapped duplicate of A is not picked twice.
        val picks = planAutoInstalls(pen, emptyList(), 80 * mib, plan(pen), pen.additions,
            listOf(ResolvedTapRequest.Ready(1, a)), listOf(a, b))
        assertEquals(listOf(a), picks.map { it.entry })
        val roomy = planAutoInstalls(pen, emptyList(), 90 * mib, plan(pen), pen.additions,
            listOf(ResolvedTapRequest.Ready(1, a)), listOf(a, b))
        assertEquals(listOf(a, b), roomy.map { it.entry })
    }

    @Test fun eachConnectionSessionIsEvaluatedOnceSoFailuresAndCancelsNeverLoop() {
        val guard = AutoInstallSessionGuard()
        // Claim even when the opt-ins are off. Failure, cancellation or opting in later cannot reopen it.
        assertTrue(guard.claim("first-connection"))
        assertFalse(guard.claim("first-connection"))
        assertTrue(guard.claim("second-connection"))
        assertFalse(guard.claim("second-connection"))
    }
}
