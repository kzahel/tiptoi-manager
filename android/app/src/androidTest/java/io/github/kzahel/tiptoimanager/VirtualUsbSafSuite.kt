package io.github.kzahel.tiptoimanager

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

internal class VirtualUsbSafSuite(private val context: Context) {
    private val resolver = context.contentResolver
    private val storage = PenStorage(resolver)
    private val volume = SafPenVolume(resolver)
    private val fixtures = File(context.cacheDir, "virtual-usb-suite-${UUID.randomUUID()}")
    private val content = gme(101)
    private val noProgress: (String, Long) -> Unit = { _, _ -> }

    fun run(): String {
        val authority = "${context.packageName}.virtualpen"
        val provider = checkNotNull(context.packageManager.resolveContentProvider(authority, 0))
        check(!provider.exported && provider.grantUriPermissions)
        var primaryFailure: Throwable? = null
        try {
            VirtualPenController.reset()
            check(fixtures.mkdir())
            val passed = mutableListOf<String>()
            fun runCase(name: String, test: () -> Unit) {
                try {
                    test()
                    passed += "$name passed."
                } catch (failure: Exception) {
                    throw IllegalStateException("$name: ${failure.message}", failure)
                }
            }
            runCase("Scan, identity, GME headers, fstatvfs and roots fallback", ::scan)
            runCase("Bounded read-only download log and unavailable system folder", ::downloadLog)
            runCase("Verified install and filename overwrite guards", ::install)
            runCase("Local install and duplicate product guard", ::installLocal)
            runCase("SAF staging and rename fault handling", ::installFaults)
            runCase("Removal backup reload, offline restore and overwrite guard", ::removeAndRestore)
            runCase("Delete refusal and swap during removal preserve backups", ::removeFaults)
            runCase("Same-tree profile swap, stale writes and detach guards", ::swapAndDetach)
            runCase("Verified connection expires across same-pen reconnect", ::connectionSession)
            return passed.joinToString(separator = "\n", postfix = "\n")
        } catch (failure: Throwable) {
            primaryFailure = failure
            throw failure
        } finally {
            fun recordCleanup(block: () -> Unit) {
                try {
                    block()
                } catch (cleanupFailure: Throwable) {
                    primaryFailure?.addSuppressed(cleanupFailure) ?: throw cleanupFailure
                }
            }
            recordCleanup { VirtualPenController.reset() }
            recordCleanup { check(!fixtures.exists() || fixtures.deleteRecursively()) { "Could not clean up virtual USB suite fixtures." } }
        }
    }

    private fun scan() {
        val files = mapOf("Readable.gme" to content, "Unreadable.gme" to ByteArray(12))
        val tree = attach("scan", files, freeBytes = 0)
        val pen = storage.scan(tree)
        check(pen.identity.hasSerial && pen.identity.serialSuffix == "A101" && pen.identity.firmware == "test-fw")
        check(pen.fingerprint == sha256(metadata("VIRTUAL-A101")))
        check(pen.files.single { it.name == "Readable.gme" }.let { it.id == 101 && it.problem == null })
        check(pen.files.single { it.name == "Unreadable.gme" }.let { it.id == null && it.problem == "unreadable_header" })
        check((pen.free ?: 0) > 0) { "fstatvfs did not take precedence over the zero root override." }
        check((pen.totalBytes ?: 0) >= checkNotNull(pen.free))

        val fallbackBytes = 123_456_789L
        val fallbackCapacity = 3_900_000_000L
        val fallback = attach("scan-fallback", files, freeBytes = fallbackBytes,
            faults = VirtualPenFaults(failMetadataStatFd = true), capacityBytes = fallbackCapacity)
        val metadataUri = volume.list(fallback.toString()).single { it.name == ".tiptoi.log" }.id
        expectFailure<FileNotFoundException> {
            resolver.openFileDescriptor(Uri.parse(metadataUri), "r")?.close()
        }
        val fallbackPen = storage.scan(fallback)
        check(fallbackPen.free == fallbackBytes && fallbackPen.identity == pen.identity)
        check(fallbackPen.totalBytes == fallbackCapacity)
    }

