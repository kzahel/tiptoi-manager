package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.ObservableState
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.ThemePreference
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.TransferState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.JUnit4

/** Runs under `androidx.test.runner.AndroidJUnitRunner` (see the androidTest manifest). */
@RunWith(JUnit4::class)
class ComposeShellTest {
    /** Assertions use English copy; pin it so a leftover per-app locale cannot change the text. */
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createComposeRule()

    private val labels = mapOf(TopTab.PEN to "Pen", TopTab.LIBRARY to "Library", TopTab.MORE to "More")
    private val running = TransferItem(
        id = 1, action = "Install", bookKey = null, filename = "Bauernhof.gme", title = "Farm adventure",
        target = "Blue pen", state = TransferState.RUNNING, stage = "Copying to pen", percent = 40,
    )
    private val waiting = running.copy(id = 2, filename = "Musik.gme", title = "Music box", state = TransferState.QUEUED, percent = null, stage = "")

    @Test fun lightAndDarkThemesRender() {
        var preference by mutableStateOf(ThemePreference.LIGHT)
        var scheme: ColorScheme? = null
        compose.setContent {
            PenLibraryTheme(preference) {
                scheme = MaterialTheme.colorScheme
                PenScaffold(TopTab.PEN, 2, TransferQueueSnapshot(active = running), {}, {}, labels::getValue) { padding ->
                    Column(Modifier.padding(padding)) {
                        PenAvatar(connected = true, contentDescription = "Pen avatar")
                        FallbackCoverArt("Custom book", ProductKind.CUSTOM, seed = 7, modifier = Modifier.width(120.dp))
                    }
                }
            }
        }
        compose.onNodeWithContentDescription("Pen avatar").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.NAV_BAR).assertIsDisplayed()
        assertEquals(Color(0xFFF6F8F5), scheme!!.surface)
        assertEquals(Color(0xFF006B5E), scheme!!.primary)

