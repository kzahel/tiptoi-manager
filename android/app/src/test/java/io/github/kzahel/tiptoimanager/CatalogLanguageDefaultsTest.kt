package io.github.kzahel.tiptoimanager

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * Smart default catalog language (device locale, then a connected pen's language until the user
 * chooses) and per-book 1-to-1 language variants across all cached catalogs.
 */
class CatalogLanguageDefaultsTest {
    @get:Rule val temporary = TemporaryFolder()

    private val de = CatalogLanguage.DE
    private val fr = CatalogLanguage.FR
    private val it = CatalogLanguage.IT
    private val nl = CatalogLanguage.NL
    private val ru = CatalogLanguage.RU

    private fun entry(name: String, id: Int, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, 64)
    private fun file(name: String, id: Int?, language: String? = null, problem: String? = null) =
        SavedPenFile(name, 64, id, problem, 1L, language)

    // ---------------------------------------------------------------------------------------------
    // Device locale and pen language defaults
    // ---------------------------------------------------------------------------------------------

    @Test fun defaultForLocaleMapsLiveFeedsByLanguagePrefixAndFallsBackToGerman() {
        assertEquals(setOf(de), CatalogLanguage.defaultForLocale("de"))
        assertEquals(setOf(fr), CatalogLanguage.defaultForLocale("fr"))
        assertEquals(setOf(fr), CatalogLanguage.defaultForLocale("fr-BE"))
        assertEquals(setOf(it), CatalogLanguage.defaultForLocale("IT_ch"))
        assertEquals(setOf(nl), CatalogLanguage.defaultForLocale(" nl-NL "))
        assertEquals(setOf(ru), CatalogLanguage.defaultForLocale("ru"))
        for (tag in listOf("en", "en-US", "es", "", null, "-", "deu", "d")) {
            assertEquals("tag $tag", CatalogLanguage.DEFAULT, CatalogLanguage.defaultForLocale(tag))
        }
    }

    @Test fun fromPenLanguageReusesGmeLanguageNormalization() {
        assertEquals(de, CatalogLanguage.fromPenLanguage("GERMAN"))
        assertEquals(fr, CatalogLanguage.fromPenLanguage("french"))
        assertEquals(it, CatalogLanguage.fromPenLanguage("ITALIA"))
        assertEquals(it, CatalogLanguage.fromPenLanguage("ITALIAN"))
        assertEquals(nl, CatalogLanguage.fromPenLanguage("DUTCH\u0000"))
        assertEquals(ru, CatalogLanguage.fromPenLanguage("RUSSIA"))
        assertEquals(ru, CatalogLanguage.fromPenLanguage("RUSSIAN"))
        for (raw in listOf("ENGLISH", "KLINGON", "", "   ", null)) assertNull("pen $raw", CatalogLanguage.fromPenLanguage(raw))
    }

    @Test fun firstRunUsesTheDeviceLocaleAndASavedManualChoiceWins() {
        assertEquals(setOf(fr), store(InMemoryPreferences(), "fr").catalogLanguages.value)
        assertEquals(setOf(de), store(InMemoryPreferences(), "en").catalogLanguages.value)
        assertEquals(setOf(de), store(InMemoryPreferences(), null).catalogLanguages.value)

        val saved = InMemoryPreferences().apply { values[PenSessionStore.CATALOG_LANGUAGES] = "de_DE,it_IT" }
        val session = store(saved, "fr")
        assertEquals(setOf(de, it), session.catalogLanguages.value)
        assertTrue(session.hasManualCatalogLanguages)
    }

