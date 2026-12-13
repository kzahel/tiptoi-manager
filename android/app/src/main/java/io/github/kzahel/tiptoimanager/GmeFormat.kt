package io.github.kzahel.tiptoimanager

import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.Locale

/**
 * A verified `.gme` file: header product ID, exact size, SHA-256 and the optional header
 * [language] (`null` when the language field is empty, which every pen accepts).
 */
data class GmeResult(val id: Int, val size: Long, val sha256: String, val language: String? = null)

/** The verified upstream file and its language-neutral copy (same size, same product ID). */
data class GmeAdaptation(val source: GmeResult, val adapted: GmeResult, val languageOffset: Int)

/**
 * GME header, language field and trailing checksum rules (see `references/tttool/GME-Format.md`):
 * `0x20` holds a length-prefixed version string, optionally followed by an 8-byte ASCII date
 * (`YYYYMMDD`, present only when all 8 bytes are ASCII digits), then an optional language string zero-padded up to
 * `0x5F`. A pen ignores a file whose language differs from its own; an empty field is universal.
 * The last 4 bytes are the little-endian unsigned 32-bit sum of every preceding byte.
 */
object Gme {
    /** Bytes kept from the start of a file: everything up to the end of the language padding. */
    const val HEADER_BYTES = 0x60
    /** Shortest file with a full language field plus the trailing checksum (as `tttool` requires). */
    const val MIN_LANGUAGE_FILE_BYTES = 0x64L
    private const val VERSION_OFFSET = 0x20
    private const val DATE_BYTES = 8

    fun productId(header: ByteArray): Int {
        require(header.size >= 24) { t(R.string.error_gme_header_is_incomplete) }
        require(word(header, 8) == 0x238bL) { t(R.string.error_not_a_recognized_gme_file) }
        val id = word(header, 20)
        require(id in 0..Int.MAX_VALUE.toLong()) { t(R.string.error_unsupported_product_id) }
        return id.toInt()
    }

    /**
     * Start of the language field, or `null` when [header] is shorter than [HEADER_BYTES], the
     * version string ends past `0x60` (an out-of-bounds version length), or a digit after the
     * version starts a date that would end past `0x60` (it cannot be checked, so the field is
     * unknown). The 8 date bytes are skipped only when every one is an ASCII digit, so a single
     * stray digit never shifts the field by 8.
     */
    fun languageOffset(header: ByteArray): Int? {
        if (header.size < HEADER_BYTES) return null
        val afterVersion = VERSION_OFFSET + 1 + (header[VERSION_OFFSET].toInt() and 255)
        if (afterVersion > HEADER_BYTES) return null
        if (afterVersion == HEADER_BYTES || !header[afterVersion].isAsciiDigit()) return afterVersion
        if (afterVersion + DATE_BYTES > HEADER_BYTES) return null
        val hasDate = (afterVersion until afterVersion + DATE_BYTES).all { header[it].isAsciiDigit() }
        return afterVersion + if (hasDate) DATE_BYTES else 0
    }

    private fun Byte.isAsciiDigit(): Boolean = this in '0'.code.toByte()..'9'.code.toByte()

    /**
     * The header language (for example `GERMAN`, `FRENCH` or the truncated `ITALIA`) with
     * trailing `0x00` padding removed. Empty, unreadable or non-printable fields are `null`.
     */
    fun headerLanguage(header: ByteArray): String? {
        val offset = languageOffset(header) ?: return null
        var end = HEADER_BYTES
        while (end > offset && header[end - 1] == 0.toByte()) end--
        if (end == offset) return null
        if ((offset until end).any { (header[it].toInt() and 255) !in 0x20..0x7e }) return null
        return String(header, offset, end - offset, Charsets.US_ASCII).trim().takeIf { it.isNotEmpty() }
    }

    /** Reads only the header of [file]; the result is unverified until [inspect] checks the file. */
    fun readHeaderLanguage(file: File): String? {
        if (file.length() < MIN_LANGUAGE_FILE_BYTES) return null
        val header = ByteArray(HEADER_BYTES)
        file.inputStream().use { input ->
            var offset = 0
            while (offset < header.size) {
                val count = input.read(header, offset, header.size - offset)
                if (count < 0) return null
                offset += count
            }
        }
        return headerLanguage(header)
    }

