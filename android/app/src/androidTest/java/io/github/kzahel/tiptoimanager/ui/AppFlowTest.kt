package io.github.kzahel.tiptoimanager.ui

import android.os.ParcelFileDescriptor
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.test.platform.app.InstrumentationRegistry
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.AudioUsage
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.DemoLibrary
import io.github.kzahel.tiptoimanager.MainActivity
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.ThemePreference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.JUnit4
import org.junit.runners.Parameterized
import java.io.File

/**
 * Sync Review, More and Help & about with synthetic models (no storage or network), in Light and
 * Dark. Runs under `androidx.test.runner.AndroidJUnitRunner` (see the androidTest manifest).
 * [MainActivityDemoFlowTest] (below) launches the real activity in demo mode.
 */
@RunWith(Parameterized::class)
class AppFlowTest(private val theme: ThemePreference) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun themes() = listOf(ThemePreference.LIGHT, ThemePreference.DARK)
    }

    /** Assertions use English copy; pin it so a leftover per-app locale cannot change the text. */
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createComposeRule()

    private val mb = 1_000_000L
    private fun entry(name: String, id: Int, size: Long = 40 * mb, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int?, size: Long = 40 * mb) = SavedPenFile(name, size, id, null, 1_700_000_000_000)
    private val blue = PenProfile("blue", PenIdentity("serial:blue", null, null, null, null), "Blue pen", 1_700_000_000_000,
        "fp-blue", "tree", listOf(file("Farm.gme", 1), file("Witch.gme", 2, size = 12 * mb), file("Custom.gme", 900)), 2_000 * mb,
        autoInstallQueued = false, autoInstallTapped = true)
    private val farm = entry("Farm.gme", 1)
    private val witch = entry("Witch.gme", 2)
    private val logic = entry("Logic.gme", 3)
    private val music = entry("Music.gme", 4)
    private val live = LivePen("serial:blue", "fp-blue", 2_000 * mb)

    private fun containsText(text: String, substring: Boolean = false): SemanticsMatcher =
        hasText(text, substring) or hasAnyDescendant(hasText(text, substring))

    private fun syncModel(pen: LivePen? = live, targets: List<CatalogEntry> = listOf(farm, witch, logic, music)) =
        buildSyncReviewModel(blue, targets, "blue", pen, targets, cached = { it == logic }, title = { it.title },
            canQueueTransfer = true, demoMode = false)

    private fun sync(model: () -> SyncReviewModel, onSync: (SyncReviewModel) -> Unit = {}, onConnect: () -> Unit = {}) =
        compose.setContent {
            PenLibraryTheme(theme) {
                SyncReviewScreen(model(), onBack = {}, onSync = onSync, onOpenTitle = {}, onConnect = onConnect)
            }
        }

    private fun scrollTo(tag: String) = compose.onNode(hasScrollAction()).performScrollToNode(hasTestTag(tag))

    // -------------------------------------------------------------------------------------------
    // Sync Review
    // -------------------------------------------------------------------------------------------

    @Test fun syncReviewShowsAdditionsConflictsAndTheExtraFilesNote() {
        var synced: SyncReviewModel? = null
        sync({ syncModel() }, onSync = { synced = it })
        compose.onNodeWithTag(AppTags.SYNC_REVIEW).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.syncAddition("Logic.gme")).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.syncAddition("Music.gme")).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.SYNC_ADDITIONS).assert(containsText(SyncCopy.additionsSummary(2, "80.0 MB"), substring = true))
        compose.onNodeWithText(SyncCopy.alreadyInstalled(1)).assertExists()
        // Witch.gme on the pen has another size: refused, never overwritten.
        scrollTo(AppTags.syncConflict("Witch.gme"))
        compose.onNodeWithTag(AppTags.syncConflict("Witch.gme")).assert(containsText(SyncCopy.CONFLICT_FILENAME))
        scrollTo(AppTags.SYNC_EXTRA_SAFE)
        compose.onNodeWithTag(AppTags.SYNC_EXTRA_SAFE).assert(containsText(SyncCopy.extraSafe(1)))
        scrollTo(AppTags.SYNC_BLOCKED)
        compose.onNodeWithTag(AppTags.SYNC_BLOCKED).assert(containsText(SyncCopy.blocked(SyncBlock.CONFLICTS, "Blue pen")!!))
        scrollTo(AppTags.SYNC_BUTTON)
        compose.onNodeWithTag(AppTags.SYNC_BUTTON).assertIsNotEnabled().performClick()
        assertNull(synced)
    }

    @Test fun syncReviewEnablesTheFilledButtonOnlyForTheVerifiedLivePen() {
        var pen by mutableStateOf<LivePen?>(live)
        var synced: SyncReviewModel? = null
        var connect = 0
        sync({ syncModel(pen, targets = listOf(farm, logic, music)) }, onSync = { synced = it }, onConnect = { connect++ })
        scrollTo(AppTags.SYNC_BUTTON)
        compose.onNodeWithTag(AppTags.SYNC_BUTTON).assertIsEnabled().assert(containsText(SyncCopy.syncButton(2))).performClick()
        assertEquals(listOf("Logic.gme", "Music.gme"), synced!!.plan.additions.map { it.filename })

        synced = null
        pen = null
        compose.waitForIdle()
        scrollTo(AppTags.SYNC_BLOCKED)
        compose.onNodeWithTag(AppTags.SYNC_BLOCKED).assert(containsText(SyncCopy.blocked(SyncBlock.OFFLINE, "Blue pen")!!))
        compose.onNodeWithTag(AppTags.SYNC_BUTTON).assertIsNotEnabled().performClick()
        assertNull(synced)
        compose.onNodeWithText("Connect Blue pen").performScrollTo().performClick()
        assertEquals(1, connect)

        pen = live.copy(fingerprint = "fp-changed")
        compose.waitForIdle()
        compose.onNodeWithTag(AppTags.SYNC_BLOCKED).assert(containsText(SyncCopy.blocked(SyncBlock.SESSION_CHANGED, "Blue pen")!!))
        compose.onNodeWithTag(AppTags.SYNC_BUTTON).assertIsNotEnabled()
    }

    @Test fun syncReviewWithEverythingInstalledSaysSoWithoutAButton() {
        sync({ syncModel(targets = listOf(farm)) })
        compose.onNodeWithTag(AppTags.SYNC_ALL_PRESENT).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.SYNC_BUTTON).assertDoesNotExist()
        compose.onNodeWithTag(AppTags.SYNC_EXTRA_SAFE).assertExists()
    }

    // -------------------------------------------------------------------------------------------
    // More
    // -------------------------------------------------------------------------------------------

    private fun backup(name: String, savedAt: Long) =
        RemovalBackup(File("/tmp/$name-$savedAt"), name, 30 * mb, 5, null, "fp-blue", "0".repeat(64), savedAt)

    private fun moreModel(
        connected: Boolean = true,
        languages: Set<CatalogLanguage> = setOf(CatalogLanguage.DE),
        themePreference: ThemePreference = ThemePreference.SYSTEM,
        retention: AudioRetention = AudioRetention.TRANSFER_ONLY,
        profile: PenProfile = blue,
    ) = buildMoreScreenModel(
        profile, connected, if (connected) profile.files else emptyList(), languages, "", themePreference, retention,
        AudioUsage(120 * mb, 60 * mb, 0), listOf(backup("Moon.gme", 2), backup("Farm.gme", 1)), { it.filename.removeSuffix(".gme") },
        demoMode = false, busy = false, canQueueTransfer = true, versionName = "0.3.0",
    )

    private fun more(model: () -> MoreScreenModel, actions: MoreActions) = compose.setContent {
        PenLibraryTheme(theme) { MoreScreen(model(), actions) }
    }

    @Test fun moreTogglesAutoLoadingThemeRetentionAndCatalogLanguages() {
        var profile by mutableStateOf(blue)
        var languages by mutableStateOf(setOf(CatalogLanguage.DE))
        var chosenTheme by mutableStateOf(ThemePreference.SYSTEM)
        var retention by mutableStateOf(AudioRetention.TRANSFER_ONLY)
        more({ moreModel(languages = languages, themePreference = chosenTheme, retention = retention, profile = profile) }, MoreActions(
            onAutoInstallQueued = { profile = profile.copy(autoInstallQueued = it) },
            onAutoInstallTapped = { profile = profile.copy(autoInstallTapped = it) },
            onCatalogLanguages = { languages = it },
            onTheme = { chosenTheme = it },
            onRetention = { retention = it },
        ))
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        compose.onNodeWithText(MoreCopy.AUTO_EXPLAINER).assertExists()
        compose.onNodeWithTag(AppTags.AUTO_QUEUED).assertIsOff().performClick()
        compose.onNodeWithTag(AppTags.AUTO_QUEUED).assertIsOn()
        assertTrue(profile.autoInstallQueued)
        compose.onNodeWithTag(AppTags.AUTO_TAPPED).assertIsOn().performClick()
        assertFalse(profile.autoInstallTapped)

        compose.onNodeWithTag(AppTags.theme(ThemePreference.DARK.name)).performScrollTo().performClick()
        assertEquals(ThemePreference.DARK, chosenTheme)
        compose.onNodeWithTag(AppTags.theme(ThemePreference.DARK.name)).assertIsSelected()

        compose.onNodeWithTag(AppTags.CATALOG_LANGUAGES).performScrollTo().performClick()
        compose.onNodeWithTag(LibraryTags.LANGUAGES_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.DE)).assertIsOn().assertIsNotEnabled()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.FR)).assertIsOff().assertIsNotEnabled()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.IT)).assertIsOff().assertIsNotEnabled()
        assertEquals(setOf(CatalogLanguage.DE), languages)
        compose.onNodeWithTag(LibraryTags.LANGUAGES_DONE).performScrollTo().performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag(LibraryTags.LANGUAGES_SHEET)).fetchSemanticsNodes().isEmpty() }

        compose.onNodeWithTag(AppTags.RETENTION).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.RETENTION_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.retention(AudioRetention.KEEP.name)).performClick()
        assertEquals(AudioRetention.KEEP, retention)
        compose.onNodeWithTag(AppTags.RETENTION).assert(containsText(MoreCopy.RETENTION_KEEP))
    }

    @Test fun moreOffersBackupRestoreAndConfirmsEveryDestructiveAction() {
        val restored = mutableListOf<String>()
        val deleted = mutableListOf<String>()
        var clearedDownloads = 0
        var clearedAll = 0
        more({ moreModel() }, MoreActions(
            onRestoreBackup = { restored += it.filename },
            onDeleteBackup = { deleted += it.filename },
            onClearDownloads = { clearedDownloads++ },
            onClearAll = { clearedAll++ },
        ))
        compose.onNodeWithTag(AppTags.USAGE).performScrollTo().assert(containsText(MoreCopy.usageLine("120.0 MB", "60.0 MB")))
        // Farm.gme is on the pen, so only Moon offers Restore (never an overwrite).
        compose.onNodeWithTag(AppTags.backupRestore("farm.gme#5")).assertDoesNotExist()
        compose.onNodeWithTag(AppTags.backupRestore("moon.gme#5")).performScrollTo().performClick()
        assertEquals(listOf("Moon.gme"), restored)

        compose.onNodeWithTag(AppTags.backupDelete("moon.gme#5")).performScrollTo().performClick()
        compose.onNodeWithTag(PenTags.CANCEL_BUTTON).performClick()
        compose.waitForIdle()
        assertTrue(deleted.isEmpty())
        compose.onNodeWithTag(AppTags.backupDelete("moon.gme#5")).performScrollTo().performClick()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitUntil(5_000) { deleted.isNotEmpty() }
        assertEquals(listOf("Moon.gme"), deleted)

        compose.onNodeWithTag(AppTags.CLEAR_DOWNLOADS).performScrollTo().performClick()
        compose.onNodeWithText("Clear downloads?").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitUntil(5_000) { clearedDownloads == 1 }

        compose.onNodeWithTag(AppTags.CLEAR_ALL).performScrollTo().performClick()
        compose.onNodeWithText("ALL pen backups", substring = true).assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitUntil(5_000) { clearedAll == 1 }
        assertEquals(1, clearedDownloads)
    }

    @Test fun moreForgetPenNeedsAnUnpluggedPenAndADestructiveConfirm() {
        var connected by mutableStateOf(true)
        val forgotten = mutableListOf<String>()
        var customInstalls = 0
        more({ moreModel(connected = connected) }, MoreActions(onForgetPen = { forgotten += it }, onInstallCustomGme = { customInstalls++ }))
        compose.onNodeWithTag(AppTags.CUSTOM_GME).performScrollTo().assertIsEnabled().performClick()
        assertEquals(1, customInstalls)
        compose.onNodeWithTag(AppTags.FORGET).performScrollTo().assertIsNotEnabled()

        connected = false
        compose.waitForIdle()
        compose.onNodeWithTag(AppTags.CUSTOM_GME).performScrollTo().assertIsNotEnabled()
        compose.onNodeWithTag(AppTags.FORGET).performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithText("Forget Blue pen?").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitUntil(5_000) { forgotten.isNotEmpty() }
        assertEquals(listOf("blue"), forgotten)
    }

    @Test fun moreAppLanguageSheetOffersTheFourChoices() {
        var chosen: AppLanguage? = null
        more({ moreModel() }, MoreActions(onAppLanguage = { chosen = it }))
        compose.onNodeWithTag(AppTags.APP_LANGUAGE).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.APP_LANGUAGE_SHEET).assertIsDisplayed()
        AppLanguage.entries.forEach { compose.onNodeWithTag(AppTags.appLanguage(it)).assertExists() }
        compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.SYSTEM)).assertIsSelected()
        compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.GERMAN)).performClick()
        assertEquals(AppLanguage.GERMAN, chosen)
    }

    @Test fun localGmeSheetShowsTheDetectedFileAndRefusesAnExistingName() {
        var review by mutableStateOf(reviewLocalGme("Moon_Base.gme", 905, 3 * mb, null, blue.files, 2_000 * mb, true))
        var confirmed = 0
        compose.setContent {
            PenLibraryTheme(theme) { LocalGmeSheet(review, "Blue pen", onConfirm = { confirmed++ }, onDismiss = {}) }
        }
        compose.onNodeWithTag(AppTags.LOCAL_GME_SHEET).assertIsDisplayed()
        compose.onNodeWithText("905").assertExists()
        compose.onNodeWithText("Moon_Base.gme").assertExists()
        compose.onNodeWithText(MoreCopy.LOCAL_NOT_OVERWRITE_OK).assertExists()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performScrollTo().assertIsEnabled().performClick()
        assertEquals(1, confirmed)

        review = reviewLocalGme("farm.GME", 905, 3 * mb, null, blue.files, 2_000 * mb, true)
        compose.waitForIdle()
        compose.onNodeWithText(MoreCopy.LOCAL_EXISTS).assertExists()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performScrollTo().assertIsNotEnabled().performClick()
        assertEquals(1, confirmed)
    }

    // -------------------------------------------------------------------------------------------
    // Help & about
    // -------------------------------------------------------------------------------------------

    @Test fun helpAboutShowsSetupPrivacyVersionAndLicenses() {
        compose.setContent {
            PenLibraryTheme(theme) {
                HelpAboutScreen("0.3.0", onBack = {}, onConnect = {}, onOpenLibrary = {}, onOpenUrl = {}, loadLicenses = { "NOTICE fixture\nMIT License" })
            }
        }
        compose.onNodeWithText(HelpCopy.PRIVACY_TITLE).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag(AppTags.VERSION).performScrollTo().assert(containsText("0.3.0", substring = true))
        compose.onNodeWithTag(AppTags.LICENSES).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.LICENSES_SHEET).assertIsDisplayed()
        compose.onNodeWithText("NOTICE fixture\nMIT License").assertExists()
    }
}

