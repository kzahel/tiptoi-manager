package io.github.kzahel.tiptoimanager

import org.json.JSONArray
import org.json.JSONObject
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
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest

/**
 * `shared/test-vectors/gme-language.json`: header language extraction, compatibility, exact
 * language-neutral adaptation bytes and pen-language tap narrowing. iOS locks to the same file.
 */
class GmeLanguageVectorsTest {
    @get:Rule val temporary = TemporaryFolder()

    private val root: JSONObject by lazy {
        val dir = listOf(File("../shared/test-vectors"), File("../../shared/test-vectors"), File("shared/test-vectors"))
            .first { it.isDirectory }
        JSONObject(File(dir, "gme-language.json").readText(Charsets.UTF_8))
    }

    private fun hex(value: String): ByteArray = ByteArray(value.length / 2) { value.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    private fun ByteArray.hex() = joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    private fun JSONArray.strings() = (0 until length()).map { getString(it) }
    private fun JSONObject.stringOrNull(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.intOrNull(key: String): Int? = if (isNull(key)) null else getInt(key)
    private fun file(bytes: ByteArray) = temporary.newFile().apply { writeBytes(bytes) }

    @Test fun headerLanguageExtraction() {
        val cases = root.getJSONArray("headerCases").objects()
        assertTrue(cases.size >= 14)
        for (case in cases) {
            val name = case.getString("name")
            val bytes = hex(case.getString("hex"))
            assertEquals(name, case.getInt("size"), bytes.size)
            val header = bytes.copyOf(minOf(bytes.size, Gme.HEADER_BYTES))
            assertEquals("$name offset", case.intOrNull("languageOffset"), Gme.languageOffset(header))
            val language = case.stringOrNull("language")
            val inspected = Gme.inspect(bytes.inputStream())
            assertEquals("$name id", case.getInt("expectedId"), inspected.id)
            assertEquals("$name sha", case.getString("sha256"), inspected.sha256)
            assertEquals("$name language", language, inspected.language)
            if (bytes.size >= Gme.MIN_LANGUAGE_FILE_BYTES) assertEquals("$name header", language, Gme.headerLanguage(header))
            assertEquals("$name readHeaderLanguage", language, Gme.readHeaderLanguage(file(bytes)))
            assertEquals("$name code", case.stringOrNull("canonicalCode"), GmeLanguage.canonicalCode(language))
            assertEquals("$name german pen", case.getBoolean("compatibleWithGermanPen"), GmeLanguage.isCompatible(language, "GERMAN"))
        }
        assertNull(Gme.languageOffset(ByteArray(Gme.HEADER_BYTES - 1)))
        // Only all 8 date digits move the field: a lone digit after the version is part of the language.
        val stray = cases.single { it.getString("name") == "single_digit_is_not_a_date" }
        assertEquals(0x51, stray.getInt("languageOffset"))
    }

    @Test fun canonicalCodesCompatibilityAndCatalogLanguages() {
        for (case in root.getJSONArray("canonicalCases").objects()) {
            val raw = case.stringOrNull("raw")
            assertEquals("canonical $raw", case.stringOrNull("code"), GmeLanguage.canonicalCode(raw))
        }
        for (case in root.getJSONArray("compatibilityCases").objects()) {
            val gme = case.stringOrNull("gmeLanguage")
            val pen = case.stringOrNull("penLanguage")
            assertEquals("$gme on $pen", case.getBoolean("compatible"), GmeLanguage.isCompatible(gme, pen))
        }
        for (case in root.getJSONArray("catalogLanguageCases").objects()) {
            val catalog = CatalogLanguage.entries.single { it.code == case.getString("catalogLanguage") }
            val pen = case.stringOrNull("penLanguage")
            assertEquals("$catalog on $pen", case.getBoolean("matches"), GmeLanguage.catalogLanguageMatchesPen(catalog, pen))
            assertEquals("$catalog differs $pen", case.getBoolean("differsFromKnownPen"), GmeLanguage.differsFromPen(catalog, pen))
        }
    }

    @Test fun exactLanguageNeutralAdaptationBytes() {
        val cases = root.getJSONArray("adaptCases").objects()
        assertEquals(setOf("GERMAN", "FRENCH", "DUTCH", "ITALIA", "RUSSIA"),
            cases.map { Gme.headerLanguage(hex(it.getString("inputHex"))) }.toSet())
        for (case in cases) {
            val name = case.getString("name")
            val input = hex(case.getString("inputHex"))
            val source = file(input)
            val destination = File(temporary.root, "$name.adapted")
            val result = Gme.adaptLanguageToUniversal(source, destination, case.getString("inputSha256"))
            val output = destination.readBytes()
            assertEquals(name, case.getString("outputHex"), output.hex())
            assertEquals(name, case.getString("outputSha256"), result.adapted.sha256)
            assertEquals(name, case.getString("outputChecksumHex"), output.copyOfRange(output.size - 4, output.size).hex())
            assertEquals(name, case.getInt("languageOffset"), result.languageOffset)
            assertEquals(name, case.getInt("expectedId"), result.adapted.id)
            assertNull(name, result.adapted.language)
            assertEquals(name, case.getString("inputSha256"), result.source.sha256)
            assertTrue(name, result.source.language != null)
            // The upstream file is never modified, and only the language field and checksum differ.
            assertArrayEquals(name, input, source.readBytes())
            val changed = input.indices.filter { input[it] != output[it] }
            assertTrue(name, changed.all { it in result.languageOffset until Gme.HEADER_BYTES || it >= input.size - 4 })
            assertNull(name, Gme.inspect(output.inputStream()).language)
        }
    }

    @Test fun adaptationRejectsUnverifiedUpstreamFilesBeforeWriting() {
        for (case in root.getJSONArray("adaptRejectCases").objects()) {
            val name = case.getString("name")
            val input = hex(case.getString("hex"))
            val source = file(input)
            val destination = File(temporary.root, "$name.adapted")
            assertThrows(name, RuntimeException::class.java) { Gme.adaptLanguageToUniversal(source, destination) }
            assertFalse(name, destination.exists())
            assertArrayEquals(name, input, source.readBytes())
        }
        // A mismatching expected upstream hash is rejected too.
        val valid = hex(root.getJSONArray("adaptCases").getJSONObject(0).getString("inputHex"))
        val destination = File(temporary.root, "mismatch.adapted")
        assertThrows(IllegalStateException::class.java) { Gme.adaptLanguageToUniversal(file(valid), destination, "0".repeat(64)) }
        assertFalse(destination.exists())
    }

    @Test fun streamingAdaptationOfAMultiChunkFile() {
        for (case in root.getJSONArray("streamingAdaptCases").objects()) {
            val name = case.getString("name")
            val size = case.getInt("size")
            val header = hex(case.getString("headerHex"))
            val bytes = ByteArray(size)
            header.copyInto(bytes)
            for (i in Gme.HEADER_BYTES until size - 4) bytes[i] = ((i * 31 + 7) and 255).toByte()
            var sum = 0L
            for (i in 0 until size - 4) sum = (sum + (bytes[i].toLong() and 255)) and 0xffffffffL
            for (k in 0 until 4) bytes[size - 4 + k] = (sum ushr (8 * k)).toByte()
            assertEquals(name, case.getString("inputChecksumHex"), bytes.copyOfRange(size - 4, size).hex())
            assertTrue(name, size > 3 * 64 * 1024)
            val source = file(bytes)
            val destination = File(temporary.root, "$name.adapted")
            var reported = 0L
            val result = Gme.adaptLanguageToUniversal(source, destination, case.getString("inputSha256")) { reported = it }
            assertEquals(name, size.toLong(), reported)
            assertEquals(name, case.getString("outputSha256"), result.adapted.sha256)
            assertEquals(name, case.getString("outputSha256"), sha256(destination.readBytes()))
            val tail = destination.readBytes().let { it.copyOfRange(it.size - 4, it.size) }
            assertEquals(name, case.getString("outputChecksumHex"), tail.hex())
            assertEquals(name, case.getInt("languageOffset"), result.languageOffset)
            assertEquals(name, case.getString("inputSha256"), sha256(source.readBytes()))
        }
    }

    @Test fun adaptationStreamsAMultiMegabyteFile() {
        // A 6 MiB source written in chunks; adaptation output and hash match an independent streaming read.
        val size = 6 * 1024 * 1024 + 3
        val header = hex(root.getJSONArray("streamingAdaptCases").getJSONObject(0).getString("headerHex"))
        val source = temporary.newFile("large.gme")
        val digest = MessageDigest.getInstance("SHA-256")
        FileOutputStream(source).use { output ->
            var sum = 0L
            val chunk = ByteArray(64 * 1024)
            var position = 0
            while (position < size - 4) {
                val count = minOf(chunk.size, size - 4 - position)
                for (i in 0 until count) {
                    val index = position + i
                    chunk[i] = if (index < header.size) header[index] else (index * 13).toByte()
                    sum = (sum + (chunk[i].toLong() and 255)) and 0xffffffffL
                }
                output.write(chunk, 0, count)
                digest.update(chunk, 0, count)
                position += count
            }
            val tail = ByteArray(4) { (sum ushr (8 * it)).toByte() }
            output.write(tail)
            digest.update(tail)
        }
        val destination = File(temporary.root, "large.adapted")
        val result = Gme.adaptLanguageToUniversal(source, destination, digest.digest().hex())
        assertEquals(size.toLong(), destination.length())
        assertNull(result.adapted.language)
        assertEquals(result.adapted.sha256, destination.inputStream().use { sha256Stream(it) })
    }

    @Test fun tapRequestsNarrowByPenLanguageAndSettleOnceInstalled() {
        for (case in root.getJSONArray("tapCases").objects()) {
            val name = case.getString("name")
            val languages = linkedMapOf<CatalogEntry, CatalogLanguage>()
            val catalog = case.getJSONArray("catalog").objects().map { json ->
                CatalogEntry(json.getInt("id"), json.getString("version"), json.getString("url"), json.getString("filename"), json.getLong("size"))
                    .also { entry -> languages[entry] = CatalogLanguage.entries.single { it.code == json.getString("language") } }
            }
            val installed = case.getJSONArray("installedFiles").objects().map {
                SavedPenFile(it.getString("name"), it.getLong("size"), it.getInt("id"), null, null,
                    if (it.has("language")) it.stringOrNull("language") else null)
            }
            val ids = case.getJSONArray("audioIds").let { a -> (0 until a.length()).map(a::getInt) }
            val resolved = resolveTapRequests(ids, catalog, installed, case.stringOrNull("penLanguage"), languages)
            val expected = case.getJSONArray("expected").objects()
            assertEquals("$name size", expected.size, resolved.size)
            for ((index, exp) in expected.withIndex()) {
                val actual = resolved[index]
                assertEquals(name, exp.getInt("audioId"), actual.audioId)
                when (exp.getString("kind")) {
                    "ready" -> assertEquals(name, exp.getString("filename"), (actual as ResolvedTapRequest.Ready).entry.filename)
                    "ambiguous" -> assertEquals(name, exp.getJSONArray("filenames").strings(),
                        (actual as ResolvedTapRequest.Ambiguous).candidates.map { it.filename })
                    else -> error("Unexpected kind in $name")
                }
            }
        }
    }

    private fun sha256Stream(input: InputStream): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            digest.update(buffer, 0, n)
        }
        return digest.digest().hex()
    }
}