        preference = ThemePreference.DARK
        compose.waitForIdle()
        assertEquals(Color(0xFF0E1513), scheme!!.surface)
        assertEquals(Color(0xFF5CDAC7), scheme!!.primary)
        assertEquals(Color(0xFF690005), scheme!!.errorContainer)
        compose.onNodeWithTag(PenTags.TRANSFER_PILL).assertIsDisplayed()
    }

    @Test fun navigationBarSwitchesTabsAndShowsPendingBadge() {
        val navigator = AppNavigator()
        var pending by mutableStateOf(3)
        compose.setContent {
            PenLibraryTheme(ThemePreference.LIGHT) {
                val nav by navigator.state.collectAsComposeState()
                PenScaffold(nav.tab, pending, TransferQueueSnapshot(), navigator::selectTab, {}, labels::getValue) { padding ->
                    Text("screen:${nav.current}", Modifier.padding(padding))
                }
            }
        }
        compose.onNodeWithText("screen:PenHome").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.tab(TopTab.PEN)).assertIsSelected()
        compose.onNodeWithTag(PenTags.PEN_BADGE, useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("3", useUnmergedTree = true).assertIsDisplayed()

        compose.onNodeWithTag(PenTags.tab(TopTab.LIBRARY)).performClick()
        compose.onNodeWithText("screen:Library").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.tab(TopTab.LIBRARY)).assertIsSelected()
        compose.onNodeWithTag(PenTags.tab(TopTab.PEN)).assertIsNotSelected()

        compose.onNodeWithTag(PenTags.tab(TopTab.MORE)).performClick()
        compose.onNodeWithText("screen:More").assertIsDisplayed()
        assertTrue(navigator.back())
        compose.onNodeWithText("screen:PenHome").assertIsDisplayed()

        pending = 0
        compose.onNodeWithTag(PenTags.PEN_BADGE, useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun stateBridgeCatchesRegistrationUpdatesAndUnsubscribesFromThePreviousSource() {
        val first = ObservableState(0)
        val second = ObservableState(1)
        var source by mutableStateOf(first)
        lateinit var observed: State<Int>
        compose.setContent {
            val current = source
            // Publishes after the initial read in composition and before the bridge subscribes.
            DisposableEffect(current) {
                current.publish(current.value + 10)
                onDispose {}
            }
            val state = current.collectAsComposeState()
            SideEffect { observed = state }
            Text("value:${state.value}")
        }
        compose.onNodeWithText("value:10").assertIsDisplayed()
        val oldState = compose.runOnIdle { observed }
        compose.runOnIdle { source = second }
        compose.onNodeWithText("value:11").assertIsDisplayed()

        first.publish(99)
        compose.runOnIdle { assertEquals(10, oldState.value) }
        compose.onNodeWithText("value:11").assertIsDisplayed()
    }

    @Test fun transferPillOpensQueueSheetAndCancelsActive() {
        val queue = ObservableState(TransferQueueSnapshot())
        var sheetOpen by mutableStateOf(false)
        val canceled = mutableListOf<Long>()
        compose.setContent {
            PenLibraryTheme(ThemePreference.LIGHT) {
                val snapshot by queue.collectAsComposeState()
                PenScaffold(TopTab.LIBRARY, 0, snapshot, {}, { sheetOpen = true }, labels::getValue) { padding ->
                    Text("library", Modifier.padding(padding))
                }
                if (sheetOpen) TransferQueueSheet(snapshot, onCancelActive = { canceled += it }, onDismiss = { sheetOpen = false })
            }
        }
        compose.onNodeWithTag(PenTags.TRANSFER_PILL).assertDoesNotExist()

        // Published off the main thread, as the transfer worker does.
        Thread { queue.publish(TransferQueueSnapshot(active = running, queued = listOf(waiting))) }.apply { start(); join() }
        val pill = compose.onNodeWithTag(PenTags.TRANSFER_PILL)
        pill
            .assertIsDisplayed()
            .assert(hasText("Farm adventure", substring = true))
            .assert(hasText("40%", substring = true))
        queue.publish(TransferQueueSnapshot(active = running.copy(percent = 60), queued = listOf(waiting)))
        pill.assert(hasText("60%", substring = true)).performClick()

        compose.onNodeWithTag(PenTags.TRANSFER_SHEET).assertExists()
        compose.onNodeWithText("Music box").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.TRANSFER_CANCEL).performClick()
        compose.runOnIdle { assertEquals(listOf(running.id), canceled) }

        queue.publish(TransferQueueSnapshot(recent = listOf(running.copy(state = TransferState.CANCELED, percent = null))))
        compose.onNodeWithTag(PenTags.TRANSFER_PILL).assertDoesNotExist()
    }

    @Test fun actionConfirmSheetConfirmsDestructiveAndCancels() {
        var visible by mutableStateOf(true)
        var confirmations = 0
        var dismissed = false
        compose.setContent {
            PenLibraryTheme(ThemePreference.DARK) {
                if (visible) {
                    ActionConfirmSheet(
                        title = "Remove from pen?",
                        body = "A verified backup is kept on this phone.",
                        confirmLabel = "Remove",
                        destructive = true,
                        onConfirm = { confirmations++; visible = false },
                        onDismiss = { dismissed = true; visible = false },
                    )
                }
            }
        }
        compose.onNodeWithText("Remove from pen?").assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CANCEL_BUTTON).performClick()
        compose.waitForIdle()
        assertTrue(dismissed)
        assertEquals(0, confirmations)
        compose.onNodeWithText("Remove from pen?").assertDoesNotExist()

        dismissed = false
        visible = true
        val confirm = compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertIsDisplayed().fetchSemanticsNode()
            .config[SemanticsActions.OnClick].action!!
        val cancel = compose.onNodeWithTag(PenTags.CANCEL_BUTTON).fetchSemanticsNode()
            .config[SemanticsActions.OnClick].action!!
        compose.runOnIdle {
            confirm()
            confirm()
            cancel()
        }
        compose.waitForIdle()
        assertEquals(1, confirmations)
        assertFalse(dismissed)
    }

    @Test fun disposingConfirmationDuringCloseDiscardsThePendingAction() {
        var visible by mutableStateOf(true)
        var confirmed = false
        compose.setContent {
            PenLibraryTheme(ThemePreference.DARK) {
                if (visible) {
                    ActionConfirmSheet(
                        title = "Remove from pen?", body = "A backup is kept.", confirmLabel = "Remove",
                        onConfirm = { confirmed = true }, onDismiss = { visible = false }, destructive = true,
                    )
                }
            }
        }
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertIsDisplayed()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.runOnIdle { visible = false }
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertDoesNotExist()
        compose.runOnIdle { assertFalse(confirmed) }
    }

    @Test fun systemDismissWinsOverConfirmWhileTheSheetIsClosing() {
        var visible by mutableStateOf(true)
        var confirmed = false
        compose.setContent {
            PenLibraryTheme(ThemePreference.DARK) {
                if (visible) {
                    ActionConfirmSheet(
                        title = "Remove from pen?", body = "A backup is kept.", confirmLabel = "Remove",
                        onConfirm = { confirmed = true; visible = false },
                        onDismiss = { visible = false },
                        destructive = true,
                    )
                }
            }
        }
        val confirm = compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertIsDisplayed().fetchSemanticsNode()
            .config[SemanticsActions.OnClick].action!!
        val dismiss = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsActions.Dismiss)).fetchSemanticsNode()
            .config[SemanticsActions.Dismiss].action!!
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { dismiss() }
        compose.mainClock.advanceTimeByFrame()
        compose.runOnIdle { confirm() }
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertDoesNotExist()
        compose.runOnIdle { assertFalse(confirmed) }
    }

    @Test fun textInputSheetValidatesAndSaves() {
        var saved: String? = null
        compose.setContent {
            PenLibraryTheme(ThemePreference.SYSTEM) {
                if (saved == null) {
                    TextInputSheet(
                        title = "Rename pen", label = "Pen name", initialValue = "  ",
                        onSave = { saved = it }, onDismiss = {},
                    )
                }
            }
        }
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertIsNotEnabled()
        compose.onNodeWithTag(PenTags.TEXT_INPUT).performTextReplacement("Blue pen ")
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performClick()
        compose.waitForIdle()
        assertEquals("Blue pen", saved)
    }
}
