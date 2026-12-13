import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A single `.gme` file observed on a connected pen volume.
public struct PenVolumeFile: Equatable, Hashable, Sendable {
    public let docId: String
    public let name: String
    public let size: Int64
    public let id: Int?
    public let problem: String?
    public let modifiedAt: Int64?
    public let language: String?

    public init(
        docId: String,
        name: String,
        size: Int64,
        id: Int?,
        problem: String?,
        modifiedAt: Int64?,
        language: String? = nil
    ) {
        self.docId = docId
        self.name = name
        self.size = size
        self.id = id
        self.problem = problem
        self.modifiedAt = modifiedAt
        self.language = language
    }

    public func toSavedPenFile() -> SavedPenFile {
        SavedPenFile(name: name, size: size, id: id, problem: problem, modifiedAt: modifiedAt, language: language)
    }
}

/// Read-only snapshot of a scanned pen volume.
public struct PenVolumeSnapshot: Equatable, Hashable, Sendable {
    public let treeId: String
    public let fingerprint: String
    public let files: [PenVolumeFile]
    public let free: Int64?
    public let identity: PenIdentity
    public let total: Int64?
    public let pendingTapAudioIds: [Int]
    public let connectionId: String?

    public init(
        treeId: String,
        fingerprint: String,
        files: [PenVolumeFile],
        free: Int64?,
        identity: PenIdentity,
        total: Int64? = nil,
        pendingTapAudioIds: [Int] = [],
        connectionId: String? = nil
    ) {
        self.treeId = treeId
        self.fingerprint = fingerprint
        self.files = files
        self.free = free
        self.identity = identity
        self.total = total
        self.pendingTapAudioIds = pendingTapAudioIds
        self.connectionId = connectionId
    }

    public func withConnectionId(_ connectionId: String?) -> PenVolumeSnapshot {
        PenVolumeSnapshot(
            treeId: treeId,
            fingerprint: fingerprint,
            files: files,
            free: free,
            identity: identity,
            total: total,
            pendingTapAudioIds: pendingTapAudioIds,
            connectionId: connectionId
        )
    }
}

/// Verification metadata produced by a completed staged install or restore.
public struct PenInstallDiagnostics: Equatable, Hashable, Sendable {
    public let usedNoCacheReadBack: Bool
    public let verifiedSha256: String
    public let stageName: String

    public init(usedNoCacheReadBack: Bool, verifiedSha256: String, stageName: String) {
        self.usedNoCacheReadBack = usedNoCacheReadBack
        self.verifiedSha256 = verifiedSha256
        self.stageName = stageName
    }
}

/// Well-known stage identifiers reported by `PenStorageCore` progress callbacks.
public enum PenStorageStage {
    public static let checkingCachedFile = "Checking cached file"
    public static let adaptingLanguage = "Adapting for the pen’s language"
    public static let checkingBackup = "Checking backup"
    public static let copyingToPen = "Copying to pen"
    public static let readingBackFromPen = "Reading back from pen"
    public static let savingPhoneBackup = "Saving phone backup"
    public static let checkingPhoneBackup = "Checking phone backup"
    public static let recheckingPenFile = "Rechecking pen file"
    public static let removingFromPen = "Removing from pen"
}

public enum PenStorageError: Error, Equatable, Sendable, LocalizedError {
    case missingTiptoiLog
    case unreadablePenIdentity
    case metadataTooLarge
    case unsupportedMetadataFormat(Int)
    case unsafeFilename(String)
    case penChangedSinceScan
    case penChangedDuringTransfer
    case serialUnavailable
    case filenameAlreadyExists(String)
    case audioLanguageCollision
    case destinationAppearedDuringTransfer(String)
    case insufficientPenSpace
    case insufficientPhoneBackupSpace
    case insufficientPhoneAdaptationSpace
    case providerChangedTempFilename
    case providerCannotSafelyRename
    case readBackUnavailable
    case readBackHashMismatch
    case renameRefused
    case providerChangedFinalFilename
    case unsupportedCustomProductId(Int)
    case customProductIdInUse(id: Int, existingName: String)
    case protectedSupportFile
    case fileNotInScannedPen
    case fileChangedSinceScan
    case backupDirectoryCreationFailed
    case unreadablePenFileForBackup
    case backupVerificationFailed
    case backupFinalizationFailed
    case penOrFileChangedAfterBackup
    case penFileChangedDuringBackup
    case removalNotConfirmed
    case unexpectedInventoryChangeAfterRemoval
    case phoneBackupChanged

