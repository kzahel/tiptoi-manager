package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

class PenStorageCoreTest {
    @get:Rule val temporary = TemporaryFolder()

    private val volume = FakePenVolume()
    private val pen = volume.pen("FAKE-A01").also { volume.attach(TREE, it) }
    private val otherPen = volume.pen("FAKE-B02")
    private val localOps = FakeLocalStorageOps()
    private val core = PenStorageCore(volume, localOps)
    private val content = FakePenVolume.gme(PRODUCT)
    private val entry = CatalogEntry(PRODUCT, "1", "https://cdn.ravensburger.de/db/applications/Book.gme", NAME, content.size.toLong())
    private val snapshot get() = core.scan(TREE)
    private val backupRoot get() = File(temporary.root, "backups")
    private val noProgress: (String, Long) -> Unit = { _, _ -> }

    @Test fun scanIdentifiesPenAndKeepsCompanionFilesAndUnreadableHeaders() {
        val metadata = FakePenVolume.metadata("FAKE-A01")
        val expectedIdentity = PenIdentity.parse(metadata)
        val entry = pen.put(NAME, content, modifiedAt = 751L)
        pen.put("a companion.gme", content)
        pen.put("Broken.GME", byteArrayOf(1))
        pen.put("notes.txt", byteArrayOf(2))
        pen.put(".tiptoi-manager-interrupted.part", byteArrayOf(3))

        assertEquals(sha256(metadata) to expectedIdentity, core.identify(TREE))
        val scanned = snapshot
        assertEquals(TREE, scanned.treeId)
        assertEquals(sha256(metadata), scanned.fingerprint)
        assertEquals(expectedIdentity, scanned.identity)
        assertEquals(pen.freeBytes, scanned.free)
        assertEquals(listOf("a companion.gme", NAME, "Broken.GME"), scanned.files.map { it.name })
        assertEquals(listOf(PRODUCT, PRODUCT, null), scanned.files.map { it.id })
        assertEquals(PenVolumeFile(entry.id, NAME, content.size.toLong(), PRODUCT, null, 751L), scanned.files[1])
        assertEquals("unreadable_header", scanned.files.last().problem)
    }

    @Test fun scanReadsDownloadLogAndCapacityStrictlyReadOnly() {
        assertEquals(emptyList<Int>(), snapshot.pendingTapAudioIds)
        assertNull(snapshot.total)

        val log = byteArrayOf(0xd1.toByte(), 0x00)
        pen.systemFiles["system/download.log"] = log.copyOf()
        pen.totalBytes = 3_900_000_000L
        val documentsBefore = pen.names()
        volume.systemReads.clear()

        val scanned = snapshot
        assertEquals(listOf(209), scanned.pendingTapAudioIds)
        assertEquals(3_900_000_000L, scanned.total)
        assertEquals(pen.freeBytes, scanned.free)
        assertEquals(listOf(PendingTapRequests.DOWNLOAD_LOG), volume.systemReads)
        assertArrayEquals(log, pen.systemFiles.getValue("system/download.log"))
        assertEquals(setOf("system/download.log"), pen.systemFiles.keys)
        assertEquals(documentsBefore, pen.names())
        assertTrue(volume.created.isEmpty() && volume.writes.isEmpty())
        assertTrue(volume.renameRequests.isEmpty() && volume.deleteRequests.isEmpty())

        // Oversized or odd payloads are ignored rather than guessed at; safety rescans skip the log.
        pen.systemFiles["system/download.log"] = ByteArray(PendingTapRequests.MAX_LOG_BYTES + 2) { 1 }
        assertEquals(emptyList<Int>(), snapshot.pendingTapAudioIds)
        pen.systemFiles["system/download.log"] = byteArrayOf(0xd1.toByte())
        assertEquals(emptyList<Int>(), snapshot.pendingTapAudioIds)
        volume.systemReads.clear()
        val lean = core.scan(TREE, details = false)
        assertTrue(volume.systemReads.isEmpty())
        assertNull(lean.total)
        assertNull(volume.readSystemFile(TREE, "system/../.tiptoi.log"))
        assertNull(volume.readSystemFile(TREE, ".tiptoi.log"))
    }

