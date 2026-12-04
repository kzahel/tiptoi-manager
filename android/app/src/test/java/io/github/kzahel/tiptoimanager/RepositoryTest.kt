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
        assertNull(library.book(entry.filename, 54))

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

    @Test fun phoneStorageLoadsVerifiedBackupsAndPublishesUsageAndRetention() {
        val saved = mutableListOf<AudioRetention>()
        val store = PhoneStorageStore(temporary.newFolder(), AudioRetention.KEEP, saved::add)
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
}
