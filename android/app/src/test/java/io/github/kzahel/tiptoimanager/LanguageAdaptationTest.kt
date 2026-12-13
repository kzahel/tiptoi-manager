package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * D22 install pipeline on a virtual USB pen: a `.gme` whose header language differs from the pen's
 * `.tiptoi.log` language is streamed into a language-neutral phone staging copy, then written
 * through the usual `.part` → read-back SHA-256 → rename path. The phone's download stays intact.
 */
class LanguageAdaptationTest {
    @get:Rule val temporary = TemporaryFolder()

    private val volume = FakePenVolume()
    private val localOps = object : LocalStorageOps {
        var freeBytes = 64L * 1024 * 1024
        override fun availableBytes(directory: File) = freeBytes
        override fun syncDirectory(directory: File) = Unit
    }
    private val core = PenStorageCore(volume, localOps)
    private val staging get() = File(temporary.root, "transfer-audio")
    private val downloads get() = File(temporary.root, "downloads").apply { mkdirs() }
    private val noProgress: (String, Long) -> Unit = { _, _ -> }

    private fun attach(language: String, serial: String = "FAKE-A01") =
        volume.pen(serial, language = language).also { volume.attach(TREE, it) }

    /** A 4th-gen style header: `vlen=49`, an 8-byte date, then the language field at `0x5A..0x5F`. */
    private fun book(language: String?, product: Int = PRODUCT, size: Int = 200_003, validChecksum: Boolean = true): ByteArray {
        val bytes = FakePenVolume.gme(product, size, payload = 3)
        val version = "CHOMPTECH DATA FORMAT CopyRight 2009 Ver2.10.0901".toByteArray(Charsets.US_ASCII)
        bytes[0x20] = version.size.toByte()
        version.copyInto(bytes, 0x21)
        "20190311".toByteArray(Charsets.US_ASCII).copyInto(bytes, 0x21 + version.size)
        for (i in 0x5A until 0x60) bytes[i] = 0
        language?.toByteArray(Charsets.US_ASCII)?.copyInto(bytes, 0x5A)
        writeChecksum(bytes)
        if (!validChecksum) bytes[bytes.size - 1] = (bytes[bytes.size - 1] + 1).toByte()
        return bytes
    }

    private fun writeChecksum(bytes: ByteArray) {
        var sum = 0L
        for (i in 0 until bytes.size - 4) sum = (sum + (bytes[i].toLong() and 255)) and 0xffffffffL
        for (k in 0 until 4) bytes[bytes.size - 4 + k] = (sum ushr (8 * k)).toByte()
    }

    /** Independent in-memory reference for the expected pen bytes (test-sized files only). */
    private fun universal(bytes: ByteArray): ByteArray = bytes.copyOf().also {
        for (i in 0x5A until 0x60) it[i] = 0
        writeChecksum(it)
    }

    private fun cached(bytes: ByteArray) = File(downloads, "cache-${bytes.size}-${sha256(bytes).take(8)}.gme").apply { writeBytes(bytes) }
    private fun entry(bytes: ByteArray) = CatalogEntry(PRODUCT, "1", "https://cdn.ravensburger.de/db/applications/$NAME", NAME, bytes.size.toLong())
    private fun stagingFiles() = staging.listFiles().orEmpty().toList()
    private fun FakePenVolume.Pen.parts() = names().filter { it.endsWith(".part") }

    @Test fun foreignBookIsAdaptedOnInstallWhileTheCachedDownloadStaysByteIdentical() {
        val pen = attach("GERMAN")
        val french = book("FRENCH")
        val cache = cached(french)
        val stages = mutableListOf<String>()

        core.install(core.scan(TREE), entry(french), cache, CancellationCheck.NONE, adaptLanguageIn = staging) { stage, _ -> stages += stage }

        val onPen = pen.bytes(NAME)!!
        assertArrayEquals(universal(french), onPen)
        assertNotEquals(sha256(french), sha256(onPen))
        val written = Gme.inspect(onPen.inputStream(), french.size.toLong(), PRODUCT)
        assertNull(written.language)
        assertEquals(french.size.toLong(), written.size)
        // Upstream cache untouched, temporary staging cleaned up, no stranded .part files on the pen.
        assertArrayEquals(french, cache.readBytes())
        assertEquals("FRENCH", Gme.inspect(cache.inputStream()).language)
        assertTrue(stagingFiles().isEmpty())
        assertTrue(pen.parts().isEmpty())
        assertTrue(t(R.string.msg_adapting_language) in stages)
        assertTrue(stages.indexOf(t(R.string.msg_adapting_language)) < stages.indexOf(t(R.string.msg_copying_to_pen)))
        assertTrue(t(R.string.msg_reading_back_from_pen) in stages)
    }

    @Test fun toggleOffInstallsTheVerifiedUpstreamBytesUnchanged() {
        val pen = attach("GERMAN")
        val french = book("FRENCH")
        val cache = cached(french)
        core.install(core.scan(TREE), entry(french), cache, CancellationCheck.NONE, adaptLanguageIn = null, progress = noProgress)
        assertArrayEquals(french, pen.bytes(NAME))
        assertFalse(staging.exists())
    }

