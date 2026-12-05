package io.github.kzahel.tiptoimanager

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import androidx.core.graphics.createBitmap
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.util.Locale
import kotlin.math.roundToInt

private const val MAX_COVER_DIMENSION = 720

/**
 * Re-encodes one user-chosen photo to a JPEG whose longer side is at most `maxDimension`.
 * Injectable so [CoverOverrides] stays JVM-testable; [AndroidCoverPhotoCodec] is the app codec.
 */
fun interface CoverPhotoCodec {
    /** Throws for anything that is not a decodable image. */
    fun encode(source: File, maxDimension: Int, quality: Int): ByteArray
}

/**
 * App-private cover photos chosen by the user for custom or unmatched titles.
 *
 * Hard boundaries: files live only under [directory] (`filesDir/cover-overrides`), are never
 * uploaded, never written to a pen, and never replace a publisher cover unless the user picked
 * one for that filename. Removing an override touches only its own file, never pen audio,
 * phone downloads or removal backups (those live in separate roots, see [PhoneAudio]).
 *
 * Keys are SHA-256 of the trimmed, lowercased filename, so a name never becomes a path. Stored
 * images are bounded to [maxDimension] px and [maxBytes]; input is capped at [maxInputBytes].
 */
class CoverOverrides(
    val directory: File,
    private val codec: CoverPhotoCodec,
    val maxDimension: Int = MAX_COVER_DIMENSION,
    val maxBytes: Int = 512 * 1024,
    val maxInputBytes: Int = 40 * 1024 * 1024,
) {
    init {
        require(maxDimension in 1..MAX_COVER_DIMENSION && maxBytes > 0 && maxInputBytes > 0)
    }

    /** Bumped on every change so Compose screens re-resolve covers. */
    val revision = ObservableState(0L)

    /** Per-file generations let a replacement invalidate its own cover even with identical mtimes. */
    @Volatile private var present: Map<String, Long> = emptyMap()

    fun key(filename: String): String {
        val normalized = filename.trim().lowercase(Locale.ROOT)
        require(normalized.isNotEmpty()) { "A cover override needs a filename." }
        return sha256("cover-override-v1:$normalized".toByteArray(Charsets.UTF_8))
    }

    private fun file(filename: String) = File(directory, key(filename) + ".jpg")

    /** The stored override and its generation, or null when it is missing or out of bounds. */
    internal fun overridePhoto(filename: String): Pair<File, Long>? {
        if (filename.isBlank()) return null
        val key = key(filename)
        val stamp = present[key] ?: return null
        val file = File(directory, "$key.jpg")
        return if (isOwnFile(file) && file.isFile && file.length() in 1..maxBytes.toLong()) file to stamp else null
    }

    fun overrideFile(filename: String): File? = overridePhoto(filename)?.first

    fun hasOverride(filename: String): Boolean = overrideFile(filename) != null

    /** Indexes stored overrides and removes interrupted writes left by a previous process. */
    @Synchronized
    fun load() {
        val files = if (Files.isSymbolicLink(directory.toPath())) emptyArray() else directory.listFiles().orEmpty()
        files.filter { it.name.matches(PART_FILE) }.forEach { it.delete() }
        present = files.filter { it.isFile && it.name.matches(KEY_FILE) && isOwnFile(it) }
            .associate { it.name.removeSuffix(".jpg") to revision.value + 1 }
        bump()
    }

    /**
     * Stages at most [maxInputBytes] from [input] (plus one byte to detect overflow). The caller
     * closes the stream. Encoding failure leaves the previous override in place.
     */
    @Synchronized
    fun setOverride(filename: String, input: InputStream): File {
        val destination = file(filename)
        check(directory.isDirectory || directory.mkdirs()) { "Could not open cover storage." }
        check(isOwnFile(destination)) { "Unexpected cover override path." }
        val source = File.createTempFile("cover-input-", ".part", directory)
        try {
            readBounded(input, source)
            val encoded = encodeWithinBounds(source)
            val temporary = File.createTempFile("cover-jpeg-", ".part", directory)
            try {
                FileOutputStream(temporary).use { it.write(encoded); it.fd.sync() }
                check(temporary.renameTo(destination)) { "That photo could not be saved." }
            } finally {
                temporary.delete()
            }
            present = present + (destination.name.removeSuffix(".jpg") to revision.value + 1)
            bump()
            return destination
        } finally {
            source.delete()
        }
    }

    /** Deletes only this filename's override. Returns true when one was removed. */
    @Synchronized
    fun removeOverride(filename: String): Boolean {
        val target = runCatching { file(filename) }.getOrNull() ?: return false
        val key = target.name.removeSuffix(".jpg")
        if (!target.exists()) {
            if (key in present) {
                present = present - key
                bump()
            }
            return false
        }
        check(isOwnFile(target)) { "Unexpected cover override path." }
        check(target.delete()) { "Could not delete the cover photo." }
        present = present - key
        bump()
        return true
    }

    private fun bump() = revision.publish(revision.value + 1)

    private fun isOwnFile(file: File): Boolean =
        !Files.isSymbolicLink(directory.toPath()) && !Files.isSymbolicLink(file.toPath()) &&
            file.canonicalFile == File(directory.canonicalFile, file.name)

    private fun readBounded(input: InputStream, source: File) {
        source.outputStream().use { output ->
            val buffer = ByteArray(64 * 1024)
            var remaining = maxInputBytes
            while (remaining > 0) {
                val count = input.read(buffer, 0, minOf(remaining, buffer.size))
                if (count < 0) break
                if (count == 0) {
                    val byte = input.read()
                    if (byte < 0) break
                    output.write(byte)
                    remaining--
                } else {
                    output.write(buffer, 0, count)
                    remaining -= count
                }
            }
            require(remaining > 0 || input.read() < 0) { "That photo is too large." }
            require(remaining < maxInputBytes) { "That photo is empty." }
        }
    }

    /** Tries decreasing quality, then decreasing dimensions, until the result fits [maxBytes]. */
    private fun encodeWithinBounds(source: File): ByteArray {
        val dimensions = listOf(maxDimension, maxDimension * 3 / 4, maxDimension / 2, maxDimension / 3)
            .filter { it == maxDimension || it >= 64 }.distinct()
        for (dimension in dimensions) {
            for (quality in listOf(85, 70, 55)) {
                val encoded = codec.encode(source, dimension, quality)
                require(encoded.isNotEmpty()) { "That photo could not be read." }
                if (encoded.size <= maxBytes) return encoded
            }
        }
        error("That photo could not be made small enough.")
    }

    private companion object {
        val KEY_FILE = Regex("[0-9a-f]{64}\\.jpg")
        val PART_FILE = Regex("(?:[0-9a-f]{64}\\.jpg|cover-(?:input|jpeg)-[0-9]+)\\.part")
    }
}

