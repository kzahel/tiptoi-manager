package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class RepositoryTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun libraryPublishesTheDemoOverlayAndRestoresTheCachedCatalog() {
        val files = temporary.newFolder()
        val metadataDir = temporary.newFolder()
        File(files, "catalog.csv").writeText("53,1,https://cdn.ravensburger.de/db/applications/Book.gme,Book.gme,64")
        File(metadataDir, "catalog.json").writeText("""{"products":[
            {"id":"10001","name":"Published title","gameFiles":[{"id":"53","fileName":"Book.gme"}]},
            {"id":"10002","name":"Another book","gameFiles":[{"id":"53","fileName":"Companion.gme"}]}
        ]}""")
        val library = LibraryStore(files, BookMetadataStore(metadataDir, "", ""))
        val observations = mutableListOf<LibraryState>()
        library.state.addListener { observations.add(it) }

        library.load()
        val entry = library.catalog.single()
        assertEquals(entry, library.catalogEntry("book.GME", 53))
        assertEquals("Published title", library.title(entry))
        // An observed header ID that contradicts the CSV entry for this filename is a conflict.
        assertNull(library.book(entry.filename, 54))
        assertEquals("Published title", library.book(entry.filename, null)?.title)
        assertNull(library.book("Missing.gme", 53))

        val book = library.books(entry.filename, 53).single()
        assertTrue(library.beginPublisherDetails(book))
        assertFalse(library.beginPublisherDetails(book))
        assertEquals(setOf(book.article), library.state.value.pendingPublisherPages)
        library.endPublisherDetails(book)
        assertTrue(library.state.value.pendingPublisherPages.isEmpty())

        library.setDemo(true)
        assertEquals(DemoLibrary.entries, library.catalog)
        val sample = library.catalog.first()
        assertNotNull(library.book(sample.filename, sample.id))
        assertFalse(library.beginPublisherDetails(book))
        library.setDemo(false)
        assertEquals(listOf(entry), library.catalog)
        assertEquals(listOf(false, false, false, true, false), observations.map { it.demoMode })
    }

    private fun libraryWith(products: String, csv: String? = null): LibraryStore {
        val metadataDir = temporary.newFolder()
        File(metadataDir, "catalog.json").writeText("""{"products":[$products]}""")
        val files = temporary.newFolder()
        csv?.let { File(files, "catalog.csv").writeText(it) }
        return LibraryStore(files, BookMetadataStore(metadataDir)).apply { load() }
    }

    private fun image(article: String) =
        """"images":[{"dimension":"210","url":"https://ravensburger.cloud/images/produktseiten/210/$article.jpg"}]"""

    @Test fun excludesSupportContentFromMetadata() {
        val library = libraryWith("""
            {"id":"1","name":"Manager",${image("1")},"gameFiles":[{"id":"900","fileName":"WissenManage.gme"}]},
            {"id":"2","name":"Book",${image("2")},"gameFiles":[{"id":"901","fileName":"Book.gme"}]}""")
        assertTrue(library.books("wissenmanage.GME", null).isEmpty())
        assertNull(library.coverBook("WissenManage.gme", 1234))
        assertTrue(library.books("Book.gme", 14999).isEmpty())
        assertNull(library.coverBook("Book.gme", 14999))
        assertEquals("Book", library.book("Book.gme", null)?.title)
    }

    @Test fun supportHeaderUnderABookFilenameGetsNoMetadata() {
        val library = libraryWith("""{"id":"49230","name":"Die Jahreszeiten",${image("49230")},
            "gameFiles":[{"id":"459","fileName":"Suchen_und_Entdecken_Die_Jahreszeiten.gme"}]}""",
            "248,20250813,https://cdn.ravensburger.de/db/applications/Suchen_und_Entdecken_Die_Jahreszeiten.gme,Suchen_und_Entdecken_Die_Jahreszeiten,64")
        val name = "Suchen_und_Entdecken_Die_Jahreszeiten.gme"
        assertEquals("49230", library.book(name, 248)?.article)
        // A pen file whose header reports the shared support ID must not borrow the book's metadata.
        assertTrue(library.books(name, 14999).isEmpty())
        assertNull(library.book(name, 14999))
        assertNull(library.coverBook(name, 14999))
    }

    @Test fun observedAudioIdConflictingWithTheCatalogGetsNoMetadata() {
        val library = libraryWith("""{"id":"10001","name":"Horse",${image("10001")},
            "gameFiles":[{"id":"459","fileName":"Horse.gme"}]}""",
            "53,1,https://cdn.ravensburger.de/db/applications/Horse.gme,Horse,64")
        assertEquals("10001", library.coverBook("horse.gme", 53)?.article)
        // A custom file reusing a known filename (header ID 777) is not the catalog book.
        assertTrue(library.books("Horse.gme", 777).isEmpty())
        assertNull(library.book("Horse.gme", 777))
        assertNull(library.coverBook("Horse.gme", 777))
        assertEquals("Horse", library.title(library.catalog.single()))
        // Without a CSV entry there is nothing to contradict, so the filename join still applies.
        val uncatalogued = libraryWith("""{"id":"10001","name":"Horse",${image("10001")},
            "gameFiles":[{"id":"459","fileName":"Horse.gme"}]}""")
        assertEquals("10001", uncatalogued.book("Horse.gme", 777)?.article)
    }

    @Test fun sameTitleEditionsPreferAnImageBearingEdition() {
        val library = libraryWith("""
            {"id":"30","name":"Seasons","gameFiles":[{"id":"1","fileName":"Seasons.gme"}]},
            {"id":"200","name":"Seasons",${image("200")},"gameFiles":[{"id":"2","fileName":"Seasons.gme"}]},
            {"id":"100","name":"Seasons",${image("100")},"gameFiles":[{"id":"3","fileName":"seasons.gme"}]}""")
        assertEquals("100", library.book("Seasons.gme", 248)?.article)
        assertEquals("100", library.coverBook("Seasons.gme", 248)?.article)
        val coverless = libraryWith("""
            {"id":"9","name":"Plain","gameFiles":[{"id":"1","fileName":"Plain.gme"}]},
            {"id":"8","name":"Plain","gameFiles":[{"id":"2","fileName":"Plain.gme"}]}""")
        assertEquals("8", coverless.book("Plain.gme", 1)?.article)
        assertNull(coverless.book("Plain.gme", 1)?.thumbUrl)
    }

    @Test fun differentTitleEditionsShareOnlyARepresentativeCover() {
        val library = libraryWith("""
            {"id":"70","name":"Police station","gameFiles":[{"id":"1","fileName":"Base.gme"}]},
            {"id":"500","name":"Fire station",${image("500")},"gameFiles":[{"id":"2","fileName":"Base.gme"}]},
            {"id":"60","name":"Police set",${image("60")},"gameFiles":[{"id":"3","fileName":"Base.gme"}]}""")
        assertEquals(3, library.books("Base.gme", 42).size)
        assertNull(library.book("Base.gme", 42))
        assertEquals("60", library.coverBook("Base.gme", 42)?.article)
        val entry = CatalogEntry(42, "1", "https://cdn.ravensburger.de/db/applications/Base.gme", "Base.gme", 64)
        assertEquals("Base", library.title(entry))
        val coverless = libraryWith("""
            {"id":"1","name":"One","gameFiles":[{"id":"1","fileName":"Shared.gme"}]},
            {"id":"2","name":"Two","gameFiles":[{"id":"2","fileName":"Shared.gme"}]}""")
        assertNull(coverless.coverBook("Shared.gme", 5))
    }

    @Test fun phoneStorageLoadsVerifiedBackupsAndPublishesUsageAndRetention() {
        val saved = mutableListOf<AudioRetention>()
        val store = PhoneStorageStore(temporary.newFolder(), AudioRetention.KEEP, saveRetention = saved::add)
        val bytes = FakePenVolume.gme(53)
        val entry = CatalogEntry(53, "1", "https://cdn.ravensburger.de/db/applications/Book.gme", "Book.gme", bytes.size.toLong())
        store.cache(entry).writeBytes(bytes)
        val partial = File(store.downloads, "interrupted.part").apply { writeText("partial") }
        val pending = File(store.phoneAudio.temporary.apply { mkdirs() }, "temporary.part").apply { writeText("temporary") }
        val identity = PenIdentity("serial:${sha256(bytes)}", null, null, null, null)
        val folder = File(store.backups.directory, "test").apply { mkdirs() }
        val backup = RemovalBackup(folder, entry.filename, entry.size, entry.id, null,
            sha256("fingerprint".toByteArray()), sha256(bytes), 123L, identity.key)
        backup.file.writeBytes(bytes)
        backup.saveManifest()

        store.load()
        store.updateUsage()
        assertFalse(partial.exists())
        assertFalse(pending.exists())
        assertTrue(store.cached(entry))
        assertFalse(store.cached(entry, demoMode = true))
        assertEquals(backup, store.backup(entry.filename, entry, null, demoMode = false))
        assertNull(store.backup(entry.filename, entry, null, demoMode = true))
        assertEquals(listOf(backup), store.state.value.backups)
        assertEquals(entry.size, store.state.value.audioUsage.downloads)
        assertTrue(store.state.value.audioUsage.backups >= entry.size)
        assertEquals(0L, store.state.value.audioUsage.temporary)

        store.setRetention(AudioRetention.TRANSFER_ONLY)
        assertEquals(listOf(AudioRetention.TRANSFER_ONLY), saved)
        assertEquals(AudioRetention.TRANSFER_ONLY, store.state.value.audioRetention)
    }

    @Test fun phoneStorageRejectsCachedDownloadWithConflictingAudioId() {
        val store = PhoneStorageStore(temporary.newFolder(), AudioRetention.KEEP) {}
        val bytes = FakePenVolume.gme(101)
        val entry101 = CatalogEntry(101, "1", "https://cdn.ravensburger.de/db/applications/Shared.gme", "Shared.gme", bytes.size.toLong())
        val entry102 = CatalogEntry(102, "1", "https://cdn.ravensburger.de/db/applications/Shared.gme", "Shared.gme", bytes.size.toLong())
        assertEquals(entry101.cacheKey, entry102.cacheKey)

        store.cache(entry101).writeBytes(bytes)
        assertTrue(store.cached(entry101))
        assertFalse(store.cached(entry102))
        assertEquals(101, store.cachedProductId(store.cache(entry101)))
    }
}