    @Test fun anUnreadableDownloadLogDoesNotInvalidateThePenScan() {
        pen.put(NAME, content)
        volume.systemReadFailure = SecurityException("The provider denied access to system/")
        val scanned = snapshot
        assertTrue(scanned.identity.hasSerial)
        assertEquals(NAME, scanned.files.single().name)
        assertEquals(pen.freeBytes, scanned.free)
        assertTrue(scanned.pendingTapAudioIds.isEmpty())
    }

    @Test fun attachDetachAndSwapCanReuseTheSameTree() {
        val initial = snapshot
        volume.detach(TREE)
        assertThrows(IOException::class.java) { core.identify(TREE) }
        assertThrows(IOException::class.java) { core.scan(TREE) }

        volume.attach(TREE, otherPen)
        assertEquals(TREE, snapshot.treeId)
        assertNotEquals(initial.identity, snapshot.identity)
        assertNotEquals(initial.fingerprint, snapshot.fingerprint)
        rejected(R.string.error_the_connected_pen_changed_scan_it_again) { install(initial) }
        assertEquals(setOf(".tiptoi.log"), otherPen.names())
        assertNoStageCreated()

        volume.attach(TREE, pen)
        assertEquals(initial, snapshot)
    }

    @Test fun firmwareChangeKeepsSerialIdentityButInvalidatesTransferFingerprint() {
        val initial = snapshot
        pen.put(".tiptoi.log", FakePenVolume.metadata("FAKE-A01", firmware = "7GE0027"))
        assertEquals(initial.identity.key, snapshot.identity.key)
        assertNotEquals(initial.fingerprint, snapshot.fingerprint)
        rejected(R.string.error_the_connected_pen_changed_scan_it_again) { install(initial) }
        assertNoStageCreated()
    }

    @Test fun installVerifiesAndRenamesWithExistingCompanionsAtTheSpaceThreshold() {
        val companion = FakePenVolume.gme(PRODUCT, payload = 1)
        pen.put("Companion.gme", companion)
        pen.freeBytes = entry.size + SPACE_MARGIN
        val updates = mutableListOf<Pair<String, Long>>()

        install(progress = { message, bytes -> updates.add(message to bytes) })

        assertEquals(listOf(
            t(R.string.msg_checking_cached_file) to 0L,
            t(R.string.msg_copying_to_pen) to entry.size,
            t(R.string.msg_reading_back_from_pen) to 0L,
            t(R.string.msg_reading_back_from_pen) to entry.size,
        ), updates)
        val stage = volume.created.single()
        assertTrue(stage.name.matches(Regex("""\.tiptoi-manager-[0-9a-f-]{36}\.part""")))
        assertEquals(listOf(stage.id), volume.writes)
        assertEquals(listOf(NAME), volume.renameRequests)
        assertTrue(volume.deleteRequests.isEmpty())
        assertArrayEquals(content, pen.bytes(NAME))
        assertArrayEquals(companion, pen.bytes("Companion.gme"))
        assertEquals(setOf(".tiptoi.log", NAME, "Companion.gme"), pen.names())
    }

    @Test fun installRejectsInvalidCachedChecksumBeforeStaging() {
        val corrupt = content.copyOf().also { it[24] = (it[24] + 1).toByte() }
        rejected(R.string.error_gme_checksum_failed_file_may_be_incomplete_or_corrupt) {
            core.install(snapshot, entry, cache(corrupt), noProgress)
        }
        assertNoStageCreated()
    }

    @Test fun installRejectsTooLittleSpaceBeforeStaging() {
        pen.freeBytes = entry.size + SPACE_MARGIN - 1
        rejected(R.string.error_the_pen_does_not_have_enough_free_space) { install() }
        assertNoStageCreated()
    }

    @Test fun automaticInstallRechecksTheLargerReserveAgainstLiveFreeSpace() {
        val approved = snapshot
        val cached = cache(content)
        for (free in listOf(null, entry.size + AUTO_INSTALL_RESERVE - 1)) {
            pen.freeBytes = free
            rejected(R.string.error_the_pen_does_not_have_enough_free_space) {
                core.install(approved, entry, cached, CancellationCheck.NONE, AUTO_INSTALL_RESERVE, progress = noProgress)
            }
        }
        assertNoStageCreated()
    }

    @Test fun installRejectsACaseInsensitiveFilenameCollisionBeforeStaging() {
        val existing = FakePenVolume.gme(PRODUCT + 1)
        pen.put("bOOK.GME", existing)
        rejected(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved) { install() }
        assertArrayEquals(existing, pen.bytes("bOOK.GME"))
        assertNoStageCreated()
    }

