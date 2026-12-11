package io.github.kzahel.tiptoimanager

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.URI
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

data class CatalogEntry(val id: Int, val version: String, val url: String, val filename: String, val size: Long) {
    val title: String get() = filename.removeSuffix(".gme").replace('_', ' ')
        .replace(Regex("(?<=[a-zäöü])(?=[A-ZÄÖÜ])"), " ")
    val cacheKey: String get() = sha256("$url|$version|$size".toByteArray()) + ".gme"

    // Only recognize an old spelling when the CDN URL corroborates the decoded filename.
    val legacyFilename: String? get() = legacySpelling(filename)?.takeIf { filename == urlFilename() }

    fun matchesLegacyFile(name: String, audioId: Int?): Boolean =
        audioId == id && '\uFFFD' in name && legacyFilename.equals(name, true)

    fun matchesFile(name: String, audioId: Int?): Boolean =
        filename.equals(name, true) || matchesLegacyFile(name, audioId)

    fun matchesTitleFile(name: String, audioId: Int?): Boolean = audioId == id && matchesFile(name, audioId)

    fun conflictsWithFile(name: String, audioId: Int?): Boolean = matchesFile(name, audioId ?: id)

    /** A matching destination name is occupied regardless of the file's header. */
    fun occupiesDestination(name: String): Boolean = filename.equals(name, true) || name.equals(legacyFilename, true)

    fun repairSavedFilename(): CatalogEntry {
        if ('\uFFFD' !in filename) return this
        val decoded = urlFilename() ?: return this
        return if (legacySpelling(decoded) == filename && Catalog.safeFilename(decoded)) copy(filename = decoded) else this
    }

    private fun urlFilename(): String? = runCatching { URI(url).path.substringAfterLast('/') }.getOrNull()

    private fun legacySpelling(name: String): String? {
        val latin1 = Charsets.ISO_8859_1
        if (name.all { it.code < 128 } || !latin1.newEncoder().canEncode(name)) return null
        return name.toByteArray(latin1).toString(Charsets.UTF_8).takeIf { '\uFFFD' in it }
    }
}

internal fun hasInstallSpace(free: Long?, size: Long, requiredReserve: Long? = null): Boolean {
    if (free == null) return requiredReserve == null
    val reserve = requiredReserve ?: 1_048_576
    return free >= reserve && free - reserve >= size
}

fun sha256(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256")
    .digest(bytes).joinToString("") { "%02x".format(it.toInt() and 255) }

/** Matches the literal HTTPS authority before any path-specific allowlist checks. */
internal fun URI.hasAllowedHttpsAuthority(): Boolean =
    scheme == "https" && host != null && rawUserInfo == null && rawFragment == null &&
        (rawAuthority == host || rawAuthority == "$host:443")

internal fun URI.hasSafePublisherPath(): Boolean =
    !rawPath.contains("%2f", true) && !rawPath.contains("%5c", true) &&
        path.split('/').none { it == "." || it == ".." } &&
        path.none { it == '\\' || it.code < 32 || it.code in 127..159 }

internal data class CatalogFileKey(val id: Int, val filename: String, val version: String, val url: String)
internal fun CatalogEntry.fileKey() = CatalogFileKey(id, filename, version, url)

object Catalog {
    const val URL = "https://cdn.ravensburger.de/db/tiptoi2.csv"
    private val gmePaths = mapOf(
        "cdn.ravensburger.de" to "/db/applications/",
        "files.tiptoi.ravensburger.cloud" to "/applications/",
    )

    private fun downloadUri(value: String): URI? = runCatching { URI(value) }.getOrNull()
        ?.takeIf { it.hasAllowedHttpsAuthority() && it.host in gmePaths }

    fun allowedUrl(value: String): Boolean = downloadUri(value) != null

    fun allowedCsvUrl(value: String): Boolean {
        val uri = downloadUri(value) ?: return false
        return uri.host == "cdn.ravensburger.de" && uri.rawQuery == null && uri.rawPath == "/db/tiptoi2.csv"
    }

    fun allowedGmeUrl(value: String): Boolean {
        val uri = downloadUri(value) ?: return false
        return uri.rawQuery == null && uri.hasSafePublisherPath() &&
            uri.rawPath.startsWith(gmePaths.getValue(uri.host)) && uri.rawPath.endsWith(".gme", true)
    }

    // CSV fields can contain commas, quotes and newlines. Do not split by comma.
    fun rows(text: String): List<List<String>> {
        val rows = mutableListOf<List<String>>()
        var row = mutableListOf<String>()
        val field = StringBuilder()
        var quoted = false
        var i = 0
        while (i < text.length) {
            val c = text[i]
            if (c == '"') {
                if (quoted && i + 1 < text.length && text[i + 1] == '"') { field.append('"'); i++ }
                else quoted = !quoted
            } else if (c == ',' && !quoted) {
                row.add(field.toString()); field.clear()
            } else if (c == '\n' && !quoted) {
                row.add(field.toString().trimEnd('\r')); field.clear()
                rows.add(row); row = mutableListOf()
            } else field.append(c)
            i++
        }
        require(!quoted) { t(R.string.error_the_catalog_contains_an_incomplete_quoted_field) }
        if (field.isNotEmpty() || row.isNotEmpty()) {
            row.add(field.toString().trimEnd('\r')); rows.add(row)
        }
        return rows
    }

    fun parse(bytes: ByteArray): List<CatalogEntry> {
        // The public CSV currently uses Latin-1 filenames. Preserve valid UTF-8 if the feed switches.
        val text = try {
            Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: CharacterCodingException) {
            bytes.toString(Charsets.ISO_8859_1)
        }
        return parse(text)
    }

    fun parse(text: String): List<CatalogEntry> = rows(text).mapNotNull { row ->
        if (row.size != 5) return@mapNotNull null
        val id = row[0].toIntOrNull() ?: return@mapNotNull null
        val size = row[4].toLongOrNull() ?: return@mapNotNull null
        if ((id !in 1..999 && id != 14999) || size !in 28..2_000_000_000L) return@mapNotNull null
        if (!allowedGmeUrl(row[2])) return@mapNotNull null
        val filename = row[3].let { if (it.endsWith(".gme", true)) it else "$it.gme" }
        if (!safeFilename(filename)) return@mapNotNull null
        CatalogEntry(id, row[1], row[2], filename, size)
    }.distinctBy(CatalogEntry::fileKey).sortedBy { it.title.lowercase() }

    fun safeFilename(name: String): Boolean = name.isNotBlank() && !name.startsWith('.') &&
        name.length <= 200 && name.none { it == '/' || it == '\\' || it.code < 32 } && name.endsWith(".gme", true)
}

data class GmeResult(val id: Int, val size: Long, val sha256: String)

object Gme {
    fun productId(header: ByteArray): Int {
        require(header.size >= 24) { t(R.string.error_gme_header_is_incomplete) }
        require(word(header, 8) == 0x238bL) { t(R.string.error_not_a_recognized_gme_file) }
        val id = word(header, 20)
        require(id in 0..Int.MAX_VALUE.toLong()) { t(R.string.error_unsupported_product_id) }
        return id.toInt()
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
        val header = ByteArray(24)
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
                if (index < 24) header[index.toInt()] = buffer[i]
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
        return GmeResult(id, size, digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) })
    }
}

