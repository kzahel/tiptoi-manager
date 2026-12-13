package io.github.kzahel.tiptoimanager.ui

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import android.view.KeyEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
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
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import androidx.test.platform.app.InstrumentationRegistry
import io.github.kzahel.tiptoimanager.AudioReference
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.AudioUsage
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.ConnectStep
import io.github.kzahel.tiptoimanager.DemoLibrary
import io.github.kzahel.tiptoimanager.MainActivity
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.ThemePreference
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.summarizePenStorage
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TestRule
import org.junit.runner.Description
import org.junit.runner.RunWith
import org.junit.runners.JUnit4
import org.junit.runners.Parameterized
import org.junit.runners.model.Statement
import java.util.Locale

/*
 * Slice 7 end-to-end Compose checks: every UI locale, large font on a narrow phone in Light and
 * Dark, and the real MainActivity in the read-only demo. Runs under
 * `androidx.test.runner.AndroidJUnitRunner` (see the androidTest manifest); no pen, storage or
 * network writes.
 */

private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
private val targetContext: Context get() = instrumentation.targetContext.applicationContext

/**
 * Applies an in-app language (Android 13+ per-app locales, the same API as More → App language)
 * before the activity under test starts, waits until the application resources follow it, and
 * restores the previous app locales afterwards. Order it before the Compose rule.
 */
class AppLocaleRule(private val tag: String) : TestRule {
    override fun apply(base: Statement, description: Description) = object : Statement() {
        override fun evaluate() {
            // Older releases resolve the language per activity context; ComponentActivity hosts don't.
            assumeTrue("Per-app locales need Android 13+", Build.VERSION.SDK_INT >= 33 || tag.isEmpty() || tag == "en")
            if (Build.VERSION.SDK_INT < 33) { base.evaluate(); return }
            val manager = targetContext.getSystemService(LocaleManager::class.java)
            val previous = manager.applicationLocales
            try {
                applyLocales(LocaleList.forLanguageTags(tag))
                base.evaluate()
            } finally {
                applyLocales(previous)
            }
        }
    }

    companion object {
        fun applyLocales(locales: LocaleList) {
            val manager = targetContext.getSystemService(LocaleManager::class.java)
            instrumentation.runOnMainSync { manager.applicationLocales = locales }
            val expected = (if (locales.isEmpty) Resources.getSystem().configuration.locales else locales)[0].language
            val deadline = System.currentTimeMillis() + 15_000
            while (targetContext.resources.configuration.locales[0].language != expected) {
                check(System.currentTimeMillis() < deadline) { "App locale did not switch to $expected" }
                instrumentation.waitForIdleSync()
                Thread.sleep(50)
            }
        }
    }
}

/** Resources in a fixed locale, independent of the app language. */
private fun resourcesIn(language: String): Resources {
    val config = Configuration(targetContext.resources.configuration)
    config.setLocales(LocaleList(Locale.forLanguageTag(language)))
    return targetContext.createConfigurationContext(config).resources
}

/** Visible labels checked verbatim per locale (the rest is compared against English). */
data class LocaleLabels(val tag: String, val pen: String, val library: String, val more: String, val myPen: String, val appearance: String)

private val LOCALES = listOf(
    LocaleLabels("en", "Pen", "Library", "More", "My pen", "Appearance"),
    LocaleLabels("de", "Stift", "Bibliothek", "Mehr", "Mein Stift", "Darstellung"),
    LocaleLabels("fr", "Stylet", "Bibliothèque", "Plus", "Mon stylet", "Apparence"),
    LocaleLabels("it", "Penna", "Libreria", "Altro", "La mia penna", "Aspetto"),
)

