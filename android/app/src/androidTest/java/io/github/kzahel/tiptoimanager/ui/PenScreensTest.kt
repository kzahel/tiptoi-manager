package io.github.kzahel.tiptoimanager.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.ConnectStep
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.ResolvedTapRequest
import io.github.kzahel.tiptoimanager.ThemePreference
import io.github.kzahel.tiptoimanager.summarizePenStorage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Pen screens with synthetic models (no storage access), in both Light and Dark themes.
 * Runs under `androidx.test.runner.AndroidJUnitRunner` (see the androidTest manifest).
 */
@RunWith(Parameterized::class)
class PenScreensTest(private val theme: ThemePreference) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun themes() = listOf(ThemePreference.LIGHT, ThemePreference.DARK)
    }

    /** Assertions use English copy; pin it so a leftover per-app locale cannot change the text. */
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createComposeRule()

    private val mb = 1_000_000L
    private val seen = 1_700_000_000_000L
    private fun title(name: String, id: Int?, title: String, size: Long, kind: ProductKind = ProductKind.BOOK, removable: Boolean = true) =
        PenTitle(name, id, title, kind, size, seen, cover = null, removable = removable, sharesAudioId = false)

    private val titles = listOf(
        title("Bauernhof.gme", 101, "Farm life", 120 * mb),
        title("Hexenwald.gme", 202, "Witch forest", 300 * mb, ProductKind.GAME),
        title("WissenManage.gme", 14999, "WissenManage", 2 * mb, ProductKind.TITLE, removable = false),
    )
    private fun pen(id: String, name: String, connected: Boolean) =
        PenSummary(id, name, connected, seen, freeBytes = 2_000 * mb, percentFree = 50)
    private val blue = pen("a", "Blue pen", connected = true)
    private val green = pen("b", "Green pen", connected = false)
    private val storage = summarizePenStorage(2_000 * mb, 422 * mb, 4_000 * mb)
    private val onePen = PenScreenModel(pens = listOf(blue), viewed = blue, storage = storage, titles = titles)
    private val advent = CatalogEntry(209, "1", "https://cdn.ravensburger.de/db/applications/Advent.gme", "Advent.gme", 62 * mb)

    private fun home(
        model: () -> PenScreenModel,
        onConnect: () -> Unit = {},
        onSelectPen: (String) -> Unit = {},
        onRename: (String, String) -> Unit = { _, _ -> },
        onOpenStorage: () -> Unit = {},
        onOpenTitle: (AppRoute.TitleDetail) -> Unit = {},
        onInstallTapped: (ResolvedTapRequest.Ready) -> Unit = {},
        onDismissTap: (Int) -> Unit = {},
        onAutoInstallTappedChange: (Boolean) -> Unit = {},
        onInstallWaiting: () -> Unit = {},
        onReviewWaiting: () -> Unit = {},
    ) = compose.setContent {
        PenLibraryTheme(theme) {
            PenHomeScreen(
                model(), onConnect, onSelectPen, onRename, onOpenStorage, onOpenTitle, onInstallTapped, onDismissTap,
                onAutoInstallTappedChange, onInstallWaiting, onReviewWaiting, onOpenLibrary = {},
            )
        }
    }

    /** Matches text on the node itself or, for non-merging cards, on any descendant. */
    private fun containsText(text: String, substring: Boolean = false): SemanticsMatcher =
        hasText(text, substring) or hasAnyDescendant(hasText(text, substring))

    private fun scrollTo(tag: String) = compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasTestTag(tag))

    // -------------------------------------------------------------------------------------------
    // Connect wizard
    // -------------------------------------------------------------------------------------------

    @Test fun connectWizardWalksPlugInAllowAndReady() {
        var step by mutableStateOf(ConnectStep.PLUG_IN)
        var problem by mutableStateOf<ConnectProblem?>(null)
        var pickerOpened = 0
        var finished = false
        compose.setContent {
            PenLibraryTheme(theme) {
                ConnectWizardScreen(
                    step = step,
                    onContinue = { step = ConnectStep.ALLOW_ACCESS },
                    onOpenPicker = { pickerOpened++; step = ConnectStep.READY },
                    onChooseManually = {},
                    onFinish = { finished = true },
                    problem = problem,
                    penName = "Blue pen",
                    readySummary = PenCopy.readySummary(3, "2.00 GB"),
                )
            }
        }
        // Step 1: plug in, with the expandable power-vs-data cable note.
        compose.onNodeWithTag(PenScreenTags.wizardStep(1)).assertIsSelected()
        compose.onNodeWithTag(PenScreenTags.CABLE_HELP_BODY, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.CABLE_HELP).performScrollTo().performClick()
        compose.onNodeWithTag(PenScreenTags.CABLE_HELP).performScrollTo()
        compose.onNodeWithTag(PenScreenTags.CABLE_HELP_BODY, useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText(PenCopy.CABLE_POWER_NOTE).assertExists()
        compose.onNodeWithTag(PenScreenTags.WIZARD_CONTINUE).performScrollTo().performClick()

        // Step 2: one sentence plus the annotated picker pointing at Allow.
        compose.onNodeWithTag(PenScreenTags.wizardStep(2)).assertIsSelected()
        compose.onNodeWithText("just tap", substring = true).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.SAF_DIAGRAM).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.SAF_CALLOUT, useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.SAF_ALLOW, useUnmergedTree = true)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.SAF_ALLOW))
        compose.onNodeWithTag(PenScreenTags.WIZARD_ERROR).assertDoesNotExist()
        problem = ConnectProblem.NOT_A_PEN
        compose.onNodeWithTag(PenScreenTags.WIZARD_ERROR).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(PenCopy.NOT_A_PEN).assertIsDisplayed()
        problem = null
        compose.onNodeWithTag(PenScreenTags.WIZARD_OPEN_PICKER).performScrollTo().performClick()
        assertEquals(1, pickerOpened)

        // Step 3: ready, then land on the pen.
        compose.onNodeWithTag(PenScreenTags.wizardStep(3)).assertIsSelected()
        compose.onNodeWithText("Blue pen", substring = true).assertIsDisplayed()
        compose.onNodeWithText(PenCopy.readySummary(3, "2.00 GB")).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.WIZARD_FINISH).performScrollTo().performClick()
        compose.runOnIdle { assertTrue(finished) }
    }

    @Test fun connectWizardShowsCanceledBannerOnRetry() {
        compose.setContent {
            PenLibraryTheme(theme) {
                ConnectWizardScreen(ConnectStep.ALLOW_ACCESS, {}, {}, {}, {}, problem = ConnectProblem.CANCELED)
            }
        }
        compose.onNodeWithTag(PenScreenTags.WIZARD_ERROR).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.SAF_DIAGRAM).performScrollTo().assertIsDisplayed()
    }

    // -------------------------------------------------------------------------------------------
    // Pen home
    // -------------------------------------------------------------------------------------------

    @Test fun firstRunShowsConnectHero() {
        var connects = 0
        home({ PenScreenModel() }, onConnect = { connects++ })
        compose.onNodeWithTag(PenScreenTags.FIRST_RUN).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_PILL).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.CONNECT_CTA).performClick()
        compose.runOnIdle { assertEquals(1, connects) }
    }

    @Test fun onePenHomeHasNoSwitcherAndShowsStorageAtAGlance() {
        var storageOpened = false
        val opened = mutableListOf<AppRoute.TitleDetail>()
        home({ onePen }, onOpenStorage = { storageOpened = true }, onOpenTitle = { opened += it })
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_PILL).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.PEN_TITLE).assert(containsText(PenCopy.MY_PEN))
        compose.onNodeWithTag(PenScreenTags.PEN_HERO).assert(containsText("Blue pen", substring = true))
        compose.onNodeWithTag(PenScreenTags.STORAGE_BAR)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.percentFree(50), substring = true))
            .assert(containsText(PenCopy.moreTitlesFit(42)))
            .assert(containsText(PenCopy.installedCount(3)))
            .performClick()
        compose.runOnIdle { assertTrue(storageOpened) }

        // Every installed title is listed, searchable, and opens by filename + audio ID.
        scrollTo(PenScreenTags.titleRow("Hexenwald.gme"))
        compose.onNodeWithText(PenCopy.KIND_GAME, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag(PenScreenTags.INSTALLED_SEARCH).performTextInput("Witch")
        compose.onNodeWithTag(PenScreenTags.titleRow("Bauernhof.gme")).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.titleRow("Hexenwald.gme")).performClick()
        compose.runOnIdle { assertEquals(listOf(AppRoute.TitleDetail("Hexenwald.gme", 202)), opened) }
    }

    @Test fun twoPenHomeShowsSwitcherPillAndSheet() {
        val selected = mutableListOf<String>()
        home({ PenScreenModel(pens = listOf(blue, green), viewed = blue, storage = storage, titles = titles) }, onSelectPen = { selected += it })
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_PILL)
            .assertIsDisplayed()
            .assert(containsText("Blue pen", substring = true))
            .assert(containsText(PenCopy.CONNECTED, substring = true))
            .performClick()
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_SHEET).assertExists()
        compose.onNodeWithTag(PenScreenTags.penOption("a")).assertIsSelected()
        compose.onNodeWithTag(PenScreenTags.penOption("b"))
            .assert(containsText(PenCopy.percentFree(50), substring = true))
            .performClick()
        compose.runOnIdle { assertEquals(listOf("b"), selected) }
        compose.onNodeWithTag(PenScreenTags.PEN_SWITCHER_SHEET).assertDoesNotExist()
    }

    @Test fun renameOpensBottomSheetAndSavesTrimmedName() {
        val renamed = mutableListOf<Pair<String, String>>()
        home({ onePen }, onRename = { id, name -> renamed += id to name })
        compose.onNodeWithTag(PenScreenTags.RENAME_BUTTON).assert(containsText(PenCopy.RENAME)).performClick()
        compose.onNodeWithTag(PenTags.TEXT_INPUT).performTextReplacement("Kitchen pen ")
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitForIdle()
        assertEquals(listOf("a" to "Kitchen pen"), renamed)
        compose.onNodeWithTag(PenTags.TEXT_INPUT).assertDoesNotExist()
    }

    @Test fun waitingTitlesHeroInstallsWithOneTapAndExplainsWhenOffline() {
        val waiting = WaitingTitles(listOf("Farm life", "Witch forest"), 420 * mb, conflicts = 0, canInstallNow = true)
        var model by mutableStateOf(onePen.copy(waiting = waiting))
        var installs = 0
        home({ model }, onInstallWaiting = { installs++ })
        compose.onNodeWithTag(PenScreenTags.WAITING_CARD)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.waitingHeadline(2, "Blue pen")))
            .assert(containsText("No conflicts", substring = true))
        compose.onNodeWithTag(PenScreenTags.WAITING_REVIEW).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.WAITING_INSTALL).assert(containsText(PenCopy.installWaiting(2))).performClick()
        compose.runOnIdle { assertEquals(1, installs) }

        // Conflicts need review and never install in one tap.
        model = onePen.copy(waiting = waiting.copy(conflicts = 1, canInstallNow = false))
        compose.onNodeWithTag(PenScreenTags.WAITING_REVIEW).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.WAITING_INSTALL).assertIsNotEnabled()

        val offline = blue.copy(connected = false)
        model = onePen.copy(pens = listOf(offline), viewed = offline, waiting = waiting.copy(canInstallNow = false))
        compose.onNodeWithTag(PenScreenTags.WAITING_CARD).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.WAITING_OFFLINE)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.waitingOffline(2)))
        compose.onNodeWithTag(PenScreenTags.WAITING_INSTALL).assertDoesNotExist()
    }

    @Test fun tappedMissingTitleCardInstallsTogglesAutoAndCancels() {
        val ready = ResolvedTapRequest.Ready(209, advent)
        var auto by mutableStateOf(false)
        var dismissed by mutableStateOf(emptySet<Int>())
        val installed = mutableListOf<ResolvedTapRequest.Ready>()
        val prompts = listOf(
            TapPrompt(ready, "Advent calendar", advent.size, ProductKind.BOOK, cover = null),
            TapPrompt(ResolvedTapRequest.Unknown(77), null, null, ProductKind.TITLE, cover = null),
        )
        home(
            { onePen.copy(tapPrompts = prompts.filter { it.request.audioId !in dismissed }, autoInstallTapped = auto) },
            onInstallTapped = { installed += it },
            onDismissTap = { dismissed = dismissed + it },
            onAutoInstallTappedChange = { auto = it },
        )
        compose.onNodeWithTag(PenScreenTags.TAP_CARD)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.TAP_HEADLINE))
            .assert(containsText("Advent calendar"))
        compose.onNodeWithTag(PenScreenTags.TAP_REVIEW_CARD).assert(containsText(PenCopy.tapUnknown(77)))

        compose.onNodeWithTag(PenScreenTags.TAP_AUTO_INSTALL).assertIsOff().performClick()
        compose.onNodeWithTag(PenScreenTags.TAP_AUTO_INSTALL).assertIsOn()
        compose.runOnIdle { assertTrue(auto) }

        compose.onNodeWithTag(PenScreenTags.TAP_INSTALL).assert(containsText(PenCopy.PUT_ON_PEN)).performClick()
        compose.runOnIdle { assertEquals(listOf(ready), installed) }

        // Cancel hides the card for this session only (the caller never writes download.log).
        compose.onNodeWithTag(PenScreenTags.TAP_CANCEL).performClick()
        compose.runOnIdle { assertEquals(setOf(209), dismissed) }
        compose.onNodeWithTag(PenScreenTags.TAP_CARD).assertDoesNotExist()
        compose.onNodeWithTag(PenScreenTags.TAP_REVIEW_CARD).assertExists()
    }

    // -------------------------------------------------------------------------------------------
    // Pen storage
    // -------------------------------------------------------------------------------------------

    @Test fun storageProtectsSupportFileAndConfirmsVerifiedBackupRemoval() {
        var model by mutableStateOf(onePen)
        var connectionId by mutableStateOf("before-replug")
        val removed = mutableListOf<PenTitle>()
        compose.setContent {
            PenLibraryTheme(theme) {
                PenStorageScreen(model, onBack = {}, onOpenTitle = {}, onRemove = { removed += it }, onConnect = {},
                    connectionId = connectionId)
            }
        }
        compose.onNodeWithTag(PenScreenTags.STORAGE_SUMMARY)
            .assertIsDisplayed()
            .assert(containsText(PenCopy.percentAvailable(50)))
            .assert(containsText(PenCopy.moreTitlesFit(42)))
        compose.onNodeWithTag(PenScreenTags.HONEST_DATES).assertIsDisplayed().assert(containsText(PenCopy.HONEST_DATES))
        compose.onNodeWithTag(PenScreenTags.REMOVE_DISABLED).assertDoesNotExist()

        // WissenManage.gme (ID 14999) never offers removal.
        scrollTo(PenScreenTags.protectedLabel("WissenManage.gme"))
        compose.onNodeWithTag(PenScreenTags.protectedLabel("WissenManage.gme")).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.removeButton("WissenManage.gme")).assertDoesNotExist()

        // A model that wrongly flags the support file as removable still gets no Remove button.
        model = onePen.copy(titles = titles.map { it.copy(removable = true) })
        compose.onNodeWithTag(PenScreenTags.removeButton("WissenManage.gme")).assertDoesNotExist()
        model = onePen

        // Cancel keeps the file; confirm removes it after stating the verified backup.
        scrollTo(PenScreenTags.removeButton("Hexenwald.gme"))
        compose.onNodeWithTag(PenScreenTags.removeButton("Hexenwald.gme")).performClick()
        compose.onNodeWithText("SHA-256", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Frees", substring = true).assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CANCEL_BUTTON).performClick()
        compose.waitForIdle()
        assertTrue(removed.isEmpty())

        // A reconnect of the same pen leaves the same file visible but invalidates its confirmation.
        compose.onNodeWithTag(PenScreenTags.removeButton("Hexenwald.gme")).performClick()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertIsDisplayed()
        connectionId = "after-replug"
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertDoesNotExist()
        assertTrue(removed.isEmpty())

        compose.onNodeWithTag(PenScreenTags.removeButton("Hexenwald.gme")).performClick()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitForIdle()
        assertEquals(listOf("Hexenwald.gme"), removed.map { it.filename })
    }

    @Test fun storageDisablesRemovalWhileDisconnected() {
        val offline = blue.copy(connected = false)
        compose.setContent {
            PenLibraryTheme(theme) {
                PenStorageScreen(onePen.copy(pens = listOf(offline), viewed = offline), {}, {}, onRemove = {}, onConnect = {})
            }
        }
        compose.onNodeWithTag(PenScreenTags.REMOVE_DISABLED).assertIsDisplayed()
        scrollTo(PenScreenTags.removeButton("Bauernhof.gme"))
        compose.onAllNodesWithTag(PenScreenTags.removeButton("Bauernhof.gme")).assertCountEquals(1)
        compose.onNodeWithTag(PenScreenTags.removeButton("Bauernhof.gme")).assertIsNotEnabled()
    }
}