    public var errorDescription: String? {
        switch self {
        case .missingTiptoiLog:
            return "Choose the pen's top-level folder; its .tiptoi.log identity file is missing."
        case .unreadablePenIdentity:
            return "Could not read the pen identity."
        case .metadataTooLarge:
            return "Unexpectedly large pen metadata."
        case .unsupportedMetadataFormat(let count):
            return "This pen's identity format (\(count) bytes) is not supported."
        case .unsafeFilename(let name):
            return "Unsafe filename: \(name)"
        case .penChangedSinceScan:
            return "The connected pen changed. Scan it again."
        case .penChangedDuringTransfer:
            return "The pen changed during installation."
        case .serialUnavailable:
            return "Serial unavailable; pen identity is unverified."
        case .filenameAlreadyExists:
            return "This filename is already on the pen; existing files are preserved."
        case .audioLanguageCollision:
            return "Another audio language for this title is already on the pen."
        case .destinationAppearedDuringTransfer:
            return "The destination appeared during transfer; preserving it."
        case .insufficientPenSpace:
            return "The pen does not have enough free space."
        case .insufficientPhoneBackupSpace:
            return "The phone needs more space for a backup; nothing was removed from the pen."
        case .insufficientPhoneAdaptationSpace:
            return "The phone needs more free space to adapt this book for the pen’s language. Nothing was written to the pen."
        case .providerChangedTempFilename:
            return "The storage provider changed the temporary filename."
        case .providerCannotSafelyRename:
            return "This storage provider cannot safely finalize an install."
        case .readBackUnavailable:
            return "Could not verify the transferred file."
        case .readBackHashMismatch:
            return "Read-back hash differs from the phone copy."
        case .renameRefused:
            return "Could not finalize the verified file."
        case .providerChangedFinalFilename:
            return "The storage provider changed the final filename; inspect the pen."
        case .unsupportedCustomProductId:
            return "Unsupported custom product ID."
        case .customProductIdInUse(let id, let existingName):
            return "Custom product ID \(id) is already in use by \(existingName)."
        case .protectedSupportFile:
            return "Shared support files cannot be removed here."
        case .fileNotInScannedPen:
            return "Select a file from the scanned pen first."
        case .fileChangedSinceScan:
            return "This file changed since the scan; scan again before removing it."
        case .backupDirectoryCreationFailed:
            return "Could not create a backup folder."
        case .unreadablePenFileForBackup:
            return "Could not read the selected file; nothing was removed."
        case .backupVerificationFailed:
            return "Backup verification failed; nothing was removed."
        case .backupFinalizationFailed:
            return "Could not finalize the backup; nothing was removed."
        case .penOrFileChangedAfterBackup:
            return "The pen or file changed; the backup is safe and the file was not removed."
        case .penFileChangedDuringBackup:
            return "The pen file changed during backup; it was not removed."
        case .removalNotConfirmed:
            return "Removal was not confirmed; the phone backup is safe. Scan again."
        case .unexpectedInventoryChangeAfterRemoval:
            return "Other inventory changes were observed; the phone backup is safe. Scan again."
        case .phoneBackupChanged:
            return "The phone backup changed; it was not restored."
        }
    }
}

/// Authoritative gate invoked immediately around the final irreversible pen mutation
/// (`volume.rename` or `volume.delete`) so concurrent Demo mode entry cannot overlap a pen write.
public protocol PenCommitGate: Sendable {
    func withCommitGate<R>(_ body: () throws -> R) throws -> R
}

public struct NoopPenCommitGate: PenCommitGate, Sendable {
    public init() {}
    public func withCommitGate<R>(_ body: () throws -> R) throws -> R {
        try body()
    }
}

/// Core pen storage safety engine mirroring Android's `PenStorageCore`.
/// Enforces read-only `.tiptoi.log` scanning, non-overwriting staged writes with `F_NOCACHE`
/// full read-back SHA-256 verification, and verified phone backup before every pen deletion.
public final class PenStorageCore: @unchecked Sendable {
    public let volume: any PenVolume
    public let localOps: any LocalStorageOps
    public let operationGate: StorageOperationGate
    private let clock: @Sendable () -> Int64

    public init(
        volume: any PenVolume,
        localOps: any LocalStorageOps = PosixLocalStorageOps(),
        operationGate: StorageOperationGate = StorageOperationGate(),
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.volume = volume
        self.localOps = localOps
        self.operationGate = operationGate
        self.clock = clock
    }

    public func identify(treeId: String) throws -> (fingerprint: String, identity: PenIdentity) {
        let raw = try readMetadata(entries: try volume.list(treeId: treeId))
        return (PenIdentity.sessionFingerprint(raw), try PenIdentity.parse(raw))
    }

