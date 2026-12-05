package io.github.kzahel.tiptoimanager

import android.content.ContentResolver
import android.content.Context
import android.content.pm.ProviderInfo
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.os.Process
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.file.Files
import java.util.UUID

internal data class VirtualPenFaults(
    val refuseSupportsRename: Boolean = false,
    val mutateTempName: Boolean = false,
    val mutateFinalName: Boolean = false,
    val failRename: Boolean = false,
    val throwAfterRenameNameQuery: Boolean = false,
    val corruptNextWrite: Boolean = false,
    val failDelete: Boolean = false,
    val failMetadataStatFd: Boolean = false,
    val failSystemChildrenQuery: Boolean = false,
)

/** In-process controls for disposable fixtures. The controller lock covers all provider operations. */
internal object VirtualPenController {
    private lateinit var directory: File
    private val roots = mutableMapOf<String, VirtualPen>()

    @Synchronized
    fun initialize(cacheDir: File) {
        directory = File(cacheDir, "virtual-pen")
    }

    @Synchronized
    fun reset() {
        roots.clear()
        check(directory.deleteRecursively()) { "Could not clean up the virtual pens." }
    }

    @Synchronized
    fun attachPen(
        rootId: String,
        metadata64: ByteArray,
        files: Map<String, ByteArray> = emptyMap(),
        freeBytesOverride: Long? = null,
        faults: VirtualPenFaults = VirtualPenFaults(),
        capacityBytesOverride: Long? = null,
        systemFiles: Map<String, ByteArray> = emptyMap(),
    ): Uri {
        require(rootId.matches(Regex("[a-zA-Z0-9_-]+")) && metadata64.size == 64)
        require(metadataName !in files)
        roots.remove(rootId)
        val folder = File(directory, rootId)
        check(folder.deleteRecursively() && folder.mkdirs())
        val pen = VirtualPen(rootId, folder, freeBytesOverride, capacityBytesOverride, faults)
        for ((name, bytes) in files + (metadataName to metadata64)) {
            val file = pen.fileNamed(name)
            file.writeBytes(bytes)
            pen.add(file)
        }
        if (systemFiles.isNotEmpty()) {
            val system = File(folder, "system").apply { check(mkdir()) }
            pen.add(system)
            for ((name, bytes) in systemFiles) {
                pen.add(File(system, pen.fileNamed(name).name).apply { writeBytes(bytes) })
            }
        }
        roots[rootId] = pen
        return DocumentsContract.buildTreeDocumentUri("${BuildConfig.APPLICATION_ID}.virtualpen", rootId)
    }

    @Synchronized
    fun detach(rootId: String) {
        roots.remove(rootId)
    }

    /** Mount a replacement at the same tree and keep the ejected pen's backing files for inspection. */
    @Synchronized
    fun swapPen(rootId: String, metadata64: ByteArray, files: Map<String, ByteArray>): File {
        val previous = checkNotNull(roots[rootId])
        val ejected = Files.createTempDirectory(directory.toPath(), "ejected-").resolve(rootId)
        Files.move(previous.folder.toPath(), ejected)
        attachPen(rootId, metadata64, files)
        return ejected.toFile()
    }

    fun <T> withRoots(action: (Map<String, VirtualPen>) -> T): T = synchronized(this) {
        if (Binder.getCallingUid() != Process.myUid()) {
            throw SecurityException("Virtual pens are private to the app UID.")
        }
        action(roots)
    }

    const val metadataName = ".tiptoi.log"
}

internal class VirtualPen(
    val rootId: String,
    val folder: File,
    val freeBytesOverride: Long?,
    val capacityBytesOverride: Long?,
    val faults: VirtualPenFaults,
) {
    val documents = mutableMapOf<String, File>()
    var unreadableNameId: String? = null
    var corruptNextWrite = faults.corruptNextWrite
    var corruptOnReadId: String? = null

    fun add(file: File): String = "$rootId:${UUID.randomUUID()}".also { documents[it] = file }

    fun fileNamed(name: String): File {
        require(name.isNotEmpty() && name != "." && name != ".." && '/' !in name && '\\' !in name)
        return File(folder, name)
    }
}

/** Real SAF calls and file descriptors for synthetic pens, present in the debug APK only. */
class FakePenDocumentsProvider : DocumentsProvider() {
    override fun attachInfo(context: Context, info: ProviderInfo) {
        check(!info.exported && info.grantUriPermissions)
        // DocumentsProvider requires an exported declaration to initialize its URI matcher.
        // The copy leaves the system's registration private and all data calls enforce the app UID.
        super.attachInfo(context, ProviderInfo(info).apply { exported = true })
    }

