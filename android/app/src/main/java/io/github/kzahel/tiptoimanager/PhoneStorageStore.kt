package io.github.kzahel.tiptoimanager

import java.io.File

data class PhoneStorageState(
    val audioRetention: AudioRetention,
    val audioUsage: AudioUsage = AudioUsage(0, 0, 0),
    val backups: List<RemovalBackup> = emptyList(),
    /** More → Play books in any language: adapt foreign `.gme` header languages on install (D22). */
    val adaptForeignLanguageAudio: Boolean = true,
)

class PhoneStorageStore(
    directory: File,
    retention: AudioRetention,
    adaptForeignLanguageAudio: Boolean = true,
    private val saveAdaptForeignLanguageAudio: (Boolean) -> Unit = {},
    private val saveRetention: (AudioRetention) -> Unit,
) {
    val downloads by lazy { File(directory, "downloads").apply { mkdirs() } }
    val backups = RemovalBackups(File(directory, "pen-backups"))
    val phoneAudio by lazy { PhoneAudio(downloads, File(directory, "transfer-audio"), backups) }
    val state = ObservableState(PhoneStorageState(retention, adaptForeignLanguageAudio = adaptForeignLanguageAudio))

    internal fun load() {
        // Interrupted downloads never become completed cache entries.
        downloads.listFiles()?.filter { it.name.endsWith(".part") }?.forEach { it.delete() }
        phoneAudio.clearTemporary()
        backups.load()
    }

    @Synchronized
    internal fun setRetention(retention: AudioRetention) {
        saveRetention(retention)
        state.publish(state.value.copy(audioRetention = retention))
    }

    @Synchronized
    internal fun setAdaptForeignLanguageAudio(enabled: Boolean) {
        saveAdaptForeignLanguageAudio(enabled)
        state.publish(state.value.copy(adaptForeignLanguageAudio = enabled))
    }

    @Synchronized
    internal fun updateUsage() {
        state.publish(state.value.copy(audioUsage = phoneAudio.usage(), backups = backups.all))
    }

    fun cache(entry: CatalogEntry): File = File(downloads, entry.cacheKey)

    fun cached(entry: CatalogEntry, demoMode: Boolean = false): Boolean {
        if (demoMode) return false
        val file = cache(entry)
        if (!file.isFile || file.length() != entry.size) return false
        return cachedProductId(file) == entry.id
    }

    internal fun cachedProductId(file: File): Int? = runCatching {
        file.inputStream().use { input ->
            val header = ByteArray(24)
            var offset = 0
            while (offset < header.size) {
                val read = input.read(header, offset, header.size - offset)
                if (read < 0) return@runCatching null
                offset += read
            }
            Gme.productId(header)
        }
    }.getOrNull()

    fun backup(filename: String, entry: CatalogEntry?, profile: PenProfile?, demoMode: Boolean): RemovalBackup? =
        if (demoMode) null else backups.latest(filename, profile?.fingerprint, profile?.identity?.key, profile?.fingerprints.orEmpty(), entry)
}
