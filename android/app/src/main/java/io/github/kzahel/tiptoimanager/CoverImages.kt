package io.github.kzahel.tiptoimanager

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import java.io.File
import java.util.concurrent.Executors

class CoverImages(private val directory: File) {
    private val worker = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    private val memory = object : LruCache<String, Bitmap>(12 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int = maxOf(1, value.allocationByteCount / 1024)
    }
    /** Main-thread only: listeners waiting for one decode key. */
    private val pending = mutableMapOf<String, MutableList<(Bitmap?) -> Unit>>()
    private val failed = mutableSetOf<String>()
    private val diskGuard = Any()
    fun clearFailures() { failed.clear() }
    fun file(url: String): File = File(directory, sha256(url.toByteArray()) + ".img")

    /** A decoded cover already in the memory cache, without starting any work. */
    fun cached(url: String?, pixels: Int): Bitmap? =
        url?.takeIf(PublisherUrls::image)?.let { memory.get("$it@${target(pixels)}") }

    /**
     * Main-thread callback API for Compose: [onResult] runs once on the main thread with the
     * bitmap, or `null` for a rejected URL or failed download/decode. The returned function
     * unregisters a request that has not completed yet (for example when the key changes).
     */
    fun request(url: String?, pixels: Int, onResult: (Bitmap?) -> Unit): () -> Unit {
        if (url == null || !PublisherUrls.image(url)) { onResult(null); return {} }
        val target = target(pixels)
        val key = "$url@$target"
        memory.get(key)?.let { onResult(it); return {} }
        if (key in failed) { onResult(null); return {} }
        var active = true
        val listener: (Bitmap?) -> Unit = { if (active) onResult(it) }
        enqueue(url, target, key, listener)
        return {
            active = false
            pending[key]?.remove(listener)
        }
    }

    private fun target(pixels: Int) = pixels.coerceIn(48, 1024)

    private fun enqueue(url: String, target: Int, key: String, listener: (Bitmap?) -> Unit) {
        pending[key]?.let { it.add(listener); return }
        pending[key] = mutableListOf(listener)
        worker.execute {
            val bitmap = runCatching {
                val destination = file(url)
                if (!destination.exists()) {
                    val bytes = PublisherHttp.get(url, 5_000_000, PublisherUrls::image)
                    validate(bytes)
                    synchronized(diskGuard) {
                        if (!destination.exists()) atomicWrite(destination, bytes)
                        val files = directory.listFiles()?.filter { it.extension == "img" }?.sortedBy { it.lastModified() }.orEmpty()
                        var total = files.sumOf { it.length() }
                        for (old in files) {
                            if (total <= 64L * 1024 * 1024) break
                            if (old != destination) { val length = old.length(); if (old.delete()) total -= length }
                        }
                    }
                }
                destination.setLastModified(System.currentTimeMillis())
                decode(destination, target) ?: run { destination.delete(); error("Invalid cover image") }
            }.getOrNull()
            main.post {
                if (bitmap != null) memory.put(key, bitmap) else failed.add(key)
                pending.remove(key)?.toList()?.forEach { it(bitmap) }
            }
        }
    }

    private fun validate(bytes: ByteArray) {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth in 1..10_000 && bounds.outHeight in 1..10_000) { "Unsupported cover image." }
    }

    private fun decode(source: File, target: Int): Bitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, options)
        if (options.outWidth !in 1..10_000 || options.outHeight !in 1..10_000) return null
        var sample = 1
        while (options.outWidth / sample > target * 2 || options.outHeight / sample > target * 2) sample *= 2
        options.inSampleSize = sample; options.inJustDecodeBounds = false
        return BitmapFactory.decodeFile(source.path, options)
    }
}