/** BitmapFactory sampling + scaling, honoring EXIF orientation and flattening onto white. */
object AndroidCoverPhotoCodec : CoverPhotoCodec {
    override fun encode(source: File, maxDimension: Int, quality: Int): ByteArray {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, bounds)
        require(bounds.outWidth in 1..20_000 && bounds.outHeight in 1..20_000) { "That photo could not be read." }
        val orientation = try {
            ExifInterface(source.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (_: IOException) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val decoded = BitmapFactory.decodeFile(source.path, BitmapFactory.Options().apply {
            inSampleSize = sampleSize(bounds, maxDimension)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        })
            ?: throw IllegalArgumentException("That photo could not be read.")
        try {
            val scale = minOf(1f, maxDimension.toFloat() / maxOf(decoded.width, decoded.height))
            val (flipX, rotation) = when (orientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> -1f to 0f
                ExifInterface.ORIENTATION_ROTATE_180 -> 1f to 180f
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> -1f to 180f
                ExifInterface.ORIENTATION_TRANSPOSE -> -1f to 270f
                ExifInterface.ORIENTATION_ROTATE_90 -> 1f to 90f
                ExifInterface.ORIENTATION_TRANSVERSE -> -1f to 90f
                ExifInterface.ORIENTATION_ROTATE_270 -> 1f to 270f
                else -> 1f to 0f
            }
            val matrix = Matrix().apply {
                setScale(scale * flipX, scale)
                postRotate(rotation)
            }
            val rect = RectF(0f, 0f, decoded.width.toFloat(), decoded.height.toFloat())
            matrix.mapRect(rect)
            matrix.postTranslate(-rect.left, -rect.top)
            val flat = createBitmap(
                rect.width().roundToInt().coerceAtLeast(1),
                rect.height().roundToInt().coerceAtLeast(1),
            )
            try {
                Canvas(flat).apply {
                    drawColor(Color.WHITE)
                    drawBitmap(decoded, matrix, Paint(Paint.FILTER_BITMAP_FLAG))
                }
                val output = ByteArrayOutputStream()
                check(flat.compress(Bitmap.CompressFormat.JPEG, quality, output)) { "That photo could not be saved." }
                return output.toByteArray()
            } finally {
                flat.recycle()
            }
        } finally {
            decoded.recycle()
        }
    }

    /** Decodes for display, using one descriptor across both passes in case the photo is replaced. */
    fun decode(file: File, pixels: Int): Bitmap? = file.inputStream().use { input ->
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeStream(input, null, bounds)
        if (bounds.outWidth !in 1..MAX_COVER_DIMENSION || bounds.outHeight !in 1..MAX_COVER_DIMENSION) return null
        input.channel.position(0)
        BitmapFactory.decodeStream(input, null, BitmapFactory.Options().apply {
            inSampleSize = sampleSize(bounds, pixels.coerceIn(48, 1024))
        })
    }

    private fun sampleSize(bounds: BitmapFactory.Options, target: Int): Int {
        var sample = 1
        val longestSide = maxOf(bounds.outWidth, bounds.outHeight)
        while (longestSide > 2L * target * sample) sample *= 2
        return sample
    }
}