    private fun word(bytes: ByteArray, offset: Int): Long = (0..3).sumOf {
        (bytes[offset + it].toLong() and 255) shl (it * 8)
    }

    fun inspect(input: InputStream, expectedSize: Long? = null, expectedId: Int? = null,
                copyTo: OutputStream? = null,
                progress: (Long) -> Unit = {}): GmeResult =
        inspect(input, expectedSize, expectedId, copyTo, CancellationCheck.NONE, progress)

    fun inspect(input: InputStream, expectedSize: Long? = null, expectedId: Int? = null,
                copyTo: OutputStream? = null, cancel: CancellationCheck,
                progress: (Long) -> Unit = {}): GmeResult {
        val digest = MessageDigest.getInstance("SHA-256")
        val header = ByteArray(HEADER_BYTES)
        val tail = ByteArray(4)
        val buffer = ByteArray(64 * 1024)
        var size = 0L
        var sum = 0L
        while (true) {
            cancel.checkCancelled()
            val count = input.read(buffer)
            cancel.checkCancelled()
            if (count < 0) break
            for (i in 0 until count) {
                val index = size + i
                if (index < HEADER_BYTES) header[index.toInt()] = buffer[i]
                tail[(index % 4).toInt()] = buffer[i]
                sum = (sum + (buffer[i].toLong() and 255)) and 0xffffffffL
            }
            size += count
            digest.update(buffer, 0, count)
            require(expectedSize == null || size <= expectedSize) { t(R.string.error_file_is_larger_than_advertised) }
            progress(size)
            cancel.checkCancelled()
            copyTo?.write(buffer, 0, count)
        }
        require(size >= 28) { t(R.string.error_gme_file_is_incomplete) }
        val id = productId(header)
        require(expectedSize == null || expectedSize == size) { t(R.string.error_file_size_does_not_match_the_catalog) }
        require(expectedId == null || expectedId == id) { t(R.string.error_product_id_does_not_match_the_catalog) }
        val orderedTail = ByteArray(4) { tail[((size - 4 + it) % 4).toInt()] }
        val actual = (sum - orderedTail.sumOf { it.toLong() and 255 }) and 0xffffffffL
        require(word(orderedTail, 0) == actual) { t(R.string.error_gme_checksum_failed_file_may_be_incomplete_or_corrupt) }
        val language = if (size >= MIN_LANGUAGE_FILE_BYTES) headerLanguage(header) else null
        return GmeResult(id, size, hex(digest.digest()), language)
    }

