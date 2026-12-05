package io.github.kzahel.tiptoimanager

import java.io.File
import java.io.InputStream
import java.io.OutputStream

internal data class VolumeEntry(
    val id: String,
    val name: String,
    val size: Long,
    val supportsRename: Boolean,
    val modifiedAt: Long?,
)

/** Tree and document IDs are opaque to the storage core. */
internal interface PenVolume {
    fun list(treeId: String): List<VolumeEntry>
    fun openRead(docId: String): InputStream?

    /**
     * Returns the new ID, actual name and rename capability for an empty file.
     * If inspection fails before returning the ID, attempt to delete the new file.
     */
    fun createTemp(treeId: String, name: String): VolumeEntry

    /** Opens a truncated output stream, then flushes, syncs and closes it after writing. */
    fun writeSynced(docId: String, writer: (OutputStream) -> Unit)

    /**
     * Returns the resulting ID and actual name, or null if the rename was refused.
     * Other fields can be obtained through [list]. If entry inspection fails after a
     * successful rename, throw [RenamedEntryUnavailable] so cleanup leaves the file intact.
     */
    fun rename(docId: String, newName: String): VolumeEntry?

    fun delete(docId: String): Boolean
    fun freeBytes(treeId: String, entries: List<VolumeEntry>): Long?

    /** Read-only volume capacity, when the provider exposes it. */
    fun totalBytes(treeId: String, entries: List<VolumeEntry>): Long? = null

    /**
     * Reads a small file below the pen's `system/` folder strictly read-only. Returns null when it is
     * absent, unreadable or larger than [PendingTapRequests.MAX_LOG_BYTES]. Never creates, modifies or
     * deletes anything inside `system/`.
     */
    fun readSystemFile(treeId: String, relativePath: String): ByteArray? = null
}

/** `system/<name>` paths with plain segments only; rejects traversal, hidden and empty segments. */
internal fun systemPathSegments(relativePath: String): List<String>? {
    val segments = relativePath.split('/')
    return segments.takeIf {
        it.size in 2..4 && it.first().equals("system", true) &&
            it.all { s -> s.isNotEmpty() && !s.startsWith('.') && s.none { c -> c == '\\' || c.code < 32 } }
    }
}

/** The rename succeeded, but the provider could not supply the resulting entry. */
internal class RenamedEntryUnavailable(override val cause: Throwable) : RuntimeException(cause)

internal interface LocalStorageOps {
    fun availableBytes(directory: File): Long
    fun syncDirectory(directory: File)
}
