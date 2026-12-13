package io.github.kzahel.tiptoimanager

import android.content.ContentResolver
import android.provider.OpenableColumns
import java.io.File

/** Work executed by the transfer queue after the facade has checked the requested destination. */
internal class BookTransfers(
    private val resolver: ContentResolver,
    private val storage: PenStorage,
    private val session: PenSessionStore,
    private val library: LibraryStore,
    private val phone: PhoneStorageStore,
    private val onSyncBookInstalled: () -> Unit = {},
) {
    fun TransferTask.download(entry: CatalogEntry): String {
        check(phone.state.value.audioRetention == AudioRetention.KEEP) {
            t(R.string.error_transfer_only_is_selected_connect_a_pen_and_choose_download_install)
        }
        fetchToCache(entry)
        return t(R.string.msg_saved_offline_1_s_size_product_id_and_checksum_verified, entry.title)
    }

    private fun TransferTask.fetchToCache(entry: CatalogEntry, report: (String, Long) -> Unit = { stage, bytes ->
        progressBytes(stage, bytes, entry.size)
    }) {
        val partial = File(phone.downloads, entry.cacheKey + ".part")
        AudioTransfers.temporary(partial) { staged ->
            Downloads.fetch(entry.url, staged, entry.size, cancellation) { report(t(R.string.msg_downloading), it) }
            report(t(R.string.msg_checking_download), 0)
            staged.inputStream().buffered().use {
                Gme.inspect(it, entry.size, entry.id, cancel = cancellation) { report(t(R.string.msg_checking_download), it) }
            }
            cancellation.checkCancelled()
            check(staged.renameTo(phone.cache(entry))) { t(R.string.error_could_not_save_the_verified_download) }
        }
    }

    fun TransferTask.applySelection(plan: PenPlan, selected: PenSnapshot): String {
        try {
            val fresh = storage.scan(selected.tree)
            val profileId = session.state.value.selectedProfileId
                ?: error(t(R.string.error_select_a_pen_first))
            plan.requireDestination(profileId, fresh.identity.key, fresh.fingerprint)
            cancellation.checkCancelled()
            session.record(fresh, false, selected.connectionId)
            check(fresh.identity.hasSerial) { t(R.string.error_this_pen_s_serial_could_not_be_read_collection_sync_needs_a_recogniz) }
            val profile = session.state.value.viewedProfile ?: error(t(R.string.error_select_a_pen_first))
            val current = PenPlan.create(profile, session.targets(profile))
            check(current.items == plan.items) { t(R.string.error_the_pen_inventory_or_selection_changed_review_the_plan_again) }
            check(current.conflicts == 0) { t(R.string.error_resolve_conflicting_filenames_before_applying_this_selection) }
            check(hasInstallSpace(fresh.free, current.bytes)) { t(R.string.error_the_selected_books_do_not_fit_free_space_and_review_again) }
            var cleanupWarning = false
            val retention = phone.state.value.audioRetention
            for ((index, entry) in current.additions.withIndex()) {
                cancellation.checkCancelled()
                val report: (String, Long) -> Unit = { stage, bytes ->
                    progressBytes("${index + 1}/${current.additions.size} · $stage", bytes, entry.size)
                }
                val snapshot = session.state.value.pen ?: error(t(R.string.error_the_pen_disconnected))
                check(snapshot.identity.key == fresh.identity.key && snapshot.fingerprint == fresh.fingerprint) {
                    t(R.string.error_the_connected_pen_changed_scan_again)
                }
                val cached = phone.cached(entry)
                if (cached || retention == AudioRetention.KEEP) {
                    if (!cached) fetchToCache(entry, report)
                    val cleaned = AudioTransfers.install(phone.cache(entry), retention) {
                        storage.install(snapshot, entry, it, cancellation, adaptLanguageIn = languageStaging(), progress = report)
                    }
                    if (!cleaned) cleanupWarning = true
                } else installTemporary(snapshot, entry, report = report)
                runCatching { onSyncBookInstalled() }
                rescanAfterWrite(selected)
            }
            return if (cleanupWarning) t(R.string.msg_books_added_and_verified_phone_cleanup_needed)
            else p(R.plurals.msg_1_d_files_added_read_back_verified, current.additions.size, current.additions.size)
        } finally { rescanAfterWrite(selected) }
    }

    fun TransferTask.install(entry: CatalogEntry, selected: PenSnapshot, requiredReserve: Long? = null,
                             retention: AudioRetention = phone.state.value.audioRetention): String {
        val cleaned = try {
            AudioTransfers.install(phone.cache(entry), retention) { source ->
                storage.install(selected, entry, source, cancellation, requiredReserve, languageStaging()) { stage, bytes ->
                    progressBytes(stage, bytes, entry.size)
                }
            }
        } finally { rescanAfterWrite(selected) }
        return when {
            !cleaned -> t(R.string.msg_installed_and_verified_phone_cleanup_failed_use_phone_storage)
            retention == AudioRetention.TRANSFER_ONLY -> t(R.string.msg_installed_and_verified_phone_download_deleted)
            else -> t(R.string.msg_installed_and_read_back_verified_1_s_unplug_and_tap_the_book_to_chec, entry.title)
        }
    }

    fun TransferTask.installLocal(inspection: LocalGmeInspection, selected: PenSnapshot): String {
        val uri = inspection.uri
        val filename = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
        require(filename != null && Catalog.safeFilename(filename) && filename.none { it in ":*?\"<>|" || it.code == 127 }) {
            t(R.string.error_choose_a_gme_file)
        }
        check(filename == inspection.displayName) { t(R.string.error_choose_a_gme_file) }
        cancellation.checkCancelled()
        nameFile(filename)
        val directory = phone.phoneAudio.temporary.apply { mkdirs() }
        val stageFile = File.createTempFile("local-", ".part", directory)
        AudioTransfers.temporary(stageFile) { staged ->
            progress(t(R.string.msg_checking_local_file))
            val source = staged.outputStream().buffered().use { output ->
                resolver.openInputStream(uri)?.buffered()?.use { input ->
                    Gme.inspect(input, copyTo = output, cancel = cancellation) { bytes ->
                        require(bytes <= 2_000_000_000L) { t(R.string.error_local_gme_too_large) }
                    }
                } ?: error(t(R.string.error_file_cannot_be_opened))
            }
            check(source.sha256 == inspection.sha256) { t(R.string.error_choose_a_gme_file) }
            nameFile(filename, source.id)
            try {
                storage.installLocal(selected, filename, staged, source, cancellation, languageStaging()) { stage, bytes ->
                    progressBytes(stage, bytes, source.size)
                }
            } finally { rescanAfterWrite(selected) }
        }
        return t(R.string.msg_installed_and_read_back_verified_1_s_unplug_and_tap_the_book_to_chec, filename)
    }

    fun TransferTask.downloadAndInstall(entry: CatalogEntry, selected: PenSnapshot, requiredReserve: Long? = null): String {
        checkDownloadDestination(entry, selected, requiredReserve)
        try {
            installTemporary(selected, entry, requiredReserve = requiredReserve) { stage, bytes -> progressBytes(stage, bytes, entry.size) }
        } finally { rescanAfterWrite(selected) }
        return t(R.string.msg_installed_and_verified_1_s_temporary_phone_copy_deleted, entry.title)
    }

    /**
     * Keep downloads one-tap install: the same destination checks as [downloadAndInstall], then a
     * verified phone copy is saved (reusable for other pens) and installed with full read-back.
     */
    fun TransferTask.downloadKeepAndInstall(entry: CatalogEntry, selected: PenSnapshot, requiredReserve: Long? = null): String {
        checkDownloadDestination(entry, selected, requiredReserve)
        if (!phone.cached(entry)) fetchToCache(entry)
        return install(entry, selected, requiredReserve, retention = AudioRetention.KEEP)
    }

    private fun TransferTask.checkDownloadDestination(entry: CatalogEntry, selected: PenSnapshot, requiredReserve: Long?) {
        cancellation.checkCancelled()
        val fresh = storage.scan(selected.tree)
        check(fresh.identity.key == selected.identity.key && fresh.fingerprint == selected.fingerprint) {
            t(R.string.error_the_connected_pen_changed_scan_again)
        }
        check(fresh.files.none {
            if (requiredReserve == null) entry.conflictsWithFile(it.name, it.id) else entry.occupiesDestination(it.name)
        }) { t(R.string.error_this_filename_is_already_on_the_pen) }
        check(hasInstallSpace(fresh.free, entry.size, requiredReserve)) { t(R.string.error_the_pen_does_not_have_enough_free_space) }
    }

    private fun TransferTask.installTemporary(snapshot: PenSnapshot, entry: CatalogEntry, requiredReserve: Long? = null,
                                              report: (String, Long) -> Unit) {
        cancellation.checkCancelled()
        val temporary = File(phone.phoneAudio.temporary.apply { mkdirs() }, entry.cacheKey + ".part")
        AudioTransfers.temporary(temporary) { source ->
            Downloads.fetch(entry.url, source, entry.size, cancellation) { report(t(R.string.msg_downloading_temporary_copy), it) }
            storage.install(snapshot, entry, source, cancellation, requiredReserve, languageStaging(), report)
        }
    }

    fun TransferTask.remove(file: PenFile, selected: PenSnapshot): String {
        try {
            storage.remove(selected, file, phone.backups.directory, cancellation) { stage, bytes -> progressBytes(stage, bytes, file.size) }
        } finally {
            phone.backups.load()
            rescanAfterWrite(selected)
        }
        return t(R.string.msg_removed_from_pen_a_verified_backup_is_saved_on_this_phone)
    }

    /**
     * Title Details **Switch to <language>**: [entry] replaces [oldFile], another language of the
     * same 1-to-1 book, after an explicit confirmation. The new language comes from the verified
     * cache, else an existing verified phone backup of it (works offline), else a fresh download,
     * and is verified on the phone before the pen is touched; then the old file gets a verified
     * phone backup before it is removed, and the new one is installed through the staged,
     * read-back-verified path with D22 adaptation ([PenStorageCore.switchLanguage]). A rollback
     * after a failed install may only write while [selected]'s approved connection is still live
     * ([approvedConnectionGuard]). A temporary download is always deleted; Transfer only also
     * drops a used cached copy. A backup used as the source is never modified or deleted.
     */
    fun TransferTask.switchBookLanguage(oldFile: PenFile, entry: CatalogEntry, selected: PenSnapshot): String {
        val retention = phone.state.value.audioRetention
        val temporary = File(phone.phoneAudio.temporary, entry.cacheKey + ".part")
        var usedCache = false
        try {
            storage.switchLanguage(selected, oldFile, entry, phone.backups.directory, cancellation,
                approvedConnectionGuard(selected), languageStaging(),
                prepareSource = {
                    when {
                        phone.cached(entry) -> phone.cache(entry).also { usedCache = true }
                        else -> verifiedBackupSource(entry, selected) ?: when (retention) {
                            AudioRetention.KEEP -> { fetchToCache(entry); usedCache = true; phone.cache(entry) }
                            else -> {
                                temporary.parentFile?.mkdirs()
                                Downloads.fetch(entry.url, temporary, entry.size, cancellation) {
                                    progressBytes(t(R.string.msg_downloading_temporary_copy), it, entry.size)
                                }
                                temporary
                            }
                        }
                    }
                },
            ) { stage, bytes, total -> progressBytes(stage, bytes, total) }
        } finally {
            temporary.delete()
            phone.backups.load()
            rescanAfterWrite(selected)
        }
        val cleaned = !usedCache || retention != AudioRetention.TRANSFER_ONLY || !phone.cache(entry).exists() || phone.cache(entry).delete()
        return if (cleaned) t(R.string.msg_language_switched_1_s, entry.title)
            else t(R.string.msg_installed_and_verified_phone_cleanup_failed_use_phone_storage)
    }

    /**
     * The newest phone backup of [entry] itself (same filename or legacy spelling, audio ID and
     * catalog size) whose bytes still match its recorded SHA-256, or `null`. Lets a language
     * switch run offline; [PenStorageCore.switchLanguage] re-inspects it like any other source.
     */
    private fun TransferTask.verifiedBackupSource(entry: CatalogEntry, selected: PenSnapshot): File? {
        val backup = phone.backups.latest(entry.filename, selected.fingerprint, selected.identity.key, catalogEntry = entry)
            ?.takeIf { it.size == entry.size && it.file.isFile } ?: return null
        progress(t(R.string.msg_checking_backup))
        val digest = try {
            backup.file.inputStream().buffered().use { RawIntegrity.inspect(it, backup.size, cancellation) }
        } catch (canceled: TransferCancelledException) {
            throw canceled
        } catch (_: Exception) {
            return null
        }
        return backup.file.takeIf { digest.sha256 == backup.sha256 }
    }

    /**
     * Passes only while [selected]'s approved connection is the live, writable session for the same
     * pen (identity, fingerprint, tree), and the task was not canceled. Used for the language-switch
     * rollback so a stale or reconnected session can never write back to the pen.
     */
    private fun TransferTask.approvedConnectionGuard(selected: PenSnapshot) = CancellationCheck {
        cancellation.checkCancelled()
        val live = session.state.value
        val pen = live.writablePen
        check(selected.connectionId != null && pen != null && pen.connectionId == selected.connectionId &&
            live.connectionId == selected.connectionId && pen.identity.key == selected.identity.key &&
            pen.fingerprint == selected.fingerprint && pen.tree == selected.tree) {
            t(R.string.error_the_connected_pen_changed_scan_again)
        }
    }

    fun TransferTask.restore(backup: RemovalBackup, selected: PenSnapshot): String {
        try {
            val entry = library.catalog.filter {
                it.legacyFilename != null && it.occupiesDestination(backup.filename) && (backup.audioId == null || it.id == backup.audioId)
            }.distinctBy { Triple(it.filename.lowercase(), it.legacyFilename?.lowercase(), it.id) }.singleOrNull()
            storage.restore(selected, backup, entry, cancellation, languageStaging()) { stage, bytes -> progressBytes(stage, bytes, backup.size) }
        } finally { rescanAfterWrite(selected) }
        return t(R.string.msg_restored_and_read_back_verified_phone_backup_retained)
    }

    /**
     * Temporary phone staging for `.gme` header language adaptation (D22) when More → Play books in
     * any language is on; `null` installs verified bytes unchanged. Cached downloads stay unmodified.
     */
    private fun languageStaging(): File? =
        if (phone.state.value.adaptForeignLanguageAudio) phone.phoneAudio.temporary.apply { mkdirs() } else null

    private fun rescanAfterWrite(selected: PenSnapshot) {
        if (session.state.value.connectionId != selected.connectionId) return
        val snapshot = runCatching { storage.scan(selected.tree) }.getOrNull() ?: return
        if (snapshot.identity.key == selected.identity.key && snapshot.fingerprint == selected.fingerprint) {
            runCatching { session.record(snapshot, expectedConnectionId = selected.connectionId) }
        }
    }
}