/** Shared synthetic household (no storage access): one connected pen, a catalog and books. */
private object Fixture {
    const val MB = 1_000_000L
    private const val SEEN = 1_700_000_000_000L
    fun entry(name: String, id: Int, size: Long = 40 * MB) =
        CatalogEntry(id, "1", "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int) = SavedPenFile(name, 40 * MB, id, null, SEEN)

    val witch = entry("Hexenwald.gme", 202)
    val farm = entry("Bauernhof.gme", 101)
    val catalog = (1..30).map { entry("Titel_%03d.gme".format(it), it) } + listOf(witch, farm)
    private fun book(article: String, title: String, file: String, categories: List<String> = emptyList()) =
        BookInfo(article, title, "Wieso? Weshalb? Warum?", "A long description of the title.", "", 4, 8, null, null,
            listOf(AudioReference(file)), categories)
    val books = listOf(
        book("1", "Der große Hexenwald-Wettbewerb mit sehr langem Titel", "Hexenwald.gme", listOf("Spiele")),
        book("2", "Bauernhof: Tiere, Traktoren und Jahreszeiten", "Bauernhof.gme", listOf("Bücher")),
    ) + (1..30).map { book("1%03d".format(it), "Buch Nummer %03d mit Untertitel".format(it), "Titel_%03d.gme".format(it), listOf("Bücher")) }

    val lookup = object : TitleLookup {
        override fun catalogEntry(filename: String, id: Int?) = catalog.find { it.filename.equals(filename, true) }
        override fun books(filename: String, id: Int?) = books.filter { b -> b.audioFiles.any { it.filename.equals(filename, true) } }
        override fun book(filename: String, id: Int?) = books(filename, id).singleOrNull()
        override fun coverBook(filename: String, id: Int?) = book(filename, id)
        override fun cover(book: BookInfo): CoverArt? = null
    }

    val profile = PenProfile("blue", PenIdentity("serial:blue", null, null, null, null), "Blue pen", SEEN, "fp-blue", "tree",
        listOf(file("Bauernhof.gme", 101)), 2_000 * MB, useFamily = false, additions = listOf(entry("Titel_001.gme", 1)),
        totalBytes = 4_000 * MB)

    fun snapshot() = LibrarySnapshot(
        catalog = catalog, profiles = listOf(profile), viewedProfileId = profile.id, penConnected = true,
        backups = emptyList(), cachedDownloads = emptyMap(), transfers = TransferQueueSnapshot(),
        catalogLanguages = CatalogLanguage.DEFAULT, audioRetention = AudioRetention.TRANSFER_ONLY, refreshing = false,
    )

    /** A realistic long household-style name: it must wrap, not truncate, at large font. */
    const val PEN_NAME = "Stift für zu Hause"
    private val pen = PenSummary("blue", PEN_NAME, true, SEEN, freeBytes = 2_000 * MB, percentFree = 50)
    fun penModel(waiting: Boolean = true) = PenScreenModel(
        pens = listOf(pen), viewed = pen, storage = summarizePenStorage(2_000 * MB, 120 * MB, 4_000 * MB),
        titles = listOf(
            PenTitle("Bauernhof.gme", 101, "Bauernhof: Tiere, Traktoren und Jahreszeiten", ProductKind.BOOK, 120 * MB, SEEN,
                cover = null, removable = true, sharesAudioId = false),
        ),
        waiting = if (waiting) WaitingTitles(listOf("Buch Nummer 001 mit Untertitel"), 40 * MB, conflicts = 0, canInstallNow = true) else null,
    )

    fun moreModel(theme: ThemePreference = ThemePreference.SYSTEM) = buildMoreScreenModel(
        profile, true, profile.files, CatalogLanguage.DEFAULT, "", theme, AudioRetention.TRANSFER_ONLY,
        AudioUsage(120 * MB, 60 * MB, 0), emptyList(), { it.filename.removeSuffix(".gme") },
        demoMode = false, busy = false, canQueueTransfer = true, versionName = "0.3.0",
    )

    val witchRoute = AppRoute.TitleDetail("Hexenwald.gme", 202)
}

private fun containsText(text: String, substring: Boolean = false): SemanticsMatcher =
    hasText(text, substring) or hasAnyDescendant(hasText(text, substring))

// ===============================================================================================
// All four UI locales
// ===============================================================================================

/**
 * Pen Home, the Connect wizard's Allow step, Library (Grid and List), Title Details, More and
 * Help & about in each UI language, plus a sweep that formats every string and plural resource.
 */
@RunWith(Parameterized::class)
class ComposeLocaleE2eTest(private val labels: LocaleLabels) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun locales() = LOCALES
    }

    @get:Rule(order = 0) val locale = AppLocaleRule(labels.tag)
    @get:Rule(order = 1) val compose = createComposeRule()

    private val english = resourcesIn("en")

    /** The screen's copy resolves in this locale: verbatim per [labels] or, for non-English, not the English text. */
    private fun assertLocalized(id: Int, vararg args: Any) {
        val shown = targetContext.getString(id, *args)
        assertTrue("blank resource $id", shown.isNotBlank())
        if (labels.tag != "en") assertNotEquals("Resource ${targetContext.resources.getResourceEntryName(id)} fell back to English", english.getString(id, *args), shown)
    }

    @Test fun shellAndPenHomeShowLocalizedTabsAndCopy() {
        var tab by mutableStateOf(TopTab.PEN)
        compose.setContent {
            PenLibraryTheme(ThemePreference.LIGHT) {
                PenScaffold(tab, 1, TransferQueueSnapshot(), { tab = it }, {}, tabLabel = { t ->
                    when (t) { TopTab.PEN -> AppCopy.TAB_PEN; TopTab.LIBRARY -> AppCopy.TAB_LIBRARY; TopTab.MORE -> AppCopy.TAB_MORE }
                }) {
                    PenHomeScreen(Fixture.penModel(), {}, {}, { _, _ -> }, {}, {}, {}, {}, {}, {}, {}, onOpenLibrary = {})
                }
            }
        }
        compose.onNodeWithTag(PenTags.tab(TopTab.PEN)).assert(containsText(labels.pen))
        compose.onNodeWithTag(PenTags.tab(TopTab.LIBRARY)).assert(containsText(labels.library))
        compose.onNodeWithTag(PenTags.tab(TopTab.MORE)).assert(containsText(labels.more)).performClick()
        assertEquals(TopTab.MORE, tab)
        compose.onNodeWithTag(PenScreenTags.PEN_TITLE).assert(containsText(labels.myPen))
        compose.onNodeWithTag(PenScreenTags.STORAGE_BAR).assert(containsText(PenCopy.percentFree(50), substring = true))
        compose.onNodeWithTag(PenScreenTags.WAITING_INSTALL).assertIsDisplayed()
        assertLocalized(R.string.pen_my_pen)
    }

    @Test fun firstRunAndConnectWizardAllowStepAreLocalized() {
        var step by mutableStateOf<ConnectStep?>(null)
        compose.setContent {
            PenLibraryTheme(ThemePreference.LIGHT) {
                val current = step
                if (current == null) {
                    PenHomeScreen(PenScreenModel(), { step = ConnectStep.PLUG_IN }, {}, { _, _ -> }, {}, {}, {}, {}, {}, {}, {}, onOpenLibrary = {})
                } else {
                    ConnectWizardScreen(current, { step = ConnectStep.ALLOW_ACCESS }, {}, {}, {})
                }
            }
        }
        compose.onNodeWithText(PenCopy.WELCOME_TITLE).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.CONNECT_CTA).performClick()
        compose.onNodeWithTag(PenScreenTags.wizardStep(1)).assertIsSelected()
        compose.onNodeWithTag(PenScreenTags.WIZARD_CONTINUE).performScrollTo().performClick()
        compose.onNodeWithTag(PenScreenTags.wizardStep(2)).assertIsSelected()
        compose.onNodeWithText(PenCopy.ALLOW_ONE_LINER, substring = true).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.SAF_ALLOW, useUnmergedTree = true).assert(containsText(PenCopy.SAF_ALLOW))
        compose.onNodeWithTag(PenScreenTags.WIZARD_OPEN_PICKER).performScrollTo().assertIsDisplayed()
        assertLocalized(R.string.pen_welcome_title)
        assertLocalized(R.string.pen_step_allow)
        assertLocalized(R.string.pen_allow_one_liner_1_s, PenCopy.ALLOW_BUTTON_NAMES)
    }

    @Test fun libraryGridListAndTitleDetailAreLocalized() {
        var browse by mutableStateOf(LibraryBrowseState())
        var open by mutableStateOf<AppRoute.TitleDetail?>(null)
        compose.setContent {
            PenLibraryTheme(ThemePreference.DARK) {
                val route = open
                if (route == null) {
                    LibraryScreen(buildLibraryScreenModel(Fixture.snapshot(), Fixture.lookup), browse, { browse = it }, { open = it }, { _, _ -> }, {}, {})
                } else {
                    TitleDetailScreen(buildTitleDetailModel(route, Fixture.snapshot(), Fixture.lookup, null), TitleDetailActions(onBack = { open = null }))
                }
            }
        }
        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.ALL)).assert(containsText(LibraryCopy.FILTER_ALL))
        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).performClick()
        compose.onNodeWithTag(LibraryTags.LIST).assertIsDisplayed()
        val card = LibraryTags.card("catalog:${Fixture.witch.cacheKey}")
        compose.onNodeWithTag(LibraryTags.LIST).performScrollToNode(hasTestTag(card))
        compose.onNodeWithTag(card).performClick()
        compose.onNodeWithTag(LibraryTags.TITLE_DETAIL).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.PUT_ON_PEN).performScrollTo().assert(containsText(LibraryCopy.putOnPenSize(targetContext.getString(R.string.ui_mb, 40.0)), substring = true))
        compose.onNodeWithTag(LibraryTags.FILE_DETAILS_BUTTON).performScrollTo().assert(containsText(LibraryCopy.FILE_DETAILS))
        assertLocalized(R.string.lib_filter_all)
        assertLocalized(R.string.lib_put_on_pen_1_s, targetContext.getString(R.string.ui_mb, 40.0))
        assertLocalized(R.string.ui_file_details)
    }

    @Test fun moreAndHelpAreLocalized() {
        var help by mutableStateOf(false)
        compose.setContent {
            PenLibraryTheme(ThemePreference.LIGHT) {
                if (help) HelpAboutScreen("0.3.0", onBack = { help = false }, onConnect = {}, onOpenLibrary = {}, onOpenUrl = {}, loadLicenses = { "" })
                else MoreScreen(Fixture.moreModel(), MoreActions(onHelp = { help = true }))
            }
        }
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        compose.onNodeWithText(labels.appearance).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag(AppTags.APP_LANGUAGE).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.APP_LANGUAGE_SHEET).assertIsDisplayed()
        // Language names are endonyms and stay the same in every UI language.
        compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.ITALIAN)).assert(containsText("Italiano"))
        compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.GERMAN)).assert(containsText("Deutsch"))
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag(AppTags.APP_LANGUAGE_SHEET)).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithTag(AppTags.HELP).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.HELP_ABOUT).assertIsDisplayed()
        compose.onNodeWithText(targetContext.getString(R.string.ui_getting_started)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(HelpCopy.PRIVACY_TITLE).performScrollTo().assertIsDisplayed()
        assertLocalized(R.string.more_appearance)
        assertLocalized(R.string.help_privacy_title)
    }

    /**
     * Formats every string and plural (several quantities) with arguments derived from the English
     * source's placeholders: no missing resources, no formatting crashes, no stray placeholders.
     */
    @Test fun everyStringAndPluralFormatsInThisLocale() {
        val resources = targetContext.resources
        assertEquals(labels.tag, resources.configuration.locales[0].language)
        val spec = Regex("%(?:(\\d+)\\$)?[-#+ 0,(]*\\d*(?:\\.\\d+)?([a-zA-Z%])")
        fun args(source: String): Array<Any> {
            val types = sortedMapOf<Int, Char>()
            var next = 1
            spec.findAll(source).forEach { match ->
                val kind = match.groupValues[2][0]
                if (kind == '%' || kind == 'n') return@forEach
                val index = match.groupValues[1].toIntOrNull() ?: next++
                types[index] = kind
            }
            val count = types.keys.maxOrNull() ?: 0
            return Array(count) { i ->
                when (types[i + 1]) { 'd' -> 3; 'f' -> 1.5; else -> "X" }
            }
        }
        var strings = 0
        var plurals = 0
        R.string::class.java.fields.forEach { field ->
            val id = field.getInt(null)
            val source = english.getString(id)
            val text = resources.getString(id, *args(source))
            assertTrue("${field.name} is blank", text.isNotBlank())
            assertFalse("${field.name} kept a placeholder: $text", Regex("%(\\d+\\$)?[sdf]").containsMatchIn(text))
            strings++
        }
        R.plurals::class.java.fields.forEach { field ->
            val id = field.getInt(null)
            listOf(0, 1, 2, 5, 21, 1_000_000).forEach { count ->
                val source = english.getQuantityString(id, count)
                val values = args(source).also { if (it.isNotEmpty() && it[0] is Int) it[0] = count }
                val text = resources.getQuantityString(id, count, *values)
                assertTrue("${field.name}[$count] is blank", text.isNotBlank())
                assertFalse("${field.name}[$count] kept a placeholder: $text", Regex("%(\\d+\\$)?[sdf]").containsMatchIn(text))
            }
            plurals++
        }
        assertTrue("expected the full resource set, got $strings strings", strings > 600)
        assertTrue(plurals > 10)
    }
}

