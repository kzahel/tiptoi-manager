package io.github.kzahel.tiptoimanager

import android.content.ContentResolver
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.DocumentsContract as Documents
import android.system.Os
import android.system.OsConstants
import androidx.core.net.toUri
import java.io.File
import java.io.InputStream
import java.io.OutputStream

internal class SafPenVolume(private val resolver: ContentResolver) : PenVolume {
    override fun list(treeId: String): List<VolumeEntry> {
        val tree = treeId.toUri()
        val children = Documents.buildChildDocumentsUriUsingTree(tree, Documents.getTreeDocumentId(tree))
        val columns = arrayOf(
            Documents.Document.COLUMN_DOCUMENT_ID,
            Documents.Document.COLUMN_DISPLAY_NAME,
            Documents.Document.COLUMN_SIZE,
            Documents.Document.COLUMN_FLAGS,
            Documents.Document.COLUMN_LAST_MODIFIED,
        )
        val result = mutableListOf<VolumeEntry>()
        val cursor = resolver.query(children, columns, null, null, null) ?: error(t(R.string.error_could_not_read_this_folder))
        cursor.use {
            while (it.moveToNext()) {
                val uri = Documents.buildDocumentUriUsingTree(tree, it.getString(0))
                result.add(VolumeEntry(
                    id = uri.toString(),
                    name = it.getString(1),
                    size = it.getLong(2),
                    supportsRename = it.getInt(3) and Documents.Document.FLAG_SUPPORTS_RENAME != 0,
                    modifiedAt = if (it.isNull(4)) null else it.getLong(4).takeIf { date -> date > 0 },
                ))
            }
        }
        return result
    }

    override fun openRead(docId: String): InputStream? = resolver.openInputStream(docId.toUri())

    override fun createTemp(treeId: String, name: String): VolumeEntry {
        val tree = treeId.toUri()
        val root = Documents.buildDocumentUriUsingTree(tree, Documents.getTreeDocumentId(tree))
        val uri = Documents.createDocument(resolver, root, "application/octet-stream", name)
            ?: error(t(R.string.error_the_storage_provider_could_not_create_a_file))
        try {
            val actualName = documentName(uri)
            check(actualName == name) { t(R.string.error_the_provider_changed_the_temporary_filename) }
            val flags = resolver.query(uri, arrayOf(Documents.Document.COLUMN_FLAGS), null, null, null)?.use {
                if (it.moveToFirst()) it.getInt(0) else 0
            } ?: 0
            return VolumeEntry(uri.toString(), actualName, 0, flags and Documents.Document.FLAG_SUPPORTS_RENAME != 0, null)
        } catch (failure: Throwable) {
            // The caller has no document ID to clean up until this method returns.
            runCatching { Documents.deleteDocument(resolver, uri) }
            throw failure
        }
    }

    override fun writeSynced(docId: String, writer: (OutputStream) -> Unit) {
        val descriptor = resolver.openFileDescriptor(docId.toUri(), "wt")
            ?: error(t(R.string.error_could_not_open_the_temporary_file))
        ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { output ->
            writer(output)
            output.flush()
            descriptor.fileDescriptor.sync()
        }
    }

    override fun rename(docId: String, newName: String): VolumeEntry? {
        val uri = Documents.renameDocument(resolver, docId.toUri(), newName) ?: return null
        try {
            val actualName = documentName(uri)
                ?: error(t(R.string.error_the_provider_changed_the_final_filename_inspect_the_pen))
            return VolumeEntry(uri.toString(), actualName, size = 0, supportsRename = false, modifiedAt = null)
        } catch (failure: Throwable) {
            throw RenamedEntryUnavailable(failure)
        }
    }

    override fun delete(docId: String): Boolean = Documents.deleteDocument(resolver, docId.toUri())

    override fun freeBytes(treeId: String, entries: List<VolumeEntry>): Long? = runCatching {
        val file = entries.firstOrNull { it.name == ".tiptoi.log" } ?: error(t(R.string.error_no_file_descriptor_available))
        resolver.openFileDescriptor(file.id.toUri(), "r")!!.use {
            val stat = Os.fstatvfs(it.fileDescriptor)
            (stat.f_bavail * stat.f_frsize).takeIf { bytes -> bytes >= 0 }
        }
    }.getOrNull() ?: runCatching {
        val tree = treeId.toUri()
        val columns = arrayOf(Documents.Root.COLUMN_DOCUMENT_ID, Documents.Root.COLUMN_AVAILABLE_BYTES)
        var available: Long? = null
        resolver.query(Documents.buildRootsUri(tree.authority!!), columns, null, null, null)?.use {
            while (it.moveToNext()) if (it.getString(0) == Documents.getTreeDocumentId(tree) && !it.isNull(1)) {
                available = it.getLong(1).takeIf { value -> value >= 0 }
            }
        }
        available
    }.getOrNull()

    private fun documentName(uri: Uri): String? =
        resolver.query(uri, arrayOf(Documents.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
}

internal object AndroidLocalStorageOps : LocalStorageOps {
    override fun availableBytes(directory: File): Long = StatFs(directory.path).availableBytes

    override fun syncDirectory(directory: File) {
        val descriptor = Os.open(directory.path, OsConstants.O_RDONLY, 0)
        try {
            Os.fsync(descriptor)
        } finally {
            Os.close(descriptor)
        }
    }
}
