package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.AudioUsage
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.ThemePreference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class MoreScreenModelTest {
    private val mb = 1_000_000L
    private val pen = PenProfile("blue", PenIdentity("serial:blue", null, null, null, null), "Blue pen", 0, "fp", "tree",
        listOf(SavedPenFile("Farm.gme", 40 * mb, 1, null, null)), 2_000 * mb, autoInstallQueued = true)
    private fun backup(name: String, savedAt: Long, size: Long = 30 * mb) =
        RemovalBackup(File("/tmp/$name-$savedAt"), name, size, 5, null, "fp", "0".repeat(64), savedAt)

    private fun build(
        connected: Boolean = true,
        viewed: PenProfile? = pen,
        backups: List<RemovalBackup> = emptyList(),
        demo: Boolean = false,
        busy: Boolean = false,
        canQueue: Boolean = true,
        usage: AudioUsage = AudioUsage(10 * mb, 20 * mb, 0),
    ) = buildMoreScreenModel(
        viewed, connected, if (connected) viewed?.files.orEmpty() else emptyList(), setOf(CatalogLanguage.DE), "de-DE",
        ThemePreference.DARK, AudioRetention.KEEP, usage, backups, { it.filename.removeSuffix(".gme") },
        demo, busy, canQueue, "0.3.0",
    )

    @Test fun appLanguageTagsParseToTheFiveChoices() {
        assertEquals(AppLanguage.SYSTEM, AppLanguage.fromTag(""))
        assertEquals(AppLanguage.SYSTEM, AppLanguage.fromTag(null))
        assertEquals(AppLanguage.SYSTEM, AppLanguage.fromTag("es"))
        assertEquals(AppLanguage.ITALIAN, AppLanguage.fromTag("it"))
        assertEquals(AppLanguage.ITALIAN, AppLanguage.fromTag("it-IT"))
        assertEquals(AppLanguage.ITALIAN, AppLanguage.fromTag("it_CH,de"))
        assertEquals(AppLanguage.GERMAN, AppLanguage.fromTag("de-DE"))
        assertEquals(AppLanguage.FRENCH, AppLanguage.fromTag("fr,en"))
        assertEquals(AppLanguage.DUTCH, AppLanguage.fromTag("nl-NL"))
        assertEquals(AppLanguage.RUSSIAN, AppLanguage.fromTag("ru-RU"))
        assertEquals(AppLanguage.ENGLISH, AppLanguage.fromTag("EN"))
        AppLanguage.entries.forEach { assertEquals(it, AppLanguage.fromTag(it.tag)) }
        assertEquals(listOf("", "en", "de", "fr", "it", "nl", "ru"), AppLanguage.entries.map { it.tag })
    }

    @Test fun settingsReflectThePenAndPreferences() {
        val model = build()
        assertTrue(model.autoLoadingAvailable)
        assertTrue(model.autoInstallQueued)
        assertTrue(model.autoInstallTapped)
        assertEquals(AppLanguage.GERMAN, model.appLanguage)
        assertEquals(ThemePreference.DARK, model.theme)
        assertTrue(model.canInstallCustom)
        assertFalse(model.canForget) // Connected pens are never forgotten.
        assertTrue(model.canClearDownloads)
        assertTrue(model.canClearAll)
        assertEquals("0.3.0", model.versionName)
    }

    @Test fun forgetNeedsAKnownDisconnectedPenAndCustomInstallNeedsAConnectedOne() {
        val offline = build(connected = false)
        assertTrue(offline.canForget)
        assertFalse(offline.canInstallCustom)
        assertFalse(build(viewed = null, connected = false).canForget)
        assertFalse(build(viewed = null, connected = false).autoLoadingAvailable)
        assertFalse(build(connected = false, busy = true).canForget)
        assertFalse(build(canQueue = false).canInstallCustom)
    }

    @Test fun demoModeHidesBackupsAndBlocksEveryWrite() {
        val demo = build(demo = true, backups = listOf(backup("Witch.gme", 1)))
        assertTrue(demo.backups.isEmpty())
        assertFalse(demo.autoLoadingAvailable)
        assertFalse(demo.canEditSettings)
        assertFalse(demo.canInstallCustom)
        assertFalse(demo.canForget)
        assertFalse(demo.canClearAll)
    }

    @Test fun backupsGroupRevisionsAndRestoreNeverTargetsAnExistingFilename() {
        val model = build(backups = listOf(backup("Witch.gme", 3), backup("farm.GME", 2), backup("Witch.gme", 1)))
        assertEquals(listOf("farm.GME", "Witch.gme"), model.backups.map { it.backup.filename })
        val witch = model.backups.single { it.key == "witch.gme#5" }
        assertEquals(2, witch.revisions)
        assertEquals(3L, witch.backup.savedAt) // The newest revision is restored.
        assertEquals(60 * mb, witch.totalBytes)
        assertTrue(witch.canRestore)
        val farm = model.backups.single { it.key == "farm.gme#5" }
        assertTrue(farm.onPen)
        assertFalse(farm.canRestore)
        assertFalse(build(connected = false, backups = listOf(backup("Witch.gme", 3))).backups.single().canRestore)
    }

    @Test fun sameFilenameWithDifferentAudioIdsKeepsSeparateBackupRows() {
        val newer = backup("Book.gme", 2).copy(audioId = 7)
        val older = backup("book.gme", 1)
        val rows = build(backups = listOf(newer, older)).backups
        assertEquals(setOf("book.gme#5", "book.gme#7"), rows.map { it.key }.toSet())
        assertTrue(rows.all { it.revisions == 1 })
    }

    @Test fun clearButtonsFollowUsageAndBusyState() {
        val empty = build(usage = AudioUsage(0, 0, 0))
        assertFalse(empty.canClearDownloads)
        assertFalse(empty.canClearAll)
        val backupsOnly = build(usage = AudioUsage(0, 5 * mb, 0))
        assertFalse(backupsOnly.canClearDownloads)
        assertTrue(backupsOnly.canClearAll)
        assertFalse(build(busy = true).canClearAll)
    }

    @Test fun localGmeReviewChecksNameDestinationAndSpace() {
        val files = listOf(SavedPenFile("Farm.gme", 40 * mb, 1, null, null))
        val ok = reviewLocalGme("Moon_Base.gme", 905, 3 * mb, null, files, 100 * mb, penConnected = true)
        assertTrue(ok.canInstall)
        assertFalse(ok.existsOnPen)
        assertEquals("Moon_Base.gme", ok.destinationFilename)
        assertEquals(true, ok.fits)
        assertFalse(reviewLocalGme("farm.GME", 905, 3 * mb, null, files, 100 * mb, true).canInstall)
        assertTrue(reviewLocalGme("farm.GME", 905, 3 * mb, null, files, 100 * mb, true).existsOnPen)
        listOf("Moon?.gme", "Moon.mp3", ".hidden.gme", "dir/Moon.gme", null).forEach { name ->
            assertFalse(name.toString(), reviewLocalGme(name, 905, 3 * mb, null, files, 100 * mb, true).canInstall)
        }
        assertEquals(false, reviewLocalGme("Moon.gme", 905, 100 * mb, null, files, 100 * mb, true).fits)
        assertFalse(reviewLocalGme("Moon.gme", 905, 100 * mb, null, files, 100 * mb, true).canInstall)
        assertNull(reviewLocalGme("Moon.gme", 905, 3 * mb, null, files, null, true).fits)
        assertTrue(reviewLocalGme("Moon.gme", 905, 3 * mb, null, files, null, true).canInstall)
        assertFalse(reviewLocalGme("Moon.gme", null, null, "Not a GME", files, 100 * mb, true).canInstall)
        assertFalse(reviewLocalGme("Moon.gme", 905, 3 * mb, null, files, 100 * mb, penConnected = false).canInstall)
        assertEquals(listOf("Farm.gme"), reviewLocalGme("Moon.gme", 1, 3 * mb, null, files, 100 * mb, true).sameIdOnPen)
        assertFalse(reviewLocalGme("Moon.gme", 1, 3 * mb, null, files, 100 * mb, true).canInstall)
        assertFalse(reviewLocalGme("Moon.gme", 1000, 3 * mb, null, files, 100 * mb, true).canInstall)
    }

    @Test fun languageAdaptationToggleDefaultsOnAndFollowsThePreference() {
        val model = build()
        assertTrue(model.adaptForeignLanguageAudio)
        assertTrue(model.canChangeLanguageAdaptation)
        assertTrue(MoreScreenModel().adaptForeignLanguageAudio)
        val off = buildMoreScreenModel(
            pen, true, pen.files, setOf(CatalogLanguage.DE), "", ThemePreference.SYSTEM, AudioRetention.KEEP,
            AudioUsage(0, 0, 0), emptyList(), { it.filename }, false, false, true, "0.3.0", adaptForeignLanguageAudio = false,
        )
        assertFalse(off.adaptForeignLanguageAudio)
        // A phone-wide preference: available without a pen, and while work runs; never in the read-only demo.
        assertTrue(build(connected = false, viewed = null).canChangeLanguageAdaptation)
        assertTrue(build(busy = true).canChangeLanguageAdaptation)
        assertFalse(build(demo = true).canChangeLanguageAdaptation)
    }
}