object Downloads {
    fun fetch(url: String, destination: File, expectedSize: Long? = null, progress: (Long) -> Unit = {}) =
        fetch(url, destination, expectedSize, CancellationCheck.NONE, progress)

    fun fetch(url: String, destination: File, expectedSize: Long? = null, cancel: CancellationCheck,
              progress: (Long) -> Unit = {}) {
        val allowed = if (expectedSize == null) Catalog::allowedCsvUrl else Catalog::allowedGmeUrl
        var current = url
        repeat(6) {
            cancel.checkCancelled()
            require(allowed(current)) { t(R.string.error_download_source_must_be_the_ravensburger_https_cdn) }
            val connection = URI(current).toURL().openConnection() as HttpsURLConnection
            connection.connectTimeout = 20_000
            connection.readTimeout = 30_000
            connection.setRequestProperty("User-Agent", PublisherHttp.AGENT)
            connection.instanceFollowRedirects = false
            var registration: AutoCloseable? = null
            try {
                registration = cancel.onCancel {
                    // Disconnect may itself block on the connection implementation.
                    Thread({ runCatching { connection.disconnect() } }, "cancel-download").start()
                }
                cancel.checkCancelled()
                val code = connection.responseCode
                cancel.checkCancelled()
                if (code in listOf(301, 302, 303, 307, 308)) {
                    val location = connection.getHeaderField("Location") ?: error(t(R.string.error_redirect_has_no_destination))
                    current = URI(current).resolve(location).toString()
                } else {
                    check(code == 200) { t(R.string.error_the_download_server_returned_http_1_d, code) }
                    val limit = expectedSize ?: 5_000_000L
                    connection.inputStream.use { input ->
                        destination.outputStream().buffered().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                cancel.checkCancelled()
                                val n = input.read(buffer)
                                cancel.checkCancelled()
                                if (n < 0) break
                                total += n
                                check(total <= limit) { t(R.string.error_download_exceeded_the_expected_size) }
                                output.write(buffer, 0, n)
                                progress(total)
                            }
                            check(expectedSize == null || total == expectedSize) { t(R.string.error_download_ended_before_all_bytes_arrived) }
                        }
                    }
                    cancel.checkCancelled()
                    return
                }
            } catch (failure: Exception) {
                cancel.checkCancelled()
                throw failure
            } finally {
                registration?.close()
                connection.disconnect()
            }
        }
        error(t(R.string.error_too_many_download_redirects))
    }
}
