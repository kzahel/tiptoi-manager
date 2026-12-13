package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AudioReference
import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.BookInfo
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.CoverOverrides
import io.github.kzahel.tiptoimanager.CoverPhotoCodec
import io.github.kzahel.tiptoimanager.OtherLanguageOnPen
import io.github.kzahel.tiptoimanager.PenIdentity
import io.github.kzahel.tiptoimanager.PenProfile
import io.github.kzahel.tiptoimanager.PrimaryTitleAction
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.PublisherDetails
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.TransferState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File

class LibraryScreenModelTest {
    @get:Rule val temp = TemporaryFolder()

    private val mb = 1_000_000L
    private fun entry(name: String, id: Int, size: Long = 40 * mb, version: String = "1") =
        CatalogEntry(id, version, "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun file(name: String, id: Int?, size: Long = 40 * mb, problem: String? = null) =
        SavedPenFile(name, size, id, problem, 1_700_000_000_000)
    private fun profile(
        id: String, name: String, files: List<SavedPenFile> = emptyList(), free: Long? = 2_000 * mb,
        additions: List<CatalogEntry> = emptyList(), useFamily: Boolean = false,
    ) = PenProfile(
        id, PenIdentity("serial:$id", null, null, null, null), name, 1_700_000_000_000,
        "f-$id", "tree", files, free, useFamily = useFamily, additions = additions, totalBytes = 4_000 * mb,
    )
    private fun book(article: String, title: String, file: String, series: String? = null, categories: List<String> = emptyList(),
                     thumb: String? = null, description: String = "") =
        BookInfo(article, title, series, description, "", 4, 7, thumb, null, listOf(AudioReference(file)), categories)
    private fun backup(name: String, id: Int?, size: Long = 40 * mb, key: String? = "serial:a") =
        RemovalBackup(File(temp.root, "b-$name"), name, size, id, 1_600_000_000_000, "0".repeat(64), "1".repeat(64), 1_750_000_000_000, key)

    private val farm = entry("Bauernhof.gme", 101)
    private val witch = entry("Hexenwald.gme", 202)
    private val logic = entry("Logik.gme", 303)
    private val support = entry("WissenManage.gme", 14999)

    private val books = listOf(
        book("10001", "Farm life", "Bauernhof.gme", series = "Wieso? Weshalb? Warum?", categories = listOf("Bücher"),
            thumb = "https://cdn.ravensburger.de/images/farm.jpg", description = "Animals on the farm."),
        book("10002", "Witch forest contest", "Hexenwald.gme", categories = listOf("Spiele")),
        book("20002", "Logic pyramid (special)", "Logik.gme", thumb = "https://cdn.ravensburger.de/images/l2.jpg", description = "Special edition."),
        book("20001", "Logic pyramid", "Logik.gme", description = "First edition."),
        book("27401", "Wir entdecken die Musik", "Wir_entdecken_die_Musik.gme", series = "Entdeckerreihe",
            thumb = "https://cdn.ravensburger.de/images/music-de.jpg"),
        book("27402", "À la découverte de la musique", "A_la_decouverte_de_la_musique.gme", series = "Découvertes",
            thumb = "https://cdn.ravensburger.de/images/music-fr.jpg"),
    )

    private inner class Lookup(
        val catalog: List<CatalogEntry>,
        val overrides: Map<String, CoverArt> = emptyMap(),
        val pages: Map<String, PublisherDetails> = emptyMap(),
        private val metadata: List<BookInfo> = books,
    ) : TitleLookup {
        override fun catalogEntry(filename: String, id: Int?) = catalog.find { it.filename.equals(filename, true) }
        // Like LibraryStore.books: a file whose observed ID contradicts the CSV gets no metadata.
        override fun books(filename: String, id: Int?): List<BookInfo> {
            val entry = catalogEntry(filename, id)
            if (id != null && entry != null && entry.id != id) return emptyList()
            return metadata.filter { b -> b.audioFiles.any { it.filename.equals(filename, true) } }
        }
        override fun book(filename: String, id: Int?) = books(filename, id).takeIf { it.map { b -> b.title }.distinct().size == 1 }
            ?.minByOrNull { it.article.toLong() }
        override fun coverBook(filename: String, id: Int?) = book(filename, id)
            ?: books(filename, id).sortedBy { it.article.toLong() }.firstOrNull { it.thumbUrl != null }
        override fun cover(book: BookInfo) = book.thumbUrl?.let(CoverArt::Remote)
        override fun coverOverride(filename: String) = overrides[filename.lowercase()]
        override fun publisherDetails(book: BookInfo) = pages[book.article]
    }

    private val catalog = listOf(farm, witch, logic, support)
    private fun snapshot(
        catalog: List<CatalogEntry> = this.catalog,
        profiles: List<PenProfile> = emptyList(),
        viewed: String? = profiles.firstOrNull()?.id,
        connected: Boolean = false,
        backups: List<RemovalBackup> = emptyList(),
        transfers: TransferQueueSnapshot = TransferQueueSnapshot(),
        languages: Set<CatalogLanguage> = CatalogLanguage.DEFAULT,
        cached: Map<String, Long> = emptyMap(),
        retention: AudioRetention = AudioRetention.TRANSFER_ONLY,
        family: List<CatalogEntry> = emptyList(),
    ) = LibrarySnapshot(
        catalog = catalog, profiles = profiles, viewedProfileId = viewed, penConnected = connected, family = family,
        backups = backups, cachedDownloads = cached, transfers = transfers, catalogLanguages = languages, audioRetention = retention,
    )

    private fun library(snapshot: LibrarySnapshot, lookup: TitleLookup = Lookup(snapshot.catalog)) = buildLibraryScreenModel(snapshot, lookup)
    private fun LibraryScreenModel.names(browse: LibraryBrowseState = LibraryBrowseState()) = visible(browse).map { it.filename }
    private fun transfer(id: Long, name: String, state: TransferState, entry: CatalogEntry? = null, percent: Int? = null) =
        TransferItem(id, "Install", entry?.cacheKey, name, name, "Blue", state, "Copying to pen", percent, audioId = entry?.id)

    // -------------------------------------------------------------------------------------------
    // Library list: no cap, view mode, filters, search, languages
    // -------------------------------------------------------------------------------------------

    @Test fun everyCatalogEntryIsVisibleWithNoEightyItemCap() {
        val big = (1..321).map { entry("Title_%03d.gme".format(it), it % 999 + 1) }
        val model = library(snapshot(catalog = big))
        assertTrue(model.catalogLoaded)
        assertEquals(321, model.items.size)
        assertEquals(321, model.visible(LibraryBrowseState(viewMode = LibraryViewMode.GRID)).size)
        assertEquals(321, model.visible(LibraryBrowseState(viewMode = LibraryViewMode.LIST)).size)
        assertEquals(321, model.items.map { it.key }.distinct().size)
        assertEquals("Title 001", model.items.first().title)
        assertEquals("Title 321", model.items.last().title)
    }

    @Test fun viewModeTogglesWithoutChangingQueryOrFilter() {
        val start = LibraryBrowseState(query = "farm", filter = LibraryFilter.BOOKS)
        assertEquals(LibraryViewMode.GRID, start.viewMode)
        val list = start.copy(viewMode = start.viewMode.toggled())
        assertEquals(LibraryViewMode.LIST, list.viewMode)
        assertEquals(LibraryViewMode.GRID, list.viewMode.toggled())
        assertEquals("farm", list.query)
        assertEquals(LibraryFilter.BOOKS, list.filter)
    }

    @Test fun emptyCatalogIsUnloaded() {
        val model = library(snapshot(catalog = emptyList()))
        assertFalse(model.catalogLoaded)
        assertTrue(model.items.isEmpty())
    }

    @Test fun filterChipsCoverOnPenGamesBooksQueuedAndBackups() {
        val pen = profile("a", "Blue", files = listOf(file("Bauernhof.gme", 101), file("Mondbasis.gme", 777)), additions = listOf(logic))
        val model = library(snapshot(profiles = listOf(pen), backups = listOf(backup("Hexenwald.gme", 202))))
        fun names(filter: LibraryFilter) = model.names(LibraryBrowseState(filter = filter)).toSet()

        assertEquals(setOf("Bauernhof.gme", "Hexenwald.gme", "Logik.gme", "WissenManage.gme", "Mondbasis.gme"), names(LibraryFilter.ALL))
        assertEquals(setOf("Bauernhof.gme", "Mondbasis.gme"), names(LibraryFilter.ON_PEN))
        assertEquals(setOf("Hexenwald.gme"), names(LibraryFilter.GAMES))
        assertEquals(setOf("Bauernhof.gme"), names(LibraryFilter.BOOKS))
        assertEquals(setOf("Logik.gme"), names(LibraryFilter.QUEUED))
        assertEquals(setOf("Hexenwald.gme"), names(LibraryFilter.BACKUPS))
        assertEquals(1, model.count(LibraryFilter.QUEUED))
        assertEquals(1, model.count(LibraryFilter.BACKUPS))

        val byName = model.items.associateBy { it.filename }
        assertEquals(LibraryStatus.ON_PEN, byName.getValue("Bauernhof.gme").status)
        assertEquals(LibraryStatus.QUEUED, byName.getValue("Logik.gme").status)
        assertEquals(LibraryStatus.BACKUP, byName.getValue("Hexenwald.gme").status)
        assertEquals(LibraryStatus.NONE, byName.getValue("WissenManage.gme").status)
        with(byName.getValue("Mondbasis.gme")) {
            assertEquals(ProductKind.CUSTOM, kind)
            assertNull(language)
            assertNull(entry)
            assertNull(quickAction)
        }
        assertEquals(ProductKind.GAME, byName.getValue("Hexenwald.gme").kind)
    }

    @Test fun searchMatchesPublisherTitleSeriesFilenameEditionsAndAudioId() {
        val model = library(snapshot())
        fun search(query: String) = model.names(LibraryBrowseState(query = query)).toSet()
        assertEquals(setOf("Bauernhof.gme"), search("farm LIFE"))
        assertEquals(setOf("Bauernhof.gme"), search("weshalb"))
        assertEquals(setOf("Bauernhof.gme"), search("bauernhof"))
        assertEquals(setOf("Hexenwald.gme"), search("202"))
        assertEquals(emptySet<String>(), search("20"))
        // Disagreeing edition titles fall back to the filename title but stay searchable.
        assertEquals(setOf("Logik.gme"), search("special"))
        assertEquals(setOf("Logik.gme"), search("pyramid"))
        assertEquals(emptySet<String>(), search("nothing like this"))
        assertEquals(setOf("Hexenwald.gme"), model.names(LibraryBrowseState(query = "witch", filter = LibraryFilter.GAMES)).toSet())
        assertEquals(emptySet<String>(), model.names(LibraryBrowseState(query = "witch", filter = LibraryFilter.BOOKS)).toSet())
    }

    @Test fun catalogLanguagesUseEntryProvenanceAndKeepUnlistedPenFiles() {
        val pen = profile("a", "Blue", files = listOf(file("Mondbasis.gme", 777)))
        val french = catalog.first()
        val provenance = catalog.associateWith { if (it == french) CatalogLanguage.FR else CatalogLanguage.DE }
        val frenchOnly = snapshot(profiles = listOf(pen), languages = setOf(CatalogLanguage.FR)).copy(
            entryLanguages = provenance,
            unavailableCatalogs = setOf(CatalogLanguage.DE, CatalogLanguage.FR),
        )
        val model = library(frenchOnly)
        assertEquals(CatalogLanguage.FR, model.items.single { it.filename == french.filename }.language)
        assertEquals(setOf(french.filename, "Mondbasis.gme"), model.names().toSet())
        assertEquals(setOf(CatalogLanguage.FR), model.unavailableCatalogs)

        val germanAndFrench = frenchOnly.copy(catalogLanguages = setOf(CatalogLanguage.DE, CatalogLanguage.FR))
        assertEquals(5, library(germanAndFrench).visible(LibraryBrowseState()).size)
        assertEquals(CatalogLanguage.DEFAULT, library(snapshot(languages = emptySet())).catalogLanguages)
    }

    @Test fun quickActionInstallsWhenConnectedAndQueuesWhenUnplugged() {
        val pen = profile("a", "Blue", files = listOf(file("Bauernhof.gme", 101)), additions = listOf(logic))
        val connected = library(snapshot(profiles = listOf(pen), connected = true)).items.associateBy { it.filename }
        assertNull(connected.getValue("Bauernhof.gme").quickAction)
        assertEquals(QuickAction.INSTALL, connected.getValue("Hexenwald.gme").quickAction)
        assertEquals(QuickAction.INSTALL, connected.getValue("Logik.gme").quickAction)

        val unplugged = library(snapshot(profiles = listOf(pen), connected = false)).items.associateBy { it.filename }
        assertEquals(QuickAction.QUEUE, unplugged.getValue("Hexenwald.gme").quickAction)
        assertNull(unplugged.getValue("Logik.gme").quickAction)

        assertNull(library(snapshot()).items.first().quickAction)

        val busy = TransferQueueSnapshot(active = transfer(1, "Hexenwald.gme", TransferState.RUNNING, witch))
        val transferring = library(snapshot(profiles = listOf(pen), connected = true, transfers = busy)).items.associateBy { it.filename }
        assertTrue(transferring.getValue("Hexenwald.gme").transferring)
        assertNull(transferring.getValue("Hexenwald.gme").quickAction)
    }

    @Test fun localCoverOverrideWinsOverPublisherArtwork() {
        val local = CoverArt.Local("/data/cover.jpg", 1)
        val model = library(snapshot(), Lookup(catalog, overrides = mapOf("bauernhof.gme" to local)))
        val byName = model.items.associateBy { it.filename }
        assertEquals(local, byName.getValue("Bauernhof.gme").cover)
        assertEquals(CoverArt.Remote("https://cdn.ravensburger.de/images/l2.jpg"), byName.getValue("Logik.gme").cover)
        assertNull(byName.getValue("Hexenwald.gme").cover)
    }

    // -------------------------------------------------------------------------------------------
    // Title Details
    // -------------------------------------------------------------------------------------------

    private fun detail(route: AppRoute.TitleDetail, snapshot: LibrarySnapshot, edition: Int? = null, lookup: TitleLookup = Lookup(snapshot.catalog)) =
        buildTitleDetailModel(route, snapshot, lookup, edition)

    @Test fun primaryActionFollowsConnectionQueueBackupAndTransfer() {
        val route = AppRoute.TitleDetail("Hexenwald.gme", 202)
        val pen = profile("a", "Blue")
        assertEquals(PrimaryTitleAction.INSTALL_NOW, detail(route, snapshot(profiles = listOf(pen), connected = true)).primaryAction)
        assertEquals(PrimaryTitleAction.QUEUE_FOR_PEN, detail(route, snapshot(profiles = listOf(pen))).primaryAction)

        val queued = pen.copy(additions = listOf(witch))
        assertEquals(PrimaryTitleAction.QUEUED_FOR_PEN, detail(route, snapshot(profiles = listOf(queued))).primaryAction)
        // Family selection counts for pens that use it.
        val familyPen = pen.copy(useFamily = true)
        assertEquals(PrimaryTitleAction.QUEUED_FOR_PEN, detail(route, snapshot(profiles = listOf(familyPen), family = listOf(witch))).primaryAction)

        val withBackup = snapshot(profiles = listOf(pen), connected = true, backups = listOf(backup("Hexenwald.gme", 202)))
        assertEquals(PrimaryTitleAction.RESTORE_OFFLINE, detail(route, withBackup).primaryAction)
        assertTrue(detail(route, withBackup).phoneCopies.canRestore)

        val installed = pen.copy(files = listOf(file("Hexenwald.gme", 202)))
        with(detail(route, snapshot(profiles = listOf(installed), connected = true))) {
            assertEquals(PrimaryTitleAction.INSTALLED, primaryAction)
            assertTrue(removable)
            assertFalse(protectedFile)
            assertEquals("Blue", penName)
        }
    }

    @Test fun activeAndWaitingTransfersRenderInline() {
        val route = AppRoute.TitleDetail("Hexenwald.gme", 202)
        val pen = profile("a", "Blue")
        val running = TransferQueueSnapshot(active = transfer(7, "Hexenwald.gme", TransferState.RUNNING, witch, percent = 42))
        with(detail(route, snapshot(profiles = listOf(pen), connected = true, transfers = running))) {
            assertEquals(PrimaryTitleAction.TRANSFERRING, primaryAction)
            assertEquals(InlineTransfer(7, "Install", "Copying to pen", 42, waiting = false, position = 0, target = "Blue"), transfer)
        }
        val waiting = TransferQueueSnapshot(
            active = transfer(1, "Bauernhof.gme", TransferState.RUNNING, farm),
            queued = listOf(transfer(2, "Logik.gme", TransferState.QUEUED, logic), transfer(3, "Hexenwald.gme", TransferState.QUEUED, witch)),
        )
        with(detail(route, snapshot(profiles = listOf(pen), connected = true, transfers = waiting)).transfer!!) {
            assertEquals(3L, id)
            assertTrue(this.waiting)
            assertEquals(2, position)
        }
        // Finished outcomes are not inline transfers.
        val done = TransferQueueSnapshot(recent = listOf(transfer(9, "Hexenwald.gme", TransferState.COMPLETED, witch)))
        assertNull(detail(route, snapshot(profiles = listOf(pen), connected = true, transfers = done)).transfer)
    }

    @Test fun supportFileIsProtectedFromRemoval() {
        val pen = profile("a", "Blue", files = listOf(file("WissenManage.gme", 14999)))
        with(detail(AppRoute.TitleDetail("WissenManage.gme", 14999), snapshot(profiles = listOf(pen), connected = true))) {
            assertEquals(PrimaryTitleAction.INSTALLED, primaryAction)
            assertFalse(removable)
            assertTrue(protectedFile)
            assertEquals(ProductKind.TITLE, kind)
        }
    }

    @Test fun multipleEditionsKeepTheFilenameTitleUntilTheUserChooses() {
        val route = AppRoute.TitleDetail("Logik.gme", 303)
        val pages = mapOf("20002" to PublisherDetails("9783473000000", 24, null, 1))
        val lookup = Lookup(catalog, pages = pages)
        val representative = detail(route, snapshot(), lookup = lookup)
        assertTrue(representative.hasMultipleEditions)
        assertTrue(representative.editionTitlesDisagree)
        assertEquals(listOf("20001", "20002"), representative.editions.map { it.article })
        assertEquals("Logik", representative.title)
        // The first image-bearing edition is the representative cover, but nothing is invented.
        assertEquals(1, representative.selectedEdition)
        assertEquals(CoverArt.Remote("https://cdn.ravensburger.de/images/l2.jpg"), representative.cover)
        assertNull(representative.description)
        assertEquals("9783473000000", representative.editions[1].isbn)
        assertEquals(24, representative.editions[1].pages)

        val chosen = detail(route, snapshot(), edition = 0, lookup = lookup)
        assertEquals(0, chosen.selectedEdition)
        assertEquals("Logik", chosen.title)
        assertEquals("First edition.", chosen.description)
        assertNull(chosen.cover)
        // Out-of-range choices fall back to the representative edition.
        assertEquals(1, detail(route, snapshot(), edition = 9, lookup = lookup).selectedEdition)
    }

    @Test fun singleEditionShowsPublisherDetailsAndLocalPhotoOnlyWhenUnmatched() {
        val farmDetail = detail(AppRoute.TitleDetail("Bauernhof.gme", 101), snapshot())
        assertEquals("Farm life", farmDetail.title)
        assertEquals("Animals on the farm.", farmDetail.description)
        assertEquals(4, farmDetail.ageFrom)
        assertFalse(farmDetail.hasMultipleEditions)
        assertFalse(farmDetail.canChooseLocalCover)
        assertEquals(ProductKind.BOOK, farmDetail.kind)

        val witchDetail = detail(AppRoute.TitleDetail("Hexenwald.gme", 202), snapshot())
        assertTrue(witchDetail.canChooseLocalCover)
        assertFalse(witchDetail.hasLocalCover)

        val local = CoverArt.Local("/data/x.jpg", 3)
        val overridden = detail(AppRoute.TitleDetail("Hexenwald.gme", 202), snapshot(), lookup = Lookup(catalog, overrides = mapOf("hexenwald.gme" to local)))
        assertEquals(local, overridden.cover)
        assertTrue(overridden.hasLocalCover)
        assertTrue(overridden.canChooseLocalCover)
    }

    @Test fun customFileReusingACatalogFilenameStaysCustom() {
        val pen = profile("a", "Blue", files = listOf(file("Bauernhof.gme", 555)))
        val customBackup = backup("Bauernhof.gme", 555)
        val running = transfer(7, "Bauernhof.gme", TransferState.RUNNING, farm)
        val snapshot = snapshot(profiles = listOf(pen), connected = true, backups = listOf(customBackup),
            transfers = TransferQueueSnapshot(active = running))
        val customRoute = AppRoute.TitleDetail("Bauernhof.gme", 555)
        val publisherRoute = AppRoute.TitleDetail("Bauernhof.gme", 101)
        val items = library(snapshot).items
        with(items.single { it.route == customRoute }) {
            assertTrue(onPen)
            assertTrue(hasBackup)
            assertFalse(transferring)
            assertEquals("Bauernhof", title)
            assertNull(cover)
        }
        with(items.single { it.route == publisherRoute }) {
            assertFalse(onPen)
            assertFalse(hasBackup)
            assertTrue(transferring)
        }
        with(detail(customRoute, snapshot)) {
            assertNull(entry)
            assertEquals(555, audioId)
            assertEquals(PrimaryTitleAction.INSTALLED, primaryAction)
            assertFalse(canInstall)
            assertEquals(ProductKind.CUSTOM, kind)
            assertNull(cover)
            assertNull(description)
            assertNull(transfer)
        }
        with(detail(publisherRoute, snapshot)) {
            assertEquals(101, audioId)
            assertEquals("Farm life", title)
            assertNull(installedFile)
            assertFalse(removable)
            assertTrue(filenameConflict)
            assertNull(phoneCopies.backup)
            assertEquals(7L, transfer?.id)
        }
        val moon = detail(AppRoute.TitleDetail("Mondbasis.gme", 777), snapshot(profiles = listOf(profile("a", "Blue")), connected = true))
        assertEquals(PrimaryTitleAction.INSTALL_NOW, moon.primaryAction)
        assertFalse(moon.canInstall)
        assertTrue(moon.canChooseLocalCover)
    }

    @Test fun multiPenOptionsAppearOnlyWithASecondPen() {
        val route = AppRoute.TitleDetail("Hexenwald.gme", 202)
        val blue = profile("a", "Blue", files = listOf(file("Hexenwald.gme", 202)))
        val green = profile("b", "Green")
        val single = detail(route, snapshot(profiles = listOf(blue), connected = true))
        assertFalse(single.showMultiPenControls)
        assertTrue(single.penOptions.isEmpty())

        val two = detail(route, snapshot(profiles = listOf(blue, green), connected = true))
        assertTrue(two.showMultiPenControls)
        assertEquals(listOf("a", "b"), two.penOptions.map { it.profileId })
        assertTrue(two.penOptions[0].installed)
        assertFalse(two.penOptions[1].selected)
        assertFalse(two.allPensChecked)

        val both = detail(route, snapshot(profiles = listOf(blue, green.copy(additions = listOf(witch))), connected = true))
        assertTrue(both.allPensChecked)
        assertFalse(both.allPensSelected)
    }

    @Test fun phoneCopiesReflectDownloadsBackupsAndRetention() {
        val route = AppRoute.TitleDetail("Hexenwald.gme", 202)
        val pen = profile("a", "Blue")
        val keep = detail(route, snapshot(profiles = listOf(pen), retention = AudioRetention.KEEP))
        assertTrue(keep.phoneCopies.canSaveDownload)
        assertFalse(keep.phoneCopies.any)

        val transferOnly = detail(route, snapshot(profiles = listOf(pen), retention = AudioRetention.TRANSFER_ONLY))
        assertFalse(transferOnly.phoneCopies.canSaveDownload)

        val cached = detail(route, snapshot(profiles = listOf(pen), cached = mapOf(witch.cacheKey to witch.size), retention = AudioRetention.KEEP))
        assertEquals(witch.size, cached.phoneCopies.downloadBytes)
        assertFalse(cached.phoneCopies.canSaveDownload)
        // A partial download (wrong length) is not a phone copy.
        assertNull(detail(route, snapshot(profiles = listOf(pen), cached = mapOf(witch.cacheKey to 5L))).phoneCopies.downloadBytes)

        val mine = backup("Hexenwald.gme", 202, key = "serial:a")
        val other = backup("Hexenwald.gme", 202, key = "serial:z")
        val withBackups = detail(route, snapshot(profiles = listOf(pen), backups = listOf(other, mine)))
        assertEquals(mine, withBackups.phoneCopies.backup)
        assertFalse("restoring needs a connected pen", withBackups.phoneCopies.canRestore)
    }

    @Test fun spaceCheckUsesTheViewedPensFreeBytes() {
        val route = AppRoute.TitleDetail("Hexenwald.gme", 202)
        assertEquals(false, detail(route, snapshot(profiles = listOf(profile("a", "Blue", free = 40 * mb)), connected = true)).fitsOnPen)
        assertEquals(true, detail(route, snapshot(profiles = listOf(profile("a", "Blue", free = 400 * mb)), connected = true)).fitsOnPen)
        assertNull(detail(route, snapshot(profiles = listOf(profile("a", "Blue", free = null)), connected = true)).fitsOnPen)
    }

    // -------------------------------------------------------------------------------------------
    // Local cover overrides
    // -------------------------------------------------------------------------------------------

    /** Output size scales with dimension × quality so bounds handling is observable. */
    private class FakeCodec : CoverPhotoCodec {
        val calls = mutableListOf<Pair<Int, Int>>()
        override fun encode(source: File, maxDimension: Int, quality: Int): ByteArray {
            require(source.inputStream().use { it.read() } == 'I'.code) { "not an image" }
            calls += maxDimension to quality
            return ByteArray(maxDimension * quality) { 7 }
        }
    }

    private fun image(size: Int = 1000) = ByteArray(size) { if (it == 0) 'I'.code.toByte() else 1 }

    @Test fun coverOverrideRoundTripIsKeyedByNormalizedFilenameHash() {
        val dir = File(temp.root, "cover-overrides")
        val overrides = CoverOverrides(dir, FakeCodec())
        overrides.load()
        assertNull(overrides.overrideFile("Mondbasis.gme"))
        val revision = overrides.revision.value

        val stored = overrides.setOverride("Mondbasis.gme", ByteArrayInputStream(image()))
        assertEquals(dir.canonicalFile, stored.canonicalFile.parentFile)
        assertTrue(stored.name.matches(Regex("[0-9a-f]{64}\\.jpg")))
        assertFalse(stored.name.contains("Mondbasis", ignoreCase = true))
        assertEquals(stored, overrides.overrideFile("  mondbasis.GME "))
        assertTrue(overrides.hasOverride("MONDBASIS.gme"))
        assertNotEquals(revision, overrides.revision.value)
        assertEquals(720 * 85, stored.length().toInt())
        val firstStamp = overrides.overridePhoto("Mondbasis.gme")!!.second
        val firstModified = stored.lastModified()
        overrides.setOverride("Mondbasis.gme", ByteArrayInputStream(image()))
        assertTrue(stored.setLastModified(firstModified))
        assertNotEquals(firstStamp, overrides.overridePhoto("Mondbasis.gme")!!.second)

        // A reloaded store finds it again; an unrelated title has none.
        val reloaded = CoverOverrides(dir, FakeCodec()).apply { load() }
        assertEquals(stored, reloaded.overrideFile("Mondbasis.gme"))
        assertNull(reloaded.overrideFile("Bauernhof.gme"))

        // Path-like names never escape the directory.
        val sneaky = overrides.setOverride("../../evil.gme", ByteArrayInputStream(image()))
        assertEquals(dir.canonicalFile, sneaky.canonicalFile.parentFile)
    }

    @Test fun coverOverridesStayWithinDimensionAndByteBounds() {
        val codec = FakeCodec()
        val overrides = CoverOverrides(File(temp.root, "covers"), codec, maxDimension = 720, maxBytes = 20_000)
        val stored = overrides.setOverride("Big.gme", ByteArrayInputStream(image()))
        assertTrue(stored.length() <= 20_000)
        assertEquals(360 to 55, codec.calls.last())
        assertTrue(codec.calls.all { (dimension, _) -> dimension <= 720 })

        val tiny = CoverOverrides(File(temp.root, "tiny"), FakeCodec(), maxBytes = 100)
        try { tiny.setOverride("Big.gme", ByteArrayInputStream(image())); fail("expected too large") } catch (_: IllegalStateException) {}
        assertNull(tiny.overrideFile("Big.gme"))

        val limited = CoverOverrides(File(temp.root, "limited"), FakeCodec(), maxInputBytes = 500)
        try { limited.setOverride("Big.gme", ByteArrayInputStream(image(501))); fail("expected input cap") } catch (_: IllegalArgumentException) {}
        try { limited.setOverride("Big.gme", ByteArrayInputStream(ByteArray(0))); fail("expected empty input") } catch (_: IllegalArgumentException) {}
        try { limited.setOverride("Big.gme", ByteArrayInputStream("not an image".toByteArray())); fail("expected decode failure") } catch (_: IllegalArgumentException) {}
        assertNull(limited.overrideFile("Big.gme"))
        assertTrue(File(temp.root, "limited").listFiles().orEmpty().isEmpty())

        limited.setOverride("Big.gme", ByteArrayInputStream(image(500)))
        val before = limited.overridePhoto("Big.gme")!!
        val original = before.first.readBytes()
        val tooLong = ByteArrayInputStream(image(10_000))
        try { limited.setOverride("Big.gme", tooLong); fail("expected input cap") } catch (_: IllegalArgumentException) {}
        assertEquals(10_000 - 501, tooLong.available())
        assertEquals(before, limited.overridePhoto("Big.gme"))
        assertTrue(original.contentEquals(before.first.readBytes()))
        assertEquals(listOf(before.first), before.first.parentFile?.listFiles()?.toList())
    }

    @Test fun removingAnOverrideTouchesNothingElse() {
        val root = temp.newFolder("files")
        val downloads = File(root, "downloads").apply { mkdirs() }
        val backups = File(root, "pen-backups/one").apply { mkdirs() }
        val download = File(downloads, "abc.gme").apply { writeText("audio") }
        val backupFile = File(backups, "content.gme").apply { writeText("backup") }
        val overrides = CoverOverrides(File(root, "cover-overrides"), FakeCodec())
        val moon = overrides.setOverride("Mondbasis.gme", ByteArrayInputStream(image()))
        val farm = overrides.setOverride("Bauernhof.gme", ByteArrayInputStream(image()))

        assertTrue(overrides.removeOverride("MONDBASIS.GME"))
        assertFalse(moon.exists())
        assertNull(overrides.overrideFile("Mondbasis.gme"))
        assertFalse(overrides.removeOverride("Mondbasis.gme"))
        assertTrue(farm.exists())
        assertNotNull(overrides.overrideFile("Bauernhof.gme"))
        assertEquals("audio", download.readText())
        assertEquals("backup", backupFile.readText())
    }

    @Test fun loadRemovesInterruptedWrites() {
        val dir = File(temp.root, "cover-overrides").apply { mkdirs() }
        val partial = File(dir, "0".repeat(64) + ".jpg.part").apply { writeText("x") }
        val stray = File(dir, "notes.txt").apply { writeText("x") }
        val overrides = CoverOverrides(dir, FakeCodec())
        overrides.load()
        assertFalse(partial.exists())
        assertTrue("unrelated files are never deleted", stray.exists())
    }

    @Test fun titleDetailsExplainsAPenLanguageMismatch() {
        val french = entry("A_la_decouverte_de_la_musique.gme", 274)
        val german = entry("Entdecke_die_Musik.gme", 275)
        val languages = mapOf(french to CatalogLanguage.FR, german to CatalogLanguage.DE)
        fun pen(language: String?) = profile("a", "Blue").let { it.copy(identity = it.identity.copy(language = language)) }
        fun note(route: CatalogEntry, language: String?, connected: Boolean = true, adapt: Boolean = true) = detail(
            AppRoute.TitleDetail(route.filename, route.id),
            snapshot(catalog = listOf(french, german), profiles = listOf(pen(language)), connected = connected)
                .copy(entryLanguages = languages, adaptForeignLanguageAudio = adapt),
        ).languageNote

        assertEquals(TitleLanguageNote(CatalogLanguage.FR, "GERMAN", adapted = true), note(french, "GERMAN"))
        assertEquals(TitleLanguageNote(CatalogLanguage.FR, "GERMAN", adapted = false), note(french, "GERMAN", adapt = false))
        assertEquals(TitleLanguageNote(CatalogLanguage.DE, "ITALIAN", adapted = true), note(german, "ITALIAN"))
        // Same language, unknown pen language, no connected pen, or no catalog language: nothing to say.
        assertNull(note(german, "GERMAN"))
        assertNull(note(german, "DE"))
        assertNull(note(french, null))
        assertNull(note(french, ""))
        assertNull(note(french, "GERMAN", connected = false))
        assertNull(detail(AppRoute.TitleDetail(french.filename, french.id),
            snapshot(catalog = listOf(french), profiles = listOf(pen("GERMAN")), connected = true)).languageNote)
    }

    // -------------------------------------------------------------------------------------------
    // Per-book audio language variants and the safe switch
    // -------------------------------------------------------------------------------------------

    private val deMusic = entry("Wir_entdecken_die_Musik.gme", 274)
    private val frMusic = entry("A_la_decouverte_de_la_musique.gme", 274)
    private val nlMusic = entry("Wij_ontdekken_de_muziek.gme", 274)
    private val deFigure1 = entry("Spielfiguren_Bauernhof.gme", 53)
    private val deFigure2 = entry("Spielfiguren_Zoo.gme", 53)
    private val frFigure = entry("Figurines_Ferme.gme", 53)
    private val allLanguages = linkedMapOf(
        deMusic to CatalogLanguage.DE, deFigure1 to CatalogLanguage.DE, deFigure2 to CatalogLanguage.DE,
        frMusic to CatalogLanguage.FR, frFigure to CatalogLanguage.FR, nlMusic to CatalogLanguage.NL,
    )

    /** German is browsed; French and Dutch are only cached in the background. */
    private fun variantSnapshot(files: List<SavedPenFile>, connected: Boolean = true, penLanguage: String? = "GERMAN",
                                free: Long? = 2_000 * mb, adapt: Boolean = true, demo: Boolean = false) =
        snapshot(
            catalog = listOf(deMusic, deFigure1, deFigure2),
            profiles = listOf(profile("a", "Blue", files, free = free).let { it.copy(identity = it.identity.copy(language = penLanguage)) }),
            connected = connected,
        ).copy(
            entryLanguages = mapOf(deMusic to CatalogLanguage.DE, deFigure1 to CatalogLanguage.DE, deFigure2 to CatalogLanguage.DE),
            cachedCatalog = allLanguages.keys.toList(), cachedEntryLanguages = allLanguages,
            cachedCatalogsByLanguage = allLanguages.entries.groupBy({ it.value }, { it.key }),
            adaptForeignLanguageAudio = adapt, demoMode = demo,
        )

    private fun route(entry: CatalogEntry) = AppRoute.TitleDetail(entry.filename, entry.id)

    @Test fun titleDetailsListsOneToOneLanguagesEvenFromInactiveCatalogs() {
        val germanOnPen = file(deMusic.filename, 274)
        val model = detail(route(frMusic), variantSnapshot(listOf(germanOnPen)))

        // The French entry resolves from the background cache although only German is browsed.
        assertEquals(frMusic, model.entry)
        assertEquals(listOf(CatalogLanguage.DE, CatalogLanguage.FR, CatalogLanguage.NL), model.languageVariants.map { it.language })
        assertEquals(listOf(false, true, false), model.languageVariants.map { it.current })
        assertEquals(listOf(true, false, false), model.languageVariants.map { it.onPen })
        assertEquals(route(nlMusic), model.languageVariants.last().route)
        assertEquals("À la découverte de la musique", model.languageVariants[1].title)
        assertEquals(CoverArt.Remote("https://cdn.ravensburger.de/images/music-fr.jpg"), model.languageVariants[1].cover)
        assertEquals(TitleLanguageNote(CatalogLanguage.FR, "GERMAN", adapted = true), model.languageNote)

        // Multi-file companion sets (ID 53) never get a language switcher.
        assertTrue(detail(route(frFigure), variantSnapshot(emptyList())).languageVariants.isEmpty())
        assertTrue(detail(route(deFigure1), variantSnapshot(emptyList())).languageVariants.isEmpty())
        // Demo mode never discovers variants.
        assertTrue(detail(route(frMusic), variantSnapshot(listOf(germanOnPen), demo = true)).languageVariants.isEmpty())
    }

    @Test fun anotherLanguageOnTheConnectedPenTurnsPutOnPenIntoASafeSwitch() {
        val germanOnPen = file(deMusic.filename, 274, size = 30 * mb)
        val model = detail(route(frMusic), variantSnapshot(listOf(germanOnPen)))
        assertEquals(PrimaryTitleAction.INSTALL_NOW, model.primaryAction)
        assertEquals(OtherLanguageOnPen(germanOnPen, CatalogLanguage.DE), model.otherLanguageOnPen)
        assertEquals(LanguageSwitchOffer(OtherLanguageOnPen(germanOnPen, CatalogLanguage.DE), CatalogLanguage.FR, adapted = true, fits = true),
            model.languageSwitch)

        // Adaptation off, or a pen that already speaks the new language: no adaptation note.
        assertEquals(false, detail(route(frMusic), variantSnapshot(listOf(germanOnPen), adapt = false)).languageSwitch?.adapted)
        assertEquals(false, detail(route(frMusic), variantSnapshot(listOf(germanOnPen), penLanguage = "FRENCH")).languageSwitch?.adapted)
        // Space counts the freed bytes of the old language (40 MB new, 30 MB freed, 1 MiB margin).
        assertEquals(true, detail(route(frMusic), variantSnapshot(listOf(germanOnPen), free = 10 * mb + 1_048_576)).languageSwitch?.fits)
        assertEquals(false, detail(route(frMusic), variantSnapshot(listOf(germanOnPen), free = 10 * mb + 1_048_575)).languageSwitch?.fits)
        assertNull(detail(route(frMusic), variantSnapshot(listOf(germanOnPen), free = null)).languageSwitch?.fits)

        // Unplugged: the other language is known from the saved inventory but no switch is offered.
        val unplugged = detail(route(frMusic), variantSnapshot(listOf(germanOnPen), connected = false))
        assertEquals(OtherLanguageOnPen(germanOnPen, CatalogLanguage.DE), unplugged.otherLanguageOnPen)
        assertNull(unplugged.languageSwitch)
        assertNull(detail(route(frMusic), variantSnapshot(listOf(germanOnPen), demo = true)).languageSwitch)

        // The installed language itself, or nothing of this book on the pen: plain actions.
        val installed = detail(route(deMusic), variantSnapshot(listOf(germanOnPen)))
        assertEquals(PrimaryTitleAction.INSTALLED, installed.primaryAction)
        assertNull(installed.otherLanguageOnPen)
        assertNull(installed.languageSwitch)
        assertNull(detail(route(frMusic), variantSnapshot(emptyList())).languageSwitch)
        // Two files with the audio ID (an unrelated companion) never offer a switch.
        assertNull(detail(route(frMusic), variantSnapshot(listOf(germanOnPen, file("Extra.gme", 274)))).languageSwitch)
    }

    @Test fun aBackupOfThisLanguageCannotBeRestoredBesideAnotherLanguageOnThePen() {
        val germanOnPen = file(deMusic.filename, 274, size = 30 * mb)
        val frenchBackup = backup(frMusic.filename, 274, size = frMusic.size)
        val model = detail(route(frMusic), variantSnapshot(listOf(germanOnPen)).copy(backups = listOf(frenchBackup)))

        assertEquals(PrimaryTitleAction.RESTORE_OFFLINE, model.primaryAction)
        assertEquals(frenchBackup, model.phoneCopies.backup)
        assertNotNull(model.otherLanguageOnPen)
        // Phone copies → Restore backup would put French beside German: only the switch writes.
        assertFalse(model.phoneCopies.canRestore)
        assertNotNull(model.languageSwitch)

        // Without another language on the pen the backup restores as before.
        assertTrue(detail(route(frMusic), variantSnapshot(emptyList()).copy(backups = listOf(frenchBackup))).phoneCopies.canRestore)
    }

    @Test fun anUnlistedFileWithTheSameAudioIdIsNeverOfferedAsALanguageSwitch() {
        // The family's own `MyBook.gme` reuses ID 274 with a German header but is no catalog variant.
        val custom = file("MyBook.gme", 274).copy(language = "GERMAN")
        val model = detail(route(frMusic), variantSnapshot(listOf(custom)))
        assertNull(model.otherLanguageOnPen)
        assertNull(model.languageSwitch)
        // The Library card keeps its usual quick action rather than treating it as a variant.
        val snapshot = variantSnapshot(listOf(custom)).copy(
            catalog = listOf(deMusic, frMusic),
            entryLanguages = mapOf(deMusic to CatalogLanguage.DE, frMusic to CatalogLanguage.FR),
            catalogLanguages = setOf(CatalogLanguage.DE, CatalogLanguage.FR),
            backups = listOf(backup("Private.gme", 274)),
        )
        val items = library(snapshot).items.filter { it.audioId == 274 }
        assertEquals(setOf(deMusic.filename, custom.name, "Private.gme"), items.map { it.filename }.toSet())
        assertTrue(items.single { it.filename == "Private.gme" }.hasBackup)
        assertFalse(items.single { it.entry == deMusic }.hasBackup)
        assertNotNull(items.single { it.entry == deMusic }.quickAction)
        val customItem = items.single { it.filename == custom.name }
        assertTrue(customItem.onPen)
        assertNull(customItem.installedLanguage)
        assertNull(customItem.entry)
    }

    @Test fun switchedBookUsesOneCardForBothLanguagesTheBackupAndTheInstalledRoute() {
        val french = file(frMusic.filename, 274)
        val germanBackup = backup(deMusic.filename, 274)
        val inactiveFrenchBackup = backup(frMusic.filename, 274)
        val snapshot = variantSnapshot(listOf(french)).copy(backups = listOf(germanBackup, inactiveFrenchBackup))
        val model = library(snapshot)
        val item = model.items.single { it.audioId == 274 }
        assertEquals("Wir entdecken die Musik", item.title)
        assertEquals(deMusic.filename, item.filename)
        assertEquals(CoverArt.Remote("https://cdn.ravensburger.de/images/music-de.jpg"), item.cover)
        assertEquals(LibraryStatus.ON_PEN, item.status)
        assertTrue(item.hasBackup)
        assertEquals(CatalogLanguage.FR, item.installedLanguage)
        assertEquals(route(frMusic), item.route)
        assertEquals(PrimaryTitleAction.INSTALLED, detail(item.route, snapshot).primaryAction)
        for (query in listOf("entdecken", "musik", "découverte", "decouvertes", "musique", "274", "Entdeckerreihe")) {
            assertEquals(listOf(item), model.visible(LibraryBrowseState(query = query)))
        }

        val penHome = buildPenScreenModel(snapshot.profiles, snapshot.viewedProfileId, snapshot.viewed?.identity?.key,
            null, emptyList(), emptySet(), Lookup(snapshot.cachedCatalog),
            cachedCatalogsByLanguage = snapshot.cachedCatalogsByLanguage)
        assertTrue(penHome.titles.single().matches("entdecken"))
        assertEquals(route(frMusic), penHome.titles.single().route)
    }

    @Test fun multipleInstalledVariantsRemainSeparateEvenWhenOnlyGermanIsBrowsed() {
        val deOnly = variantSnapshot(listOf(file(deMusic.filename, 274), file(frMusic.filename, 274)))
        val allThree = deOnly.copy(
            catalog = listOf(deMusic, frMusic, nlMusic),
            entryLanguages = allLanguages,
            catalogLanguages = setOf(CatalogLanguage.DE, CatalogLanguage.FR, CatalogLanguage.NL),
        )
        for (snapshot in listOf(deOnly, allThree)) {
            val model = library(snapshot)
            val installedRoutes = setOf(route(deMusic), route(frMusic))
            assertEquals(installedRoutes, model.visible(LibraryBrowseState())
                .filter { it.audioId == 274 && it.onPen }.map { it.route }.toSet())
            val onPen = model.visible(LibraryBrowseState(filter = LibraryFilter.ON_PEN))
            assertEquals(2, onPen.size)
            assertEquals(installedRoutes, onPen.map { it.route }.toSet())
        }
        assertNull(library(allThree).items.single { it.filename == nlMusic.filename }.quickAction)
    }

    @Test fun accentInsensitiveSearchFindsTheUnaccentedFilenameWithoutPublisherMetadata() {
        val snapshot = variantSnapshot(listOf(file(frMusic.filename, 274)))
        val model = library(snapshot, Lookup(snapshot.cachedCatalog, metadata = emptyList()))
        for (query in listOf("découverte", "DECOUVERTE", "de\u0301couverte")) {
            assertEquals(listOf(route(frMusic)), model.visible(LibraryBrowseState(query = query)).map { it.route })
        }
    }

    @Test fun displayVariantFollowsUiLanguageThenPenThenFeedOrder() {
        val files = listOf(file(frMusic.filename, 274))
        fun item(ui: String, pen: String?, active: Set<CatalogLanguage>): LibraryItem {
            val snapshot = variantSnapshot(files, penLanguage = pen).copy(
                catalog = allLanguages.filterValues { it in active }.keys.toList(),
                catalogLanguages = active,
                uiLanguageTag = ui,
            )
            return library(snapshot).items.single { it.audioId == 274 }
        }

        val both = setOf(CatalogLanguage.DE, CatalogLanguage.FR)
        val french = item("fr-CA", "GERMAN", both)
        assertEquals("À la découverte de la musique", french.title)
        assertEquals(CatalogLanguage.FR, french.language)
        assertEquals(CoverArt.Remote("https://cdn.ravensburger.de/images/music-fr.jpg"), french.cover)
        assertEquals(listOf(french), filterLibraryItems(listOf(french), "", LibraryFilter.ALL, setOf(CatalogLanguage.DE)))
        assertEquals(CatalogLanguage.NL, item("ru", "DUTCH", both + CatalogLanguage.NL).language)
        assertEquals(CatalogLanguage.DE, item("en", null, both).language)
        assertEquals(CatalogLanguage.FR, item("ru", null, setOf(CatalogLanguage.NL, CatalogLanguage.FR)).language)
    }

    @Test fun inactiveBookAppearsOnlyWithAnInstalledVariantOrBackup() {
        val backup = backup(deMusic.filename, 274)
        val snapshot = variantSnapshot(emptyList()).copy(catalog = emptyList(), catalogLanguages = setOf(CatalogLanguage.IT))
        assertTrue(library(snapshot).items.isEmpty())
        val backedUp = library(snapshot.copy(backups = listOf(backup))).visible(LibraryBrowseState()).single()
        assertNull(backedUp.language)
        assertEquals(LibraryStatus.BACKUP, backedUp.status)
        assertEquals(route(deMusic), backedUp.route)

        val french = file(frMusic.filename, 274)
        val installed = library(snapshot.copy(profiles = listOf(snapshot.viewed!!.copy(files = listOf(french))),
            backups = listOf(backup))).visible(LibraryBrowseState()).single()
        assertNull(installed.language)
        assertEquals(frMusic.filename, installed.filename)
        assertEquals(route(frMusic), installed.route)
        assertTrue(installed.hasBackup)
    }

    @Test fun singleQueuedVariantSuppliesTheRouteAndTransfersIncludeAllVariants() {
        val snapshot = variantSnapshot(emptyList(), connected = false)
        val profile = snapshot.viewed!!.copy(additions = listOf(frMusic))
        val queued = library(snapshot.copy(profiles = listOf(profile))).items.single { it.audioId == 274 }
        assertTrue(queued.queued)
        assertEquals(route(frMusic), queued.route)
        assertNull(queued.quickAction)
        val active = transfer(1, nlMusic.filename, TransferState.RUNNING, entry = nlMusic)
        val transferring = library(snapshot.copy(profiles = listOf(profile.copy(additions = listOf(deMusic, frMusic))),
            transfers = TransferQueueSnapshot(active = active))).items.single { it.audioId == 274 }
        assertTrue(transferring.transferring)
        assertEquals(route(deMusic), transferring.route)
        assertNull(transferring.quickAction)
    }

    @Test fun companionAndSupportFilesStaySeparateFromOtherFilesWithTheSameId() {
        val otherSupport = entry("FrenchSupport.gme", 14999)
        val snapshot = variantSnapshot(listOf(file(frFigure.filename, 53), file(otherSupport.filename, 14999))).copy(
            catalog = listOf(deFigure1, deFigure2, support),
            backups = listOf(backup("Private.gme", 274)),
            cachedCatalogsByLanguage = mapOf(
                CatalogLanguage.DE to listOf(deFigure1, deFigure2, support),
                CatalogLanguage.FR to listOf(frFigure, otherSupport),
            ),
        )
        val itemsById = library(snapshot).items.groupBy { it.audioId }
        assertEquals(setOf(deFigure1.filename, deFigure2.filename, frFigure.filename), itemsById[53]?.map { it.filename }?.toSet())
        assertEquals(setOf(support.filename, otherSupport.filename), itemsById[14999]?.map { it.filename }?.toSet())
        assertEquals("Private.gme", itemsById[274]?.single()?.filename)
    }

    @Test fun libraryCardsHideQuickInstallBesideAnotherLanguageAndShowLanguageTags() {
        val snapshot = variantSnapshot(listOf(file(frMusic.filename, 274))).copy(
            catalog = listOf(deMusic, frMusic, farm),
            entryLanguages = mapOf(deMusic to CatalogLanguage.DE, frMusic to CatalogLanguage.FR, farm to CatalogLanguage.DE),
            catalogLanguages = setOf(CatalogLanguage.DE, CatalogLanguage.FR),
        )
        val model = library(snapshot)
        val german = model.items.single { it.filename == deMusic.filename }
        assertNull("installing German beside French would share one audio ID", german.quickAction)
        assertEquals(QuickAction.INSTALL, model.items.single { it.filename == farm.filename }.quickAction)
        assertTrue(model.showLanguageTags)
        assertEquals(CatalogLanguage.DE, german.language)
        assertFalse(library(snapshot.copy(catalogLanguages = setOf(CatalogLanguage.DE))).showLanguageTags)
    }
}