/**
 * Launches the real [MainActivity] in the read-only demo (no storage, pen or network writes) and
 * walks Pen → Library → Title Details → More → Help & about with system Back in between.
 */
@RunWith(JUnit4::class)
class MainActivityDemoFlowTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val app get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as ManagerApp

    /** A real system Back key, routed to the focused window (an open sheet before the activity). */
    private fun back(sheetOpen: Boolean = false) {
        // Compose semantics can see the sheet before Android has moved input focus to its window.
        compose.waitUntil(5_000) {
            compose.runOnIdle { compose.activity.window.decorView.hasWindowFocus() != sheetOpen }
        }
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand("input keyevent KEYCODE_BACK")).use {
            it.readBytes()
        }
        compose.waitForIdle()
    }

    private fun gone(tag: String) = compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isEmpty()

    @Before fun enterDemo() {
        // Startup loads the local library on the operation worker; demo mode waits for it.
        compose.waitUntil(20_000) { !app.busy }
        compose.runOnUiThread { app.setDemo(true) }
        compose.waitUntil(5_000) { app.demoMode }
    }

    @After fun exitDemo() {
        compose.runOnUiThread { app.setDemo(false) }
    }

    @Test fun demoWalkthroughAcrossEveryTabHasNoCrashes() {
        compose.onNodeWithTag(AppTags.DEMO_BANNER).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.PEN_HOME).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.PEN_HERO).assertIsDisplayed()
        // Two demo pens: progressive multi-pen disclosure shows the switcher pill.
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_PILL).assertIsDisplayed()

        compose.onNodeWithTag(PenTags.tab(TopTab.LIBRARY)).performClick()
        compose.onNodeWithTag(LibraryTags.LIBRARY).assertIsDisplayed()
        val forest = DemoLibrary.entries.first()
        val card = LibraryTags.card("catalog:${forest.cacheKey}")
        compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasTestTag(card))
        compose.onNodeWithTag(card).performClick()
        compose.onNodeWithTag(LibraryTags.TITLE_DETAIL).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.DETAIL_INFO).performClick()
        compose.onNodeWithTag(LibraryTags.FILE_DETAILS_SHEET).assertIsDisplayed()
        compose.onNodeWithText(app.getString(R.string.ui_done)).performScrollTo().performClick()
        compose.waitUntil(5_000) { gone(LibraryTags.FILE_DETAILS_SHEET) }
        compose.onNodeWithTag(LibraryTags.TITLE_DETAIL).assertIsDisplayed()
        back() // Pops Title Details.
        compose.onNodeWithTag(LibraryTags.LIBRARY).assertIsDisplayed()

        compose.onNodeWithTag(PenTags.tab(TopTab.MORE)).performClick()
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.DEMO).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag(AppTags.HELP).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.HELP_ABOUT).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.LICENSES).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.LICENSES_SHEET).assertIsDisplayed()
        back(sheetOpen = true)
        compose.waitUntil(5_000) { gone(AppTags.LICENSES_SHEET) }
        back() // Help & about → More.
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        back() // More → Pen Home.
        compose.onNodeWithTag(PenScreenTags.PEN_HOME).assertIsDisplayed()
        assertFalse(compose.activity.isFinishing)

        // Demo writes stay blocked through the real UI wiring.
        assertTrue(app.demoMode)
        compose.onNodeWithTag(AppTags.EXIT_DEMO).performClick()
        compose.waitUntil(5_000) { !app.demoMode }
        assertEquals(false, app.penSession.state.value.demoMode)
    }
}