    @Test fun installRejectsALegacyLatin1FilenameCollisionBeforeStaging() {
        val legacyName = "Fu�.gme"
        val catalogEntry = legacyEntry()
        assertEquals(legacyName, catalogEntry.legacyFilename)
        pen.put(legacyName, content)
        rejected(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved) { install(catalogEntry = catalogEntry) }
        assertArrayEquals(content, pen.bytes(legacyName))
        assertNoStageCreated()
    }

    @Test fun installRejectsAnUnreadableLegacyLatin1FilenameBeforeStaging() {
        val legacyName = "Fu�.gme"
        val unreadable = byteArrayOf(1)
        pen.put(legacyName, unreadable)
        rejected(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved) { install(catalogEntry = legacyEntry()) }
        assertArrayEquals(unreadable, pen.bytes(legacyName))
        assertNoStageCreated()
    }

    @Test fun installCleansStageWhenProviderDoesNotSupportRename() {
        volume.supportsRename = false
        rejected(R.string.error_this_storage_provider_cannot_safely_finalize_an_install) { install() }
        assertTrue(volume.writes.isEmpty())
        assertStageCleaned()
    }

    @Test fun installCleansTheActualStageWhenProviderChangesItsName() {
        val actualName = ".provider-temp.part"
        volume.tempName = { actualName }
        rejected(R.string.error_the_provider_changed_the_temporary_filename) { install() }
        assertEquals(actualName, volume.created.single().name)
        assertTrue(volume.writes.isEmpty())
        assertStageCleaned()
    }

    @Test fun installCleansStageWhenProviderRefusesRename() {
        volume.refuseRename = true
        rejected(R.string.error_could_not_finalize_the_verified_file) { install() }
        assertEquals(listOf(NAME), volume.renameRequests)
        assertStageCleaned(renameAttempted = true)
    }

    @Test fun installReportsMutatedFinalFilenameAndRetainsTheVerifiedBytes() {
        val actualName = "Book renamed.gme"
        volume.finalName = { actualName }
        rejected(R.string.error_the_provider_changed_the_final_filename_inspect_the_pen) { install() }
        assertEquals(listOf(NAME), volume.renameRequests)
        assertTrue(volume.deleteRequests.isEmpty())
        assertEquals(setOf(".tiptoi.log", actualName), pen.names())
        assertArrayEquals(content, pen.bytes(actualName))
    }

    @Test fun installLeavesFinalizedFileIntactWhenProviderCannotInspectTheRenameResult() {
        val failure = IOException("Name query failed")
        volume.renamedEntryError = failure
        assertSame(failure, assertThrows(IOException::class.java) { install() })
        assertTrue(volume.deleteRequests.isEmpty())
        assertEquals(setOf(".tiptoi.log", NAME), pen.names())
        assertArrayEquals(content, pen.bytes(NAME))
    }

    @Test fun installCleansStageAfterAnIoErrorDuringWrite() {
        val failure = IOException("Write failed")
        volume.afterWriteChunk = {
            assertTrue(it in 1 until LARGE_SIZE)
            throw failure
        }
        assertSame(failure, assertThrows(IOException::class.java) { installLarge() })
        assertStageCleaned()
    }

    @Test fun installCleansStageAfterAMidWriteDisconnectIfThePenReconnects() {
        volume.afterWriteChunk = {
            assertTrue(it in 1 until LARGE_SIZE)
            volume.detach(TREE)
        }
        volume.beforeDelete = { volume.attach(TREE, pen) }

        val failure = assertThrows(IOException::class.java) { installLarge() }

        assertEquals("Pen disconnected during write", failure.message)
        assertStageCleaned()
    }

    @Test fun installAttemptsStageCleanupEvenIfThePenStaysDisconnected() {
        volume.afterWriteChunk = { volume.detach(TREE) }

        assertThrows(IOException::class.java) { installLarge() }
        val stage = volume.created.single()
        assertEquals(listOf(stage.id), volume.deleteRequests)
        assertTrue(volume.renameRequests.isEmpty())
        assertEquals(setOf(".tiptoi.log", stage.name), pen.names())
        assertTrue(pen.bytes(stage.name)!!.size in 1 until LARGE_SIZE)
    }

