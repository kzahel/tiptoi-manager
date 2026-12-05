package io.github.kzahel.tiptoimanager

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File

/** Work executed by the transfer queue after the facade has checked the requested destination. */
internal class BookTransfers(
    private val resolver: ContentResolver,
    private val storage: PenStorage,
    private val session: PenSessionStore,
    private val library: LibraryStore,
    private val phone: PhoneStorageStore,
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
        try {
            Downloads.fetch(entry.url, partial, entry.size, cancellation) { report(t(R.string.msg_downloading), it) }
            report(t(R.string.msg_checking_download), 0)
            partial.inputStream().buffered().use {
                Gme.inspect(it, entry.size, entry.id, cancel = cancellation) { report(t(R.string.msg_checking_download), it) }
            }
            cancellation.checkCancelled()
            check(partial.renameTo(phone.cache(entry))) { t(R.string.error_could_not_save_the_verified_download) }
        } finally { partial.delete() }
    }

    fun TransferTask.applySelection(plan: PenPlan, selected: PenSnapshot): String {
        try {
            val fresh = storage.scan(selected.tree)
            plan.requireDestination(plan.profileId, fresh.identity.key, fresh.fingerprint)
            session.record(fresh, false)
            check(fresh.identity.hasSerial) { t(R.string.error_this_pen_s_serial_could_not_be_read_collection_sync_needs_a_recogniz) }
            val profile = session.state.value.viewedProfile ?: error(t(R.string.error_select_a_pen_first))
            val current = PenPlan.create(profile, session.targets(profile))
            check(current.items == plan.items) { t(R.string.error_the_pen_inventory_or_selection_changed_review_the_plan_again) }
            check(current.conflicts == 0) { t(R.string.error_resolve_conflicting_filenames_before_applying_this_selection) }
            check(fresh.free == null || fresh.free >= current.bytes + 1_048_576) { t(R.string.error_the_selected_books_do_not_fit_free_space_and_review_again) }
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
                        storage.install(snapshot, entry, it, cancellation, report)
                    }
                    if (!cleaned) cleanupWarning = true
                } else installTemporary(snapshot, entry, report)
                session.record(storage.scan(snapshot.tree), false)
            }
            return if (cleanupWarning) t(R.string.msg_books_added_and_verified_phone_cleanup_needed)
            else p(R.plurals.msg_1_d_files_added_read_back_verified, current.additions.size, current.additions.size)
        } finally { rescanAfterWrite(selected.tree) }
    }

    fun TransferTask.install(entry: CatalogEntry, selected: PenSnapshot): String {
        val retention = phone.state.value.audioRetention
        val cleaned = try {
            AudioTransfers.install(phone.cache(entry), retention) { source ->
                storage.install(selected, entry, source, cancellation) { stage, bytes -> progressBytes(stage, bytes, entry.size) }
            }
        } finally { rescanAfterWrite(selected.tree) }
        return when {
            !cleaned -> t(R.string.msg_installed_and_verified_phone_cleanup_failed_use_phone_storage)
            retention == AudioRetention.TRANSFER_ONLY -> t(R.string.msg_installed_and_verified_phone_download_deleted)
            else -> t(R.string.msg_installed_and_read_back_verified_1_s_unplug_and_tap_the_book_to_chec, entry.title)
        }
    }

    fun TransferTask.installLocal(uri: Uri, selected: PenSnapshot): String {
        val filename = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
        require(filename != null && Catalog.safeFilename(filename) && filename.none { it in ":*?\"<>|" || it.code == 127 }) {
            t(R.string.error_choose_a_gme_file)
        }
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
            nameFile(filename, source.id)
            try {
                storage.installLocal(selected, filename, staged, source, cancellation) { stage, bytes ->
                    progressBytes(stage, bytes, source.size)
                }
            } finally { rescanAfterWrite(selected.tree) }
        }
        return t(R.string.msg_installed_and_read_back_verified_1_s_unplug_and_tap_the_book_to_chec, filename)
    }

    fun TransferTask.downloadAndInstall(entry: CatalogEntry, selected: PenSnapshot): String {
        val fresh = storage.scan(selected.tree)
        check(fresh.fingerprint == selected.fingerprint) { t(R.string.error_the_connected_pen_changed_scan_again) }
        check(fresh.files.none { entry.conflictsWithFile(it.name, it.id) }) { t(R.string.error_this_filename_is_already_on_the_pen) }
        check(fresh.free == null || fresh.free >= entry.size + 1_048_576) { t(R.string.error_the_pen_does_not_have_enough_free_space) }
        try {
            installTemporary(fresh, entry) { stage, bytes -> progressBytes(stage, bytes, entry.size) }
        } finally { rescanAfterWrite(selected.tree) }
        return t(R.string.msg_installed_and_verified_1_s_temporary_phone_copy_deleted, entry.title)
    }

    private fun TransferTask.installTemporary(snapshot: PenSnapshot, entry: CatalogEntry, report: (String, Long) -> Unit) {
        cancellation.checkCancelled()
        val temporary = File(phone.phoneAudio.temporary.apply { mkdirs() }, entry.cacheKey + ".part")
        AudioTransfers.temporary(temporary) { source ->
            Downloads.fetch(entry.url, source, entry.size, cancellation) { report(t(R.string.msg_downloading_temporary_copy), it) }
            storage.install(snapshot, entry, source, cancellation, report)
        }
    }

    fun TransferTask.remove(file: PenFile, selected: PenSnapshot): String {
        try {
            storage.remove(selected, file, phone.backups.directory, cancellation) { stage, bytes -> progressBytes(stage, bytes, file.size) }
        } finally {
            phone.backups.load()
            rescanAfterWrite(selected.tree)
        }
        return t(R.string.msg_removed_from_pen_a_verified_backup_is_saved_on_this_phone)
    }

    fun TransferTask.restore(backup: RemovalBackup, selected: PenSnapshot): String {
        try {
            val entry = library.catalog.singleOrNull {
                it.conflictsWithFile(backup.filename, backup.audioId) && (backup.audioId == null || it.id == backup.audioId)
            }
            storage.restore(selected, backup, entry, cancellation) { stage, bytes -> progressBytes(stage, bytes, backup.size) }
        } finally { rescanAfterWrite(selected.tree) }
        return t(R.string.msg_restored_and_read_back_verified_phone_backup_retained)
    }

    private fun rescanAfterWrite(tree: Uri) {
        val snapshot = runCatching { storage.scan(tree) }.getOrNull()
        if (snapshot == null) session.clearConnection() else session.record(snapshot)
    }
}
