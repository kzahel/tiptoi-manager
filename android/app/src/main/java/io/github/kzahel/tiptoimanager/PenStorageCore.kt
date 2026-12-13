package io.github.kzahel.tiptoimanager

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.UUID

internal data class PenVolumeFile(
    val docId: String,
    val name: String,
    val size: Long,
    val id: Int?,
    val problem: String?,
    val modifiedAt: Long?,
    /** GME header language (`null` when universal, unreadable or too short to carry one). */
    val language: String? = null,
)

internal data class PenVolumeSnapshot(
    val treeId: String,
    val fingerprint: String,
    val files: List<PenVolumeFile>,
    val free: Long?,
    val identity: PenIdentity,
    val total: Long? = null,
    val pendingTapAudioIds: List<Int> = emptyList(),
)

/**
 * Install-time `.gme` header language adaptation (D22): a file whose header names a language other
 * than the connected pen's is installed as a verified, language-neutral copy staged on the phone.
 */
internal object LanguageAdaptation {
    const val PHONE_MARGIN_BYTES = 1_048_576L
}

internal class PenStorageCore(private val volume: PenVolume, private val localOps: LocalStorageOps) {
    private fun metadata(entries: List<VolumeEntry>): ByteArray {
        val metadata = entries.find { it.name == ".tiptoi.log" }
            ?: error(t(R.string.error_choose_the_pen_s_top_level_folder_its_tiptoi_log_identity_file_is_mi))
        val bytes = volume.openRead(metadata.id)?.use { it.readBytesBounded(4096) }
            ?: error(t(R.string.error_could_not_read_the_pen_identity))
        require(bytes.size == 64) { t(R.string.error_this_pen_s_identity_format_is_not_supported_by_the_spike) }
        return bytes
    }

    private fun fingerprint(entries: List<VolumeEntry>) = sha256(metadata(entries))
    fun identify(treeId: String): Pair<String, PenIdentity> = metadata(volume.list(treeId)).let { sha256(it) to PenIdentity.parse(it) }

    /**
     * [details] adds read-only capacity and `system/download.log` requests for display. Safety
     * rescans inside transfers skip them; they only compare identity and inventory.
     */
    fun scan(treeId: String, details: Boolean = true): PenVolumeSnapshot {
        val entries = volume.list(treeId)
        val raw = metadata(entries)
        val identity = PenIdentity.parse(raw)
        val files = entries.filter { it.name.endsWith(".gme", true) }.map { entry ->
            var id: Int? = null
            var problem: String? = null
            var language: String? = null
            try {
                // 0x60 bytes still sit inside the first 512-byte sector, so the language costs no extra I/O.
                val header = volume.openRead(entry.id)?.use { it.readUpTo(Gme.HEADER_BYTES) }
                    ?: error(t(R.string.error_file_cannot_be_opened))
                id = Gme.productId(header)
                if (entry.size >= Gme.MIN_LANGUAGE_FILE_BYTES) language = Gme.headerLanguage(header)
            } catch (_: Exception) { problem = "unreadable_header" }
            PenVolumeFile(entry.id, entry.name, entry.size, id, problem, entry.modifiedAt, language)
        }.sortedBy { it.name.lowercase() }
        val free = volume.freeBytes(treeId, entries)
        if (!details) return PenVolumeSnapshot(treeId, sha256(raw), files, free, identity)
        val total = runCatching { volume.totalBytes(treeId, entries) }.getOrNull()?.takeIf { it > 0 }
        val taps = PendingTapRequests.parseDownloadLog(
            runCatching { volume.readSystemFile(treeId, PendingTapRequests.DOWNLOAD_LOG) }.getOrNull())
        return PenVolumeSnapshot(treeId, sha256(raw), files, free, identity, total, taps)
    }

    fun install(snapshot: PenVolumeSnapshot, entry: CatalogEntry, cached: File, progress: (String, Long) -> Unit) =
        install(snapshot, entry, cached, CancellationCheck.NONE, progress = progress)