    @Test fun penLanguageIsAdoptedOnlyUntilTheUserChoosesCatalogLanguages() {
        val preferences = InMemoryPreferences()
        val session = store(preferences, "en")
        assertFalse(session.hasManualCatalogLanguages)

        // Unknown, blank and feed-less pen languages change nothing.
        for (raw in listOf(null, "", "ENGLISH", "KLINGON")) assertFalse(session.adoptPenLanguageIfDefault(raw))
        assertEquals(setOf(de), session.catalogLanguages.value)
        assertFalse("already German", session.adoptPenLanguageIfDefault("GERMAN"))

        val published = mutableListOf<Set<CatalogLanguage>>()
        session.catalogLanguages.addListener { published += it }
        assertTrue(session.adoptPenLanguageIfDefault("DUTCH"))
        assertEquals(setOf(nl), session.catalogLanguages.value)
        assertEquals(listOf(setOf(nl)), published)
        assertFalse("same language again", session.adoptPenLanguageIfDefault("DUTCH"))
        // The automatic choice is remembered for the next launch without counting as a manual one.
        assertFalse(session.hasManualCatalogLanguages)
        assertFalse(preferences.contains(PenSessionStore.CATALOG_LANGUAGES))
        assertEquals(setOf(nl), store(preferences, "fr").catalogLanguages.value)

        // A manual choice is never overridden by any later pen.
        session.setCatalogLanguages(setOf(de, fr))
        assertTrue(session.hasManualCatalogLanguages)
        for (raw in listOf("ITALIAN", "RUSSIA", "DUTCH", "GERMAN")) assertFalse(session.adoptPenLanguageIfDefault(raw))
        assertEquals(setOf(de, fr), session.catalogLanguages.value)
        assertEquals(setOf(de, fr), store(preferences, "it").catalogLanguages.value)
    }

    private fun store(preferences: SharedPreferences, tag: String?) =
        PenSessionStore(PenProfiles(File(temporary.root, "pens.json")), preferences) { tag }

    // ---------------------------------------------------------------------------------------------
    // Per-book 1-to-1 language variants
    // ---------------------------------------------------------------------------------------------

    private val deMusic = entry("Wir_entdecken_die_Musik.gme", 274)
    private val frMusic = entry("A_la_decouverte_de_la_musique.gme", 274)
    private val nlMusic = entry("Wij_ontdekken_de_muziek.gme", 274)
    private val itMusic = entry("Scopriamo_la_musica.gme", 274)

    @Test fun variantsNeedOneFilePerLanguageInTwoOrMoreLanguagesInCatalogOrder() {
        val cached = linkedMapOf(nl to listOf(nlMusic), fr to listOf(frMusic), de to listOf(deMusic, entry("Other.gme", 275)))
        assertEquals(listOf(de to deMusic, fr to frMusic, nl to nlMusic), CatalogLanguageVariants.forAudioId(274, cached))
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(275, cached))
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(null, cached))
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(274, mapOf(de to listOf(deMusic))))
        // The same filename listed in two feeds is one file, not a language variant.
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(274,
            mapOf(de to listOf(deMusic), fr to listOf(deMusic.copy(version = "2")))))
        // Support content never qualifies.
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(14999,
            mapOf(de to listOf(entry("WissenManage.gme", 14999)), fr to listOf(entry("WissenManage_FR.gme", 14999)))))
    }

    @Test fun multiFileCompanionSetsNeverQualifyWithoutHardcodedIds() {
        // ID 53 figures and ID 68 Wissen & Quizzen ship several files per language.
        val figures = linkedMapOf(
            de to listOf(entry("Spielfiguren_Bauernhof.gme", 53), entry("Spielfiguren_Zoo.gme", 53)),
            fr to listOf(entry("Figurines_Ferme.gme", 53)),
        )
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(53, figures))
        val quiz = linkedMapOf(
            de to listOf(entry("Wissen_Quizzen_Natur.gme", 68), entry("Wissen_Quizzen_Technik.gme", 68)),
            fr to listOf(entry("Savoir_Quiz_Nature.gme", 68), entry("Savoir_Quiz_Technique.gme", 68)),
        )
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(68, quiz))
        // Two versions of one filename in a single language are ambiguous too.
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(274,
            mapOf(de to listOf(deMusic, deMusic.copy(version = "2", url = deMusic.url + "?")), fr to listOf(frMusic))))
    }

    @Test fun companionsAreCountedPerFeedBeforeCrossFeedDeduplication() {
        // DE lists A; FR lists A *and* its companion B for the same audio ID. Deduplicating across
        // feeds first (first language wins) would leave DE `A` / FR `B` and look like 1-to-1.
        val a = entry("A.gme", 274)
        val b = entry("B.gme", 274)
        val perFeed = linkedMapOf(de to listOf(a), fr to listOf(a, b))
        assertEquals(emptyList<Any>(), CatalogLanguageVariants.forAudioId(274, perFeed))
        val deduplicated = linkedMapOf(de to listOf(a), fr to listOf(b))
        assertEquals("the deduplicated view hides FR's second file", 2, CatalogLanguageVariants.forAudioId(274, deduplicated).size)
        // With B on the pen, viewing A never offers a switch that would drop a companion.
        assertNull(CatalogLanguageVariants.otherLanguageOnPen(a, CatalogLanguageVariants.forAudioId(274, perFeed), listOf(file("B.gme", 274))))
    }

    @Test fun otherLanguageOnPenIsTheSingleInstalledVariantOfAnotherLanguage() {
        val variants = listOf(de to deMusic, fr to frMusic, it to itMusic)
        val germanOnPen = file(deMusic.filename, 274, "GERMAN")
        assertEquals(OtherLanguageOnPen(germanOnPen, de),
            CatalogLanguageVariants.otherLanguageOnPen(frMusic, variants, listOf(germanOnPen, file("Other.gme", 12))))
        // An adapted (universal) copy is still recognized by its catalog filename.
        val adapted = file(deMusic.filename.uppercase(), 274, null)
        assertEquals(OtherLanguageOnPen(adapted, de), CatalogLanguageVariants.otherLanguageOnPen(frMusic, variants, listOf(adapted)))

        fun none(entry: CatalogEntry, files: List<SavedPenFile>, list: List<Pair<CatalogLanguage, CatalogEntry>> = variants) =
            assertNull(CatalogLanguageVariants.otherLanguageOnPen(entry, list, files))
        none(frMusic, emptyList())
        none(frMusic, listOf(germanOnPen, file(frMusic.filename, 274, "FRENCH")))        // viewed variant installed
        none(frMusic, listOf(germanOnPen, file(frMusic.filename, 99)))                     // destination occupied
        none(frMusic, listOf(germanOnPen, file("Companion.gme", 274)))                     // two files share the ID
        none(frMusic, listOf(file("Custom.gme", 274, null)))                               // unknown custom file
        none(frMusic, listOf(file("Custom.gme", 274, "FRENCH")))                           // same language, not a variant
        none(frMusic, listOf(file(deMusic.filename, 274, "GERMAN", problem = "unreadable_header")))
        none(nlMusic, listOf(germanOnPen))                                                 // viewed entry is no variant
        none(frMusic, listOf(germanOnPen), emptyList())
        // Never replaceable on header language alone: unlisted or renamed files are the family's own.
        none(frMusic, listOf(file("MyBook.gme", 274, "GERMAN")))
        none(frMusic, listOf(file("Musik_kopie.gme", 274, "ITALIA")))
        // A catalog filename with another audio ID is not that variant either.
        none(frMusic, listOf(file(deMusic.filename, 275, "GERMAN")))
    }
}

