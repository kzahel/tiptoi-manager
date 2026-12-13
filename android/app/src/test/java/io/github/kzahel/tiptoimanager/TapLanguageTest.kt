package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Tap auto-load against active catalog languages only, narrowed by the pen's `.tiptoi.log` language. */
class TapLanguageTest {
    @get:Rule val temporary = TemporaryFolder()

    private val de = CatalogLanguage.DE
    private val fr = CatalogLanguage.FR
    private val nl = CatalogLanguage.NL

    private fun hosted(language: CatalogLanguage, filename: String, id: Int = 274) =
        """{"schemaVersion":1,"locale":"${language.code}","files":[
          {"audioId":$id,"filename":"$filename","version":"1","sizeBytes":64,
           "url":"https://files.tiptoi.ravensburger.cloud/applications/$filename"}
        ],"products":[{"article":"00027","title":"$filename","files":[{"filename":"$filename"}]}]}""".toByteArray()

    private fun library(active: Set<CatalogLanguage>): LibraryStore {
        val root = temporary.newFolder()
        File(root, "catalog-v1-${de.code}.json").writeBytes(hosted(de, "Wir_entdecken_die_Musik.gme"))
        File(root, "catalog-v1-${fr.code}.json").writeBytes(hosted(fr, "A_la_decouverte_de_la_musique.gme"))
        File(root, "catalog-v1-${nl.code}.json").writeBytes(hosted(nl, "Ontdek_de_muziek.gme"))
        return LibraryStore(root, BookMetadataStore(File(root, "book-metadata"),
            fetcher = CatalogFetcher { _, _ -> throw AssertionError("offline") }),
            hostedFetcher = { _, _, _ -> throw AssertionError("offline") },
            csvFetcher = { throw AssertionError("offline") }).apply { load(active) }
    }

    private fun LibraryStore.resolve(penLanguage: String?, installed: List<SavedPenFile> = emptyList()) =
        resolveTapRequests(listOf(274), catalog, installed, penLanguage, entryLanguages, cachedCatalogsByLanguage)