    @Test fun installRejectsSilentWriteCorruptionAndCleansStage() {
        volume.afterWrite = { data -> data.also { it[24] = (it[24] + 1).toByte() } }
        rejected(R.string.error_read_back_hash_differs_from_the_phone_copy) { install() }
        assertStageCleaned()
    }

    @Test fun installRefusesToFinalizeAfterThePenSwapsDuringReadBack() {
        rejected(R.string.error_the_pen_changed_during_installation) {
            install(progress = afterReadBack { volume.attach(TREE, otherPen) })
        }
        val stage = volume.created.single()
        assertTrue(volume.renameRequests.isEmpty())
        assertEquals(listOf(stage.id), volume.deleteRequests)
        assertEquals(setOf(".tiptoi.log", stage.name), pen.names())
        assertEquals(setOf(".tiptoi.log"), otherPen.names())
    }

    @Test fun installPreservesADestinationThatAppearsAfterCopy() {
        val existing = FakePenVolume.gme(PRODUCT + 1)
        val name = "BOOK.GME"
        rejected(R.string.error_the_destination_appeared_during_transfer_preserving_it) {
            install(progress = afterReadBack { pen.put(name, existing) })
        }
        assertStageCleaned(remaining = setOf(name))
        assertArrayEquals(existing, pen.bytes(name))
    }

    @Test fun installPreservesALegacyDestinationThatAppearsAfterCopy() {
        val existing = FakePenVolume.gme(PRODUCT, payload = 1)
        val catalogEntry = legacyEntry()
        val legacyName = requireNotNull(catalogEntry.legacyFilename)
        rejected(R.string.error_the_destination_appeared_during_transfer_preserving_it) {
            install(catalogEntry = catalogEntry, progress = afterReadBack { pen.put(legacyName, existing) })
        }
        assertStageCleaned(remaining = setOf(legacyName))
        assertArrayEquals(existing, pen.bytes(legacyName))
    }

    @Test fun localInstallAcceptsBothProductIdBoundsAndUnknownFreeSpace() {
        pen.freeBytes = null
        assertNull(snapshot.free)
        for (id in listOf(0, 999)) {
            val bytes = FakePenVolume.gme(id)
            val filename = "Local-$id.gme"
            localInstall(bytes = bytes, filename = filename)
            assertArrayEquals(bytes, pen.bytes(filename))
        }
        assertEquals(listOf(0, 999), snapshot.files.map { it.id })
    }

    @Test fun localInstallRejectsNegativeAndTooLargeProductIdsBeforeStaging() {
        val valid = inspect(content)
        for (id in listOf(-1, 1000)) {
            rejected(R.string.error_unsupported_custom_product_id) {
                localInstall(source = valid.copy(id = id))
            }
        }
        assertNoStageCreated()
    }

    @Test fun localInstallRejectsAProductIdAlreadyOnPen() {
        val existing = FakePenVolume.gme(PRODUCT, payload = 1)
        pen.put("Other.gme", existing)
        rejected(R.string.error_custom_product_in_use) { localInstall() }
        assertArrayEquals(existing, pen.bytes("Other.gme"))
        assertNoStageCreated()
    }

    @Test fun localInstallRejectsAProductIdThatAppearsAfterCopy() {
        val existing = FakePenVolume.gme(PRODUCT, payload = 1)
        rejected(R.string.error_custom_product_in_use) {
            localInstall(progress = afterReadBack { pen.put("Other.gme", existing) })
        }
        assertStageCleaned(remaining = setOf("Other.gme"))
        assertArrayEquals(existing, pen.bytes("Other.gme"))
    }

    @Test fun removeRefusesBothWaysOfIdentifyingTheSharedSupportFile() {
        pen.put("Support.gme", FakePenVolume.gme(14999))
        pen.put("wissenmanage.GME", content)
        val scanned = snapshot

        for (selected in scanned.files) {
            rejected(R.string.error_shared_support_files_cannot_be_removed_here) { remove(scanned, selected) }
        }

        assertEquals(setOf(".tiptoi.log", "Support.gme", "wissenmanage.GME"), pen.names())
        assertNoDeleteOrBackup()
    }