// ===============================================================================================
// Large font on a narrow phone, Light and Dark
// ===============================================================================================

/**
 * Pen Home, the Allow step, Library Grid/List, Title Details and More at 150% font scale in a
 * 320dp-wide frame: every primary action stays inside the frame, fully visible after scrolling,
 * at least 48dp tall, and clickable.
 */
@RunWith(Parameterized::class)
class ComposeLargeFontE2eTest(private val theme: ThemePreference, private val language: String) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}-{1}")
        fun cases() = listOf(
            arrayOf<Any>(ThemePreference.LIGHT, "en"), arrayOf<Any>(ThemePreference.DARK, "en"),
            arrayOf<Any>(ThemePreference.LIGHT, "de"), arrayOf<Any>(ThemePreference.DARK, "fr"),
            arrayOf<Any>(ThemePreference.DARK, "it"),
        )
        val FRAME_WIDTH = 320.dp
        const val FRAME = "narrow-frame"
    }

    @get:Rule(order = 0) val locale = AppLocaleRule(language)
    @get:Rule(order = 1) val compose = createComposeRule()

    private fun narrow(content: @Composable () -> Unit) = compose.setContent {
        val density = LocalDensity.current
        CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale = 1.5f)) {
            PenLibraryTheme(theme) {
                Box(Modifier.width(FRAME_WIDTH).fillMaxHeight().testTag(FRAME)) { content() }
            }
        }
    }

    /** Brings [tag] into view through any lazy list, then scrolls it fully on screen. */
    private fun reach(tag: String): SemanticsNodeInteraction {
        if (compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isEmpty()) {
            val lists = compose.onAllNodes(hasScrollToIndexAction())
            for (i in lists.fetchSemanticsNodes().indices) {
                runCatching { lists[i].performScrollToNode(hasTestTag(tag)) }
                if (compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()) break
            }
        }
        val node = compose.onNodeWithTag(tag)
        if (compose.onAllNodes(hasTestTag(tag) and hasAnyAncestor(hasScrollAction())).fetchSemanticsNodes().isNotEmpty()) node.performScrollTo()
        return node
    }

    private fun near(a: Dp, b: Dp) = kotlin.math.abs(a.value - b.value) < 1f

    /**
     * Inside the 320dp frame (or, for a bottom sheet in its own window, the screen), not clipped by
     * any parent, at least [minHeight] tall, enabled and clickable. Material 3 icon buttons draw 40dp
     * and reserve a 48dp touch target around them, so callers pass 40dp for those.
     */
    private fun SemanticsNodeInteraction.assertReachable(minHeight: Dp = 48.dp, inSheet: Boolean = false): SemanticsNodeInteraction {
        val limit = if (inSheet) targetContext.resources.configuration.screenWidthDp.toFloat() else FRAME_WIDTH.value
        assertIsDisplayed().assertIsEnabled().assertHasClickAction()
        val full = getUnclippedBoundsInRoot()
        val shown = getBoundsInRoot()
        val label = fetchSemanticsNode().config.toString()
        assertTrue("left edge ${full.left} off-frame: $label", full.left.value >= -0.5f)
        assertTrue("right edge ${full.right} beyond $limit dp: $label", full.right.value <= limit + 0.5f)
        assertTrue("clipped ($shown of $full): $label", near(full.width, shown.width) && near(full.height, shown.height))
        assertTrue("height ${full.height} below $minHeight: $label", full.height.value >= minHeight.value - 0.5f)
        return this
    }

    /** [text] is laid out without ellipsis and every line break falls between words. */
    private fun assertWholeWords(text: String) {
        val node = compose.onNode(hasText(text), useUnmergedTree = true).fetchSemanticsNode()
        val layouts = mutableListOf<TextLayoutResult>()
        node.config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
        val layout = layouts.single()
        for (line in 0 until layout.lineCount) {
            assertFalse("'$text' is ellipsized", layout.isLineEllipsized(line))
            val end = layout.getLineEnd(line)
            if (line < layout.lineCount - 1) {
                assertTrue("'$text' breaks inside a word at $end", text[end - 1].isWhitespace() || text[end].isWhitespace() || text[end - 1] == '-')
            }
        }
    }

    @Test fun penHomePrimaryActionsFitAndWork() {
        var storage = 0
        var install = 0
        var rename = 0
        var tab by mutableStateOf(TopTab.PEN)
        narrow {
            PenScaffold(tab, 1, TransferQueueSnapshot(), { tab = it }, {}, tabLabel = { t ->
                when (t) { TopTab.PEN -> AppCopy.TAB_PEN; TopTab.LIBRARY -> AppCopy.TAB_LIBRARY; TopTab.MORE -> AppCopy.TAB_MORE }
            }) { padding ->
                Box(Modifier.padding(padding)) {
                    PenHomeScreen(Fixture.penModel(), {}, {}, { _, _ -> rename++ }, { storage++ }, {}, {}, {}, {}, { install++ }, {}, onOpenLibrary = {})
                }
            }
        }
        // The hero keeps the full pen name and whole words; Rename wraps below it when needed.
        assertWholeWords(Fixture.PEN_NAME)
        assertWholeWords(targetContext.getString(R.string.ui_connected_by_usb))
        reach(PenScreenTags.WAITING_INSTALL).assertReachable().performClick()
        reach(PenScreenTags.STORAGE_BAR).assertReachable().performClick()
        reach(PenScreenTags.RENAME_BUTTON).assertReachable().performClick()
        compose.runOnIdle { assertEquals(1, install); assertEquals(1, storage) }
        // The rename sheet opens (and its field is reachable); dismiss without renaming.
        compose.onNodeWithTag(PenTags.TEXT_INPUT).assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CANCEL_BUTTON).performScrollTo().assertReachable(inSheet = true).performClick()
        compose.runOnIdle { assertEquals(0, rename) }
        TopTab.entries.forEach { compose.onNodeWithTag(PenTags.tab(it)).assertReachable().performClick() }
        compose.runOnIdle { assertEquals(TopTab.MORE, tab) }
    }

    @Test fun firstRunAndAllowStepActionsFitAndWork() {
        var connect = 0
        var picker = 0
        var manual = 0
        var step by mutableStateOf<ConnectStep?>(null)
        narrow {
            val current = step
            if (current == null) PenHomeScreen(PenScreenModel(), { connect++; step = ConnectStep.ALLOW_ACCESS }, {}, { _, _ -> }, {}, {}, {}, {}, {}, {}, {}, onOpenLibrary = {})
            else ConnectWizardScreen(current, {}, { picker++ }, { manual++ }, {}, onBack = { step = null })
        }
        reach(PenScreenTags.CONNECT_CTA).assertReachable().performClick()
        compose.runOnIdle { assertEquals(1, connect) }
        compose.onNodeWithTag(PenScreenTags.wizardStep(2)).assertIsSelected()
        reach(PenScreenTags.SAF_DIAGRAM).assertIsDisplayed()
        reach(PenScreenTags.WIZARD_OPEN_PICKER).assertReachable().performClick()
        reach(PenScreenTags.WIZARD_CHOOSE_MANUALLY).assertReachable().performClick()
        compose.runOnIdle { assertEquals(1, picker); assertEquals(1, manual) }
    }

    @Test fun libraryGridAndListActionsFitAndWork() {
        var browse by mutableStateOf(LibraryBrowseState())
        val opened = mutableListOf<AppRoute.TitleDetail>()
        val quick = mutableListOf<QuickAction>()
        var refreshed = 0
        narrow {
            LibraryScreen(buildLibraryScreenModel(Fixture.snapshot(), Fixture.lookup), browse, { browse = it }, { opened += it },
                { _, action -> quick += action }, { refreshed++ }, {})
        }
        val key = "catalog:${Fixture.witch.cacheKey}"
        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.REFRESH).assertReachable(minHeight = 40.dp).performClick()
        compose.onNodeWithTag(LibraryTags.LANGUAGE_PILL).assertReachable()
        compose.onNodeWithTag(LibraryTags.SEARCH).assertIsDisplayed()
        reach(LibraryTags.quickAction(key)).assertReachable().performClick()
        reach(LibraryTags.card(key)).assertIsDisplayed().performClick()
        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).assertReachable(minHeight = 40.dp).performClick()
        compose.onNodeWithTag(LibraryTags.LIST).assertIsDisplayed()
        reach(LibraryTags.quickAction(key)).assertReachable().performClick()
        reach(LibraryTags.card(key)).assertIsDisplayed().performClick()
        compose.runOnIdle {
            assertEquals(1, refreshed)
            assertEquals(listOf(QuickAction.INSTALL, QuickAction.INSTALL), quick)
            assertEquals(listOf(Fixture.witchRoute, Fixture.witchRoute), opened)
        }
    }

    @Test fun titleDetailPrimaryActionFitsAndWorks() {
        var puts = 0
        var back = 0
        narrow {
            TitleDetailScreen(buildTitleDetailModel(Fixture.witchRoute, Fixture.snapshot(), Fixture.lookup, null),
                TitleDetailActions(onBack = { back++ }, onPutOnPen = { puts++ }))
        }
        compose.onNodeWithTag(LibraryTags.DETAIL_TITLE).assertIsDisplayed()
        reach(LibraryTags.PUT_ON_PEN).assertReachable().performClick()
        reach(LibraryTags.FILE_DETAILS_BUTTON).assertReachable().performClick()
        compose.onNodeWithTag(LibraryTags.FILE_DETAILS_SHEET).assertIsDisplayed()
        compose.runOnIdle { assertEquals(1, puts) }
    }

    @Test fun languageCoversAndChipsFitWithLargeText() {
        val german = Fixture.witch
        val french = Fixture.entry("Le_concours_de_la_foret.gme", german.id)
        val snapshot = Fixture.snapshot().copy(
            catalog = listOf(german),
            cachedCatalog = listOf(german, french),
            cachedEntryLanguages = mapOf(german to CatalogLanguage.DE, french to CatalogLanguage.FR),
            cachedCatalogsByLanguage = mapOf(CatalogLanguage.DE to listOf(german), CatalogLanguage.FR to listOf(french)),
            profiles = listOf(Fixture.profile.copy(files = listOf(SavedPenFile(french.filename, french.size, french.id, null, null)))),
        )
        var route by mutableStateOf(AppRoute.TitleDetail(french.filename, french.id))
        narrow {
            TitleDetailScreen(buildTitleDetailModel(route, snapshot, Fixture.lookup),
                TitleDetailActions(onSelectLanguage = { route = it }))
        }
        compose.onNodeWithTag(LibraryTags.COVER_PAGER).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.COVER_LANGUAGE).assert(hasText("FR"))
        reach(LibraryTags.languageVariant(CatalogLanguage.DE)).assertReachable().assertIsNotSelected().performClick()
        assertEquals(Fixture.witchRoute, compose.runOnIdle { route })
        reach(LibraryTags.languageVariant(CatalogLanguage.FR)).assertReachable().assertIsNotSelected()
            .assertContentDescriptionEquals(LibraryCopy.installedLanguageDescription(CatalogLanguage.FR))
        reach(LibraryTags.languageVariant(CatalogLanguage.DE)).assertReachable().assertIsSelected()
        reach(LibraryTags.COVER_LANGUAGE).assert(hasText("DE")).assertIsDisplayed()
    }

    @Test fun moreSettingsFitAndWork() {
        var chosen by mutableStateOf(ThemePreference.SYSTEM)
        var help = 0
        narrow { MoreScreen(Fixture.moreModel(chosen), MoreActions(onTheme = { chosen = it }, onHelp = { help++ })) }
        reach(AppTags.AUTO_QUEUED).assertReachable()
        reach(AppTags.CATALOG_LANGUAGES).assertReachable()
        reach(AppTags.APP_LANGUAGE).assertReachable()
        reach(AppTags.theme(ThemePreference.DARK.name)).assertReachable(minHeight = 40.dp).performClick()
        reach(AppTags.theme(ThemePreference.LIGHT.name)).assertReachable(minHeight = 40.dp)
        reach(AppTags.RETENTION).assertReachable()
        reach(AppTags.CUSTOM_GME).assertReachable()
        reach(AppTags.HELP).assertReachable().performClick()
        compose.runOnIdle { assertEquals(ThemePreference.DARK, chosen); assertEquals(1, help) }
    }
}

