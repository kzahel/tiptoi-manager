package io.github.kzahel.tiptoimanager

import java.io.File

data class PhoneStorageState(
    val audioRetention: AudioRetention,
    val audioUsage: AudioUsage = AudioUsage(0, 0, 0),
    val backups: List<RemovalBackup> = emptyList(),
)

class PhoneStorageStore(
    directory: File,
    retention: AudioRetention,
    private val saveRetention: (AudioRetention) -> Unit,
) {
    val downloads by lazy { File(directory, "downloads").apply { mkdirs() } }
    val backups = RemovalBackups(File(directory, "pen-backups"))
    val phoneAudio by lazy { PhoneAudio(downloads, File(directory, "transfer-audio"), backups) }
    val state = ObservableState(PhoneStorageState(retention))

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
    internal fun updateUsage() {
        state.publish(state.value.copy(audioUsage = phoneAudio.usage(), backups = backups.all))
    }

    fun cache(entry: CatalogEntry): File = File(downloads, entry.cacheKey)

    fun cached(entry: CatalogEntry, demoMode: Boolean = false): Boolean =
        !demoMode && cache(entry).let { it.isFile && it.length() == entry.size }

    fun backup(filename: String, entry: CatalogEntry?, profile: PenProfile?, demoMode: Boolean): RemovalBackup? =
        if (demoMode) null else backups.latest(filename, profile?.fingerprint, profile?.identity?.key, profile?.fingerprints.orEmpty(), entry)
}
