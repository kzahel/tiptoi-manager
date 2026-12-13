package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

/**
 * Title Details **Switch to <language>** on a virtual USB pen ([PenStorageCore.switchLanguage]):
 * the new language is verified on the phone before the pen is touched, the old language gets a
 * verified phone backup before removal, and the new file goes through D22 adaptation, staged
 * `.part`, full read-back and rename. Any earlier failure leaves the pen byte-for-byte unchanged.
 */
class LanguageSwitchTest {
    @get:Rule val temporary = TemporaryFolder()

    private val volume = FakePenVolume()
    private val localOps = object : LocalStorageOps {
        override fun availableBytes(directory: File) = 64L * 1024 * 1024
        override fun syncDirectory(directory: File) = Unit
    }
    private val core = PenStorageCore(volume, localOps)
    private val staging get() = File(temporary.root, "transfer-audio")
    private val backupRoot get() = File(temporary.root, "pen-backups")
    private val downloads get() = File(temporary.root, "downloads").apply { mkdirs() }

    private val german = book("GERMAN", payload = 1)
    private val french = book("FRENCH", payload = 2)
    private val frenchEntry = CatalogEntry(ID, "1", "https://cdn.ravensburger.de/db/applications/$FRENCH", FRENCH, french.size.toLong())

    /** 4th-gen header (`vlen=49`, date, language at `0x5A`) with a valid trailing checksum. */
    private fun book(language: String?, payload: Int, size: Int = 200_003): ByteArray {
        val bytes = FakePenVolume.gme(ID, size, payload)
        val version = "CHOMPTECH DATA FORMAT CopyRight 2009 Ver2.10.0901".toByteArray(Charsets.US_ASCII)
        bytes[0x20] = version.size.toByte()
        version.copyInto(bytes, 0x21)
        "20190311".toByteArray(Charsets.US_ASCII).copyInto(bytes, 0x21 + version.size)
        for (i in 0x5A until 0x60) bytes[i] = 0
        language?.toByteArray(Charsets.US_ASCII)?.copyInto(bytes, 0x5A)
        return bytes.also(::writeChecksum)
    }

    private fun writeChecksum(bytes: ByteArray) {
        var sum = 0L
        for (i in 0 until bytes.size - 4) sum = (sum + (bytes[i].toLong() and 255)) and 0xffffffffL
        for (k in 0 until 4) bytes[bytes.size - 4 + k] = (sum ushr (8 * k)).toByte()
    }

    private fun universal(bytes: ByteArray) = bytes.copyOf().also {
        for (i in 0x5A until 0x60) it[i] = 0
        writeChecksum(it)
    }

    private fun attachGermanPen(): FakePenVolume.Pen = volume.pen("FAKE-A01", language = "GERMAN").also {
        volume.attach(TREE, it)
        it.put(GERMAN, german, modifiedAt = 10L)
        it.put("Other.gme", FakePenVolume.gme(99), modifiedAt = 11L)
    }

    private fun cache(bytes: ByteArray = french) = File(downloads, "french.gme").apply { writeBytes(bytes) }

    private fun FakePenVolume.Pen.snapshot(): Map<String, String> =
        documents.values.associate { it.name to sha256(it.bytes) }

    private fun switch(
        source: () -> File = { cache() },
        entry: CatalogEntry = frenchEntry,
        adapt: File? = staging,
        stages: MutableList<String> = mutableListOf(),
        prepared: () -> Unit = {},
    ): RemovalBackup {
        val scan = core.scan(TREE)
        val old = scan.files.single { it.name == GERMAN }
        return core.switchLanguage(scan, old, entry, backupRoot, CancellationCheck.NONE, adapt,
            prepareSource = { prepared(); source() }) { stage, _, _ -> stages += stage }
    }

    private fun assertUntouched(pen: FakePenVolume.Pen, before: Map<String, String>) {
        assertEquals(before, pen.snapshot())
        assertTrue(volume.created.isEmpty() && volume.writes.isEmpty())
        assertTrue(volume.deleteRequests.isEmpty() && volume.renameRequests.isEmpty())
        assertTrue(backupRoot.listFiles().orEmpty().isEmpty())
    }

    @Test fun switchBacksUpVerifiesRemovesAndInstallsTheAdaptedNewLanguage() {
        val pen = attachGermanPen()
        val cached = cache()
        val stages = mutableListOf<String>()

        val backup = switch(source = { cached }, stages = stages)

        assertEquals(setOf(".tiptoi.log", "Other.gme", FRENCH), pen.names())
        assertArrayEquals(universal(french), pen.bytes(FRENCH))
        assertNull(Gme.inspect(pen.bytes(FRENCH)!!.inputStream(), french.size.toLong(), ID).language)
        // The verified backup holds the exact old bytes; the phone download stays upstream bytes.
        assertEquals(GERMAN, backup.filename)
        assertEquals(ID, backup.audioId)
        assertEquals(sha256(german), backup.sha256)
        assertArrayEquals(german, backup.file.readBytes())
        assertArrayEquals(french, cached.readBytes())
        assertTrue(staging.listFiles().orEmpty().isEmpty())
        assertTrue(pen.names().none { it.endsWith(".part") })
        // Order: verify the phone copy, back up, remove, then adapt, copy and read back.
        val order = listOf(R.string.msg_checking_download, R.string.msg_saving_phone_backup, R.string.msg_removing_from_pen,
            R.string.msg_adapting_language, R.string.msg_copying_to_pen, R.string.msg_reading_back_from_pen)
            .map { stages.indexOf(t(it)) }
        assertTrue("stages $stages", order.all { it >= 0 } && order == order.sorted())
    }