// ===============================================================================================
// Real MainActivity in the read-only demo
// ===============================================================================================

/**
 * Launches the real [MainActivity], enters the read-only demo and exercises Pen, Library Grid and
 * List, Title Details (a blocked demo write), More → Appearance (Dark), Catalog Languages, App
 * language (Italiano, then back) and Help & about. Every setting it touches is restored.
 */
@RunWith(JUnit4::class)
class MainActivityE2eTest {
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private val app get() = targetContext as ManagerApp
    private var previousTheme = ThemePreference.SYSTEM
    private var previousLanguages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT
    private var previousDemo = false

    private fun gone(tag: String) = compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isEmpty()

    private fun back() {
        compose.waitForIdle()
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitForIdle()
    }

    @Before fun enterDemo() {
        compose.waitUntil(20_000) { !app.busy }
        previousTheme = app.themePreference.value
        previousLanguages = app.catalogLanguages.value
        previousDemo = app.demoMode
        compose.runOnUiThread { app.setDemo(true) }
        compose.waitUntil(5_000) { app.demoMode }
    }

    @After fun restore() {
        compose.runOnUiThread {
            app.setThemePreference(previousTheme)
            app.setCatalogLanguages(previousLanguages)
            app.setDemo(previousDemo)
        }
    }

    private fun waitForTab(tab: TopTab, label: String) = compose.waitUntil(15_000) {
        compose.onAllNodes(hasTestTag(PenTags.tab(tab)) and containsText(label)).fetchSemanticsNodes().isNotEmpty()
    }