/** Minimal in-memory [SharedPreferences] for JVM tests. */
internal class InMemoryPreferences : SharedPreferences {
    val values = linkedMapOf<String, Any?>()
    override fun getAll(): MutableMap<String, *> = values.toMutableMap()
    override fun getString(key: String, defValue: String?): String? = values[key] as? String ?: defValue
    @Suppress("UNCHECKED_CAST")
    override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
        (values[key] as? Set<String>)?.toMutableSet() ?: defValues
    override fun getInt(key: String, defValue: Int): Int = values[key] as? Int ?: defValue
    override fun getLong(key: String, defValue: Long): Long = values[key] as? Long ?: defValue
    override fun getFloat(key: String, defValue: Float): Float = values[key] as? Float ?: defValue
    override fun getBoolean(key: String, defValue: Boolean): Boolean = values[key] as? Boolean ?: defValue
    override fun contains(key: String): Boolean = key in values
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        private val pending = linkedMapOf<String, Any?>()
        private val removed = mutableSetOf<String>()
        private var clear = false
        override fun putString(key: String, value: String?) = apply { pending[key] = value }
        override fun putStringSet(key: String, values: MutableSet<String>?) = apply { pending[key] = values?.toSet() }
        override fun putInt(key: String, value: Int) = apply { pending[key] = value }
        override fun putLong(key: String, value: Long) = apply { pending[key] = value }
        override fun putFloat(key: String, value: Float) = apply { pending[key] = value }
        override fun putBoolean(key: String, value: Boolean) = apply { pending[key] = value }
        override fun remove(key: String) = apply { removed += key }
        override fun clear() = apply { clear = true }
        override fun commit(): Boolean {
            if (clear) values.clear()
            removed.forEach(values::remove)
            pending.forEach { (key, value) -> if (value == null) values.remove(key) else values[key] = value }
            return true
        }
        override fun apply() { commit() }
    }
}