    private fun downloadLog() {
        val log = ByteArray(PendingTapRequests.MAX_LOG_BYTES).apply { this[0] = 0xd1.toByte() }
        val tree = attach("log", systemFiles = mapOf("Download.LOG" to log))
        check(storage.scan(tree).pendingTapAudioIds == listOf(209))
        check(storage.scan(tree).files.isEmpty())
        checkDisk(tree, "system")
        val system = File(context.cacheDir, "virtual-pen/log/system")
        check(system.list()?.toList() == listOf("Download.LOG"))
        check(File(system, "Download.LOG").readBytes().contentEquals(log))

        val oversized = attach("oversized-log", systemFiles = mapOf("download.log" to (log + 0.toByte())))
        check(volume.readSystemFile(oversized.toString(), PendingTapRequests.DOWNLOAD_LOG) == null)
        val missing = attach("missing-system")
        check(storage.scan(missing).pendingTapAudioIds.isEmpty())
        checkDisk(missing)
        val inaccessible = attach("unreadable-system", systemFiles = mapOf("download.log" to log),
            faults = VirtualPenFaults(failSystemChildrenQuery = true))
        check(storage.scan(inaccessible).pendingTapAudioIds.isEmpty())
    }

    private fun install() {
        val legacyEntry = entry("Märchen.gme")
        val legacyName = checkNotNull(legacyEntry.legacyFilename)
        val existing = gme(101, seed = 37)
        val tree = attach("install", mapOf("Existing.GME" to existing, legacyName to existing))
        val snapshot = storage.scan(tree)
        val source = source("install")
        storage.install(snapshot, entry("Installed.gme"), source, noProgress)
        verifyOnPen(tree, "Installed.gme", content, 101)
        val duplicate = R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved
        expectStorageFailure(duplicate) { storage.install(snapshot, entry("existing.gme"), source, noProgress) }
        expectStorageFailure(duplicate) { storage.install(snapshot, legacyEntry, source, noProgress) }
        verifyOnPen(tree, "Existing.GME", existing, 101)
        verifyOnPen(tree, legacyName, existing, 101)
        checkDisk(tree, "Installed.gme", "Existing.GME", legacyName)
    }

    private fun installLocal() {
        val tree = attach("local")
        val snapshot = storage.scan(tree)
        val staged = source("local")
        val checked = staged.inputStream().use { Gme.inspect(it) }
        storage.installLocal(snapshot, "Custom.gme", staged, checked, noProgress)
        verifyOnPen(tree, "Custom.gme", content, 101)
        expectFailure<IllegalStateException>(t(R.string.error_custom_product_in_use, 101, "Custom.gme")) {
            storage.installLocal(snapshot, "Duplicate.gme", staged, checked, noProgress)
        }
        checkDisk(tree, "Custom.gme")
    }

    private fun installFaults() {
        val source = source("install-faults")
        val destination = "Final.gme"
        fun reject(root: String, faults: VirtualPenFaults, message: Int) {
            val tree = attach(root, faults = faults)
            expectStorageFailure(message) {
                storage.install(storage.scan(tree), entry(destination), source, noProgress)
            }
            checkDisk(tree)
        }
        reject("wrong-temp", VirtualPenFaults(mutateTempName = true),
            R.string.error_the_provider_changed_the_temporary_filename)
        reject("unsupported-rename", VirtualPenFaults(refuseSupportsRename = true),
            R.string.error_this_storage_provider_cannot_safely_finalize_an_install)
        reject("corrupt", VirtualPenFaults(corruptNextWrite = true),
            R.string.error_read_back_hash_differs_from_the_phone_copy)
        reject("rename-refused", VirtualPenFaults(failRename = true),
            R.string.error_could_not_finalize_the_verified_file)

        val wrongName = attach("wrong-final", faults = VirtualPenFaults(mutateFinalName = true))
        expectStorageFailure(R.string.error_the_provider_changed_the_final_filename_inspect_the_pen) {
            storage.install(storage.scan(wrongName), entry(destination), source, noProgress)
        }
        verifyOnPen(wrongName, "changed-$destination", content, 101)
        checkDisk(wrongName, "changed-$destination")

        val message = "Virtual pen refused the finalized display-name query."
        val unreadable = VirtualPenFaults(throwAfterRenameNameQuery = true)
        val direct = attach("direct-rename", faults = unreadable)
        val stage = volume.createTemp(direct.toString(), ".tiptoi-manager-test.part")
        volume.writeSynced(stage.id) { it.write(content) }
        val wrapper = expectFailure<RenamedEntryUnavailable> { volume.rename(stage.id, destination) }
        check(wrapper.cause.message == message)
        verifyOnPen(direct, destination, content, 101)
        checkDisk(direct, destination)

        val throughStorage = attach("rename-query", faults = unreadable)
        expectFailure<IllegalStateException>(message) {
            storage.install(storage.scan(throughStorage), entry(destination), source, noProgress)
        }
        verifyOnPen(throughStorage, destination, content, 101)
        checkDisk(throughStorage, destination)
    }