    /**
     * [adaptLanguageIn] enables `.gme` header language adaptation ([LanguageAdaptation]) with
     * temporary phone staging in that directory; `null` installs the verified bytes unchanged.
     */
    fun install(snapshot: PenVolumeSnapshot, entry: CatalogEntry, cached: File, cancel: CancellationCheck, requiredReserve: Long? = null,
                adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) {
        cancel.checkCancelled()
        progress(t(R.string.msg_checking_cached_file), 0)
        val source = cached.inputStream().buffered().use { Gme.inspect(it, entry.size, entry.id, cancel = cancel) }
        copyVerified(snapshot, entry.filename, cached, source.size, source.sha256, progress, cancel,
            alternate = entry.legacyFilename?.let { it to entry.id }, requiredReserve = requiredReserve, adaptLanguageIn = adaptLanguageIn)
    }

    fun installLocal(snapshot: PenVolumeSnapshot, filename: String, staged: File, source: GmeResult,
                     progress: (String, Long) -> Unit) =
        installLocal(snapshot, filename, staged, source, CancellationCheck.NONE, progress = progress)

    fun installLocal(snapshot: PenVolumeSnapshot, filename: String, staged: File, source: GmeResult,
                     cancel: CancellationCheck, adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) {
        cancel.checkCancelled()
        require(source.id in 0..999) { t(R.string.error_unsupported_custom_product_id) }
        copyVerified(snapshot, filename, staged, source.size, source.sha256, progress, cancel, uniqueProductId = source.id,
            adaptLanguageIn = adaptLanguageIn)
    }

    fun restore(snapshot: PenVolumeSnapshot, backup: RemovalBackup, entry: CatalogEntry? = null, progress: (String, Long) -> Unit) =
        restore(snapshot, backup, entry, CancellationCheck.NONE, progress = progress)

    fun restore(snapshot: PenVolumeSnapshot, backup: RemovalBackup, entry: CatalogEntry? = null,
                cancel: CancellationCheck, adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) {
        cancel.checkCancelled()
        progress(t(R.string.msg_checking_backup), 0)
        val source = backup.file.inputStream().buffered().use { RawIntegrity.inspect(it, backup.size, cancel) }
        check(source.sha256 == backup.sha256) { t(R.string.error_the_phone_backup_changed_it_was_not_restored) }
        val alternate = entry?.legacyFilename?.let { legacy ->
            (if (legacy.equals(backup.filename, true)) entry.filename else legacy) to entry.id
        }
        copyVerified(snapshot, backup.filename, backup.file, backup.size, backup.sha256, progress, cancel, alternate = alternate,
            adaptLanguageIn = adaptLanguageIn)
    }

    /** A verified, durably saved phone copy is required before the delete call. */
    fun remove(snapshot: PenVolumeSnapshot, selected: PenVolumeFile, backupRoot: File,
               progress: (String, Long) -> Unit): RemovalBackup =
        remove(snapshot, selected, backupRoot, CancellationCheck.NONE, progress)