    /**
     * Streams [source] into a same-size [destination] whose language field (`languageOffset ..< 0x60`)
     * is zeroed and whose trailing checksum is recomputed, so any pen accepts it. Memory stays at one
     * 64 KiB buffer regardless of file size.
     *
     * 1. Verifies [source] first: size `>= 0x64`, magic, product ID, trailing checksum, a language
     *    offset within the header and, when given, [expectedSourceSha256].
     * 2. Writes and `fsync`s [destination], hashing the written bytes and re-hashing the source
     *    bytes it read, which must still match step 1.
     * 3. Re-inspects [destination]: same size and product ID, valid checksum, empty language and a
     *    SHA-256 equal to the written bytes.
     *
     * [source] is only read. [destination] is deleted when any step fails.
     */
    fun adaptLanguageToUniversal(
        source: File,
        destination: File,
        expectedSourceSha256: String? = null,
        cancel: CancellationCheck = CancellationCheck.NONE,
        progress: (Long) -> Unit = {},
    ): GmeAdaptation {
        val original = source.inputStream().buffered().use { inspect(it, cancel = cancel) }
        require(original.size >= MIN_LANGUAGE_FILE_BYTES) { t(R.string.error_gme_header_is_incomplete) }
        check(expectedSourceSha256 == null || original.sha256 == expectedSourceSha256) {
            t(R.string.error_the_phone_copy_changed_before_language_adaptation)
        }
        val header = ByteArray(HEADER_BYTES)
        source.inputStream().use { input ->
            var read = 0
            while (read < header.size) {
                val count = input.read(header, read, header.size - read)
                require(count >= 0) { t(R.string.error_gme_header_is_incomplete) }
                read += count
            }
        }
        val offset = languageOffset(header) ?: throw IllegalArgumentException(t(R.string.error_gme_header_is_incomplete))
        try {
            val size = original.size
            val checksumAt = size - 4
            val written = MessageDigest.getInstance("SHA-256")
            val reread = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(64 * 1024)
            var position = 0L
            var sum = 0L
            source.inputStream().use { input ->
                FileOutputStream(destination).use { file ->
                    val output = file.buffered(buffer.size)
                    while (true) {
                        cancel.checkCancelled()
                        val count = input.read(buffer)
                        if (count < 0) break
                        check(position + count <= size) { t(R.string.error_the_phone_copy_changed_before_language_adaptation) }
                        reread.update(buffer, 0, count)
                        for (i in 0 until count) {
                            val index = position + i
                            if (index in offset until HEADER_BYTES) buffer[i] = 0
                            if (index < checksumAt) {
                                sum = (sum + (buffer[i].toLong() and 255)) and 0xffffffffL
                            } else {
                                // Every preceding byte has been summed by the time the tail arrives.
                                buffer[i] = (sum ushr (8 * (index - checksumAt).toInt())).toByte()
                            }
                        }
                        written.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                        position += count
                        progress(position)
                    }
                    output.flush()
                    file.fd.sync()
                }
            }
            check(position == size && hex(reread.digest()) == original.sha256) {
                t(R.string.error_the_phone_copy_changed_before_language_adaptation)
            }
            val writtenSha = hex(written.digest())
            cancel.checkCancelled()
            val adapted = destination.inputStream().buffered().use { inspect(it, size, original.id, cancel = cancel) }
            check(adapted.language == null && adapted.sha256 == writtenSha) { t(R.string.error_gme_language_adaptation_failed) }
            return GmeAdaptation(original, adapted, offset)
        } catch (failure: Throwable) {
            destination.delete()
            throw failure
        }
    }

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }
}

/**
 * Pure language rules for `.gme` headers, `.tiptoi.log` pen languages and catalog locales.
 * Header spellings are uppercase ASCII and may be truncated to fit (`ITALIA`, `RUSSIA`).
 */
object GmeLanguage {
    private val codes = mapOf(
        "GERMAN" to "de", "DE" to "de",
        "FRENCH" to "fr", "FR" to "fr",
        "DUTCH" to "nl", "NL" to "nl",
        "ITALIAN" to "it", "ITALIA" to "it", "IT" to "it",
        "RUSSIAN" to "ru", "RUSSIA" to "ru", "RU" to "ru",
        "ENGLISH" to "en", "EN" to "en",
    )

    /** Trimmed uppercase ASCII spelling, or `null` when blank. */
    fun normalize(raw: String?): String? =
        raw?.trim { it.isWhitespace() || it == '\u0000' }?.uppercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }

    /** `de`, `fr`, `nl`, `it`, `ru` or `en` for known spellings (also `de_DE`-style tags); else `null`. */
    fun canonicalCode(raw: String?): String? {
        val value = normalize(raw) ?: return null
        return codes[value] ?: codes[value.substringBefore('_').substringBefore('-')]
    }

    /**
     * True when the pen will accept the file: the file is universal (no header language), the pen
     * language is unknown, or both name the same language (canonical code, else exact spelling).
     */
    fun isCompatible(gmeLanguage: String?, penLanguage: String?): Boolean {
        val file = normalize(gmeLanguage) ?: return true
        val pen = normalize(penLanguage) ?: return true
        val fileCode = canonicalCode(file)
        val penCode = canonicalCode(pen)
        return if (fileCode != null && penCode != null) fileCode == penCode else file == pen
    }

    /** True unless the pen's known language differs from the catalog locale's language. */
    fun catalogLanguageMatchesPen(catalogLanguage: CatalogLanguage, penLanguage: String?): Boolean =
        isCompatible(catalogLanguage.code, penLanguage)

    /** A known pen language that differs from [catalogLanguage]; drives the Title Details note. */
    fun differsFromPen(catalogLanguage: CatalogLanguage?, penLanguage: String?): Boolean =
        catalogLanguage != null && canonicalCode(penLanguage) != null && !catalogLanguageMatchesPen(catalogLanguage, penLanguage)
}