    @Test fun removeRefusesASelectionWhoseFileMetadataChangedSinceScan() {
        val initial = installRemovalFixture()
        pen.put(NAME, content, modifiedAt = 752L)
        rejected(R.string.error_this_file_changed_since_the_scan_scan_again_before_removing_it) { remove(initial) }
        assertArrayEquals(content, pen.bytes(NAME))
        assertNoDeleteOrBackup()
    }

    @Test fun removeRefusesWhenPhoneBackupSpaceIsOneByteBelowTheThreshold() {
        val initial = installRemovalFixture()
        localOps.freeBytes = entry.size + SPACE_MARGIN - 1
        rejected(R.string.msg_the_phone_needs_more_space_for_a_backup_nothing_was_removed_from_the) { remove(initial) }
        assertArrayEquals(content, pen.bytes(NAME))
        assertNoDeleteOrBackup()
    }

    @Test fun removeCleansTheIncompleteBackupIfVerificationFailsBeforeDelete() {
        val initial = installRemovalFixture()
        rejected(R.string.error_backup_verification_failed_nothing_was_removed) {
            remove(initial, progress = { message, _ ->
                if (message == t(R.string.msg_checking_phone_backup)) {
                    val contentPart = File(backupRoot.listFiles()!!.single(), "content.part")
                    contentPart.writeBytes(FakePenVolume.gme(PRODUCT, payload = 1))
                }
            })
        }
        assertArrayEquals(content, pen.bytes(NAME))
        assertNoDeleteOrBackup()
    }