    /// Scans the pen volume strictly read-only.
    /// When `details` is `true`, also queries `totalBytes` and `system/download.log` best-effort.
    /// Safety rescans inside transfers pass `details: false` to compare identity and inventory only.
    public func scanPen(
        treeId: String,
        details: Bool = true,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> PenVolumeSnapshot {
        try cancel.checkCancelled()
        let entries = try volume.list(treeId: treeId)
        try cancel.checkCancelled()
        let raw = try readMetadata(entries: entries)
        let identity = try PenIdentity.parse(raw)
        let fingerprint = PenIdentity.sessionFingerprint(raw)

        let files: [PenVolumeFile] = try entries
            .filter { $0.name.hasAsciiCaseInsensitiveSuffix(".gme") }
            .map { entry in
                try cancel.checkCancelled()
                var id: Int?
                var language: String?
                if let reader = try? volume.openRead(docId: entry.id, bypassCache: false) {
                    defer { reader.close() }
                    var header = Data()
                    while header.count < GmeFormat.headerLanguageReadCount {
                        try cancel.checkCancelled()
                        guard let chunk = try? reader.read(maxBytes: GmeFormat.headerLanguageReadCount - header.count),
                              !chunk.isEmpty
                        else { break }
                        header.append(chunk)
                    }
                    id = try? GmeFormat.productId(header: header)
                    if id != nil, entry.size >= GmeFormat.minimumLanguageFileByteCount {
                        language = GmeFormat.headerLanguage(header: header)
                    }
                }
                return PenVolumeFile(
                    docId: entry.id,
                    name: entry.name,
                    size: entry.size,
                    id: id,
                    problem: id == nil ? "unreadable_header" : nil,
                    modifiedAt: entry.modifiedAt,
                    language: language
                )
            }
            .sorted { $0.name.rootLowercased().utf16LessThan($1.name.rootLowercased()) }

        try cancel.checkCancelled()
        let free = try volume.freeBytes(treeId: treeId, entries: entries)
        try cancel.checkCancelled()
        if !details {
            return PenVolumeSnapshot(
                treeId: treeId,
                fingerprint: fingerprint,
                files: files,
                free: free,
                identity: identity
            )
        }

        let total = (try? volume.totalBytes(treeId: treeId, entries: entries)).flatMap { $0 > 0 ? $0 : nil }
        let tapData = try? volume.readSystemFile(treeId: treeId, relativePath: PendingTapRequests.downloadLogPath)
        try cancel.checkCancelled()
        let taps = PendingTapRequests.parseDownloadLog(tapData)

        return PenVolumeSnapshot(
            treeId: treeId,
            fingerprint: fingerprint,
            files: files,
            free: free,
            identity: identity,
            total: total,
            pendingTapAudioIds: taps
        )
    }

    @discardableResult
    public func installFile(
        snapshot: PenVolumeSnapshot,
        entry: CatalogEntry,
        cachedFile: URL,
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:],
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        requiredReserve: Int64? = nil,
        adaptLanguageIn: URL? = nil,
        commitGate: any PenCommitGate = NoopPenCommitGate(),
        progress: (String, Int64) -> Void = { _, _ in }
    ) throws -> PenInstallDiagnostics {
        try installFile(
            snapshot: snapshot, entry: entry, cachedFile: cachedFile, cancel: cancel,
            requiredReserve: requiredReserve, adaptLanguageIn: adaptLanguageIn,
            commitGate: commitGate, replacement: nil,
            otherLanguages: CatalogLanguageVariants.otherVariants(
                filename: entry.filename, audioId: entry.id, cachedEntriesByLanguage: cachedEntriesByLanguage
            ).map(\.entry),
            progress: progress
        )
    }

    struct LanguageReplacement {
        let file: PenVolumeFile
        let entry: CatalogEntry
        let backupRoot: URL
        let onRemoved: () -> Void
    }

    func checkLanguageSwitch(
        snapshot: PenVolumeSnapshot, oldFile: PenVolumeFile, entry: CatalogEntry, cancel: any CancellationCheck
    ) throws {
        let fresh = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
        guard fresh.identity.key == snapshot.identity.key, fresh.fingerprint == snapshot.fingerprint else {
            throw PenStorageError.penChangedSinceScan
        }
        guard fresh.identity.hasSerial else { throw PenStorageError.serialUnavailable }
        try checkLanguageSwitch(on: fresh, oldFile: oldFile, entry: entry)
    }

    private func checkLanguageSwitch(on fresh: PenVolumeSnapshot, oldFile: PenVolumeFile, entry: CatalogEntry) throws {
        guard BookActions.removable(filename: oldFile.name, id: oldFile.id) else {
            throw PenStorageError.protectedSupportFile
        }
        let filesWithId = fresh.files.filter { $0.id == entry.id }
        guard filesWithId.count == 1, let existing = filesWithId.first, sameFile(existing, oldFile) else {
            throw PenStorageError.fileChangedSinceScan
        }
        guard try !volume.containsDestination(treeId: fresh.treeId, entry: entry) else {
            throw PenStorageError.filenameAlreadyExists(entry.filename)
        }
        guard let free = fresh.free, free >= 0, existing.size >= 0 else {
            throw PenStorageError.insufficientPenSpace
        }
        let (spaceAfterRemoval, overflow) = free.addingReportingOverflow(existing.size)
        guard hasInstallSpace(free: overflow ? Int64.max : spaceAfterRemoval, size: entry.size) else {
            throw PenStorageError.insufficientPenSpace
        }
    }

    @discardableResult
    func installFile(
        snapshot: PenVolumeSnapshot,
        entry: CatalogEntry,
        cachedFile: URL,
        cancel: any CancellationCheck,
        requiredReserve: Int64? = nil,
        adaptLanguageIn: URL?,
        commitGate: any PenCommitGate,
        replacement: LanguageReplacement?,
        otherLanguages: [CatalogEntry] = [],
        progress: (String, Int64) -> Void
    ) throws -> PenInstallDiagnostics {
        try operationGate.withGate {
            try cancel.checkCancelled()
            progress(PenStorageStage.checkingCachedFile, 0)
            let source = try inspectGmeWithCancel(
                fileURL: cachedFile,
                expectedSize: entry.size,
                expectedId: entry.id,
                cancel: cancel
            )
            let alternate = entry.legacyFilename.map { ($0, entry.id) }
            return try copyVerified(
                snapshot: snapshot,
                filename: entry.filename,
                sourceFile: cachedFile,
                size: source.size,
                sha256: source.sha256,
                cancel: cancel,
                uniqueProductId: replacement.map { $0.entry.id },
                otherLanguages: otherLanguages,
                alternate: alternate,
                requiredReserve: requiredReserve,
                adaptLanguageIn: adaptLanguageIn,
                commitGate: commitGate,
                replacement: replacement,
                progress: progress
            )
        }
    }

