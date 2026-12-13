package io.github.kzahel.tiptoimanager

import android.content.ContentResolver
import android.net.Uri
import androidx.core.net.toUri
import java.io.File

data class PenFile(val uri: Uri, val name: String, val size: Long, val id: Int?, val problem: String?, val modifiedAt: Long? = null,
    val language: String? = null)
data class PenSnapshot(val tree: Uri, val fingerprint: String, val files: List<PenFile>, val free: Long?, val identity: PenIdentity,
    val totalBytes: Long? = null, val pendingTapAudioIds: List<Int> = emptyList(), val connectionId: String? = null) {
    val ids: Int get() = files.mapNotNull { it.id }.distinct().size
    val bytes: Long get() = files.sumOf { it.size }
}

class PenStorage(resolver: ContentResolver) {
    private val core = PenStorageCore(SafPenVolume(resolver), AndroidLocalStorageOps)

    fun identify(tree: Uri): Pair<String, PenIdentity> = core.identify(tree.toString())

    fun scan(tree: Uri): PenSnapshot {
        val scan = core.scan(tree.toString())
        val files = scan.files.map { PenFile(it.docId.toUri(), it.name, it.size, it.id, it.problem, it.modifiedAt, it.language) }
        return PenSnapshot(tree, scan.fingerprint, files, scan.free, scan.identity, scan.total, scan.pendingTapAudioIds)
    }

    fun install(snapshot: PenSnapshot, entry: CatalogEntry, cached: File, progress: (String, Long) -> Unit) =
        core.install(snapshot.toVolumeSnapshot(), entry, cached, progress)

    fun install(snapshot: PenSnapshot, entry: CatalogEntry, cached: File,
        cancel: CancellationCheck, requiredReserve: Long? = null, adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) =
        core.install(snapshot.toVolumeSnapshot(), entry, cached, cancel, requiredReserve, adaptLanguageIn, progress)

    fun installLocal(snapshot: PenSnapshot, filename: String, staged: File, source: GmeResult,
                     progress: (String, Long) -> Unit) =
        core.installLocal(snapshot.toVolumeSnapshot(), filename, staged, source, progress)

    fun installLocal(snapshot: PenSnapshot, filename: String, staged: File, source: GmeResult,
        cancel: CancellationCheck, adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) =
        core.installLocal(snapshot.toVolumeSnapshot(), filename, staged, source, cancel, adaptLanguageIn, progress)

    fun restore(snapshot: PenSnapshot, backup: RemovalBackup, entry: CatalogEntry? = null, progress: (String, Long) -> Unit) =
        core.restore(snapshot.toVolumeSnapshot(), backup, entry, progress)

    fun restore(snapshot: PenSnapshot, backup: RemovalBackup, entry: CatalogEntry? = null,
        cancel: CancellationCheck, adaptLanguageIn: File? = null, progress: (String, Long) -> Unit) =
        core.restore(snapshot.toVolumeSnapshot(), backup, entry, cancel, adaptLanguageIn, progress)

    fun remove(snapshot: PenSnapshot, selected: PenFile, backupRoot: File,
               progress: (String, Long) -> Unit): RemovalBackup =
        core.remove(snapshot.toVolumeSnapshot(), selected.toVolumeFile(), backupRoot, progress)

    fun remove(snapshot: PenSnapshot, selected: PenFile, backupRoot: File,
        cancel: CancellationCheck, progress: (String, Long) -> Unit): RemovalBackup =
        core.remove(snapshot.toVolumeSnapshot(), selected.toVolumeFile(), backupRoot, cancel, progress)

    fun switchLanguage(snapshot: PenSnapshot, old: PenFile, entry: CatalogEntry, backupRoot: File,
        cancel: CancellationCheck, rollbackGuard: CancellationCheck, adaptLanguageIn: File?, prepareSource: () -> File,
        progress: (String, Long, Long) -> Unit): RemovalBackup =
        core.switchLanguage(snapshot.toVolumeSnapshot(), old.toVolumeFile(), entry, backupRoot, cancel, rollbackGuard,
            adaptLanguageIn, prepareSource, progress)

    private fun PenSnapshot.toVolumeSnapshot() =
        PenVolumeSnapshot(tree.toString(), fingerprint, files.map { it.toVolumeFile() }, free, identity, totalBytes, pendingTapAudioIds)

    private fun PenFile.toVolumeFile() = PenVolumeFile(uri.toString(), name, size, id, problem, modifiedAt, language)
}