    @Test fun downloadOrVerificationFailureLeavesThePenUntouched() {
        val pen = attachGermanPen()
        val before = pen.snapshot()
        assertThrows(IOException::class.java) { switch(source = { throw IOException("offline") }) }
        assertUntouched(pen, before)

        val corrupt = french.copyOf().also { it[it.size - 1] = (it[it.size - 1] + 1).toByte() }
        assertThrows(Exception::class.java) { switch(source = { cache(corrupt) }) }
        assertUntouched(pen, before)

        val wrongSize = book("FRENCH", payload = 2, size = 4096)
        assertThrows(Exception::class.java) { switch(source = { cache(wrongSize) }) }
        assertUntouched(pen, before)
    }

    @Test fun collisionsAndChangedPensAreRejectedBeforeAnyDownload() {
        val pen = attachGermanPen()
        var prepared = 0
        fun attempt(entry: CatalogEntry = frenchEntry) = runCatching { switch(entry = entry, prepared = { prepared++ }) }

        // The destination filename is already on the pen.
        pen.put(FRENCH, FakePenVolume.gme(55), modifiedAt = 12L)
        assertTrue(attempt().isFailure)
        pen.documents.values.removeIf { it.name == FRENCH }

        // Another file with the same audio ID (for example a companion) blocks a 1-to-1 switch.
        pen.put("Companion.gme", FakePenVolume.gme(ID, payload = 7), modifiedAt = 13L)
        assertTrue(attempt().isFailure)
        pen.documents.values.removeIf { it.name == "Companion.gme" }

        // Different audio IDs or the same file are not language variants; support content never switches.
        assertTrue(attempt(frenchEntry.copy(id = ID + 1)).isFailure)
        assertTrue(attempt(frenchEntry.copy(filename = GERMAN)).isFailure)
        assertTrue(attempt(frenchEntry.copy(id = 14999)).isFailure)
        assertEquals(0, prepared)

        // A pen swapped after the scan is never written.
        val scan = core.scan(TREE)
        val old = scan.files.single { it.name == GERMAN }
        val other = volume.pen("FAKE-B02", language = "GERMAN").also { it.put(GERMAN, german, modifiedAt = 10L) }
        volume.attach(TREE, other)
        val before = other.snapshot()
        assertThrows(IllegalStateException::class.java) {
            core.switchLanguage(scan, old, frenchEntry, backupRoot, CancellationCheck.NONE, staging, { prepared++; cache() }) { _, _, _ -> }
        }
        assertEquals(0, prepared)
        assertEquals(before, other.snapshot())
        assertTrue(volume.writes.isEmpty() && volume.deleteRequests.isEmpty())
    }

    @Test fun spaceCheckCountsTheFreedBytesOfTheOldLanguage() {
        val pen = attachGermanPen()
        val before = pen.snapshot()
        // Free space alone is too small, and even with the old file's bytes it misses the 1 MiB margin.
        pen.freeBytes = 1_048_576L + french.size - german.size - 1
        assertThrows(IllegalStateException::class.java) { switch() }
        assertUntouched(pen, before)

        // Exactly enough once the old file is removed (the virtual pen frees the deleted bytes).
        pen.freeBytes = 1_048_576L + french.size - german.size
        volume.afterDelete = { pen.freeBytes = pen.freeBytes!! + german.size }
        switch()
        assertEquals(setOf(".tiptoi.log", "Other.gme", FRENCH), pen.names())
    }

    @Test fun failedInstallPutsTheVerifiedBackupBackUnchanged() {
        val pen = attachGermanPen()
        val before = pen.snapshot()
        var writes = 0
        // Corrupt only the first staged write (the new language) so its read-back fails.
        volume.afterWrite = { bytes -> if (++writes == 1) bytes.copyOf().also { it[0x30] = (it[0x30] + 1).toByte() } else bytes }

        val error = assertThrows(IllegalStateException::class.java) { switch() }

        assertEquals(t(R.string.error_language_switch_restored_1_s, "read-back"), error.message)
        assertEquals(before.filterKeys { it != GERMAN }, pen.snapshot().filterKeys { it != GERMAN })
        assertArrayEquals(german, pen.bytes(GERMAN))
        assertFalse(FRENCH in pen.names())
        assertTrue(pen.names().none { it.endsWith(".part") })
        // The verified backup stays on the phone either way.
        val kept = backupRoot.listFiles().orEmpty().single()
        assertArrayEquals(german, File(kept, "content.gme").readBytes())
        assertTrue(staging.listFiles().orEmpty().isEmpty())
    }

    @Test fun cancellationAfterRemovalKeepsTheBackupAndDoesNotWriteAgain() {
        val pen = attachGermanPen()
        val token = TransferCancelToken()
        val scan = core.scan(TREE)
        val old = scan.files.single { it.name == GERMAN }
        volume.afterDelete = { token.cancel() }

        assertThrows(TransferCancelledException::class.java) {
            core.switchLanguage(scan, old, frenchEntry, backupRoot, token, staging, { cache() }) { _, _, _ -> }
        }
        assertEquals(setOf(".tiptoi.log", "Other.gme"), pen.names())
        assertTrue(volume.writes.isEmpty())
        val kept = backupRoot.listFiles().orEmpty().single()
        assertArrayEquals(german, File(kept, "content.gme").readBytes())
    }

    private companion object {
        const val TREE = "virtual-pen"
        const val ID = 274
        const val GERMAN = "Wir_entdecken_die_Musik.gme"
        const val FRENCH = "A_la_decouverte_de_la_musique.gme"
    }
}