    fun remove(snapshot: PenVolumeSnapshot, selected: PenVolumeFile, backupRoot: File,
               cancel: CancellationCheck, progress: (String, Long) -> Unit): RemovalBackup {
        cancel.checkCancelled()
        check(BookActions.removable(selected.name, selected.id)) { t(R.string.error_shared_support_files_cannot_be_removed_here) }
        check(snapshot.files.any { sameFile(it, selected) }) { t(R.string.error_select_a_file_from_the_scanned_pen_first) }
        val fresh = scan(snapshot.treeId, details = false)
        check(fresh.identity.key == snapshot.identity.key && fresh.fingerprint == snapshot.fingerprint) {
            t(R.string.error_the_connected_pen_changed_scan_again)
        }
        check(fresh.identity.hasSerial) { t(R.string.ui_serial_unavailable_identity_unverified) }
        val target = fresh.files.singleOrNull { sameFile(it, selected) }
            ?: error(t(R.string.error_this_file_changed_since_the_scan_scan_again_before_removing_it))
        backupRoot.mkdirs()
        check(target.size <= Long.MAX_VALUE - 1_048_576 &&
            localOps.availableBytes(backupRoot) >= target.size + 1_048_576) {
            t(R.string.msg_the_phone_needs_more_space_for_a_backup_nothing_was_removed_from_the)
        }
        cancel.checkCancelled()
        val folder = File(backupRoot, UUID.randomUUID().toString()).apply { check(mkdir()) { t(R.string.error_could_not_create_a_backup_folder) } }
        var verified = false
        try {
            val partial = File(folder, "content.part")
            progress(t(R.string.msg_saving_phone_backup), 0)
            val copied = partial.outputStream().use { output ->
                val result = volume.openRead(target.docId)?.buffered()?.use {
                    RawIntegrity.copy(it, output, target.size, cancel) { bytes -> progress(t(R.string.msg_saving_phone_backup), bytes) }
                } ?: error(t(R.string.error_could_not_read_the_selected_file_nothing_was_removed))
                output.fd.sync()
                result
            }
            progress(t(R.string.msg_checking_phone_backup), 0)
            val checked = partial.inputStream().buffered().use { RawIntegrity.inspect(it, target.size, cancel) }
            check(checked.sha256 == copied.sha256) { t(R.string.error_backup_verification_failed_nothing_was_removed) }
            cancel.checkCancelled()
            val savedFile = File(folder, "content.gme")
            check(partial.renameTo(savedFile)) { t(R.string.error_could_not_finalize_the_backup_nothing_was_removed) }
            val backup = RemovalBackup(folder, target.name, target.size, target.id, target.modifiedAt,
                snapshot.fingerprint, checked.sha256, System.currentTimeMillis(), snapshot.identity.key)
            backup.saveManifest()
            localOps.syncDirectory(folder)
            localOps.syncDirectory(backupRoot)
            cancel.checkCancelled()
            verified = true // From here, retain the backup even when delete or confirmation fails.
            progress(t(R.string.msg_rechecking_pen_file), 0)
            cancel.checkCancelled()
            val current = scan(snapshot.treeId, details = false)
            check(current.fingerprint == snapshot.fingerprint && current.files.any { sameFile(it, target) }) {
                t(R.string.msg_the_pen_or_file_changed_the_backup_is_safe_the_file_was_not_removed)
            }
            val original = volume.openRead(target.docId)?.buffered()?.use {
                RawIntegrity.inspect(it, target.size, cancel) { bytes -> progress(t(R.string.msg_rechecking_pen_file), bytes) }
            } ?: error(t(R.string.error_could_not_recheck_the_file_the_backup_is_safe))
            check(original.sha256 == checked.sha256) { t(R.string.error_the_pen_file_changed_during_backup_it_was_not_removed) }
            check(fingerprint(volume.list(snapshot.treeId)) == snapshot.fingerprint) { t(R.string.error_the_pen_changed_the_backup_is_safe) }
            progress(t(R.string.msg_removing_from_pen), target.size)
            cancel.checkCancelled()
            check(volume.delete(target.docId)) { t(R.string.error_removal_was_not_confirmed_the_phone_backup_is_safe_scan_again) }
            val after = scan(snapshot.treeId, details = false)
            check(after.fingerprint == snapshot.fingerprint && after.files.none { it.name.equals(target.name, true) }) {
                t(R.string.msg_removal_could_not_be_confirmed_the_phone_backup_is_safe_scan_again)
            }
            check(after.files.map { Triple(it.name, it.size, it.id) }.toSet() ==
                current.files.filterNot { it.docId == target.docId }.map { Triple(it.name, it.size, it.id) }.toSet()) {
                t(R.string.msg_other_inventory_changes_were_observed_the_phone_backup_is_safe_scan)
            }
            return backup
        } finally {
            if (!verified) folder.deleteRecursively()
        }
    }

