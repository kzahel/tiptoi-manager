package io.github.kzahel.tiptoimanager

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ContentTest {
    private fun gme(id: Int): ByteArray {
        val file = ByteArray(65) { it.toByte() }
        val words = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN)
        words.putInt(8, 0x238b); words.putInt(20, id)
        words.putInt(file.size - 4, file.take(file.size - 4).sumOf { it.toInt() and 255 })
        return file
    }

    @Test fun validatesChecksumIncludingNonAlignedTrailer() {
        val file = gme(77)
        assertEquals(77, Gme.inspect(file.inputStream(), file.size.toLong(), 77).id)
    }
    @Test fun rejectsCorruptionWrongIdAndTruncation() {
        val file = gme(77)
        assertThrows(IllegalArgumentException::class.java) { Gme.inspect(file.inputStream(), file.size.toLong(), 248) }
        assertThrows(IllegalArgumentException::class.java) { Gme.inspect(file.dropLast(1).toByteArray().inputStream(), file.size.toLong()) }
        file[40] = 0
        assertThrows(IllegalArgumentException::class.java) { Gme.inspect(file.inputStream()) }
    }
    @Test fun acceptsShortReadsAcrossHeaderAndChecksumBoundaries() {
        val file = gme(248)
        val input = object : java.io.ByteArrayInputStream(file) {
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int = super.read(bytes, offset, minOf(length, 7))
        }
        assertEquals(248, Gme.inspect(input, file.size.toLong(), 248).id)
        file[8] = 0
        assertThrows(IllegalArgumentException::class.java) { Gme.productId(file) }
    }
    @Test fun stagesTheExactBytesUsedForGmeValidation() {
        val file = gme(927)
        val staged = ByteArrayOutputStream()
        val result = Gme.inspect(file.inputStream(), copyTo = staged)
        assertArrayEquals(file, staged.toByteArray())
        assertEquals(sha256(file), result.sha256)

        staged.reset()
        assertThrows(IllegalArgumentException::class.java) {
            Gme.inspect(file.inputStream(), copyTo = staged) { bytes -> require(bytes < file.size) }
        }
        assertEquals(0, staged.size())
    }
    @Test fun csvPreservesCompanionFilesAndRejectsFirmwareOrUnsafeDestinations() {
        val csv = """
            Items._id,Items._version,Items._url,Items._fileName,Items._fileSize
            68,1,https://cdn.ravensburger.de/db/applications/One.gme,"One, quoted",50
            68,2,https://cdn.ravensburger.de/db/applications/Two.gme,Two,60
            0,3,https://cdn.ravensburger.de/db/Firmware/update.bin,update,100
            77,1,https://evil.invalid/book.gme,Evil,50
            77,1,https://cdn.ravensburger.de/db/applications/Bad.gme,../Bad,50
        """.trimIndent()
        val entries = Catalog.parse(csv)
        assertEquals(2, entries.size)
        assertEquals(listOf(68, 68), entries.map { it.id })
        assertEquals("One, quoted.gme", entries.first().filename)
        assertNotEquals(entries[0].cacheKey, entries[1].cacheKey)
    }
    @Test fun catalogDecodesBothCalendarEditionsFromPublisherBytes() {
        val csv = """
            193,20210527,https://cdn.ravensburger.de/db/applications/Mein%20gro%C3%9Fer%20Adventskalender.gme,Mein großer Adventskalender,38852448
            209,20220415,https://cdn.ravensburger.de/db/applications/Mein_gro%C3%9Fer_Adventskalender_RL.gme,Mein_großer_Adventskalender_RL,39359840
        """.trimIndent()
        val bytes = csv.toByteArray(Charsets.ISO_8859_1)
        val entries = Catalog.parse(bytes)
        assertEquals(Catalog.parse(csv.toByteArray(Charsets.UTF_8)), entries)
        assertEquals(listOf(193, 209), entries.map { it.id })
        assertEquals(listOf("Mein großer Adventskalender.gme", "Mein_großer_Adventskalender_RL.gme"), entries.map { it.filename })
        val before = Catalog.parse(bytes.toString(Charsets.UTF_8))
        assertEquals(before.map { it.filename }, entries.map { it.legacyFilename })
        assertEquals(before.map { it.cacheKey }, entries.map { it.cacheKey })
    }

    @Test fun legacyNamesRequireTheSameAudioIdAndAConsistentCdnFilename() {
        val entry = CatalogEntry(193, "1", "https://cdn.ravensburger.de/db/applications/Fu%C3%9F.gme", "Fuß.gme", 40)
        assertTrue(entry.matchesFile("Fu�.gme", 193))
        assertFalse(entry.matchesFile("Fu�.gme", 209))
        val different = entry.copy(url = "https://cdn.ravensburger.de/db/applications/Different.gme")
        assertFalse(different.matchesFile("Fu�.gme", 193))
        assertEquals("Fu�.gme", different.copy(filename = "Fu�.gme").repairSavedFilename().filename)
    }

    @Test fun rejectsCredentialsAndInsecureRedirectTargets() {
        assertFalse(Catalog.allowedUrl("http://cdn.ravensburger.de/a"))
        assertFalse(Catalog.allowedUrl("https://token@cdn.ravensburger.de/a"))
        assertFalse(Catalog.allowedUrl("https://cdn.ravensburger.de.evil.invalid/a"))
        assertTrue(Catalog.allowedUrl(Catalog.URL))
    }

    @Test fun csvPreservesRowsWithSameFilenameAndUrlWhenAudioIdsDiffer() {
        val csv = """
            101,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
            102,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
            101,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
        """.trimIndent()
        val entries = Catalog.parse(csv)
        assertEquals(listOf(101, 102), entries.map { it.id })
    }
}
