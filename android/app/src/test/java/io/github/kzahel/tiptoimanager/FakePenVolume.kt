package io.github.kzahel.tiptoimanager

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** In-memory pens can share a tree mount. Document IDs remain bound to their original pen. */
internal class FakePenVolume : PenVolume {
    internal class Document(
        val id: String,
        var name: String,
        var bytes: ByteArray,
        val supportsRename: Boolean,
        val modifiedAt: Long?,
    ) {
        fun entry() = VolumeEntry(id, name, bytes.size.toLong(), supportsRename, modifiedAt)
    }

    class Pen(private val penId: Int, serial: String, firmware: String, language: String = "DE") {
        internal val documents = linkedMapOf<String, Document>()
        private var nextId = 0
        var freeBytes: Long? = 32L * 1024 * 1024
        var totalBytes: Long? = null
        /** Files below `system/`, keyed by relative path; outside [documents] like a real subfolder. */
        val systemFiles = linkedMapOf<String, ByteArray>()

        init {
            put(".tiptoi.log", metadata(serial, firmware, language))
        }

        fun put(name: String, bytes: ByteArray, modifiedAt: Long? = null, supportsRename: Boolean = true): VolumeEntry {
            val existing = documents.values.firstOrNull { it.name == name }
            val id = existing?.id ?: "$penId:${nextId++}"
            val document = Document(id, name, bytes.copyOf(), supportsRename, modifiedAt)
            documents[id] = document
            return document.entry()
        }

        fun bytes(name: String): ByteArray? = documents.values.firstOrNull { it.name == name }?.bytes?.copyOf()

        fun names(): Set<String> = documents.values.map { it.name }.toSet()
    }

    private var nextPenId = 0
    private val mounts = mutableMapOf<String, Pen>()
    val created = mutableListOf<VolumeEntry>()
    val renameRequests = mutableListOf<String>()
    val deleteRequests = mutableListOf<String>()
    val writes = mutableListOf<String>()
    val systemReads = mutableListOf<String>()

    var supportsRename = true
    var tempName: (String) -> String = { it }
    var finalName: (String) -> String = { it }
    var refuseRename = false
    var renamedEntryError: IOException? = null
    var refuseDelete = false
    var beforeDelete: (String) -> Unit = {}
    var afterDelete: (String) -> Unit = {}
    var systemReadFailure: Exception? = null
    var afterWriteChunk: (Int) -> Unit = {}
    var afterWrite: (ByteArray) -> ByteArray = { it }

    fun pen(serial: String, firmware: String = "7GE0026", language: String = "DE") = Pen(nextPenId++, serial, firmware, language)

    fun attach(treeId: String, pen: Pen) {
        mounts[treeId] = pen
    }

    fun detach(treeId: String) {
        mounts.remove(treeId)
    }

    override fun list(treeId: String): List<VolumeEntry> = mountedPen(treeId).documents.values.map { it.entry() }

    override fun openRead(docId: String): InputStream? = mountedDocument(docId)?.bytes?.inputStream()

    override fun createTemp(treeId: String, name: String): VolumeEntry =
        mountedPen(treeId).put(tempName(name), byteArrayOf(), supportsRename = supportsRename).also { created.add(it) }

    override fun writeSynced(docId: String, writer: (OutputStream) -> Unit) {
        val document = mountedDocument(docId) ?: throw IOException("Document unavailable")
        writes.add(docId)
        val buffer = ByteArrayOutputStream()
        val output = object : OutputStream() {
            override fun write(value: Int) = write(byteArrayOf(value.toByte()), 0, 1)

            override fun write(bytes: ByteArray, offset: Int, count: Int) {
                if (mountedDocument(docId) !== document) throw IOException("Pen disconnected during write")
                buffer.write(bytes, offset, count)
                document.bytes = buffer.toByteArray()
                afterWriteChunk(buffer.size())
            }
        }
        output.use(writer)
        if (mountedDocument(docId) !== document) throw IOException("Pen disconnected before sync")
        document.bytes = afterWrite(buffer.toByteArray())
    }

    override fun rename(docId: String, newName: String): VolumeEntry? {
        renameRequests.add(newName)
        val pen = owner(docId) ?: return null
        val document = pen.documents.getValue(docId)
        val name = finalName(newName)
        if (refuseRename || !document.supportsRename) return null
        if (pen.documents.values.any { it.id != docId && it.name.equals(name, true) }) return null
        document.name = name
        renamedEntryError?.let { throw RenamedEntryUnavailable(it) }
        return document.entry()
    }

    override fun delete(docId: String): Boolean {
        deleteRequests.add(docId)
        beforeDelete(docId)
        if (refuseDelete || owner(docId)?.documents?.remove(docId) == null) return false
        afterDelete(docId)
        return true
    }

    override fun freeBytes(treeId: String, entries: List<VolumeEntry>): Long? = mountedPen(treeId).freeBytes

    override fun totalBytes(treeId: String, entries: List<VolumeEntry>): Long? = mountedPen(treeId).totalBytes

    override fun readSystemFile(treeId: String, relativePath: String): ByteArray? {
        systemReads.add(relativePath)
        if (systemPathSegments(relativePath) == null) return null
        systemReadFailure?.let { throw it }
        return mountedPen(treeId).systemFiles.entries.firstOrNull { it.key.equals(relativePath, true) }
            ?.value?.takeIf { it.size <= PendingTapRequests.MAX_LOG_BYTES }?.copyOf()
    }

    private fun mountedPen(treeId: String): Pen = mounts[treeId] ?: throw IOException("Pen detached")

    private fun owner(docId: String): Pen? = mounts.values.firstOrNull { docId in it.documents }

    private fun mountedDocument(docId: String) = owner(docId)?.documents?.get(docId)

    companion object {
        fun metadata(serial: String, firmware: String = "7GE0026", language: String = "DE"): ByteArray {
            val bytes = ByteArray(64)
            listOf(serial, firmware, language, "TEST").forEachIndexed { index, value ->
                val field = value.toByteArray(Charsets.US_ASCII)
                require(field.size <= 16)
                field.copyInto(bytes, index * 16)
            }
            return bytes
        }

        fun gme(productId: Int, size: Int = 64, payload: Int = 0): ByteArray {
            require(size >= 28)
            val buffer = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
            buffer.putInt(0x08, 0x238b)
            buffer.putInt(0x14, productId)
            val bytes = buffer.array()
            val checksumOffset = size - Int.SIZE_BYTES
            for (index in 24 until checksumOffset) bytes[index] = (index + payload).toByte()
            var checksum = 0
            for (index in 0 until checksumOffset) checksum += bytes[index].toInt() and 0xff
            buffer.putInt(checksumOffset, checksum)
            return bytes
        }
    }
}