    /**
     * Replaces [old], one language of a 1-to-1 book, with [entry], another language of the same
     * audio ID, so the pen never holds both. Nothing on the pen changes until every check passes:
     *
     * 1. Identity, fingerprint and serial match; [old] is unchanged and removable; it is the only
     *    file with the audio ID; [entry]'s destination (or legacy spelling) is free.
     * 2. [prepareSource] supplies the new language on the phone (cache or verified temporary
     *    download), which is re-verified here (size, product ID, checksum). A failure stops here.
     * 3. Free space counts the bytes [old] frees, with the usual 1 MiB margin.
     * 4. [remove]: verified phone backup, recheck, then delete.
     * 5. [install]: optional D22 adaptation, staged `.part`, read-back SHA-256, rename.
     *
     * The verified backup of [old] always stays on the phone (Phone copies). If step 5 fails, an
     * automatic rollback ([rollBack]) is attempted only when it is provably safe; it is never
     * promised: it can be refused (stale connection, the new file already committed) or fail
     * (for example a tight pen where [old] was larger than [entry]). A cancellation after the
     * removal never writes again and reports that the backup is kept. Returns the backup of [old].
     *
     * [rollbackGuard] must verify that the approved connection is still the live one (never
     * [CancellationCheck.NONE] in the app): a stale or reconnected session must never write back.
     */
    fun switchLanguage(
        snapshot: PenVolumeSnapshot, old: PenVolumeFile, entry: CatalogEntry, backupRoot: File,
        cancel: CancellationCheck, rollbackGuard: CancellationCheck, adaptLanguageIn: File?, prepareSource: () -> File,
        progress: (stage: String, bytes: Long, total: Long) -> Unit,
    ): RemovalBackup {
        cancel.checkCancelled()
        check(old.id != null && old.id == entry.id && old.problem == null && !entry.occupiesDestination(old.name)) {
            t(R.string.error_language_switch_unavailable)
        }
        check(BookActions.removable(old.name, old.id) && BookActions.removable(entry.filename, entry.id)) {
            t(R.string.error_shared_support_files_cannot_be_removed_here)
        }
        check(snapshot.files.any { sameFile(it, old) }) { t(R.string.error_select_a_file_from_the_scanned_pen_first) }
        val fresh = scan(snapshot.treeId, details = false)
        check(fresh.identity.key == snapshot.identity.key && fresh.fingerprint == snapshot.fingerprint) {
            t(R.string.error_the_connected_pen_changed_scan_again)
        }
        check(fresh.identity.hasSerial) { t(R.string.ui_serial_unavailable_identity_unverified) }
        val current = fresh.files.singleOrNull { sameFile(it, old) }
            ?: error(t(R.string.error_this_file_changed_since_the_scan_scan_again_before_removing_it))
        check(fresh.files.none { entry.occupiesDestination(it.name) }) { t(R.string.error_this_filename_is_already_on_the_pen) }
        check(fresh.files.none { it.id == entry.id && it.docId != current.docId }) { t(R.string.error_language_switch_unavailable) }

        // The new language must be verified on the phone before anything on the pen is touched.
        val source = prepareSource()
        cancel.checkCancelled()
        progress(t(R.string.msg_checking_download), 0, entry.size)
        source.inputStream().buffered().use {
            Gme.inspect(it, entry.size, entry.id, cancel = cancel) { bytes -> progress(t(R.string.msg_checking_download), bytes, entry.size) }
        }
        val freeAfterRemoval = fresh.free?.let { if (it > Long.MAX_VALUE - current.size) Long.MAX_VALUE else it + current.size }
        check(hasInstallSpace(freeAfterRemoval, entry.size)) { t(R.string.error_the_pen_does_not_have_enough_free_space) }

        val backup = remove(fresh, current, backupRoot, cancel) { stage, bytes -> progress(stage, bytes, current.size) }
        try {
            install(fresh, entry, source, cancel, adaptLanguageIn = adaptLanguageIn) { stage, bytes -> progress(stage, bytes, entry.size) }
        } catch (failure: Exception) {
            // Canceled after the removal: never write again, but say where the old language is.
            if (failure is TransferCancelledException) throw TransferCancelledException(t(R.string.error_language_switch_canceled_backup_kept))
            val reason = failure.message ?: t(R.string.msg_operation_failed_reconnect_and_try_again)
            throw IllegalStateException(rollBack(fresh, entry, backup, reason, rollbackGuard, progress), failure)
        }
        return backup
    }