    @Test fun demoFlowAcrossTabsSettingsLanguagesAndHelp() {
        compose.onNodeWithTag(AppTags.DEMO_BANNER).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.PEN_HOME).assertIsDisplayed()
        compose.onNodeWithTag(PenScreenTags.PEN_HERO).assertIsDisplayed()

        // Library: Grid → List → Grid, then a title not on the demo pen.
        compose.onNodeWithTag(PenTags.tab(TopTab.LIBRARY)).performClick()
        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).performClick()
        compose.onNodeWithTag(LibraryTags.LIST).assertIsDisplayed()
        DemoLibrary.entries.forEach { entry ->
            compose.onNodeWithTag(LibraryTags.LIST).performScrollToNode(hasTestTag(LibraryTags.card("catalog:${entry.cacheKey}")))
        }
        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).performClick()
        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
        val music = DemoLibrary.entries.last()
        val card = LibraryTags.card("catalog:${music.cacheKey}")
        compose.onNodeWithTag(LibraryTags.GRID).performScrollToNode(hasTestTag(card))
        compose.onNodeWithTag(card).performClick()
        compose.onNodeWithTag(LibraryTags.TITLE_DETAIL).assertIsDisplayed()
        // The demo is read-only: the action stays tappable, explains itself, and nothing is queued.
        compose.onNodeWithTag(LibraryTags.PUT_ON_PEN).performScrollTo().assertIsDisplayed().assertIsEnabled().performClick()
        val readOnly = targetContext.getString(R.string.ui_demo_readonly)
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(readOnly)).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(app.transferQueue.value.active == null && app.transferQueue.value.queued.isEmpty())
        back()
        compose.onNodeWithTag(LibraryTags.LIBRARY).assertIsDisplayed()

        // Remove… on a title the demo pen holds: the confirmation leads to the same notice, no removal.
        val forest = LibraryTags.card("catalog:${DemoLibrary.entries.first().cacheKey}")
        compose.onNodeWithTag(LibraryTags.GRID).performScrollToNode(hasTestTag(forest))
        compose.onNodeWithTag(forest).performClick()
        compose.onNodeWithTag(LibraryTags.INSTALLED_CARD).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).performScrollTo().performClick()
        compose.waitUntil(5_000) { gone(PenTags.CONFIRM_BUTTON) }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(readOnly)).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(app.transferQueue.value.active == null && app.transferQueue.value.queued.isEmpty())
        compose.onNodeWithTag(LibraryTags.INSTALLED_CARD).assertIsDisplayed()
        back()
        compose.onNodeWithTag(LibraryTags.LIBRARY).assertIsDisplayed()
        // Let the notice time out so the snackbar cannot cover the settings tapped next.
        compose.waitUntil(15_000) { compose.onAllNodes(hasText(readOnly)).fetchSemanticsNodes().isEmpty() }

        // More → Appearance: Dark applies live.
        compose.onNodeWithTag(PenTags.tab(TopTab.MORE)).performClick()
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.theme(ThemePreference.DARK.name)).performScrollTo().performClick()
        compose.waitUntil(5_000) { app.themePreference.value == ThemePreference.DARK }
        compose.onNodeWithTag(AppTags.theme(ThemePreference.DARK.name)).assertIsSelected()

        // Catalog Languages: German starts selected and the four regional catalogs can be added.
        compose.onNodeWithTag(AppTags.CATALOG_LANGUAGES).performScrollTo().performClick()
        compose.onNodeWithTag(LibraryTags.LANGUAGES_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.DE)).assertIsOn().assertIsNotEnabled()
        for (language in CatalogLanguage.entries - CatalogLanguage.DE) {
            compose.onNodeWithTag(LibraryTags.language(language)).performScrollTo().assertIsOff().assertIsEnabled()
        }
        assertEquals(previousLanguages, app.catalogLanguages.value)
        compose.onNodeWithTag(LibraryTags.LANGUAGES_DONE).performScrollTo().performClick()
        compose.waitUntil(5_000) { gone(LibraryTags.LANGUAGES_SHEET) }

        // App language → Italiano recreates the activity in Italian, still on More; then back.
        if (Build.VERSION.SDK_INT >= 33) {
            compose.onNodeWithTag(AppTags.APP_LANGUAGE).performScrollTo().performClick()
            compose.onNodeWithTag(AppTags.APP_LANGUAGE_SHEET).assertIsDisplayed()
            compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.ITALIAN)).assert(containsText("Italiano")).performClick()
            waitForTab(TopTab.MORE, "Altro")
            compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
            compose.onNodeWithTag(AppTags.DEMO_BANNER).assert(containsText("Demo · dati di esempio"))
            compose.onNodeWithText("Aspetto").performScrollTo().assertIsDisplayed()
            assertEquals("it", targetContext.resources.configuration.locales[0].language)
            assertEquals(ThemePreference.DARK, app.themePreference.value)

            compose.onNodeWithTag(AppTags.APP_LANGUAGE).performScrollTo().performClick()
            compose.onNodeWithTag(AppTags.appLanguage(AppLanguage.ENGLISH)).performClick()
            waitForTab(TopTab.MORE, "More")
            compose.onNodeWithText("Appearance").performScrollTo().assertIsDisplayed()
        }

        // Help & about, then Back to More and Pen Home.
        compose.onNodeWithTag(AppTags.HELP).performScrollTo().performClick()
        compose.onNodeWithTag(AppTags.HELP_ABOUT).assertIsDisplayed()
        compose.onNodeWithTag(AppTags.VERSION).performScrollTo().assertIsDisplayed()
        back()
        compose.onNodeWithTag(AppTags.MORE).assertIsDisplayed()
        back()
        compose.onNodeWithTag(PenScreenTags.PEN_HOME).assertIsDisplayed()
        assertTrue(app.demoMode)
        assertFalse(compose.activity.isFinishing)

        // Pen Home's batch install also explains the demo without queuing a transfer.
        compose.onNodeWithTag(PenScreenTags.WAITING_INSTALL).assertIsEnabled().performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(readOnly)).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(app.transferQueue.value.active == null && app.transferQueue.value.queued.isEmpty())
    }
}