    @Test fun removeRetainsTheVerifiedBackupIfSameSizePenContentChangesDuringBackup() {
        val original = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val changed = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE, payload = 1)
        val initial = installRemovalFixture(original)
        rejected(R.string.error_the_pen_file_changed_during_backup_it_was_not_removed) {
            remove(initial, progress = duringBackup { pen.put(NAME, changed, modifiedAt = 751L) })
        }
        assertTrue(volume.deleteRequests.isEmpty())
        assertArrayEquals(changed, pen.bytes(NAME))
        assertBackup(initial, original)
    }

    @Test fun removeRetainsTheVerifiedBackupIfPenSwapsDuringBackup() {
        val original = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val onOtherPen = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE, payload = 1)
        val initial = installRemovalFixture(original)
        otherPen.put(NAME, onOtherPen, modifiedAt = 751L)
        rejected(R.string.msg_the_pen_or_file_changed_the_backup_is_safe_the_file_was_not_removed) {
            remove(initial, progress = duringBackup { volume.attach(TREE, otherPen) })
        }
        assertTrue(volume.deleteRequests.isEmpty())
        assertArrayEquals(original, pen.bytes(NAME))
        assertArrayEquals(onOtherPen, otherPen.bytes(NAME))
        assertBackup(initial, original)
    }

    @Test fun removeRetainsTheVerifiedBackupIfDeleteReturnsFalse() {
        val initial = installRemovalFixture()
        volume.refuseDelete = true
        rejected(R.string.error_removal_was_not_confirmed_the_phone_backup_is_safe_scan_again) { remove(initial) }
        assertEquals(listOf(initial.files.single().docId), volume.deleteRequests)
        assertArrayEquals(content, pen.bytes(NAME))
        assertBackup(initial)
    }

    @Test fun removeRetainsTheVerifiedBackupIfDeleteThrows() {
        val initial = installRemovalFixture()
        val failure = IOException("Delete failed")
        volume.beforeDelete = {
            assertBackup(initial)
            throw failure
        }
        assertSame(failure, assertThrows(IOException::class.java) { remove(initial) })
        assertEquals(listOf(initial.files.single().docId), volume.deleteRequests)
        assertArrayEquals(content, pen.bytes(NAME))
        assertBackup(initial)
    }

    @Test fun removeReportsAnUnexpectedInventoryChangeAfterDeleteAndKeepsTheBackup() {
        val initial = installRemovalFixture()
        val other = FakePenVolume.gme(PRODUCT + 1)
        volume.afterDelete = { pen.put("Unexpected.gme", other) }
        rejected(R.string.msg_other_inventory_changes_were_observed_the_phone_backup_is_safe_scan) { remove(initial) }
        assertNull(pen.bytes(NAME))
        assertArrayEquals(other, pen.bytes("Unexpected.gme"))
        assertBackup(initial)
    }

    @Test fun removeCanReloadAndRestoreOfflineWithoutOverwritingAnExistingFile() {
        val initial = installRemovalFixture()
        val other = FakePenVolume.gme(PRODUCT, payload = 1)
        pen.put("Companion.gme", other)
        localOps.freeBytes = entry.size + SPACE_MARGIN
        volume.beforeDelete = { assertBackup(initial) }
        val removed = remove(initial)

        assertNull(pen.bytes(NAME))
        assertArrayEquals(other, pen.bytes("Companion.gme"))
        val loaded = assertBackup(initial)
        assertEquals(removed, loaded)
        core.restore(snapshot, loaded, progress = noProgress)
        assertArrayEquals(content, pen.bytes(NAME))
        assertEquals(loaded.sha256, sha256(pen.bytes(NAME)!!))
        assertStageCount(1)

        rejected(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved) {
            core.restore(snapshot, loaded, progress = noProgress)
        }
        assertArrayEquals(content, pen.bytes(NAME))
        assertArrayEquals(other, pen.bytes("Companion.gme"))
        assertStageCount(1)
        assertEquals(removed, assertBackup(initial))
    }

    @Test fun restoreRejectsAChangedPhoneBackupBeforeStaging() {
        val initial = installRemovalFixture()
        val removed = remove(initial)
        removed.file.writeBytes(FakePenVolume.gme(PRODUCT, payload = 1))
        val loaded = RemovalBackups(backupRoot).apply { load() }.all.single()
        rejected(R.string.error_the_phone_backup_changed_it_was_not_restored) {
            core.restore(snapshot, loaded, progress = noProgress)
        }
        assertNull(pen.bytes(NAME))
        assertNoStageCreated()
    }

    private fun install(
        initial: PenVolumeSnapshot = snapshot,
        catalogEntry: CatalogEntry = entry,
        progress: (String, Long) -> Unit = noProgress,
    ) = core.install(initial, catalogEntry, cache(content), progress)

    @Test fun cancellationDuringInstallCopyDeletesOnlyTheStagingFile() {
        val bytes = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.install(snapshot, entry.copy(size = bytes.size.toLong()), cache(bytes), token) { stage, copied ->
                if (stage == t(R.string.msg_copying_to_pen) && copied in 1L until bytes.size.toLong()) token.cancel()
            }
        }
        assertStageCleaned()
    }

    @Test fun cancellationDuringInstallReadBackDeletesOnlyTheStagingFile() {
        val bytes = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.install(snapshot, entry.copy(size = bytes.size.toLong()), cache(bytes), token) { stage, read ->
                if (stage == t(R.string.msg_reading_back_from_pen) && read in 1L until bytes.size.toLong()) token.cancel()
            }
        }
        assertStageCleaned()
    }

    @Test fun cancellationDuringBackupCopyDiscardsIncompleteBackupAndKeepsThePenFile() {
        val bytes = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val initial = installRemovalFixture(bytes)
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.remove(initial, initial.files.single(), backupRoot, token, duringBackup { token.cancel() })
        }
        assertNoDeleteOrBackup()
        assertArrayEquals(bytes, pen.bytes(NAME))
    }

    @Test fun cancellationDuringRemovalRecheckKeepsTheVerifiedBackupAndPenFile() {
        val bytes = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        val initial = installRemovalFixture(bytes)
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.remove(initial, initial.files.single(), backupRoot, token) { stage, read ->
                if (stage == t(R.string.msg_rechecking_pen_file) && read in 1L until bytes.size.toLong()) token.cancel()
            }
        }
        assertTrue(volume.deleteRequests.isEmpty())
        assertArrayEquals(bytes, pen.bytes(NAME))
        assertBackup(initial, bytes)
    }

    @Test fun cancellationAtTheDeleteBoundaryPreservesBothCopies() {
        val initial = installRemovalFixture()
        val token = TransferCancelToken()
        assertThrows(TransferCancelledException::class.java) {
            core.remove(initial, initial.files.single(), backupRoot, token) { stage, _ ->
                if (stage == t(R.string.msg_removing_from_pen)) token.cancel()
            }
        }
        assertTrue(volume.deleteRequests.isEmpty())
        assertArrayEquals(content, pen.bytes(NAME))
        assertBackup(initial)
    }

    private fun installLarge() {
        val bytes = FakePenVolume.gme(PRODUCT, size = LARGE_SIZE)
        core.install(snapshot, entry.copy(size = bytes.size.toLong()), cache(bytes), noProgress)
    }

    private fun localInstall(
        bytes: ByteArray = content,
        source: GmeResult = inspect(bytes),
        filename: String = NAME,
        progress: (String, Long) -> Unit = noProgress,
    ) = core.installLocal(snapshot, filename, cache(bytes), source, progress)

    private fun installRemovalFixture(bytes: ByteArray = content): PenVolumeSnapshot {
        pen.put(NAME, bytes, modifiedAt = 751L)
        return snapshot
    }

    private fun remove(
        initial: PenVolumeSnapshot,
        selected: PenVolumeFile = initial.files.single(),
        progress: (String, Long) -> Unit = noProgress,
    ) = core.remove(initial, selected, backupRoot, progress)

    private fun cache(bytes: ByteArray) = temporary.newFile().apply { writeBytes(bytes) }

    private fun inspect(bytes: ByteArray) = bytes.inputStream().use { Gme.inspect(it) }

    private fun legacyEntry() =
        entry.copy(filename = "Fuß.gme", url = "https://cdn.ravensburger.de/db/applications/Fu%C3%9F.gme")

    private fun afterReadBack(action: () -> Unit): (String, Long) -> Unit = { message, bytes ->
        if (message == t(R.string.msg_reading_back_from_pen) && bytes == entry.size) action()
    }

    private fun duringBackup(action: () -> Unit): (String, Long) -> Unit = { message, bytes ->
        if (message == t(R.string.msg_saving_phone_backup) && bytes in 1L until LARGE_SIZE.toLong()) action()
    }

    private fun rejected(messageId: Int, action: () -> Unit) {
        val failure = assertThrows(RuntimeException::class.java) { action() }
        assertEquals(t(messageId), failure.message)
    }

    private fun assertNoStageCreated() {
        assertStageCount(0)
        assertTrue(volume.writes.isEmpty())
        assertTrue(volume.renameRequests.isEmpty())
    }

    private fun assertStageCount(expected: Int) {
        assertEquals(expected, volume.created.size)
        assertTrue(pen.names().none { it.endsWith(".part") })
    }

    private fun assertStageCleaned(remaining: Set<String> = emptySet(), renameAttempted: Boolean = false) {
        assertStageCount(1)
        assertEquals(listOf(volume.created.single().id), volume.deleteRequests)
        assertEquals(if (renameAttempted) listOf(NAME) else emptyList<String>(), volume.renameRequests)
        assertEquals(setOf(".tiptoi.log") + remaining, pen.names())
    }

    private fun assertNoDeleteOrBackup() {
        assertTrue(volume.deleteRequests.isEmpty())
        assertTrue(localOps.syncedDirectories.isEmpty())
        assertTrue(backupRoot.listFiles().isNullOrEmpty())
    }

    private fun assertBackup(initial: PenVolumeSnapshot, expectedBytes: ByteArray = content): RemovalBackup {
        val selected = initial.files.single { it.name == NAME }
        val store = RemovalBackups(backupRoot).apply { load() }
        val backup = store.all.single()
        assertEquals(selected.name, backup.filename)
        assertEquals(selected.id, backup.audioId)
        assertEquals(selected.size, backup.size)
        assertEquals(selected.modifiedAt, backup.sourceDate)
        assertEquals(initial.fingerprint, backup.fingerprint)
        assertEquals(initial.identity.key, backup.identityKey)
        assertEquals(sha256(expectedBytes), backup.sha256)
        assertArrayEquals(expectedBytes, backup.file.readBytes())
        assertEquals(setOf("backup.json", "content.gme"), backup.directory.list()!!.toSet())
        assertEquals(listOf(backup.directory, backupRoot), localOps.syncedDirectories)
        return backup
    }

    private class FakeLocalStorageOps : LocalStorageOps {
        var freeBytes = 32L * 1024 * 1024
        val syncedDirectories = mutableListOf<File>()

        override fun availableBytes(directory: File): Long = freeBytes

        override fun syncDirectory(directory: File) {
            assertTrue(directory.isDirectory)
            syncedDirectories.add(directory)
        }
    }

    private companion object {
        const val TREE = "virtual-pen"
        const val NAME = "Book.gme"
        const val PRODUCT = 301
        const val SPACE_MARGIN = 1_048_576L
        const val LARGE_SIZE = 70_000
    }
}
