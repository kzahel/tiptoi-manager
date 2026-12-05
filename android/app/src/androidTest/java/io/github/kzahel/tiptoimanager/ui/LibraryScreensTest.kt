package io.github.kzahel.tiptoimanager.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import io.github.kzahel.tiptoimanager.AudioReference
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.PrimaryTitleAction
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.ThemePreference
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.TransferState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.io.File

/**
 * Library and Title Details with synthetic models (no storage or network), in Light and Dark.
 * Runs under `androidx.test.runner.AndroidJUnitRunner` (see the androidTest manifest).
 */
@RunWith(Parameterized::class)
class LibraryScreensTest(private val theme: ThemePreference) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun themes() = listOf(ThemePreference.LIGHT, ThemePreference.DARK)
    }

    /** Assertions use English copy; pin it so a leftover per-app locale cannot change the text. */
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createComposeRule()

    private val mb = 1_000_000L
    private fun entry(name: String, id: Int, size: Long = 40 * mb) =
        CatalogEntry(id, "1", "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun profile(id: String, name: String, files: List<SavedPenFile> = emptyList(), additions: List<CatalogEntry> = emptyList()) =
        PenProfile(id, PenIdentity("serial:$id", null, null, null, null), name, 1_700_000_000_000, "f-$id", "tree", files,
            2_000 * mb, useFamily = false, additions = additions, totalBytes = 4_000 * mb)
    private fun file(name: String, id: Int?) = SavedPenFile(name, 40 * mb, id, null, 1_700_000_000_000)
    private fun book(article: String, title: String, file: String, categories: List<String> = emptyList(), description: String = "") =
        BookInfo(article, title, null, description, "", 4, 8, null, null, listOf(AudioReference(file)), categories)

    private val witch = entry("Hexenwald.gme", 202)
    private val farm = entry("Bauernhof.gme", 101)
    private val logic = entry("Logik.gme", 303)
    private val support = entry("WissenManage.gme", 14999)
    /** 120 numbered books plus a board game: more than the old 80-item cap. */
    private val catalog = (1..120).map { entry("Titel_%03d.gme".format(it), it) } + listOf(witch, farm, logic, support)
    private val books = listOf(
        book("1", "Witch forest contest", "Hexenwald.gme", listOf("Spiele"), "A cooperative board game."),
        book("2", "Farm life", "Bauernhof.gme", listOf("Bücher"), "Animals on the farm."),
        book("3", "Logic pyramid", "Logik.gme", description = "First edition."),
        book("4", "Logic pyramid special", "Logik.gme", description = "Special edition."),
    ) + (1..120).map { book("1%03d".format(it), "Book %03d".format(it), "Titel_%03d.gme".format(it), listOf("Bücher")) }

    private val lookup = object : TitleLookup {
        override fun catalogEntry(filename: String, id: Int?) = catalog.find { it.filename.equals(filename, true) }
        override fun books(filename: String, id: Int?) = books.filter { b -> b.audioFiles.any { it.filename.equals(filename, true) } }
        override fun book(filename: String, id: Int?) = books(filename, id).takeIf { it.map { b -> b.title }.distinct().size == 1 }?.first()
        override fun coverBook(filename: String, id: Int?) = book(filename, id) ?: books(filename, id).firstOrNull()
        override fun cover(book: BookInfo): CoverArt? = null
    }

    private fun snapshot(
        profiles: List<PenProfile> = listOf(profile("a", "Blue pen")),
        connected: Boolean = true,
        languages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
        transfers: TransferQueueSnapshot = TransferQueueSnapshot(),
        backups: List<RemovalBackup> = emptyList(),
        cached: Map<String, Long> = emptyMap(),
        catalog: List<CatalogEntry> = this.catalog,
        refreshing: Boolean = false,
    ) = LibrarySnapshot(
        catalog = catalog, profiles = profiles, viewedProfileId = profiles.firstOrNull()?.id, penConnected = connected,
        backups = backups, cachedDownloads = cached, transfers = transfers, catalogLanguages = languages,
        audioRetention = AudioRetention.TRANSFER_ONLY, refreshing = refreshing,
    )

    private fun containsText(text: String, substring: Boolean = false): SemanticsMatcher =
        hasText(text, substring) or hasAnyDescendant(hasText(text, substring))

    private fun keyOf(entry: CatalogEntry) = "catalog:${entry.cacheKey}"

    // -------------------------------------------------------------------------------------------
    // Library
    // -------------------------------------------------------------------------------------------

    private fun library(
        initial: LibrarySnapshot = snapshot(),
        onOpen: (AppRoute.TitleDetail) -> Unit = {},
        onQuick: (LibraryItem, QuickAction) -> Unit = { _, _ -> },
        onRefresh: () -> Unit = {},
    ): (LibrarySnapshot) -> Unit {
        var source by mutableStateOf(initial)
        var browse by mutableStateOf(LibraryBrowseState())
        compose.setContent {
            PenLibraryTheme(theme) {
                LibraryScreen(
                    model = buildLibraryScreenModel(source, lookup),
                    browse = browse,
                    onBrowseChange = { browse = it },
                    onOpenTitle = onOpen,
                    onQuickAction = onQuick,
                    onRefreshCatalog = onRefresh,
                    onCatalogLanguagesChange = { source = source.copy(catalogLanguages = it) },
                )
            }
        }
        return { source = it }
    }

    @Test fun gridAndListShowEveryTitleWithNoEightyItemCap() {
        val opened = mutableListOf<AppRoute.TitleDetail>()
        library(onOpen = { opened += it })
        val last = catalog.filter { it.filename.startsWith("Titel_") }.last()

        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.GRID).performScrollToNode(hasTestTag(LibraryTags.card(keyOf(last))))
        compose.onNodeWithTag(LibraryTags.card(keyOf(last))).assertIsDisplayed().performClick()
        assertEquals(listOf(AppRoute.TitleDetail("Titel_120.gme", 120)), opened)

        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).performClick()
        compose.onNodeWithTag(LibraryTags.GRID).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.LIST).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.LIST).performScrollToNode(hasTestTag(LibraryTags.card(keyOf(last))))
        compose.onNodeWithTag(LibraryTags.card(keyOf(last))).assertIsDisplayed()

        compose.onNodeWithTag(LibraryTags.VIEW_TOGGLE).performClick()
        compose.onNodeWithTag(LibraryTags.GRID).assertIsDisplayed()
    }

    @Test fun boardGamesFilterAndSearchNarrowTheGrid() {
        library()
        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.GAMES)).performClick()
        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.GAMES)).assertIsSelected()
        compose.onNodeWithTag(LibraryTags.card(keyOf(witch))).assertIsDisplayed().assert(containsText(PenCopy.KIND_GAME))
        compose.onNodeWithTag(LibraryTags.card(keyOf(farm))).assertDoesNotExist()

        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.ALL)).performClick()
        compose.onNodeWithTag(LibraryTags.SEARCH).performTextInput("farm")
        compose.onNodeWithTag(LibraryTags.card(keyOf(farm))).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.card(keyOf(witch))).assertDoesNotExist()

        compose.onNodeWithTag(LibraryTags.CLEAR_SEARCH).performClick()
        compose.onNodeWithTag(LibraryTags.SEARCH).performTextInput("no such title")
        compose.onNodeWithTag(LibraryTags.NO_MATCHES).assertIsDisplayed()
    }

    @Test fun quickAddInstallsOrQueuesAndBadgesShowStatus() {
        val quick = mutableListOf<Pair<String, QuickAction>>()
        val pen = profile("a", "Blue pen", files = listOf(file("Bauernhof.gme", 101)), additions = listOf(logic))
        val update = library(snapshot(profiles = listOf(pen)), onQuick = { item, action -> quick += item.filename to action })
        compose.onNodeWithTag(LibraryTags.SEARCH).performTextInput("witch")
        compose.onNodeWithTag(LibraryTags.quickAction(keyOf(witch))).assertIsDisplayed().performClick()
        assertEquals(listOf("Hexenwald.gme" to QuickAction.INSTALL), quick)

        update(snapshot(profiles = listOf(pen), connected = false))
        compose.onNodeWithTag(LibraryTags.quickAction(keyOf(witch))).performClick()
        assertEquals("Hexenwald.gme" to QuickAction.QUEUE, quick.last())

        compose.onNodeWithTag(LibraryTags.CLEAR_SEARCH).performClick()
        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.ON_PEN)).performClick()
        compose.onNodeWithTag(LibraryTags.badge(keyOf(farm)), useUnmergedTree = true).assertIsDisplayed()
            .assert(containsText(LibraryCopy.BADGE_ON_PEN))
        compose.onNodeWithTag(LibraryTags.quickAction(keyOf(farm))).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.filter(LibraryFilter.QUEUED)).performScrollTo().performClick()
        compose.onNodeWithTag(LibraryTags.badge(keyOf(logic)), useUnmergedTree = true).assert(containsText(LibraryCopy.BADGE_QUEUED))
    }

    @Test fun catalogLanguagesSheetOpensFromTheHeaderPill() {
        library()
        compose.onNodeWithTag(LibraryTags.LANGUAGE_PILL).assert(containsText("DE ▾"))
        compose.onNodeWithTag(LibraryTags.LANGUAGE_NOTICE).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.LANGUAGE_PILL).performClick()
        compose.onNodeWithTag(LibraryTags.LANGUAGES_SHEET).assertIsDisplayed()
        // The last selected language cannot be unchecked.
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.DE)).assertIsOn().assertIsNotEnabled()
        compose.onAllNodesWithText(LibraryCopy.FEED_PENDING, substring = true).assertCountEquals(2)
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.FR)).assertIsOff().performClick()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.FR)).assertIsOn()
        compose.onNodeWithTag(LibraryTags.language(CatalogLanguage.DE)).assertIsOn()
        compose.onNodeWithTag(LibraryTags.LANGUAGES_DONE).performScrollTo().performClick()
        compose.waitForIdle()

        compose.onNodeWithTag(LibraryTags.LANGUAGE_PILL).assert(containsText("DE + FR ▾"))
        compose.onNodeWithTag(LibraryTags.LANGUAGE_NOTICE).assertIsDisplayed()
            .assert(containsText(LibraryCopy.pendingNotice(listOf(CatalogLanguage.FR))))
        // German titles stay listed.
        compose.onNodeWithTag(LibraryTags.card(keyOf(catalog.first()))).assertIsDisplayed()
    }

    @Test fun unloadedCatalogOffersOneTapLoadAndRefreshShowsBusy() {
        var loads = 0
        val update = library(snapshot(catalog = emptyList()), onRefresh = { loads++ })
        compose.onNodeWithTag(LibraryTags.EMPTY).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.LOAD_CATALOG).performClick()
        assertEquals(1, loads)
        update(snapshot(catalog = emptyList(), refreshing = true))
        compose.onNodeWithTag(LibraryTags.REFRESH_BUSY).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.LOAD_CATALOG).assertIsNotEnabled()
    }

    // -------------------------------------------------------------------------------------------
    // Title Details
    // -------------------------------------------------------------------------------------------

    private fun detail(model: () -> TitleDetailModel, actions: TitleDetailActions = TitleDetailActions()) =
        compose.setContent { PenLibraryTheme(theme) { TitleDetailScreen(model(), actions) } }

    private fun model(route: AppRoute.TitleDetail, snapshot: LibrarySnapshot, edition: Int? = null, lookup: TitleLookup = this.lookup) =
        buildTitleDetailModel(route, snapshot, lookup, edition)

    /** Gives publisher artwork to every title (never fetched: no `LocalCoverImages` in tests). */
    private val coverLookup = object : TitleLookup by lookup {
        override fun cover(book: BookInfo): CoverArt = CoverArt.Remote("https://cdn.ravensburger.de/images/${book.article}.jpg")
    }

    private val witchRoute = AppRoute.TitleDetail("Hexenwald.gme", 202)

    @Test fun installNowIsOneTapWithRetentionSubtitleAndNoMultiPenCard() {
        var puts = 0
        val m = model(witchRoute, snapshot())
        assertEquals(PrimaryTitleAction.INSTALL_NOW, m.primaryAction)
        detail({ m }, TitleDetailActions(onPutOnPen = { puts++ }))
        compose.onNodeWithTag(LibraryTags.DETAIL_TITLE).assert(hasText("Witch forest contest"))
        compose.onNodeWithTag(LibraryTags.PUT_ON_PEN).assertIsDisplayed().performClick()
        assertEquals(1, puts)
        compose.onNodeWithText(LibraryCopy.retentionSubtitle(AudioRetention.TRANSFER_ONLY, false)).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.MULTI_PEN_CARD).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.DESCRIPTION).performScrollTo().assert(containsText("A cooperative board game."))
    }

    @Test fun transferringShowsInlineProgressAndCancel() {
        val canceled = mutableListOf<Long>()
        val running = TransferItem(
            5, "Install", witch.cacheKey, "Hexenwald.gme", "Witch", "Blue pen",
            TransferState.RUNNING, "Copying to pen", 42, audioId = witch.id,
        )
        val m = model(witchRoute, snapshot(transfers = TransferQueueSnapshot(active = running)))
        assertEquals(PrimaryTitleAction.TRANSFERRING, m.primaryAction)
        detail({ m }, TitleDetailActions(onCancelTransfer = { canceled += it }))
        compose.onNodeWithTag(LibraryTags.INLINE_PROGRESS).assertIsDisplayed()
            .assert(containsText("42%"))
            .assert(containsText("Copying to pen"))
            .assert(containsText(LibraryCopy.installingOn("Blue pen")))
        compose.onNodeWithTag(LibraryTags.PUT_ON_PEN).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.INLINE_CANCEL).performClick()
        assertEquals(listOf(5L), canceled)
    }

    @Test fun installedShowsRemoveWithVerifiedBackupSheetAndProtectsSupportFile() {
        var removed = 0
        val pen = profile("a", "Blue pen", files = listOf(file("Hexenwald.gme", 202), file("WissenManage.gme", 14999)))
        var m by mutableStateOf(model(witchRoute, snapshot(profiles = listOf(pen))))
        detail({ m }, TitleDetailActions(onRemoveFromPen = { removed++ }))
        compose.onNodeWithTag(LibraryTags.INSTALLED_CARD).assertIsDisplayed().assert(containsText(LibraryCopy.installedOn("Blue pen")))
        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).performClick()
        compose.onNodeWithText("SHA-256", substring = true).assertIsDisplayed()
        compose.onNodeWithTag(PenTags.CANCEL_BUTTON).performClick()
        compose.waitForIdle()
        assertEquals(0, removed)
        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).performClick()
        val confirm = compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).fetchSemanticsNode().config[SemanticsActions.OnClick].action!!
        compose.runOnIdle {
            confirm()
            confirm()
        }
        compose.waitForIdle()
        assertEquals(1, removed)

        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).performClick()
        val otherPen = profile("b", "Second blue pen", files = listOf(file("Hexenwald.gme", 202)))
        compose.runOnIdle { m = model(witchRoute, snapshot(profiles = listOf(otherPen))) }
        compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).assertDoesNotExist()
        assertEquals(1, removed)

        m = model(AppRoute.TitleDetail("WissenManage.gme", 14999), snapshot(profiles = listOf(pen)))
        compose.onNodeWithTag(LibraryTags.PROTECTED).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).assertDoesNotExist()

        // Disconnected: the saved inventory still says installed, but removal waits for the pen.
        m = model(witchRoute, snapshot(profiles = listOf(pen), connected = false))
        compose.onNodeWithTag(LibraryTags.REMOVE_BUTTON).assertIsNotEnabled()
    }

    @Test fun unpluggedQueuesForNextConnectAndQueuedCanBeRemoved() {
        var queued = 0
        var unqueued = 0
        val pen = profile("a", "Blue pen")
        var m by mutableStateOf(model(witchRoute, snapshot(profiles = listOf(pen), connected = false)))
        detail({ m }, TitleDetailActions(onQueueForPen = { queued++ }, onRemoveFromQueue = { unqueued++ }))
        assertEquals(PrimaryTitleAction.QUEUE_FOR_PEN, m.primaryAction)
        compose.onNodeWithTag(LibraryTags.UNPLUGGED_CARD).assertIsDisplayed().assert(containsText(LibraryCopy.UNPLUGGED_TITLE))
        compose.onNodeWithTag(LibraryTags.QUEUE_BUTTON).performClick()
        assertEquals(1, queued)

        m = model(witchRoute, snapshot(profiles = listOf(pen.copy(additions = listOf(witch))), connected = false))
        assertEquals(PrimaryTitleAction.QUEUED_FOR_PEN, m.primaryAction)
        compose.onNodeWithTag(LibraryTags.QUEUED_CARD).assertIsDisplayed().assert(containsText(LibraryCopy.queuedFor("Blue pen")))
        compose.onNodeWithTag(LibraryTags.UNQUEUE_BUTTON).performClick()
        assertEquals(1, unqueued)
    }

    @Test fun multiPenCheckboxesAppearOnlyWithTwoPens() {
        val selections = mutableListOf<Pair<String, Boolean>>()
        val allPens = mutableListOf<Boolean>()
        val blue = profile("a", "Blue pen", files = listOf(file("Hexenwald.gme", 202)))
        val green = profile("b", "Green pen")
        var m by mutableStateOf(model(witchRoute, snapshot(profiles = listOf(blue))))
        detail({ m }, TitleDetailActions(onSetPenSelection = { id, on -> selections += id to on }, onSetAllPens = { allPens += it }))
        compose.onNodeWithTag(LibraryTags.MULTI_PEN_CARD).assertDoesNotExist()

        m = model(witchRoute, snapshot(profiles = listOf(blue, green)))
        compose.onNodeWithTag(LibraryTags.MULTI_PEN_CARD).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.pen("a")).assertIsOn().assertIsNotEnabled().assert(containsText(LibraryCopy.PEN_ON))
        compose.onNodeWithTag(LibraryTags.pen("b")).performScrollTo().assertIsOff().assert(containsText(LibraryCopy.PEN_NOT_SELECTED))
        compose.onNodeWithTag(LibraryTags.pen("b")).performClick()
        assertEquals(listOf("b" to true), selections)
        compose.onNodeWithTag(LibraryTags.ALL_PENS).performScrollTo().assertIsOff().performClick()
        assertEquals(listOf(true), allPens)
    }

    @Test fun fileDetailsPhoneCopiesAndEditionSheets() {
        var detailsRequested = 0
        var deletedDownloads = 0
        val editions = mutableListOf<Int>()
        val backup = RemovalBackup(File("/tmp/none"), "Logik.gme", 40 * mb, 303, 1_600_000_000_000, "0".repeat(64), "1".repeat(64), 1_750_000_000_000, "serial:a")
        val route = AppRoute.TitleDetail("Logik.gme", 303)
        val m = model(route, snapshot(backups = listOf(backup), cached = mapOf(logic.cacheKey to logic.size)))
        assertTrue(m.hasMultipleEditions)
        detail({ m }, TitleDetailActions(
            onOpenFileDetails = { detailsRequested++ },
            onDeleteDownload = { deletedDownloads++ },
            onSelectEdition = { editions += it },
        ))

        // Edition switcher.
        compose.onNodeWithTag(LibraryTags.EDITIONS_BUTTON).assert(containsText(LibraryCopy.editions(2), substring = true)).performClick()
        compose.onNodeWithTag(LibraryTags.EDITIONS_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.edition(1)).performClick()
        compose.waitForIdle()
        assertEquals(listOf(1), editions)

        // File details.
        compose.onNodeWithTag(LibraryTags.FILE_DETAILS_BUTTON).performScrollTo().performClick()
        assertEquals(1, detailsRequested)
        compose.onNodeWithTag(LibraryTags.FILE_DETAILS_SHEET).assertIsDisplayed()
        compose.onNodeWithText("Logik.gme").assertExists()
        compose.onNodeWithText("303").assertExists()
        compose.onAllNodesWithText(LibraryCopy.PUBLISHER_ARTICLE).assertCountEquals(2)
        compose.onNodeWithText("Done").performScrollTo().performClick()
        compose.waitForIdle()

        // Phone copies: styled destructive delete with its own confirmation.
        compose.onNodeWithTag(LibraryTags.PHONE_COPIES_BUTTON).performScrollTo().performClick()
        compose.onNodeWithTag(LibraryTags.PHONE_COPIES_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.DELETE_BACKUPS).assertExists()
        compose.onNodeWithTag(LibraryTags.DELETE_DOWNLOAD).performScrollTo().performClick()
        val confirm = compose.onNodeWithTag(PenTags.CONFIRM_BUTTON).fetchSemanticsNode().config[SemanticsActions.OnClick].action!!
        compose.runOnIdle {
            confirm()
            confirm()
        }
        compose.waitForIdle()
        assertEquals(1, deletedDownloads)
    }

    @Test fun customTitleOffersLocalCoverPhoto() {
        var chosen = 0
        val pen = profile("a", "Blue pen", files = listOf(file("Mondbasis.gme", 777)))
        var m by mutableStateOf(model(AppRoute.TitleDetail("Mondbasis.gme", 777), snapshot(profiles = listOf(pen))))
        detail({ m }, TitleDetailActions(onChooseCoverPhoto = { chosen++ }))
        compose.onNodeWithTag(LibraryTags.LOCAL_PHOTO_BUTTON).assert(containsText(LibraryCopy.ADD_LOCAL_PHOTO)).performClick()
        compose.onNodeWithTag(LibraryTags.COVER_PHOTO_SHEET).assertIsDisplayed()
        compose.onNodeWithTag(LibraryTags.REMOVE_PHOTO).assertDoesNotExist()
        compose.onNodeWithTag(LibraryTags.CHOOSE_PHOTO).performClick()
        compose.waitForIdle()
        assertEquals(1, chosen)

        // Titles with publisher artwork never offer to replace it.
        m = model(AppRoute.TitleDetail("Bauernhof.gme", 101), snapshot(), lookup = coverLookup)
        assertEquals(false, m.canChooseLocalCover)
        compose.onNodeWithTag(LibraryTags.LOCAL_PHOTO_BUTTON).assertDoesNotExist()
    }
}