    @Test fun compatibleUnknownAndUniversalCombinationsStayUnmodified() {
        val cases = listOf(
            "FRENCH" to "FRENCH", "GERMAN" to "GERMAN", "DE" to "GERMAN", "ITALIAN" to "ITALIA",
            "RUSSIAN" to "RUSSIA", "GERMAN" to null, "" to "FRENCH",
        )
        for ((index, case) in cases.withIndex()) {
            val (penLanguage, fileLanguage) = case
            volume.detach(TREE)
            val pen = attach(penLanguage, serial = "FAKE-C0$index")
            val bytes = book(fileLanguage, size = 4096)
            core.install(core.scan(TREE), entry(bytes), cached(bytes), CancellationCheck.NONE, adaptLanguageIn = staging, progress = noProgress)
            assertArrayEquals("$penLanguage pen, $fileLanguage file", bytes, pen.bytes(NAME))
            assertTrue(stagingFiles().isEmpty())
        }
    }

    @Test fun localCustomInstallAndBackupRestoreAdaptToo() {
        val pen = attach("GERMAN")
        val dutch = book("DUTCH", product = 42, size = 70_001)
        val staged = cached(dutch)
        val source = Gme.inspect(staged.inputStream())
        assertEquals("DUTCH", source.language)
        core.installLocal(core.scan(TREE), "Custom.gme", staged, source, CancellationCheck.NONE, staging, noProgress)
        assertArrayEquals(universal(dutch), pen.bytes("Custom.gme"))
        assertArrayEquals(dutch, staged.readBytes())

        // An unadapted foreign file already on the pen is backed up as-is, then restored adapted.
        val russian = book("RUSSIA", product = 77, size = 9_000)
        pen.put("Russian.gme", russian)
        val before = core.scan(TREE)
        val backup = core.remove(before, before.files.single { it.name == "Russian.gme" }, File(temporary.root, "backups"), noProgress)
        assertArrayEquals(russian, backup.file.readBytes())
        core.restore(core.scan(TREE), backup, null, CancellationCheck.NONE, staging, noProgress)
        assertArrayEquals(universal(russian), pen.bytes("Russian.gme"))
        assertArrayEquals(russian, backup.file.readBytes())
        assertEquals(sha256(russian), backup.sha256)
        assertTrue(stagingFiles().isEmpty())
        assertTrue(pen.parts().isEmpty())
    }

    @Test fun scanRecordsEachInstalledHeaderLanguageFromTheFirstSector() {
        val pen = attach("GERMAN")
        pen.put("French.gme", book("FRENCH", size = 4096))
        pen.put("Universal.gme", book(null, size = 4096))
        pen.put("Short.gme", FakePenVolume.gme(PRODUCT, 64))
        val files = core.scan(TREE).files.associateBy { it.name }
        assertEquals("FRENCH", files.getValue("French.gme").language)
        assertNull(files.getValue("Universal.gme").language)
        assertNull(files.getValue("Short.gme").language)
        assertEquals(PRODUCT, files.getValue("Short.gme").id)
        assertNull(files.getValue("Short.gme").problem)

        // After an adapted install the pen file reads back as universal.
        val french = book("FRENCH", size = 4096)
        core.install(core.scan(TREE), entry(french), cached(french), CancellationCheck.NONE, adaptLanguageIn = staging, progress = noProgress)
        assertNull(core.scan(TREE).files.single { it.name == NAME }.language)
    }

    @Test fun readBackIsVerifiedAgainstTheAdaptedHash() {
        val pen = attach("GERMAN")
        val french = book("FRENCH", size = 4096)
        // A provider that silently stores the original bytes must fail read-back verification.
        volume.afterWrite = { french.copyOf() }
        assertThrows(IllegalStateException::class.java) {
            core.install(core.scan(TREE), entry(french), cached(french), CancellationCheck.NONE, adaptLanguageIn = staging, progress = noProgress)
        }
        assertNull(pen.bytes(NAME))
        assertTrue(pen.parts().isEmpty())
        assertTrue(stagingFiles().isEmpty())
    }

    @Test fun adaptationFailuresWriteNothingToThePen() {
        val pen = attach("GERMAN")
        val french = book("FRENCH", size = 4096)

        localOps.freeBytes = 1024
        assertThrows(IllegalStateException::class.java) {
            core.install(core.scan(TREE), entry(french), cached(french), CancellationCheck.NONE, adaptLanguageIn = staging, progress = noProgress)
        }
        localOps.freeBytes = 64L * 1024 * 1024
        assertTrue(volume.created.isEmpty() && volume.writes.isEmpty())

        // A backup with a broken GME checksum is never adapted (or partially written).
        val broken = book("FRENCH", product = 88, size = 4096, validChecksum = false)
        pen.put("Broken.gme", broken)
        val before = core.scan(TREE)
        val backup = core.remove(before, before.files.single { it.name == "Broken.gme" }, File(temporary.root, "backups"), noProgress)
        val created = volume.created.size
        assertThrows(IllegalArgumentException::class.java) {
            core.restore(core.scan(TREE), backup, null, CancellationCheck.NONE, staging, noProgress)
        }
        assertEquals(created, volume.created.size)
        assertNull(pen.bytes("Broken.gme"))
        assertTrue(stagingFiles().isEmpty())
        assertArrayEquals(broken, backup.file.readBytes())

        // A canceled adaptation leaves no staging copy behind.
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.install(core.scan(TREE), entry(french), cached(french), token, adaptLanguageIn = staging) { stage, _ ->
                if (stage == t(R.string.msg_adapting_language)) token.cancel()
            }
        }
        assertNull(pen.bytes(NAME))
        assertTrue(stagingFiles().isEmpty())
    }

    private companion object {
        const val TREE = "virtual-pen"
        const val NAME = "A_la_decouverte_de_la_musique.gme"
        const val PRODUCT = 274
    }
}