    private fun removeAndRestore() {
        val name = "Removable.gme"
        val tree = attach("remove-restore", mapOf(name to content))
        val snapshot = storage.scan(tree)
        val backups = File(fixtures, "remove-restore")
        val removed = storage.remove(snapshot, snapshot.files.single(), backups, noProgress)
        checkDisk(tree)
        check(storage.scan(tree).files.isEmpty())
        val loaded = verifiedBackup(backups, snapshot, name)
        check(removed == loaded)

        // Restore solely from the reloaded backup, without a cached file or catalog entry.
        storage.restore(storage.scan(tree), loaded, progress = noProgress)
        verifyOnPen(tree, name, content, 101)
        expectStorageFailure(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved) {
            storage.restore(storage.scan(tree), loaded, progress = noProgress)
        }
        verifyOnPen(tree, name, content, 101)
        checkDisk(tree, name)
    }

    private fun removeFaults() {
        val name = "Retained.gme"
        val tree = attach("delete-refused", mapOf(name to content), faults = VirtualPenFaults(failDelete = true))
        val pen = storage.scan(tree)
        val refusedBackups = File(fixtures, "delete-refused")
        expectStorageFailure(R.string.error_removal_was_not_confirmed_the_phone_backup_is_safe_scan_again) {
            storage.remove(pen, pen.files.single(), refusedBackups, noProgress)
        }
        verifiedBackup(refusedBackups, pen, name)
        verifyOnPen(tree, name, content, 101)
        checkDisk(tree, name)

        val swapRoot = "remove-swap"
        val swapTree = attach(swapRoot, mapOf(name to content))
        val beforeSwap = storage.scan(swapTree)
        val swapBackups = File(fixtures, swapRoot)
        val replacement = gme(101, seed = 82)
        var ejectedPen: File? = null
        expectStorageFailure(R.string.error_the_pen_changed_the_backup_is_safe) {
            storage.remove(beforeSwap, beforeSwap.files.single(), swapBackups) { message, bytes ->
                if (message == t(R.string.msg_rechecking_pen_file) && bytes == content.size.toLong()) {
                    ejectedPen = VirtualPenController.swapPen(swapRoot, metadata("VIRTUAL-B202"),
                        mapOf(name to replacement))
                }
            }
        }
        verifiedBackup(swapBackups, beforeSwap, name)
        check(File(checkNotNull(ejectedPen), name).readBytes().contentEquals(content))
        check(storage.scan(swapTree).identity.serialSuffix == "B202")
        verifyOnPen(swapTree, name, replacement, 101)
        checkDisk(swapTree, name)
    }

    private fun swapAndDetach() {
        val root = "same-tree"
        val name = "OnPen.gme"
        val tree = attach(root, mapOf(name to content))
        val profileFile = File(fixtures, "profiles.json")
        val profiles = PenProfiles(profileFile).apply { load() }
        fun observe(pen: PenSnapshot) = profiles.observe(pen.identity, pen.fingerprint, pen.tree.toString(),
            pen.files.map { SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt) },
            pen.free, System.currentTimeMillis())

        val penA = storage.scan(tree)
        val profileA = observe(penA)
        check(observe(storage.scan(tree)).id == profileA.id)
        val other = gme(202)
        VirtualPenController.swapPen(root, metadata("VIRTUAL-B202"), mapOf(name to other))
        val penB = storage.scan(tree)
        val profileB = observe(penB)
        check(penA.tree == penB.tree && penA.fingerprint != penB.fingerprint && penA.identity.key != penB.identity.key)
        check(UUID.fromString(profileA.id) != UUID.fromString(profileB.id))
        val loaded = PenProfiles(profileFile).apply { load() }
        check(loaded.all.associate { it.identity.key to it.id } ==
            mapOf(penA.identity.key to profileA.id, penB.identity.key to profileB.id))
        expectStorageFailure(R.string.error_the_connected_pen_changed_scan_it_again) {
            storage.install(penA, entry("Stale.gme"), source("stale"), noProgress)
        }
        verifyOnPen(tree, name, other, 202)
        checkDisk(tree, name)