    /**
     * After a failed language-switch install, puts [backup] back only when that is provably safe,
     * and returns the honest outcome message. Nothing is written when:
     * - [guard] fails: the approved connection ended (stale or reconnected session) or the user canceled;
     * - a rescan cannot confirm the same pen ([snapshot]'s identity and fingerprint);
     * - [entry]'s destination (or legacy spelling) is on the pen: the new file may have committed
     *   (for example a provider rename that succeeded before its result could be read), and
     *   restoring would leave both languages side by side;
     * - any other file now carries the audio ID.
     * A refused or failed restore (such as too little space) keeps the verified phone backup.
     */
    private fun rollBack(
        snapshot: PenVolumeSnapshot, entry: CatalogEntry, backup: RemovalBackup, reason: String,
        guard: CancellationCheck, progress: (stage: String, bytes: Long, total: Long) -> Unit,
    ): String {
        val kept = t(R.string.error_language_switch_backup_kept_1_s, reason)
        val after = try {
            guard.checkCancelled()
            scan(snapshot.treeId, details = false)
        } catch (_: Exception) {
            return kept
        }
        if (after.identity.key != snapshot.identity.key || after.fingerprint != snapshot.fingerprint || !after.identity.hasSerial) return kept
        if (after.files.any { entry.occupiesDestination(it.name) }) {
            return t(R.string.error_language_switch_new_file_present_1_s_2_s, reason, entry.filename)
        }
        if (after.files.any { it.id == entry.id || it.name.equals(backup.filename, true) }) return kept
        return try {
            restore(after, backup, null, guard) { stage, bytes -> progress(stage, bytes, backup.size) }
            t(R.string.error_language_switch_restored_1_s, reason)
        } catch (_: Exception) {
            kept
        }
    }

    private fun sameFile(a: PenVolumeFile, b: PenVolumeFile): Boolean = a.docId == b.docId && a.name == b.name &&
        a.size == b.size && a.id == b.id && a.modifiedAt == b.modifiedAt

    private fun copyVerified(snapshot: PenVolumeSnapshot, filename: String, cached: File, size: Long,
                             sha256: String, progress: (String, Long) -> Unit, cancel: CancellationCheck,
                             uniqueProductId: Int? = null, alternate: Pair<String, Int>? = null, requiredReserve: Long? = null,
                             adaptLanguageIn: File? = null) {
        cancel.checkCancelled()
        require(Catalog.safeFilename(filename))
        val fresh = scan(snapshot.treeId, details = false)
        check(fresh.identity.key == snapshot.identity.key && fresh.fingerprint == snapshot.fingerprint) {
            t(R.string.error_the_connected_pen_changed_scan_it_again)
        }
        check(fresh.identity.hasSerial) { t(R.string.ui_serial_unavailable_identity_unverified) }
        fun matchesAlternate(file: PenVolumeFile): Boolean = alternate != null && file.name.equals(alternate.first, true) &&
            (requiredReserve != null || file.id == null || file.id == alternate.second)
        check(fresh.files.none { it.name.equals(filename, true) || matchesAlternate(it) }) {
            t(R.string.error_this_filename_is_already_on_the_pen_existing_files_are_preserved)
        }
        if (uniqueProductId != null) checkUnusedProduct(fresh, uniqueProductId)
        check(hasInstallSpace(fresh.free, size, requiredReserve)) { t(R.string.error_the_pen_does_not_have_enough_free_space) }
        // The fingerprint matched, so this is the language in the pen's current `.tiptoi.log`.
        val adapted = adaptLanguageIn?.let { adaptedSource(cached, size, sha256, fresh.identity.language, it, cancel, progress) }
        val source = adapted?.file ?: cached
        val expectedSha256 = adapted?.sha256 ?: sha256
        val stageName = ".tiptoi-manager-${UUID.randomUUID()}.part"
        var staging: String? = null
        try {
            cancel.checkCancelled()
            val created = volume.createTemp(snapshot.treeId, stageName)
            val target = created.id
            staging = target
            check(created.name == stageName) { t(R.string.error_the_provider_changed_the_temporary_filename) }
            check(created.supportsRename) { t(R.string.error_this_storage_provider_cannot_safely_finalize_an_install) }
            cancel.checkCancelled()
            volume.writeSynced(target) { output ->
                source.inputStream().buffered().use { input ->
                    RawIntegrity.copy(input, output, size, cancel) { bytes -> progress(t(R.string.msg_copying_to_pen), bytes) }
                }
            }
            progress(t(R.string.msg_reading_back_from_pen), 0)
            cancel.checkCancelled()
            val checked = volume.openRead(target)?.buffered()?.use {
                RawIntegrity.inspect(it, size, cancel) { bytes -> progress(t(R.string.msg_reading_back_from_pen), bytes) }
            } ?: error(t(R.string.error_could_not_verify_the_transferred_file))
            check(checked.sha256 == expectedSha256) { t(R.string.error_read_back_hash_differs_from_the_phone_copy) }
            if (uniqueProductId != null) checkUnusedProduct(scan(snapshot.treeId, details = false), uniqueProductId)
            val currentDocuments = volume.list(snapshot.treeId)
            check(fingerprint(currentDocuments) == snapshot.fingerprint) { t(R.string.error_the_pen_changed_during_installation) }
            val alternateExists = alternate != null && currentDocuments.any { it.name.equals(alternate.first, true) } &&
                (requiredReserve != null || scan(snapshot.treeId, details = false).let {
                    check(it.fingerprint == snapshot.fingerprint) { t(R.string.error_the_pen_changed_during_installation) }
                    it.files.any(::matchesAlternate)
                })
            check(currentDocuments.none { it.name.equals(filename, true) } && !alternateExists) {
                t(R.string.error_the_destination_appeared_during_transfer_preserving_it)
            }
            cancel.checkCancelled()
            val final = try {
                volume.rename(target, filename)
                    ?: error(t(R.string.error_could_not_finalize_the_verified_file))
            } catch (failure: RenamedEntryUnavailable) {
                // The old ID may still refer to the finalized file.
                staging = null
                throw failure.cause
            }
            staging = null
            check(final.name == filename) { t(R.string.error_the_provider_changed_the_final_filename_inspect_the_pen) }
        } finally {
            staging?.let { runCatching { volume.delete(it) } }
            // Never mask the outcome; startup clears any leftover in `transfer-audio/` as well.
            adapted?.file?.delete()
        }
    }