    @discardableResult
    public func installLocal(
        snapshot: PenVolumeSnapshot,
        filename: String,
        stagedFile: URL,
        source: GmeResult,
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        adaptLanguageIn: URL? = nil,
        commitGate: any PenCommitGate = NoopPenCommitGate(),
        progress: (String, Int64) -> Void = { _, _ in }
    ) throws -> PenInstallDiagnostics {
        try operationGate.withGate {
            try cancel.checkCancelled()
            guard (0...999).contains(source.id) else {
                throw PenStorageError.unsupportedCustomProductId(source.id)
            }
            return try copyVerified(
                snapshot: snapshot,
                filename: filename,
                sourceFile: stagedFile,
                size: source.size,
                sha256: source.sha256,
                cancel: cancel,
                uniqueProductId: source.id,
                adaptLanguageIn: adaptLanguageIn,
                commitGate: commitGate,
                progress: progress
            )
        }
    }

    @discardableResult
    public func restoreFromBackup(
        snapshot: PenVolumeSnapshot,
        backup: RemovalBackup,
        entry: CatalogEntry? = nil,
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:],
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        adaptLanguageIn: URL? = nil,
        commitGate: any PenCommitGate = NoopPenCommitGate(),
        progress: (String, Int64) -> Void = { _, _ in }
    ) throws -> PenInstallDiagnostics {
        try operationGate.withGate {
            try cancel.checkCancelled()
            progress(PenStorageStage.checkingBackup, 0)
            if backup.isCustomImport {
                // Offline custom .gme imports run the exact same custom product-ID bounds and
                // duplicate audio-ID protection as direct custom .gme installs.
                let inspected: GmeResult
                do {
                    inspected = try inspectGmeWithCancel(
                        fileURL: backup.file,
                        expectedSize: backup.size,
                        expectedId: backup.audioId,
                        cancel: cancel
                    )
                } catch is TransferCancelledError {
                    throw TransferCancelledError()
                } catch GmeError.cancelled {
                    throw TransferCancelledError()
                } catch {
                    throw PenStorageError.phoneBackupChanged
                }
                guard inspected.sha256 == backup.sha256 else {
                    throw PenStorageError.phoneBackupChanged
                }
                guard (0...999).contains(inspected.id) else {
                    throw PenStorageError.unsupportedCustomProductId(inspected.id)
                }
                return try copyVerified(
                    snapshot: snapshot,
                    filename: backup.filename,
                    sourceFile: backup.file,
                    size: backup.size,
                    sha256: backup.sha256,
                    cancel: cancel,
                    uniqueProductId: inspected.id,
                    adaptLanguageIn: adaptLanguageIn,
                    commitGate: commitGate,
                    progress: progress
                )
            }

            let source = try inspectRawFileWithCancel(
                fileURL: backup.file,
                expectedSize: backup.size,
                cancel: cancel
            )
            guard source.sha256 == backup.sha256 else {
                throw PenStorageError.phoneBackupChanged
            }
            let alternate: (String, Int)?
            if let entry, let legacy = entry.legacyFilename {
                let altName = legacy.caseInsensitiveEqual(backup.filename) ? entry.filename : legacy
                alternate = (altName, entry.id)
            } else {
                alternate = nil
            }
            return try copyVerified(
                snapshot: snapshot,
                filename: backup.filename,
                sourceFile: backup.file,
                size: backup.size,
                sha256: backup.sha256,
                cancel: cancel,
                otherLanguages: CatalogLanguageVariants.otherVariants(
                    filename: backup.filename, audioId: backup.audioId, cachedEntriesByLanguage: cachedEntriesByLanguage
                ).map(\.entry),
                alternate: alternate,
                adaptLanguageIn: adaptLanguageIn,
                commitGate: commitGate,
                progress: progress
            )
        }
    }

    /// Streams the selected pen file into app-private backup storage, verifies size + SHA-256 on disk,
    /// writes a durable manifest + syncs directories, rechecks the live pen fingerprint + source file hash,
    /// and ONLY THEN deletes the pen file. Once the backup is durable, any subsequent cancellation or
    /// error retains the verified backup and leaves the pen file untouched.
    public func removeFileWithVerifiedBackup(
        snapshot: PenVolumeSnapshot,
        selected: PenVolumeFile,
        backupRoot: URL,
        sourceKind: BackupSourceKind? = nil,
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        commitGate: any PenCommitGate = NoopPenCommitGate(),
        progress: (String, Int64) -> Void = { _, _ in }
    ) throws -> RemovalBackup {
        try operationGate.withRemovalGate {
            try removeFileWithVerifiedBackupGated(
                snapshot: snapshot,
                selected: selected,
                backupRoot: backupRoot,
                sourceKind: sourceKind,
                cancel: cancel,
                commitGate: commitGate,
                beforeDelete: {},
                onDeleted: {},
                progress: progress
            )
        }
    }

    private func removeFileWithVerifiedBackupGated(
        snapshot: PenVolumeSnapshot,
        selected: PenVolumeFile,
        backupRoot: URL,
        sourceKind: BackupSourceKind?,
        cancel: any CancellationCheck,
        commitGate: any PenCommitGate,
        beforeDelete: () throws -> Void,
        onDeleted: () -> Void,
        progress: (String, Int64) -> Void
    ) throws -> RemovalBackup {
        try cancel.checkCancelled()
        guard BookActions.removable(filename: selected.name, id: selected.id) else {
            throw PenStorageError.protectedSupportFile
        }
        guard snapshot.files.contains(where: { sameFile($0, selected) }) else {
            throw PenStorageError.fileNotInScannedPen
        }

        let fresh = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
        guard fresh.identity.key == snapshot.identity.key,
              fresh.fingerprint == snapshot.fingerprint
        else {
            throw PenStorageError.penChangedSinceScan
        }
        guard fresh.identity.hasSerial else {
            throw PenStorageError.serialUnavailable
        }
        let matching = fresh.files.filter { sameFile($0, selected) }
        guard matching.count == 1, let target = matching.first else {
            throw PenStorageError.fileChangedSinceScan
        }

        try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        let availablePhone = try localOps.availableBytes(directory: backupRoot)
        let margin = BookActions.defaultSpaceMargin
        guard target.size <= Int64.max - margin,
              availablePhone >= target.size + margin
        else {
            throw PenStorageError.insufficientPhoneBackupSpace
        }

        try cancel.checkCancelled()
        let folder = backupRoot.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw PenStorageError.backupDirectoryCreationFailed
        }

        var verified = false
        defer {
            if !verified {
                try? FileManager.default.removeItem(at: folder)
            }
        }

        let partial = folder.appendingPathComponent("content.part", isDirectory: false)
        progress(PenStorageStage.savingPhoneBackup, 0)

        let copied: FileDigest
        do {
            guard let reader = try volume.openRead(docId: target.docId, bypassCache: false) else {
                throw PenStorageError.unreadablePenFileForBackup
            }
            defer { reader.close() }

            let fd = open(partial.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else {
                throw PenStorageError.backupFinalizationFailed
            }
            var fdClosed = false
            defer {
                if !fdClosed { _ = close(fd) }
            }

            copied = try copyStreamWithCancel(
                readChunk: { try reader.read(maxBytes: 64 * 1024) },
                writeChunk: { chunk in try self.writeAll(fd: fd, data: chunk) },
                expectedSize: target.size,
                cancel: cancel,
                progress: { bytes in progress(PenStorageStage.savingPhoneBackup, bytes) }
            )

            while fsync(fd) != 0 {
                if errno != EINTR { throw PenStorageError.backupFinalizationFailed }
            }
            fdClosed = true
            guard close(fd) == 0 else {
                throw PenStorageError.backupFinalizationFailed
            }
        }

        progress(PenStorageStage.checkingPhoneBackup, 0)
        let checked = try inspectRawFileWithCancel(
            fileURL: partial,
            expectedSize: target.size,
            cancel: cancel
        )
        guard checked.sha256 == copied.sha256 else {
            throw PenStorageError.backupVerificationFailed
        }

        try cancel.checkCancelled()
        let savedFile = folder.appendingPathComponent("content.gme", isDirectory: false)
        guard rename(partial.path, savedFile.path) == 0 else {
            throw PenStorageError.backupFinalizationFailed
        }

        let resolvedSourceKind: BackupSourceKind
        if let sourceKind {
            resolvedSourceKind = sourceKind
        } else {
            let existingBackups = RemovalBackups(directory: backupRoot)
            existingBackups.load()
            let matchesPriorCustom = existingBackups.all.contains { existing in
                existing.isCustomImport && (
                    existing.sha256 == checked.sha256 ||
                    (existing.audioId == target.id && existing.filename.caseInsensitiveEqual(target.name))
                )
            }
            resolvedSourceKind = matchesPriorCustom ? .customImport : .penRemoval
        }

        let backup = RemovalBackup(
            directory: folder,
            filename: target.name,
            size: target.size,
            audioId: target.id,
            sourceDate: target.modifiedAt,
            fingerprint: snapshot.fingerprint,
            sha256: checked.sha256,
            savedAt: clock(),
            identityKey: snapshot.identity.key,
            sourceKind: resolvedSourceKind
        )
        try backup.saveManifest()
        try localOps.syncDirectory(folder)
        try localOps.syncDirectory(backupRoot)

        // From here on, the backup is durable on disk. Retain it on any subsequent cancellation or failure.
        verified = true
        try cancel.checkCancelled()

        progress(PenStorageStage.recheckingPenFile, 0)
        try cancel.checkCancelled()
        let current = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
        guard current.fingerprint == snapshot.fingerprint,
              current.files.contains(where: { sameFile($0, target) })
        else {
            throw PenStorageError.penOrFileChangedAfterBackup
        }

        guard let recheckReader = try volume.openRead(docId: target.docId, bypassCache: true) else {
            throw PenStorageError.penOrFileChangedAfterBackup
        }
        let original: FileDigest
        do {
            defer { recheckReader.close() }
            original = try inspectStreamWithCancel(
                readChunk: { try recheckReader.read(maxBytes: 64 * 1024) },
                expectedSize: target.size,
                cancel: cancel,
                progress: { bytes in progress(PenStorageStage.recheckingPenFile, bytes) }
            )
        }
        guard original.sha256 == checked.sha256 else {
            throw PenStorageError.penFileChangedDuringBackup
        }

        try beforeDelete()
        let liveEntries = try volume.list(treeId: snapshot.treeId)
        let liveFingerprint = try PenIdentity.sessionFingerprint(readMetadata(entries: liveEntries))
        guard liveFingerprint == snapshot.fingerprint,
              liveEntries.contains(where: { $0.id == target.docId && $0.name.rawScalarEqual(target.name) && $0.size == target.size })
        else {
            throw PenStorageError.penOrFileChangedAfterBackup
        }

        // Confirm the verified phone backup is still intact on disk immediately before pen deletion.
        guard FileManager.default.fileExists(atPath: backup.file.path),
              FileManager.default.fileExists(atPath: backup.manifestFile.path)
        else {
            throw PenStorageError.backupVerificationFailed
        }

        progress(PenStorageStage.removingFromPen, target.size)
        let deleted = try commitGate.withCommitGate {
            try cancel.checkCancelled()
            return try volume.delete(docId: target.docId)
        }
        guard deleted else {
            throw PenStorageError.removalNotConfirmed
        }
        onDeleted()

        let after = try scanPen(treeId: snapshot.treeId, details: false)
        guard after.fingerprint == snapshot.fingerprint,
              !after.files.contains(where: { $0.name.caseInsensitiveEqual(target.name) })
        else {
            throw PenStorageError.removalNotConfirmed
        }

        let expectedOthers = Set(current.files.filter { $0.docId != target.docId }.map { FileSummary(name: $0.name, size: $0.size, id: $0.id) })
        let actualOthers = Set(after.files.map { FileSummary(name: $0.name, size: $0.size, id: $0.id) })
        guard expectedOthers == actualOthers else {
            throw PenStorageError.unexpectedInventoryChangeAfterRemoval
        }

        return backup
    }

    // MARK: - Staged verified copy

    private struct FileSummary: Hashable {
        let name: String
        let size: Int64
        let id: Int?
    }

    private func copyVerified(
        snapshot: PenVolumeSnapshot,
        filename: String,
        sourceFile: URL,
        size: Int64,
        sha256: String,
        cancel: any CancellationCheck,
        uniqueProductId: Int? = nil,
        otherLanguages: [CatalogEntry] = [],
        alternate: (String, Int)? = nil,
        requiredReserve: Int64? = nil,
        adaptLanguageIn: URL?,
        commitGate: any PenCommitGate = NoopPenCommitGate(),
        replacement: LanguageReplacement? = nil,
        progress: (String, Int64) -> Void
    ) throws -> PenInstallDiagnostics {
        try cancel.checkCancelled()
        guard Catalog.safeFilename(filename) else {
            throw PenStorageError.unsafeFilename(filename)
        }

        let fresh = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
        guard fresh.identity.key == snapshot.identity.key,
              fresh.fingerprint == snapshot.fingerprint
        else {
            throw PenStorageError.penChangedSinceScan
        }
        guard fresh.identity.hasSerial else {
            throw PenStorageError.serialUnavailable
        }

        func matchesAlternate(_ file: PenVolumeFile) -> Bool {
            guard let alternate else { return false }
            return file.name.caseInsensitiveEqual(alternate.0) &&
                (requiredReserve != nil || file.id == nil || file.id == alternate.1)
        }

        func checkProductConflicts(in snapshot: PenVolumeSnapshot) throws {
            if let uniqueProductId { try checkUnusedProduct(in: snapshot, id: uniqueProductId) }
            if otherLanguages.contains(where: { variant in
                snapshot.files.contains { variant.matchesTitleFile(name: $0.name, audioId: $0.id) }
            }) {
                throw PenStorageError.audioLanguageCollision
            }
        }

        if let replacement {
            try checkLanguageSwitch(on: fresh, oldFile: replacement.file, entry: replacement.entry)
        } else {
            guard !fresh.files.contains(where: { $0.name.caseInsensitiveEqual(filename) || matchesAlternate($0) }) else {
                throw PenStorageError.filenameAlreadyExists(filename)
            }
            try checkProductConflicts(in: fresh)
            guard hasInstallSpace(free: fresh.free, size: size, requiredReserve: requiredReserve) else {
                throw PenStorageError.insufficientPenSpace
            }
        }

        var adaptedFile: URL?
        var expectedSHA256 = sha256
        defer {
            if let adaptedFile { try? FileManager.default.removeItem(at: adaptedFile) }
        }
        if let adaptLanguageIn, let penLanguage = fresh.identity.language,
           size >= GmeFormat.minimumLanguageFileByteCount {
            let headerHandle = try FileHandle(forReadingFrom: sourceFile)
            defer { try? headerHandle.close() }
            let header = try headerHandle.read(upToCount: GmeFormat.headerLanguageReadCount) ?? Data()
            if !GmeLanguage.isCompatible(gmeLanguage: GmeFormat.headerLanguage(header: header), penLanguage: penLanguage) {
                try cancel.checkCancelled()
                try FileManager.default.createDirectory(at: adaptLanguageIn, withIntermediateDirectories: true)
                let margin: Int64 = 1024 * 1024
                guard size <= Int64.max - margin,
                      try localOps.availableBytes(directory: adaptLanguageIn) >= size + margin
                else {
                    throw PenStorageError.insufficientPhoneAdaptationSpace
                }
                let destination = adaptLanguageIn.appendingPathComponent("language-\(UUID().uuidString).part")
                progress(PenStorageStage.adaptingLanguage, 0)
                do {
                    let adapted = try GmeFormat.adaptLanguageToUniversal(
                        source: sourceFile,
                        destination: destination,
                        expectedSize: size,
                        expectedSha256: sha256,
                        cancel: { cancel.isCancelled },
                        progress: { progress(PenStorageStage.adaptingLanguage, $0) }
                    )
                    adaptedFile = destination
                    expectedSHA256 = adapted.sha256
                } catch GmeError.cancelled {
                    try cancel.checkCancelled()
                    throw TransferCancelledError()
                }
            }
        }

        if let replacement {
            // The phone source is verified and any D22 copy is ready before backup and removal.
            _ = try operationGate.withRemovalGate {
                try removeFileWithVerifiedBackupGated(
                    snapshot: snapshot, selected: replacement.file, backupRoot: replacement.backupRoot,
                    sourceKind: .penRemoval, cancel: cancel, commitGate: commitGate,
                    beforeDelete: {
                        try checkLanguageSwitch(
                            snapshot: snapshot, oldFile: replacement.file, entry: replacement.entry, cancel: cancel
                        )
                    },
                    onDeleted: replacement.onRemoved,
                    progress: progress
                )
            }
            let after = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
            guard after.fingerprint == snapshot.fingerprint else { throw PenStorageError.penChangedDuringTransfer }
            try checkUnusedProduct(in: after, id: replacement.entry.id)
            guard hasInstallSpace(free: after.free, size: size, requiredReserve: requiredReserve) else {
                throw PenStorageError.insufficientPenSpace
            }
        }

        let stageName = ".tiptoi-manager-\(UUID().uuidString.lowercased()).part"
        var stagingDocId: String? = nil
        defer {
            if let docId = stagingDocId {
                _ = try? volume.delete(docId: docId)
            }
        }

        try cancel.checkCancelled()
        let created = try volume.createTemp(treeId: snapshot.treeId, name: stageName)
        let target = created.id
        stagingDocId = target

        guard created.name.rawScalarEqual(stageName) else {
            throw PenStorageError.providerChangedTempFilename
        }
        guard created.supportsRename else {
            throw PenStorageError.providerCannotSafelyRename
        }

        try cancel.checkCancelled()
        try volume.writeSynced(docId: target) { writeChunk in
            let handle = try FileHandle(forReadingFrom: adaptedFile ?? sourceFile)
            defer { try? handle.close() }
            _ = try self.copyStreamWithCancel(
                readChunk: { try handle.read(upToCount: 64 * 1024) },
                writeChunk: writeChunk,
                expectedSize: size,
                cancel: cancel,
                progress: { bytes in progress(PenStorageStage.copyingToPen, bytes) }
            )
        }

        progress(PenStorageStage.readingBackFromPen, 0)
        try cancel.checkCancelled()
        guard let readBackReader = try volume.openRead(docId: target, bypassCache: true) else {
            throw PenStorageError.readBackUnavailable
        }
        let usedNoCache = readBackReader.usedNoCache
        let checked: FileDigest
        do {
            defer { readBackReader.close() }
            checked = try inspectStreamWithCancel(
                readChunk: { try readBackReader.read(maxBytes: 64 * 1024) },
                expectedSize: size,
                cancel: cancel,
                progress: { bytes in progress(PenStorageStage.readingBackFromPen, bytes) }
            )
        }

        guard checked.sha256 == expectedSHA256 else {
            throw PenStorageError.readBackHashMismatch
        }

        if uniqueProductId != nil || !otherLanguages.isEmpty {
            try checkProductConflicts(in: try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel))
        }

        let currentDocs = try volume.list(treeId: snapshot.treeId)
        let liveMetadata = try readMetadata(entries: currentDocs)
        let liveFingerprint = PenIdentity.sessionFingerprint(liveMetadata)
        let liveIdentity = try PenIdentity.parse(liveMetadata)
        guard liveFingerprint == snapshot.fingerprint,
              liveIdentity.key == snapshot.identity.key,
              liveIdentity.hasSerial
        else {
            throw PenStorageError.penChangedDuringTransfer
        }

        let alternateExists: Bool
        if let alternate, currentDocs.contains(where: { $0.name.caseInsensitiveEqual(alternate.0) }) {
            if requiredReserve != nil {
                alternateExists = true
            } else {
                let recheck = try scanPen(treeId: snapshot.treeId, details: false, cancel: cancel)
                guard recheck.fingerprint == snapshot.fingerprint else {
                    throw PenStorageError.penChangedDuringTransfer
                }
                alternateExists = recheck.files.contains(where: matchesAlternate)
            }
        } else {
            alternateExists = false
        }

        guard currentDocs.contains(where: { $0.id == target && $0.name.rawScalarEqual(stageName) }) else {
            throw PenStorageError.renameRefused
        }
        guard !currentDocs.contains(where: { $0.name.caseInsensitiveEqual(filename) }), !alternateExists else {
            throw PenStorageError.destinationAppearedDuringTransfer(filename)
        }

        let finalEntry: VolumeEntry
        do {
            finalEntry = try commitGate.withCommitGate {
                try cancel.checkCancelled()
                guard let renamed = try volume.rename(docId: target, newName: filename) else {
                    throw PenStorageError.renameRefused
                }
                return renamed
            }
        } catch let unavailable as RenamedEntryUnavailable {
            // The old ID may now refer to the finalized file; do not delete it during cleanup.
            stagingDocId = nil
            throw unavailable.underlying
        }

        stagingDocId = nil
        guard finalEntry.name.rawScalarEqual(filename) else {
            throw PenStorageError.providerChangedFinalFilename
        }

        return PenInstallDiagnostics(
            usedNoCacheReadBack: usedNoCache,
            verifiedSha256: checked.sha256,
            stageName: stageName
        )
    }

    private func readMetadata(entries: [VolumeEntry]) throws -> Data {
        guard let meta = entries.first(where: { $0.name.rawScalarEqual(".tiptoi.log") }) else {
            throw PenStorageError.missingTiptoiLog
        }
        guard let bytes = try volume.readBytes(docId: meta.id, maxBytes: 4096, bypassCache: false) else {
            throw PenStorageError.unreadablePenIdentity
        }
        guard bytes.count == PenIdentity.expectedByteCount else {
            throw PenStorageError.unsupportedMetadataFormat(bytes.count)
        }
        return bytes
    }

    private func sameFile(_ a: PenVolumeFile, _ b: PenVolumeFile) -> Bool {
        a.docId == b.docId &&
            a.name.rawScalarEqual(b.name) &&
            a.size == b.size &&
            a.id == b.id &&
            a.modifiedAt == b.modifiedAt
    }

    private func checkUnusedProduct(in snapshot: PenVolumeSnapshot, id: Int) throws {
        if let conflict = snapshot.files.first(where: { $0.id == id }) {
            throw PenStorageError.customProductIdInUse(id: id, existingName: conflict.name)
        }
    }

    private func inspectGmeWithCancel(
        fileURL: URL,
        expectedSize: Int64?,
        expectedId: Int?,
        cancel: any CancellationCheck
    ) throws -> GmeResult {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        do {
            return try GmeFormat.inspectStream(
                readChunk: {
                    try cancel.checkCancelled()
                    let chunk = try handle.read(upToCount: 64 * 1024)
                    try cancel.checkCancelled()
                    return chunk
                },
                expectedSize: expectedSize,
                expectedId: expectedId,
                isCancelled: { cancel.isCancelled }
            )
        } catch GmeError.cancelled {
            try cancel.checkCancelled()
            throw TransferCancelledError()
        }
    }

    private func inspectRawFileWithCancel(
        fileURL: URL,
        expectedSize: Int64,
        cancel: any CancellationCheck,
        progress: (Int64) -> Void = { _ in }
    ) throws -> FileDigest {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        return try inspectStreamWithCancel(
            readChunk: { try handle.read(upToCount: 64 * 1024) },
            expectedSize: expectedSize,
            cancel: cancel,
            progress: progress
        )
    }

    private func inspectStreamWithCancel(
        readChunk: () throws -> Data?,
        expectedSize: Int64,
        cancel: any CancellationCheck,
        progress: (Int64) -> Void
    ) throws -> FileDigest {
        do {
            return try RawIntegrity.copyStream(
                readChunk: {
                    try cancel.checkCancelled()
                    let chunk = try readChunk()
                    try cancel.checkCancelled()
                    return chunk
                },
                writeChunk: nil,
                expectedSize: expectedSize,
                isCancelled: { cancel.isCancelled },
                progress: progress
            )
        } catch FileManagementError.cancelled {
            try cancel.checkCancelled()
            throw TransferCancelledError()
        }
    }

    private func copyStreamWithCancel(
        readChunk: () throws -> Data?,
        writeChunk: (Data) throws -> Void,
        expectedSize: Int64,
        cancel: any CancellationCheck,
        progress: (Int64) -> Void
    ) throws -> FileDigest {
        do {
            return try withoutActuallyEscaping(writeChunk) { escapingSink in
                try RawIntegrity.copyStream(
                    readChunk: {
                        try cancel.checkCancelled()
                        let chunk = try readChunk()
                        try cancel.checkCancelled()
                        return chunk
                    },
                    writeChunk: { chunk in
                        try cancel.checkCancelled()
                        try escapingSink(chunk)
                    },
                    expectedSize: expectedSize,
                    isCancelled: { cancel.isCancelled },
                    progress: progress
                )
            }
        } catch FileManagementError.cancelled {
            try cancel.checkCancelled()
            throw TransferCancelledError()
        }
    }

    private func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            var remaining = rawBuffer.count
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw PosixVolumeError.posixFailure(operation: "write(backup)", code: err)
                }
                if written == 0 {
                    throw PosixVolumeError.posixFailure(operation: "write(backup)", code: EIO)
                }
                offset += written
                remaining -= written
            }
        }
    }
}