        VirtualPenController.detach(root)
        expectStorageFailure(R.string.error_could_not_read_this_folder) { storage.scan(tree) }
        val docId = penB.files.single().uri.toString()
        expectFailure<FileNotFoundException> { volume.openRead(docId)?.close() }
        expectFailure<FileNotFoundException> { volume.createTemp(tree.toString(), ".tiptoi-manager-detached.part") }
        expectFailure<FileNotFoundException> { volume.rename(docId, "Detached.gme") }
        expectFailure<FileNotFoundException> { volume.delete(docId) }
        checkDisk(tree, name)
    }

    private fun attach(
        rootId: String,
        files: Map<String, ByteArray> = emptyMap(),
        freeBytes: Long? = null,
        faults: VirtualPenFaults = VirtualPenFaults(),
        capacityBytes: Long? = null,
        systemFiles: Map<String, ByteArray> = emptyMap(),
    ): Uri = VirtualPenController.attachPen(rootId, metadata("VIRTUAL-A101"), files, freeBytes, faults, capacityBytes, systemFiles)

    private fun connectionSession() {
        val prefsName = "virtual-connection-${UUID.randomUUID()}"
        val session = PenSessionStore(PenProfiles(File(fixtures, "connection-profiles.json")),
            context.getSharedPreferences(prefsName, Context.MODE_PRIVATE))
        try {
            session.load()
            val tree = attach("connection")
            session.record(storage.scan(tree))
            val initial = session.state.value
            check(initial.writablePen != null)
            session.record(storage.scan(tree), expectedConnectionId = initial.connectionId)
            check(session.state.value.connectionId == initial.connectionId)

            VirtualPenController.detach("connection")
            session.clearConnection()
            attach("connection")
            // A scan started before detach cannot re-publish the old connection.
            session.record(storage.scan(tree), expectedConnectionId = initial.connectionId)
            check(session.state.value.writablePen == null)
            session.record(storage.scan(tree))
            val reconnected = session.state.value
            check(reconnected.writablePen?.fingerprint == initial.writablePen?.fingerprint)
            check(reconnected.selectedProfileId == initial.selectedProfileId)
            check(reconnected.connectionId != initial.connectionId)
        } finally {
            context.deleteSharedPreferences(prefsName)
        }
    }

    private fun verifyOnPen(tree: Uri, name: String, expected: ByteArray, id: Int) {
        val file = storage.scan(tree).files.single { it.name == name }
        val readBack = checkNotNull(resolver.openInputStream(file.uri)).use {
            Gme.inspect(it, expected.size.toLong(), id)
        }
        check(readBack.sha256 == sha256(expected)) { "Unexpected finalized bytes for $name." }
    }

    private fun checkDisk(tree: Uri, vararg names: String) {
        val directory = File(context.cacheDir, "virtual-pen/${DocumentsContract.getTreeDocumentId(tree)}")
        val actual = checkNotNull(directory.list()).toSet()
        check(actual == names.toSet() + ".tiptoi.log") { "Unexpected virtual-pen files: $actual" }
    }

    private fun verifiedBackup(directory: File, from: PenSnapshot, name: String): RemovalBackup {
        val backup = RemovalBackups(directory).apply { load() }.all.single()
        check(backup.filename == name && backup.fingerprint == from.fingerprint && backup.identityKey == from.identity.key)
        check(backup.audioId == 101 && backup.size == content.size.toLong() && backup.sha256 == sha256(content))
        check(backup.file.readBytes().contentEquals(content))
        check(backup.directory.list()?.toSet() == setOf("backup.json", "content.gme"))
        return backup
    }

    private fun source(name: String) = File(fixtures, "$name.gme").apply { writeBytes(content) }

    private fun entry(name: String) =
        CatalogEntry(101, "synthetic", "https://cdn.ravensburger.de/db/applications/${Uri.encode(name)}",
            name, content.size.toLong())

    private fun metadata(serial: String) = ByteArray(64).apply {
        for ((index, field) in listOf(serial, "test-fw", "de", "virtual").withIndex()) {
            field.toByteArray(Charsets.US_ASCII).copyInto(this, index * 16)
        }
    }

    private fun gme(id: Int, seed: Int = 0): ByteArray {
        // Cross the 64 KiB streaming buffer with synthetic data only.
        val bytes = ByteArray(70_003) { (it + seed).toByte() }
        val words = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        words.putInt(0x08, 0x238b)
        words.putInt(0x14, id)
        val checksumOffset = bytes.size - Int.SIZE_BYTES
        val checksum = (0 until checksumOffset).sumOf { bytes[it].toInt() and 0xff }
        words.putInt(checksumOffset, checksum)
        return bytes
    }

    private fun expectStorageFailure(message: Int, action: () -> Unit) {
        expectFailure<IllegalStateException>(t(message), action)
    }

    private inline fun <reified T : Exception> expectFailure(message: String? = null, action: () -> Unit): T {
        try {
            action()
        } catch (failure: Exception) {
            if (failure is T && (message == null || failure.message == message)) return failure
            throw IllegalStateException("Expected ${T::class.java.simpleName}${message?.let { ": $it" }.orEmpty()}, " +
                "received ${failure.javaClass.simpleName}: ${failure.message}", failure)
        }
        error("Expected ${T::class.java.simpleName}, but the operation succeeded.")
    }
}