    override fun onCreate(): Boolean {
        VirtualPenController.initialize(checkNotNull(context).cacheDir)
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? =
        VirtualPenController.withRoots { super.call(method, arg, extras) }

    override fun queryRoots(projection: Array<out String>?): Cursor = VirtualPenController.withRoots { roots ->
        val columns = projection ?: arrayOf(Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE,
            Root.COLUMN_FLAGS, Root.COLUMN_AVAILABLE_BYTES, Root.COLUMN_CAPACITY_BYTES)
        MatrixCursor(columns).apply {
            for (pen in roots.values) {
                addRow(columns.map { column ->
                    when (column) {
                        Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE -> pen.rootId
                        Root.COLUMN_FLAGS -> Root.FLAG_SUPPORTS_CREATE
                        Root.COLUMN_AVAILABLE_BYTES -> pen.freeBytesOverride
                        Root.COLUMN_CAPACITY_BYTES -> pen.capacityBytesOverride
                        else -> null
                    }
                })
            }
        }
    }

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?): Cursor =
        withPen(parentDocumentId) { pen ->
            val parent = if (parentDocumentId == pen.rootId) pen.folder else pen.document(parentDocumentId)
            if (!parent.isDirectory) throw FileNotFoundException(parentDocumentId)
            if (parent != pen.folder && pen.faults.failSystemChildrenQuery) throw SecurityException("Virtual system/ is unreadable.")
            documentCursor(projection).apply {
                for ((id, file) in pen.documents) if (file.parentFile == parent) addDocument(pen, id, file)
            }
        }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor =
        withPen(documentId) { pen ->
            if (pen.unreadableNameId == documentId && projection?.contains(Document.COLUMN_DISPLAY_NAME) == true) {
                pen.unreadableNameId = null
                throw IllegalStateException("Virtual pen refused the finalized display-name query.")
            }
            val file = if (documentId == pen.rootId) pen.folder else pen.document(documentId)
            documentCursor(projection).apply { addDocument(pen, documentId, file) }
        }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean =
        documentId.startsWith("$parentDocumentId:")

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor =
        withPen(documentId) { pen ->
            val file = pen.document(documentId)
            check(file.parentFile == pen.folder || mode == "r") { "Virtual system files are read-only." }
            // Both resolver read APIs reach this same provider callback. Reject just the raw FD
            // request in this in-process fixture so the metadata stream and identity stay readable.
            if (pen.faults.failMetadataStatFd && file.name == VirtualPenController.metadataName && mode == "r" &&
                Thread.currentThread().stackTrace.any {
                    it.className == ContentResolver::class.java.name && it.methodName == "openFileDescriptor"
                }) {
                throw FileNotFoundException("Virtual pen refused the metadata stat descriptor.")
            }
            if (mode == "r" && pen.corruptOnReadId == documentId) {
                pen.corruptOnReadId = null
                // Inject after the actual write, flush and fsync, just before read-back.
                RandomAccessFile(file, "rw").use {
                    val first = it.readUnsignedByte()
                    it.seek(0)
                    it.writeByte(first xor 1)
                    it.fd.sync()
                }
            }
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.parseMode(mode)).also {
                if (mode != "r" && pen.corruptNextWrite) {
                    pen.corruptNextWrite = false
                    pen.corruptOnReadId = documentId
                }
            }
        }

    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String =
        withPen(parentDocumentId) { pen ->
            if (parentDocumentId != pen.rootId) throw FileNotFoundException(parentDocumentId)
            val name = if (pen.faults.mutateTempName) "changed-$displayName" else displayName
            val file = pen.fileNamed(name)
            if (!file.createNewFile()) throw IOException("Virtual pen destination already exists.")
            pen.add(file)
        }

    override fun renameDocument(documentId: String, displayName: String): String? = withPen(documentId) { pen ->
        val source = pen.document(documentId)
        check(source.parentFile == pen.folder && !source.isDirectory)
        val target = pen.fileNamed(if (pen.faults.mutateFinalName) "changed-$displayName" else displayName)
        if (pen.faults.failRename || target.exists() || !source.renameTo(target)) {
            throw rejectedMutation("rename")
        }
        // Keep the old ID live, as real providers may do. Erroneous cleanup could delete the final file.
        pen.documents[documentId] = target
        if (pen.faults.throwAfterRenameNameQuery) pen.unreadableNameId = documentId
        null // DocumentsProvider interprets null here as a successful rename with an unchanged ID.
    }

    override fun deleteDocument(documentId: String) = withPen(documentId) { pen ->
        val file = pen.document(documentId)
        check(file.parentFile == pen.folder && !file.isDirectory)
        if (pen.faults.failDelete || !file.delete()) throw rejectedMutation("delete")
        pen.documents.remove(documentId)
        Unit
    }

    // The provider delete callback returns void. DocumentsContract maps this transport failure
    // to false for delete and null for rename (a null rename ID would report success).
    private fun rejectedMutation(operation: String) = IOException("Virtual pen refused $operation.")

    private fun <T> withPen(documentId: String, action: (VirtualPen) -> T): T =
        VirtualPenController.withRoots { roots ->
            action(roots[documentId.substringBefore(':')] ?: throw FileNotFoundException("Virtual pen is detached."))
        }

    private fun VirtualPen.document(id: String): File = documents[id] ?: throw FileNotFoundException(id)

    private fun documentCursor(projection: Array<out String>?): MatrixCursor = MatrixCursor(projection ?: arrayOf(
        Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
        Document.COLUMN_SIZE, Document.COLUMN_FLAGS, Document.COLUMN_LAST_MODIFIED,
    ))

    private fun MatrixCursor.addDocument(pen: VirtualPen, id: String, file: File) {
        val directory = file.isDirectory
        addRow(columnNames.map { column ->
            when (column) {
                Document.COLUMN_DOCUMENT_ID -> id
                Document.COLUMN_DISPLAY_NAME -> if (id == pen.rootId) pen.rootId else file.name
                Document.COLUMN_MIME_TYPE -> if (directory) Document.MIME_TYPE_DIR else "application/octet-stream"
                Document.COLUMN_SIZE -> if (directory) null else file.length()
                Document.COLUMN_LAST_MODIFIED -> file.lastModified()
                Document.COLUMN_FLAGS -> when {
                    id == pen.rootId -> Document.FLAG_DIR_SUPPORTS_CREATE
                    directory || file.parentFile != pen.folder -> 0
                    else -> Document.FLAG_SUPPORTS_WRITE or Document.FLAG_SUPPORTS_DELETE or
                        (if (pen.faults.refuseSupportsRename) 0 else Document.FLAG_SUPPORTS_RENAME)
                }
                else -> null
            }
        })
    }
}