    private class AdaptedSource(val file: File, val sha256: String)

    /**
     * `null` (install [source] unchanged) unless the pen's language is known and the verified
     * file's header names a different language. Then a language-neutral copy is streamed into
     * [directory]; [source] itself, such as the phone's `downloads/` cache, is never modified.
     */
    private fun adaptedSource(source: File, size: Long, sha256: String, penLanguage: String?, directory: File,
                              cancel: CancellationCheck, progress: (String, Long) -> Unit): AdaptedSource? {
        if (GmeLanguage.normalize(penLanguage) == null) return null
        val language = Gme.readHeaderLanguage(source) ?: return null
        if (GmeLanguage.isCompatible(language, penLanguage)) return null
        cancel.checkCancelled()
        directory.mkdirs()
        check(size <= Long.MAX_VALUE - LanguageAdaptation.PHONE_MARGIN_BYTES &&
            localOps.availableBytes(directory) >= size + LanguageAdaptation.PHONE_MARGIN_BYTES) {
            t(R.string.error_phone_space_for_language_adaptation)
        }
        val file = File.createTempFile("language-", ".part", directory)
        try {
            progress(t(R.string.msg_adapting_language), 0)
            val result = Gme.adaptLanguageToUniversal(source, file, sha256, cancel) { progress(t(R.string.msg_adapting_language), it) }
            check(result.adapted.size == size && result.source.sha256 == sha256) { t(R.string.error_gme_language_adaptation_failed) }
            return AdaptedSource(file, result.adapted.sha256)
        } catch (failure: Throwable) {
            file.delete()
            throw failure
        }
    }

    private fun checkUnusedProduct(snapshot: PenVolumeSnapshot, id: Int) {
        val conflict = snapshot.files.firstOrNull { it.id == id } ?: return
        error(t(R.string.error_custom_product_in_use, id, conflict.name))
    }
}

private fun InputStream.readBytesBounded(limit: Int): ByteArray {
    val output = ByteArrayOutputStream()
    val buffer = ByteArray(512)
    while (true) {
        val n = read(buffer)
        if (n < 0) break
        require(output.size() + n <= limit) { t(R.string.error_unexpectedly_large_pen_metadata) }
        output.write(buffer, 0, n)
    }
    return output.toByteArray()
}

/** Reads at most [limit] bytes, stopping early at end of stream. */
private fun InputStream.readUpTo(limit: Int): ByteArray {
    val bytes = ByteArray(limit)
    var offset = 0
    while (offset < limit) {
        val count = read(bytes, offset, limit - offset)
        if (count < 0) break
        offset += count
    }
    return bytes.copyOf(offset)
}