    @Test fun disabledCachedLocalesNeverCreateAmbiguousTapCards() {
        val library = library(setOf(de))
        val german = library.catalog.single()
        // FR and NL stay cached for pen matching but are not active, so the tap is unambiguous.
        assertEquals(3, library.cachedCatalog.size)
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), library.resolve(null))
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), library.resolve("FRENCH"))
    }

    @Test fun penLanguageNarrowsMultiLocaleCandidates() {
        val library = library(setOf(de, fr, nl))
        val (german, french, dutch) = library.catalog
        assertEquals(listOf(german, french, dutch).map { it.filename },
            listOf("Wir_entdecken_die_Musik.gme", "A_la_decouverte_de_la_musique.gme", "Ontdek_de_muziek.gme"))
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), library.resolve("GERMAN"))
        assertEquals(listOf(ResolvedTapRequest.Ready(274, dutch)), library.resolve("DUTCH"))
        assertEquals(listOf(ResolvedTapRequest.Ambiguous(274, listOf(german, french, dutch))), library.resolve(null))
        assertEquals(listOf(ResolvedTapRequest.Ambiguous(274, listOf(german, french, dutch))), library.resolve("ENGLISH"))
    }

    @Test fun anInstalledCandidateSuppressesTheStaleReviewCard() {
        val library = library(setOf(de, fr, nl))
        val installed = listOf(SavedPenFile("A_la_decouverte_de_la_musique.gme", 64, 274, null, null))
        assertTrue(library.resolve("GERMAN", installed).isEmpty())
        assertTrue(library.resolve(null, installed).isEmpty())
    }

    @Test fun anAdaptedOrCompatibleInstalledFileSuppressesTheTapCard() {
        val library = library(setOf(de, fr, nl))
        // An adapted copy has an empty (universal) header language, so the German pen plays it.
        val adapted = listOf(SavedPenFile("A_la_decouverte_de_la_musique.gme", 64, 274, null, null, language = null))
        assertTrue(library.resolve("GERMAN", adapted).isEmpty())
        val matching = listOf(SavedPenFile("Custom274.gme", 64, 274, null, null, language = "GERMAN"))
        assertTrue(library.resolve("GERMAN", matching).isEmpty())
        assertTrue(library.resolve("DE", matching).isEmpty())
    }

    @Test fun anUnadaptedForeignInstalledFileDoesNotHideThePlayableTapRequest() {
        val library = library(setOf(de, fr, nl))
        val (german, french, dutch) = library.catalog
        val foreign = listOf(SavedPenFile(french.filename, 64, 274, null, null, language = "FRENCH"))
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), library.resolve("GERMAN", foreign))
        // Without a narrowing match the request stays a review card instead of disappearing.
        assertEquals(listOf(ResolvedTapRequest.Ambiguous(274, listOf(german, french, dutch))), library.resolve("ENGLISH", foreign))
        // An unknown pen language cannot judge playability, so any file with the ID settles the request.
        assertTrue(library.resolve(null, foreign).isEmpty())

        // The review stays visible, but automatic loading cannot install beside another variant.
        val pen = PenProfile("blue", PenIdentity("serial:blue", "1234", "7GE0026", "GERMAN", null), "Blue", 0, "fp", "tree",
            foreign, 500L * 1024 * 1024, autoInstallTapped = true)
        assertTrue(planAutoInstalls(pen, foreign, pen.free, null, emptyList(), library.resolve("GERMAN", foreign),
            library.catalog, penLanguage = "GERMAN", entryLanguages = library.entryLanguages,
            cachedCatalogsByLanguage = library.cachedCatalogsByLanguage).isEmpty())

        // The German filename already on the pen (with a foreign header) is never offered over itself.
        val collision = listOf(SavedPenFile(german.filename, 64, 274, null, null, language = "FRENCH"))
        assertTrue(library.resolve("GERMAN", collision).isEmpty())
    }

    @Test fun aSingleActiveCandidateIsSettledOnlyByAPlayableCatalogVariant() {
        val library = library(setOf(de))
        val german = library.catalog.single()
        val french = SavedPenFile("A_la_decouverte_de_la_musique.gme", 64, 274, null, null)
        assertTrue(library.resolve("GERMAN", listOf(french)).isEmpty())
        assertTrue(library.resolve("GERMAN", listOf(french.copy(language = "GERMAN"))).isEmpty())
        for (file in listOf(french.copy(language = "FRENCH"), french.copy(name = "MyBook.gme"), french.copy(id = 275))) {
            assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), library.resolve("GERMAN", listOf(file)))
        }
        val companion = german.copy(filename = "Companion.gme")
        val withCompanions = library.cachedCatalogsByLanguage + (de to listOf(german, companion))
        assertEquals(listOf(ResolvedTapRequest.Ready(274, german)), resolveTapRequests(
            listOf(274), library.catalog, listOf(french), "GERMAN", library.entryLanguages, withCompanions,
        ))
    }

    @Test fun autoLoadInstallsOnlyThePenLanguageMatch() {
        val library = library(setOf(de, fr, nl))
        val german = library.catalog.first()
        val pen = PenProfile("blue", PenIdentity("serial:blue", "1234", "7GE0026", "GERMAN", null), "Blue", 0, "fp", "tree",
            emptyList(), 500L * 1024 * 1024, autoInstallTapped = true)
        val taps = library.resolve("GERMAN")
        val picks = planAutoInstalls(pen, emptyList(), pen.free, null, emptyList(), taps, library.catalog,
            penLanguage = "GERMAN", entryLanguages = library.entryLanguages,
            cachedCatalogsByLanguage = library.cachedCatalogsByLanguage)
        assertEquals(listOf(AutoInstallPick(german, AutoInstallSource.TAPPED)), picks)
        // Without the pen language, the planner's own re-check still refuses the multi-locale ID.
        assertTrue(planAutoInstalls(pen, emptyList(), pen.free, null, emptyList(), taps, library.catalog).isEmpty())
        // Ambiguous requests are never auto-installed.
        assertTrue(planAutoInstalls(pen, emptyList(), pen.free, null, emptyList(), library.resolve(null), library.catalog,
            penLanguage = null, entryLanguages = library.entryLanguages).isEmpty())
    }
}
