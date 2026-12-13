import Foundation
import Testing
@testable import PenLibraryCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite("PosixPenVolume and BookmarkStore Tests")
struct PosixPenVolumeTests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func posixErrorDescriptionIncludesOperationAndErrnoWithoutPrivateValues() {
        let error = PosixVolumeError.posixFailure(operation: "openat(read)", code: EIO)
        let detail = String(cString: strerror(EIO))
        #expect(error.errorDescription == "Storage error in openat(read): errno \(EIO) (\(detail))")
        #expect(error.localizedDescription == error.errorDescription)
        #expect(PosixVolumeError.unknownTree("private-tree-id").localizedDescription == "Unknown pen volume.")
        #expect(PosixVolumeError.notADirectory("/private/mount/path").localizedDescription ==
            "The pen volume is not an accessible directory.")
    }

    @Test func filesystemSummaryReportsTypeFlagsLocalAndRemovableBits() throws {
        let dir = try makeTempDir("posix-filesystem-summary")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume()
        #expect(volume.volumeFilesystemSummary(treeId: "pen") == nil)
        volume.mount(treeId: "pen", at: dir)

        var info = statfs()
        try #require(statfs(dir.path, &info) == 0)
        let typeName = withUnsafeBytes(of: info.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        let flags = String(info.f_flags, radix: 16)
        let isLocal = (info.f_flags & UInt32(MNT_LOCAL)) != 0
        let isRemovable = (info.f_flags & UInt32(MNT_REMOVABLE)) != 0
        #expect(volume.volumeFilesystemSummary(treeId: "pen") ==
            "\(typeName) (flags=0x\(flags), local=\(isLocal), removable=\(isRemovable))")
        #expect(volume.readBackDiagnostics.lastError == nil)

        #if DEBUG
        let lifsVolume = PosixPenVolume(forceFilesystemTypeName: "lifs", forceMountFlags: 0x1470121c)
        lifsVolume.mount(treeId: "pen", at: dir)
        #expect(lifsVolume.volumeFilesystemSummary(treeId: "pen") ==
            "lifs (flags=0x1470121c, local=true, removable=true)")
        #endif
    }

    #if DEBUG
    @Test func firstWriteInodeChangePreservesStageIdentityThroughReadBackListAndRename() throws {
        let dir = try makeTempDir("posix-first-write")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Model a synthetic inode for empty files and a cluster inode for nonempty files.
        let volume = PosixPenVolume(simulatedInode: { $0.st_ino &* 2 &+ ($0.st_size == 0 ? 0 : 1) })
        volume.mount(treeId: "pen", at: dir)
        let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-first-write.part")
        let payload = InMemoryPenVolume.gme(productId: 42, size: 64 * 1024)
        try volume.writeSynced(docId: stage.id) { writeChunk in
            try writeChunk(payload)
            // A list during the write can observe the cluster inode before the descriptor is synced.
            _ = try volume.list(treeId: "pen")
        }
        #expect(volume.readBackDiagnostics.lastWriteUpdatedInode == true)

        let reader = try #require(try volume.openRead(docId: stage.id, bypassCache: true))
        do {
            defer { reader.close() }
            #expect(reader.usedNoCache)
            var readBack = Data()
            while let chunk = try reader.read(maxBytes: 32 * 1024) {
                readBack.append(chunk)
            }
            #expect(readBack == payload)
        }
        #expect(volume.readBackDiagnostics.noCacheAttempts == 1)

        let listed = try #require(try volume.list(treeId: "pen").first)
        #expect(listed.name == stage.name)
        #expect(listed.id == stage.id)
        let renamed = try #require(try volume.rename(docId: stage.id, newName: "Verified.gme"))
        #expect(renamed.id == stage.id)
        #expect(try Data(contentsOf: dir.appendingPathComponent(renamed.name)) == payload)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(stage.name).path))
    }

    @Test(arguments: [false, true])
    func replacedStageIsRefusedAfterInodeRefresh(swapDuringWrite: Bool) throws {
        let dir = try makeTempDir("posix-first-write-swap")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume(simulatedInode: { $0.st_ino &* 2 &+ ($0.st_size == 0 ? 0 : 1) })
        volume.mount(treeId: "pen", at: dir)
        let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-swapped.part")
        let stageURL = dir.appendingPathComponent(stage.name)
        let originalURL = dir.appendingPathComponent("original.part")
        let payload = InMemoryPenVolume.gme(productId: 42, size: 64 * 1024)
        let replacement = Data("external replacement".utf8)
        func swapStage() throws {
            // Leave the original inode allocated to guarantee a distinct replacement inode.
            try FileManager.default.moveItem(at: stageURL, to: originalURL)
            try replacement.write(to: stageURL)
        }

        try volume.writeSynced(docId: stage.id) { writeChunk in
            try writeChunk(payload)
            if swapDuringWrite { try swapStage() }
        }
        if !swapDuringWrite { try swapStage() }
        #expect(volume.readBackDiagnostics.lastWriteUpdatedInode == true)
        #expect(try volume.openRead(docId: stage.id, bypassCache: true) == nil)
        #expect(volume.readBackDiagnostics.noCacheAttempts == 0)
        #expect(volume.readBackDiagnostics.lastError == "openRead(identityMismatch)")

        let entries = try volume.list(treeId: "pen")
        let listed = try #require(entries.first(where: { $0.name == stage.name }))
        #expect(listed.id != stage.id)
        #expect(!entries.contains(where: { $0.id == stage.id && $0.name == stage.name }))
        #expect(try volume.rename(docId: stage.id, newName: "Refused.gme") == nil)
        #expect(volume.readBackDiagnostics.lastError == "rename(identityMismatch)")
        #expect(try volume.delete(docId: stage.id) == false)
        #expect(volume.readBackDiagnostics.lastError == "delete(identityMismatch)")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Refused.gme").path))
        #expect(try Data(contentsOf: stageURL) == replacement)
        #expect(try Data(contentsOf: originalURL) == payload)
    }

    @Test func abortedWriteRefreshesInodeFromVerifiedDescriptorSoStageCleanupSucceeds() throws {
        let dir = try makeTempDir("posix-abort-write-inode")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume(simulatedInode: { $0.st_ino &* 2 &+ ($0.st_size == 0 ? 0 : 1) })
        volume.mount(treeId: "pen", at: dir)
        let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-aborted.part")
        let stageURL = dir.appendingPathComponent(stage.name)

        #expect(throws: TransferCancelledError.self) {
            try volume.writeSynced(docId: stage.id) { writeChunk in
                try writeChunk(Data(repeating: 0xAB, count: 4096))
                throw TransferCancelledError()
            }
        }
        #expect(volume.readBackDiagnostics.lastWriteUpdatedInode == true)
        #expect(try volume.delete(docId: stage.id) == true)
        #expect(!FileManager.default.fileExists(atPath: stageURL.path))
    }

    @Test func debugCleanupRemovesOnlyMatchingRegularRootFilesAndRefusesBusyTransfers() throws {
        let dir = try makeTempDir("posix-debug-cleanup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume()
        volume.mount(treeId: "pen", at: dir)
        let token = try #require(volume.mountToken(for: "pen"))
        let orphans = [".tiptoi-manager-first.part", ".tiptoi-manager-second.part"]
        let keep = [
            ".tiptoi.log", "Book.gme", ".tiptoi-manager-book.gme", "unrelated.part",
            ".TIPTOI-manager-uppercase-prefix.part", ".tiptoi-manager-uppercase-suffix.PART",
        ]
        let bytes = Data("disposable fixture".utf8)
        for name in orphans + keep { try bytes.write(to: dir.appendingPathComponent(name)) }

        let link = dir.appendingPathComponent(".tiptoi-manager-link.part")
        let book = dir.appendingPathComponent("Book.gme")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book)
        let subdir = dir.appendingPathComponent(".tiptoi-manager-directory.part", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: false)
        let nested = subdir.appendingPathComponent(".tiptoi-manager-nested.part")
        try bytes.write(to: nested)

        #expect(try volume.debugOrphanedStagingFileCount(treeId: "pen", mountToken: token) == 2)
        #expect(throws: PosixPenVolume.DebugStagingCleanupError.busy) {
            _ = try volume.debugRemoveOrphanedStagingFiles(treeId: "pen", mountToken: token) { true }
        }
        #expect(throws: PosixVolumeError.unknownTree("pen")) {
            _ = try volume.debugRemoveOrphanedStagingFiles(treeId: "pen", mountToken: "stale") { false }
        }
        #expect(try volume.debugOrphanedStagingFileCount(treeId: "pen", mountToken: token) == 2)

        #expect(try volume.debugRemoveOrphanedStagingFiles(treeId: "pen", mountToken: token) { false } == 2)
        #expect(try volume.debugOrphanedStagingFileCount(treeId: "pen", mountToken: token) == 0)
        for name in orphans {
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path))
        }
        for name in keep {
            #expect(try Data(contentsOf: dir.appendingPathComponent(name)) == bytes)
        }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == book.path)
        #expect(try Data(contentsOf: nested) == bytes)
    }
    #endif

    @Test func diagnosticsKeepLatestRefusalAndErrnoAcrossSuccessfulOperations() throws {
        let dir = try makeTempDir("posix-last-error")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume()
        volume.mount(treeId: "private-tree-id", at: dir)
        let stage = try volume.createTemp(treeId: "private-tree-id", name: ".tiptoi-manager-private.part")
        let stageURL = dir.appendingPathComponent(stage.name)
        #expect(volume.readBackDiagnostics.lastError == nil)

        // Keep the original inode allocated while replacing the file at the registered name.
        try FileManager.default.moveItem(at: stageURL, to: dir.appendingPathComponent("original.part"))
        try Data("replacement".utf8).write(to: stageURL)
        #expect(try volume.openRead(docId: stage.id, bypassCache: false) == nil)
        #expect(volume.readBackDiagnostics.lastError == "openRead(identityMismatch)")
        #expect(try volume.delete(docId: stage.id) == false)
        #expect(volume.readBackDiagnostics.lastError == "delete(identityMismatch)")

        try FileManager.default.removeItem(at: stageURL)
        #expect(try volume.openRead(docId: stage.id, bypassCache: false) == nil)
        let expected = PosixVolumeError.posixFailure(operation: "openat(read)", code: ENOENT).localizedDescription
        #expect(volume.readBackDiagnostics.lastError == expected)
        #expect(try volume.list(treeId: "private-tree-id").count == 1)
        #expect(volume.readBackDiagnostics.lastError == expected)
    }

    #if canImport(Darwin)
    @Test func deletingMountedDirectoryNotifiesRevocation() throws {
        let dir = try makeTempDir("posix-revoke")
        defer { try? FileManager.default.removeItem(at: dir) }
        let volume = PosixPenVolume()
        let callback = DispatchSemaphore(value: 0)
        let notifiedTree = LockedBox<String?>(nil)
        volume.onMountRevoked = { treeId in
            notifiedTree.withLock { $0 = treeId }
            callback.signal()
        }
        volume.mount(treeId: "pen", at: dir)
        #expect(volume.isMountHealthy(treeId: "pen"))

        try FileManager.default.removeItem(at: dir)

        #expect(callback.wait(timeout: .now() + 5) == .success)
        #expect(notifiedTree.withLock { $0 } == "pen")
        #expect(volume.isMountRevoked(treeId: "pen"))
        #expect(!volume.isMountHealthy(treeId: "pen"))
        volume.unmount(treeId: "pen")
        #expect(volume.mountToken(for: "pen") == nil)
    }

    @Test func capacityDiscardsCachedSpaceAfterDeletingAFile() throws {
        let dir = try makeTempDir("posix-cap-refresh")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = dir.appendingPathComponent("book.gme")
        try Data(repeating: 7, count: 64 * 1024 * 1024).write(to: fixture)
        do {
            let file = try FileHandle(forWritingTo: fixture)
            defer { try? file.close() }
            try file.synchronize()
        }

        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        let cached = try #require(try dir.resourceValues(forKeys: keys).volumeAvailableCapacity)
        try FileManager.default.removeItem(at: fixture)

        let report = PosixPenVolume.queryCapacity(at: dir)
        let urlAvailable = try #require(report.urlAvailableBytes)
        let statfsAvailable = try #require(report.statfsAvailableBytes)
        #expect(urlAvailable > Int64(cached))
        #expect(report.availableBytes == min(urlAvailable, statfsAvailable))
    }
    #endif

    @Test func capacityCrossChecksVolumeAvailableCapacityKeyAndStatfs() throws {
        let dir = try makeTempDir("posix-cap")
        defer { try? FileManager.default.removeItem(at: dir) }

        let report = PosixPenVolume.queryCapacity(at: dir)
        let total = try #require(report.totalBytes)
        let available = try #require(report.availableBytes)
        #expect(total > 0)
        #expect(available >= 0)
        #expect(available <= total)
        #expect(report.statfsTotalBytes != nil && report.statfsTotalBytes! > 0)
        #expect(report.statfsAvailableBytes != nil && report.statfsAvailableBytes! >= 0)
        #expect(report.urlTotalBytes != nil && report.urlTotalBytes! > 0)
        #expect(report.urlAvailableBytes != nil && report.urlAvailableBytes! >= 0)

        let volume = PosixPenVolume()
        volume.mount(treeId: "pen", at: dir)
        let entries = try volume.list(treeId: "pen")
        let free = try #require(try volume.freeBytes(treeId: "pen", entries: entries))
        let reportedTotal = try #require(try volume.totalBytes(treeId: "pen", entries: entries))
        #expect(free > 0)
        #expect(reportedTotal >= free)
    }

    @Test func exclusiveTempCreationFsyncNoCacheReadBackAndNonOverwritingRename() throws {
        let dir = try makeTempDir("posix-stage")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume()
        volume.mount(treeId: "pen", at: dir)

        // O_CREAT | O_EXCL rejects duplicates (exact & case-insensitive)
        let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-abc.part")
        #expect(throws: PosixVolumeError.fileAlreadyExists(".tiptoi-manager-abc.part")) {
            _ = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-abc.part")
        }
        #expect(throws: PosixVolumeError.fileAlreadyExists(".TIPTOI-MANAGER-ABC.PART")) {
            _ = try volume.createTemp(treeId: "pen", name: ".TIPTOI-MANAGER-ABC.PART")
        }

        #expect(volume.readBackDiagnostics.lastWriteUpdatedInode == nil)
        // Write chunks + fsync
        let payload = InMemoryPenVolume.gme(productId: 42, size: 128 * 1024)
        try volume.writeSynced(docId: stage.id) { writeChunk in
            let half = payload.count / 2
            try writeChunk(payload.prefix(half))
            try writeChunk(payload.suffix(payload.count - half))
        }

        #expect(volume.readBackDiagnostics.lastWriteUpdatedInode == false)

        // Read back with F_NOCACHE enabled
        let reader = try #require(try volume.openRead(docId: stage.id, bypassCache: true))
        defer { reader.close() }
        var readBack = Data()
        while let chunk = try reader.read(maxBytes: 32 * 1024), !chunk.isEmpty {
            readBack.append(chunk)
        }
        #expect(readBack == payload)
        #expect(reader.usedNoCache == true)
        #expect(volume.readBackDiagnostics.noCacheAttempts == 1)
        #expect(volume.readBackDiagnostics.noCacheSuccesses == 1)
        #expect(volume.readBackDiagnostics.lastReadUsedNoCache == true)
        #expect(volume.readBackDiagnostics.lastNoCacheErrno == nil)

        // Non-overwriting rename succeeds when destination is absent
        let renamed = try #require(try volume.rename(docId: stage.id, newName: "Book.gme"))
        #expect(renamed.name == "Book.gme")
        #expect(volume.readBackDiagnostics.renameUsedExclusivePrimitive == true)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Book.gme").path))

        // Second file cannot overwrite Book.gme (exact OR case-insensitive)
        let stage2 = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-def.part")
        try volume.writeSynced(docId: stage2.id) { writeChunk in
            try writeChunk(InMemoryPenVolume.gme(productId: 99))
        }
        #expect(try volume.rename(docId: stage2.id, newName: "Book.gme") == nil)
        #expect(volume.readBackDiagnostics.lastError ==
            PosixVolumeError.posixFailure(operation: "renameatx_np", code: EEXIST).localizedDescription)
        #expect(try volume.rename(docId: stage2.id, newName: "bOOK.GME") == nil)
        #expect(volume.readBackDiagnostics.lastError ==
            PosixVolumeError.posixFailure(operation: "rename", code: EEXIST).localizedDescription)
        // Original bytes remain untouched
        #expect(try Data(contentsOf: dir.appendingPathComponent("Book.gme")) == payload)
        // Cleanup staging file succeeds
        #expect(try volume.delete(docId: stage2.id) == true)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".tiptoi-manager-def.part").path))
    }

    @Test func noCacheEnotSupHandledGracefullyAndRecordedInDiagnostics() throws {
        let dir = try makeTempDir("posix-enotsup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let volume = PosixPenVolume(forceNoCacheErrno: ENOTSUP)
        volume.mount(treeId: "pen", at: dir)

        let payload = InMemoryPenVolume.gme(productId: 77, size: 4096)
        let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-test.part")
        try volume.writeSynced(docId: stage.id) { try $0(payload) }

        let reader = try #require(try volume.openRead(docId: stage.id, bypassCache: true))
        defer { reader.close() }
        var readBack = Data()
        while let chunk = try reader.read(maxBytes: 1024), !chunk.isEmpty {
            readBack.append(chunk)
        }
        #expect(readBack == payload)
        #expect(reader.usedNoCache == false)
        #expect(volume.readBackDiagnostics.noCacheAttempts == 1)
        #expect(volume.readBackDiagnostics.noCacheSuccesses == 0)
        #expect(volume.readBackDiagnostics.lastReadUsedNoCache == false)
        #expect(volume.readBackDiagnostics.lastNoCacheErrno == ENOTSUP)
    }

    @Test func endToEndPenStorageCoreOnRealPosixFilesystemWithLegacyLatin1Check() throws {
        let root = try makeTempDir("posix-e2e")
        defer { try? FileManager.default.removeItem(at: root) }

        let penDir = root.appendingPathComponent("tiptoi", isDirectory: true)
        let backupRoot = root.appendingPathComponent("backups", isDirectory: true)
        let cacheDir = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        try InMemoryPenVolume.metadata(serial: "POSIX-991").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        let systemDir = penDir.appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: systemDir, withIntermediateDirectories: true)
        try Data([0xF8, 0x00]).write(to: systemDir.appendingPathComponent("download.log"))

        let volume = PosixPenVolume()
        volume.mount(treeId: "real-pen", at: penDir)
        let core = PenStorageCore(volume: volume, localOps: PosixLocalStorageOps())

        let initial = try core.scanPen(treeId: "real-pen")
        #expect(initial.identity.hasSerial)
        #expect(initial.identity.serialSuffix == "-991")
        #expect(initial.pendingTapAudioIds == [248])
        #expect(initial.free != nil && initial.free! > 0)
        #expect(initial.total != nil && initial.total! > 0)

        let bytes = InMemoryPenVolume.gme(productId: 248, size: 64 * 1024)
        let entry = CatalogEntry(
            id: 248,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/Fu%C3%9F.gme",
            filename: "Fuß.gme",
            size: Int64(bytes.count)
        )
        let cachedURL = cacheDir.appendingPathComponent("cached.gme")
        try bytes.write(to: cachedURL)

        // Install with F_NOCACHE read-back
        let diag = try core.installFile(snapshot: initial, entry: entry, cachedFile: cachedURL)
        #expect(diag.usedNoCacheReadBack == true)
        #expect(diag.verifiedSha256 == GmeFormat.sha256Hex(bytes))
        #expect(try Data(contentsOf: penDir.appendingPathComponent("Fuß.gme")) == bytes)

        // Remove with verified backup
        let afterInstall = try core.scanPen(treeId: "real-pen")
        let installedFile = try #require(afterInstall.files.first(where: { $0.name == "Fuß.gme" }))
        let backup = try core.removeFileWithVerifiedBackup(snapshot: afterInstall, selected: installedFile, backupRoot: backupRoot)
        #expect(!FileManager.default.fileExists(atPath: penDir.appendingPathComponent("Fuß.gme").path))
        #expect(FileManager.default.fileExists(atPath: backup.file.path))
        #expect(FileManager.default.fileExists(atPath: backup.manifestFile.path))

        // Place legacy Latin-1 spelling on pen -> restore refuses overwrite
        let legacyName = try #require(entry.legacyFilename)
        try bytes.write(to: penDir.appendingPathComponent(legacyName))
        #expect(throws: PenStorageError.filenameAlreadyExists("Fuß.gme")) {
            try core.restoreFromBackup(snapshot: try core.scanPen(treeId: "real-pen"), backup: backup, entry: entry)
        }

        // Remove legacy file -> restore succeeds offline
        try FileManager.default.removeItem(at: penDir.appendingPathComponent(legacyName))
        let restoreDiag = try core.restoreFromBackup(snapshot: try core.scanPen(treeId: "real-pen"), backup: backup, entry: entry)
        #expect(restoreDiag.usedNoCacheReadBack == true)
        #expect(try Data(contentsOf: penDir.appendingPathComponent("Fuß.gme")) == bytes)
    }

    @Test func rejectsSymlinksDirectoriesAndTraversalInPosixVolume() throws {
        let root = try makeTempDir("posix-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let penDir = root.appendingPathComponent("pen", isDirectory: true)
        let outsideFile = root.appendingPathComponent("secret.txt")
        let subDir = penDir.appendingPathComponent("subdir.gme", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outsideFile)

        // Symlinked .gme and symlinked system/download.log must be ignored/rejected.
        let symlinkGme = penDir.appendingPathComponent("Link.gme")
        try FileManager.default.createSymbolicLink(at: symlinkGme, withDestinationURL: outsideFile)
        let systemDir = penDir.appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: systemDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: systemDir.appendingPathComponent("download.log"),
            withDestinationURL: outsideFile
        )

        let regular = penDir.appendingPathComponent("Real.gme")
        try InMemoryPenVolume.gme(productId: 12).write(to: regular)

        let volume = PosixPenVolume()
        volume.mount(treeId: "pen", at: penDir)

        let entries = try volume.list(treeId: "pen")
        #expect(entries.map(\.name) == ["Real.gme"])
        #expect(try volume.readSystemFile(treeId: "pen", relativePath: "system/download.log") == nil)
        #expect(try volume.readSystemFile(treeId: "pen", relativePath: "system/../secret.txt") == nil)

        // Invalid filenames rejected on createTemp & rename
        #expect(throws: PosixVolumeError.invalidFilename("../escape.part")) {
            _ = try volume.createTemp(treeId: "pen", name: "../escape.part")
        }
        #expect(throws: PosixVolumeError.invalidFilename("sub/dir.gme")) {
            _ = try volume.rename(docId: entries[0].id, newName: "sub/dir.gme")
        }

        // Replacing regular file with symlink before delete refuses to unlink symlink
        try FileManager.default.removeItem(at: regular)
        try FileManager.default.createSymbolicLink(at: regular, withDestinationURL: outsideFile)
        #expect(try volume.delete(docId: entries[0].id) == false)
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    @Test func pinnedDirfdSurvivesRootSwapAndRefusesReplacedInodeOnWriteRenameAndDelete() throws {
        let root = try makeTempDir("posix-inode-pin")
        defer { try? FileManager.default.removeItem(at: root) }

        let penDir = root.appendingPathComponent("pen", isDirectory: true)
        let movedDir = root.appendingPathComponent("pen-moved", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)

        let volume = PosixPenVolume()
        volume.mount(treeId: "pen", at: penDir)

        // 1. writeSynced must verify (st_dev, st_ino) BEFORE ftruncate so a replaced inode is untouched.
        let stageForWrite = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-write.part")
        let stageForWriteURL = penDir.appendingPathComponent(".tiptoi-manager-write.part")
        let foreignPayload = Data("precious-foreign-file".utf8)
        try FileManager.default.removeItem(at: stageForWriteURL)
        try foreignPayload.write(to: stageForWriteURL)
        #expect(throws: PosixVolumeError.fileIdentityChanged(".tiptoi-manager-write.part")) {
            try volume.writeSynced(docId: stageForWrite.id) { try $0(Data("overwrite".utf8)) }
        }
        #expect(volume.readBackDiagnostics.lastError == "writeSynced(identityMismatch)")
        #expect(try Data(contentsOf: stageForWriteURL) == foreignPayload)
        try FileManager.default.removeItem(at: stageForWriteURL)

        // 2. Replacing staged file with a different inode between verification and rename is refused cleanly.
        let stageForRename = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-rename.part")
        let verifiedBytes = InMemoryPenVolume.gme(productId: 501, size: 1024)
        try volume.writeSynced(docId: stageForRename.id) { try $0(verifiedBytes) }
        let stageForRenameURL = penDir.appendingPathComponent(".tiptoi-manager-rename.part")
        let tamperedBytes = InMemoryPenVolume.gme(productId: 502, size: 1024)
        try FileManager.default.removeItem(at: stageForRenameURL)
        try tamperedBytes.write(to: stageForRenameURL)
        #expect(try volume.rename(docId: stageForRename.id, newName: "Final.gme") == nil)
        #expect(volume.readBackDiagnostics.lastError == "rename(identityMismatch)")
        #expect(!FileManager.default.fileExists(atPath: penDir.appendingPathComponent("Final.gme").path))
        // Cleanup delete using stale docId must also refuse to delete the swapped-in inode.
        #expect(try volume.delete(docId: stageForRename.id) == false)
        #expect(try Data(contentsOf: stageForRenameURL) == tamperedBytes)
        try FileManager.default.removeItem(at: stageForRenameURL)

        // 3. Replacing a removal-target file with a different inode between verification and delete is refused cleanly.
        let targetURL = penDir.appendingPathComponent("Target.gme")
        let originalTarget = InMemoryPenVolume.gme(productId: 601, size: 1024)
        try originalTarget.write(to: targetURL)
        let listed = try volume.list(treeId: "pen")
        let targetEntry = try #require(listed.first(where: { $0.name == "Target.gme" }))
        let replacementTarget = InMemoryPenVolume.gme(productId: 602, size: 1024)
        try FileManager.default.removeItem(at: targetURL)
        try replacementTarget.write(to: targetURL)
        #expect(try volume.delete(docId: targetEntry.id) == false)
        #expect(try Data(contentsOf: targetURL) == replacementTarget)

        // 4. End-to-end PenStorageCore: replacing staged or removal-target inode mid-operation is refused cleanly.
        try InMemoryPenVolume.metadata(serial: "INODE-001").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        let backupRoot = root.appendingPathComponent("backups", isDirectory: true)
        let core = PenStorageCore(volume: volume, localOps: PosixLocalStorageOps())
        let scanBeforeRemove = try core.scanPen(treeId: "pen")
        let fileToRemove = try #require(scanBeforeRemove.files.first(where: { $0.name == "Target.gme" }))
        let swappedDuringRemove = InMemoryPenVolume.gme(productId: 602, size: 1024, payload: 7)
        let swappedOnce = LockedBox(false)
        #expect(throws: PenStorageError.penOrFileChangedAfterBackup) {
            _ = try core.removeFileWithVerifiedBackup(
                snapshot: scanBeforeRemove,
                selected: fileToRemove,
                backupRoot: backupRoot
            ) { stage, bytes in
                if stage == PenStorageStage.recheckingPenFile && bytes == Int64(replacementTarget.count) {
                    let shouldSwap = swappedOnce.withLock { done -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if shouldSwap {
                        try? FileManager.default.removeItem(at: targetURL)
                        try? swappedDuringRemove.write(to: targetURL)
                    }
                }
            }
        }
        #expect(try Data(contentsOf: targetURL) == swappedDuringRemove)

        // 5. Pinned dirfd survives root-path swap: moving penDir and placing a decoy at penDir's old path
        //    must continue operating on the original pinned directory, never the decoy!
        let decoyBook = InMemoryPenVolume.gme(productId: 777, size: 512)
        try FileManager.default.moveItem(at: penDir, to: movedDir)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try decoyBook.write(to: penDir.appendingPathComponent("Decoy.gme"))

        let pinnedEntries = try volume.list(treeId: "pen")
        #expect(!pinnedEntries.contains(where: { $0.name == "Decoy.gme" }))
        #expect(pinnedEntries.contains(where: { $0.name == "Target.gme" }))
        let pinnedStage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-pinned.part")
        #expect(FileManager.default.fileExists(atPath: movedDir.appendingPathComponent(".tiptoi-manager-pinned.part").path))
        #expect(!FileManager.default.fileExists(atPath: penDir.appendingPathComponent(".tiptoi-manager-pinned.part").path))
        #expect(try volume.delete(docId: pinnedStage.id) == true)
    }

    @Test func renameUsesAtomicRenameExclAndGuardsFat32EnotSupFallback() throws {
        let dir = try makeTempDir("posix-rename-excl")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. APFS/local FS uses RENAME_EXCL atomically and records renameUsedExclusivePrimitive == true.
        let apfsVolume = PosixPenVolume()
        apfsVolume.mount(treeId: "pen", at: dir)

        let payload1 = InMemoryPenVolume.gme(productId: 10, size: 256)
        let payload2 = InMemoryPenVolume.gme(productId: 11, size: 256)
        let stage1 = try apfsVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-1.part")
        try apfsVolume.writeSynced(docId: stage1.id) { try $0(payload1) }
        let renamed1 = try #require(try apfsVolume.rename(docId: stage1.id, newName: "Alpha.gme"))
        #expect(renamed1.name == "Alpha.gme")
        #expect(apfsVolume.readBackDiagnostics.renameUsedExclusivePrimitive == true)

        // Exact collision refused atomically by RENAME_EXCL without overwriting.
        let stage2 = try apfsVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-2.part")
        try apfsVolume.writeSynced(docId: stage2.id) { try $0(payload2) }
        #expect(try apfsVolume.rename(docId: stage2.id, newName: "Alpha.gme") == nil)
        #expect(apfsVolume.readBackDiagnostics.renameUsedExclusivePrimitive == true)
        #expect(try Data(contentsOf: dir.appendingPathComponent("Alpha.gme")) == payload1)
        #expect(try apfsVolume.delete(docId: stage2.id) == true)

        // 2. When RENAME_EXCL returns ENOTSUP or EINVAL on a filesystem that supports hard links (APFS),
        //    rename atomically falls back to linkat + unlinkat (EEXIST refuses overwrite without renameat!).
        for fallbackErrno in [ENOTSUP, EINVAL] {
            let linkAtVolume = PosixPenVolume(forceRenameExclErrno: fallbackErrno)
            linkAtVolume.mount(treeId: "pen", at: dir)

            // Exact collision refused atomically by linkat(EEXIST) without overwriting Alpha.gme.
            let collideStage = try linkAtVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-linkat-collide-\(fallbackErrno).part")
            try linkAtVolume.writeSynced(docId: collideStage.id) { try $0(payload2) }
            #expect(try linkAtVolume.rename(docId: collideStage.id, newName: "Alpha.gme") == nil)
            #expect(linkAtVolume.readBackDiagnostics.renameUsedExclusivePrimitive == true)
            #expect(linkAtVolume.readBackDiagnostics.lastRenameUsedLinkAt == true)
            #expect(linkAtVolume.readBackDiagnostics.lastRenameFallbackUsedCoordinator == false)
            #expect(try Data(contentsOf: dir.appendingPathComponent("Alpha.gme")) == payload1)
            #expect(try linkAtVolume.delete(docId: collideStage.id) == true)

            // Non-colliding destination succeeds atomically via linkat + unlinkat.
            let okStage = try linkAtVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-linkat-ok-\(fallbackErrno).part")
            try linkAtVolume.writeSynced(docId: okStage.id) { try $0(payload2) }
            let linkTarget = "LinkAt-\(fallbackErrno).gme"
            let linked = try #require(try linkAtVolume.rename(docId: okStage.id, newName: linkTarget))
            #expect(linked.name == linkTarget)
            #expect(linkAtVolume.readBackDiagnostics.renameUsedExclusivePrimitive == true)
            #expect(linkAtVolume.readBackDiagnostics.lastRenameUsedLinkAt == true)
            #expect(linkAtVolume.readBackDiagnostics.lastRenameFallbackUsedCoordinator == false)
            #expect(try Data(contentsOf: dir.appendingPathComponent(linkTarget)) == payload2)
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".tiptoi-manager-linkat-ok-\(fallbackErrno).part").path))
        }

        // 3. Ineligible local mounts fail closed when both atomic primitives are unsupported.
        for (fallbackErrno, linkErrno, fsType, flags) in [
            (ENOTSUP, ENOTSUP, nil as String?, nil as UInt32?),
            (EINVAL, EPERM, nil as String?, nil as UInt32?),
            (ENOTSUP, ENOTSUP, "userfs", UInt32(MNT_LOCAL)),
            (ENOTSUP, ENOTSUP, "lifs", UInt32(MNT_LOCAL)),
            (ENOTSUP, ENOTSUP, "hfs", UInt32(MNT_LOCAL)),
            (ENOTSUP, ENOTSUP, "apfs", UInt32(MNT_LOCAL | MNT_REMOVABLE)),
        ] {
            let localFailClosed = PosixPenVolume(
                forceRenameExclErrno: fallbackErrno,
                forceLinkAtErrno: linkErrno,
                forceFilesystemTypeName: fsType,
                forceMountFlags: flags
            )
            localFailClosed.mount(treeId: "pen", at: dir)
            let stage = try localFailClosed.createTemp(treeId: "pen", name: ".tiptoi-manager-local-fail-\(fallbackErrno)-\(fsType ?? "apfs").part")
            try localFailClosed.writeSynced(docId: stage.id) { try $0(payload2) }
            let targetName = "ShouldFailClosed-\(fallbackErrno)-\(fsType ?? "apfs").gme"
            #expect(throws: PosixVolumeError.posixFailure(operation: "renameatx_np", code: fallbackErrno)) {
                _ = try localFailClosed.rename(docId: stage.id, newName: targetName)
            }
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(targetName).path))
            #expect(try localFailClosed.delete(docId: stage.id) == true)
        }

        // 4. FAT, non-local, and removable lifs/userfs mounts can use the coordinated fallback
        //    when both atomic primitives are unsupported.
        for (fsType, fallbackErrno, linkErrno, flags) in [
            ("msdos", ENOTSUP, ENOTSUP, nil as UInt32?),
            ("exfat", EINVAL, EPERM, nil as UInt32?),
            ("userfs", EINVAL, ENOTSUP, UInt32(0)),
            ("lifs", ENOTSUP, EINVAL, UInt32(0)),
            ("lifs", ENOTSUP, ENOTSUP, UInt32(MNT_LOCAL | MNT_REMOVABLE)),
            ("userfs", ENOTSUP, ENOTSUP, UInt32(MNT_LOCAL | MNT_REMOVABLE)),
        ] {
            let fat32Volume = PosixPenVolume(
                forceRenameExclErrno: fallbackErrno,
                forceLinkAtErrno: linkErrno,
                forceFilesystemTypeName: fsType,
                forceMountFlags: flags
            )
            fat32Volume.mount(treeId: "pen", at: dir)
            let suffix = "\(fsType)-\(fallbackErrno)-\(flags ?? 0)"
            let stage = try fat32Volume.createTemp(treeId: "pen", name: ".tiptoi-manager-\(suffix).part")
            try fat32Volume.writeSynced(docId: stage.id) { try $0(payload2) }
            #expect(try fat32Volume.rename(docId: stage.id, newName: "Alpha.gme") == nil)
            #expect(try fat32Volume.rename(docId: stage.id, newName: "aLpHa.GME") == nil)
            let targetName = "Beta-\(suffix).gme"
            let renamed = try #require(try fat32Volume.rename(docId: stage.id, newName: targetName))
            #expect(renamed.name == targetName)
            #expect(fat32Volume.readBackDiagnostics.renameUsedExclusivePrimitive == false)
            #expect(fat32Volume.readBackDiagnostics.lastRenameUsedLinkAt == false)
            #expect(fat32Volume.readBackDiagnostics.lastRenameFallbackUsedCoordinator == true)
            #expect(try Data(contentsOf: dir.appendingPathComponent(targetName)) == payload2)
        }

        // 5. Disallowed/unexpected errnos (including EOPNOTSUPP and EIO) on RENAME_EXCL or linkat
        //    throw immediately even on FAT32 and NEVER fall back.
        for disallowedErrno in [EOPNOTSUPP, EIO] {
            let failingVolume = PosixPenVolume(
                forceRenameExclErrno: disallowedErrno,
                forceFilesystemTypeName: "msdos"
            )
            failingVolume.mount(treeId: "pen", at: dir)
            let stage = try failingVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-fail-\(disallowedErrno).part")
            try failingVolume.writeSynced(docId: stage.id) { try $0(payload2) }
            let targetName = "Gamma-\(disallowedErrno).gme"
            #expect(throws: PosixVolumeError.posixFailure(operation: "renameatx_np", code: disallowedErrno)) {
                _ = try failingVolume.rename(docId: stage.id, newName: targetName)
            }
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(targetName).path))
            #expect(try failingVolume.delete(docId: stage.id) == true)
        }

        do {
            let linkEioVolume = PosixPenVolume(
                forceRenameExclErrno: ENOTSUP,
                forceLinkAtErrno: EIO,
                forceFilesystemTypeName: "msdos"
            )
            linkEioVolume.mount(treeId: "pen", at: dir)
            let stage = try linkEioVolume.createTemp(treeId: "pen", name: ".tiptoi-manager-link-eio.part")
            try linkEioVolume.writeSynced(docId: stage.id) { try $0(payload2) }
            #expect(throws: PosixVolumeError.posixFailure(operation: "linkat", code: EIO)) {
                _ = try linkEioVolume.rename(docId: stage.id, newName: "Gamma-LinkEIO.gme")
            }
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Gamma-LinkEIO.gme").path))
            #expect(try linkEioVolume.delete(docId: stage.id) == true)
        }
    }

    @Test func renameVerifiesSourceIdentityAfterConflictScanAndBindsPostRenameInode() throws {
        let dir = try makeTempDir("posix-rename-inode")
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload1 = InMemoryPenVolume.gme(productId: 501, size: 1024)
        let payload2 = InMemoryPenVolume.gme(productId: 502, size: 1024)

        // 1. Source swapped AFTER conflict scan and BEFORE source stat -> refused (returns nil), destination untouched.
        do {
            let stageName = ".tiptoi-manager-swap-src.part"
            let stageURL = dir.appendingPathComponent(stageName)
            let volume = PosixPenVolume(onAfterConflictScanBeforeSourceStat: {
                let replacement = dir.appendingPathComponent(".replacement-\(UUID().uuidString)")
                try? payload2.write(to: replacement)
                _ = Darwin.rename(replacement.path, stageURL.path)
            })
            volume.mount(treeId: "pen", at: dir)
            let stage = try volume.createTemp(treeId: "pen", name: stageName)
            try volume.writeSynced(docId: stage.id) { try $0(payload1) }

            #expect(try volume.rename(docId: stage.id, newName: "SwappedSrc.gme") == nil)
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("SwappedSrc.gme").path))
        }

        // 2. Destination replaced with a different inode BEFORE post-rename fstatat -> throws RenamedEntryUnavailable(fileIdentityChanged).
        do {
            let targetName = "SwappedDst.gme"
            let targetURL = dir.appendingPathComponent(targetName)
            let volume = PosixPenVolume(onBeforePostRenameStat: {
                let replacement = dir.appendingPathComponent(".replacement-\(UUID().uuidString)")
                try? payload2.write(to: replacement)
                _ = Darwin.rename(replacement.path, targetURL.path)
            })
            volume.mount(treeId: "pen", at: dir)
            let stage = try volume.createTemp(treeId: "pen", name: ".tiptoi-manager-swap-dst.part")
            try volume.writeSynced(docId: stage.id) { try $0(payload1) }

            do {
                _ = try volume.rename(docId: stage.id, newName: targetName)
                Issue.record("Expected RenamedEntryUnavailable(fileIdentityChanged) when destination inode changed")
            } catch let unavailable as RenamedEntryUnavailable {
                #expect(unavailable.underlying as? PosixVolumeError == .fileIdentityChanged(targetName))
            }
        }
    }

    @Test func noCacheSurfacesUnexpectedErrnoLikeEioInsteadOfSilentCachedFallback() throws {
        let dir = try makeTempDir("posix-nocache-eio")
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = InMemoryPenVolume.gme(productId: 88, size: 1024)

        // Only ENOTSUP falls back cleanly to cached read-back.
        do {
            let vol = PosixPenVolume(forceNoCacheErrno: ENOTSUP)
            vol.mount(treeId: "pen", at: dir)
            let stage = try vol.createTemp(treeId: "pen", name: ".tiptoi-manager-enotsup.part")
            try vol.writeSynced(docId: stage.id) { try $0(payload) }
            let reader = try #require(try vol.openRead(docId: stage.id, bypassCache: true))
            reader.close()
            #expect(reader.usedNoCache == false)
            #expect(vol.readBackDiagnostics.lastNoCacheErrno == ENOTSUP)
            #expect(try vol.delete(docId: stage.id) == true)
        }

        // Disallowed/unexpected errnos (EOPNOTSUPP, EINVAL, ENOTTY, EIO) must throw instead of silently downgrading!
        for disallowedErrno in [EOPNOTSUPP, EINVAL, ENOTTY, EIO] {
            let vol = PosixPenVolume(forceNoCacheErrno: disallowedErrno)
            vol.mount(treeId: "pen", at: dir)
            let stage = try vol.createTemp(treeId: "pen", name: ".tiptoi-manager-disallowed-\(disallowedErrno).part")
            try vol.writeSynced(docId: stage.id) { try $0(payload) }
            #expect(throws: PosixVolumeError.posixFailure(operation: "fcntl(F_NOCACHE)", code: disallowedErrno)) {
                _ = try vol.openRead(docId: stage.id, bypassCache: true)
            }
            #expect(vol.readBackDiagnostics.lastReadUsedNoCache == false)
            #expect(vol.readBackDiagnostics.lastNoCacheErrno == disallowedErrno)
            #expect(vol.readBackDiagnostics.lastError ==
                PosixVolumeError.posixFailure(operation: "fcntl(F_NOCACHE)", code: disallowedErrno).localizedDescription)
            #expect(try vol.delete(docId: stage.id) == true)
        }
    }

    @Test func bookmarkStoreRoundTripsRealFoundationBookmarksAndBalancedScoping() throws {
        let root = try makeTempDir("bookmarks")
        defer { try? FileManager.default.removeItem(at: root) }

        let penDir = root.appendingPathComponent("tiptoi", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        let bookmarksFile = root.appendingPathComponent("bookmarks.json")

        // 1. Real Foundation bookmark creation, persistence, reload, and resolution
        let store1 = BookmarkStore(fileURL: bookmarksFile)
        let saved = try store1.saveBookmark(for: penDir, id: "pen-grant-1", displayName: "tiptoi")
        #expect(saved.id == "pen-grant-1")
        #expect(!saved.bookmarkData.isEmpty)

        let store2 = BookmarkStore(fileURL: bookmarksFile)
        store2.load()
        #expect(store2.all.count == 1)
        let resolved = try store2.resolve(id: "pen-grant-1")
        defer { resolved.access.end() }
        #expect(resolved.url.resolvingSymlinksInPath().standardizedFileURL == penDir.resolvingSymlinksInPath().standardizedFileURL)
        #expect(resolved.wasStale == false)

        // 2. Mock bridge verifying balanced start/stop security-scoped access, stale refresh, and reconnect
        final class MockBridge: BookmarkPlatformBridge, @unchecked Sendable {
            struct State {
                var urlsByToken: [String: URL] = [:]
                var staleTokens: Set<String> = []
                var unavailableTokens: Set<String> = []
                var startCount = 0
                var stopCount = 0
                var nextVersion = 1
            }

            let state = LockedBox(State())

            func createBookmarkData(for url: URL) throws -> Data {
                state.withLock { s in
                    let token = "tok-\(s.nextVersion)"
                    s.nextVersion += 1
                    s.urlsByToken[token] = url
                    return Data(token.utf8)
                }
            }

            func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
                let token = String(decoding: data, as: UTF8.self)
                return try state.withLock { s in
                    if s.unavailableTokens.contains(token) {
                        throw BookmarkStoreError.bookmarkResolutionFailed("unplugged")
                    }
                    guard let url = s.urlsByToken[token] else {
                        throw BookmarkStoreError.bookmarkResolutionFailed("unknown")
                    }
                    return (url, s.staleTokens.contains(token))
                }
            }

            func startAccessing(_ url: URL) -> Bool {
                state.withLock { $0.startCount += 1 }
                return true
            }

            func stopAccessing(_ url: URL) {
                state.withLock { $0.stopCount += 1 }
            }
        }

        let bridge = MockBridge()
        let mockStore = BookmarkStore(fileURL: root.appendingPathComponent("mock-bookmarks.json"), bridge: bridge)
        let record = try mockStore.saveBookmark(for: penDir, id: "usb-1")
        let initialToken = String(decoding: record.bookmarkData, as: UTF8.self)

        // Mark stale and run withScopedAccess that throws -> must refresh bookmark AND still balance stopAccessing!
        bridge.state.withLock { _ = $0.staleTokens.insert(initialToken) }
        enum Boom: Error { case fail }
        #expect(throws: Boom.self) {
            try mockStore.withScopedAccess(id: "usb-1", requireSecurityScopedAccess: true) { url in
                #expect(url == penDir)
                throw Boom.fail
            }
        }
        let counts = bridge.state.withLock { ($0.startCount, $0.stopCount) }
        #expect(counts.0 == 1 && counts.1 == 1)

        // Bookmark data was refreshed to a new token!
        let refreshedToken = String(decoding: mockStore.all[0].bookmarkData, as: UTF8.self)
        #expect(refreshedToken != initialToken)

        // Unplug (unavailable) keeps bookmark saved; replug reconnects zero-tap!
        bridge.state.withLock { _ = $0.unavailableTokens.insert(refreshedToken) }
        #expect(mockStore.resolveAvailableForReconnect(requireSecurityScopedAccess: true).isEmpty)
        #expect(mockStore.all.count == 1)

        bridge.state.withLock { _ = $0.unavailableTokens.remove(refreshedToken) }
        let reconnected = mockStore.resolveAvailableForReconnect(requireSecurityScopedAccess: true)
        #expect(reconnected.count == 1)
        #expect(reconnected[0].url == penDir)
        reconnected[0].access.end()
        reconnected[0].access.end() // Idempotent: never double-stops!
        let finalCounts = bridge.state.withLock { ($0.startCount, $0.stopCount) }
        #expect(finalCounts.0 == 2 && finalCounts.1 == 2)
    }

    @Test func activeMountRegistryReusesHealthyMountAndKeepsRetiredScopeAliveUntilTransferCompletes() throws {
        let root = try makeTempDir("mount-registry")
        defer { try? FileManager.default.removeItem(at: root) }

        let penADir = root.appendingPathComponent("penA", isDirectory: true)
        let penBDir = root.appendingPathComponent("penB", isDirectory: true)
        try FileManager.default.createDirectory(at: penADir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: penBDir, withIntermediateDirectories: true)

        final class CountingBridge: BookmarkPlatformBridge, @unchecked Sendable {
            struct Counts {
                var startedByPath: [String: Int] = [:]
                var stoppedByPath: [String: Int] = [:]
            }
            let counts = LockedBox(Counts())

            func createBookmarkData(for url: URL) throws -> Data { Data(url.path.utf8) }
            func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
                (URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), false)
            }
            func startAccessing(_ url: URL) -> Bool {
                counts.withLock { $0.startedByPath[url.path, default: 0] += 1 }
                return true
            }
            func stopAccessing(_ url: URL) {
                counts.withLock { $0.stoppedByPath[url.path, default: 0] += 1 }
            }
            func activeCount(for url: URL) -> Int {
                counts.withLock {
                    $0.startedByPath[url.path, default: 0] - $0.stoppedByPath[url.path, default: 0]
                }
            }
        }

        let bridge = CountingBridge()
        let bookmarks = BookmarkStore(fileURL: root.appendingPathComponent("bookmarks.json"), bridge: bridge)
        _ = try bookmarks.saveBookmark(for: penADir, id: "pen-a")
        _ = try bookmarks.saveBookmark(for: penBDir, id: "pen-b")

        let volume = PosixPenVolume()
        let registry = ActivePenMountRegistry(volume: volume)

        // 1. Mount Pen A freshly.
        let resolvedA1 = try bookmarks.resolve(id: "pen-a", requireSecurityScopedAccess: true)
        let firstOutcome = registry.activate(treeId: "pen-a", url: resolvedA1.url, access: resolvedA1.access)
        #expect(firstOutcome == .mountedFresh)
        let originalTokenA = try #require(volume.mountToken(for: "pen-a"))
        let stageA = try volume.createTemp(treeId: "pen-a", name: ".tiptoi-manager-inflight.part")
        #expect(bridge.activeCount(for: penADir) == 1)

        // 2. Foreground reconnect for same Pen A MUST reuse the healthy mount WITHOUT rotating mountToken
        //    and release the duplicate SecurityScopedAccess token immediately.
        let resolvedA2 = try bookmarks.resolve(id: "pen-a", requireSecurityScopedAccess: true)
        let reuseOutcome = registry.activate(treeId: "pen-a", url: resolvedA2.url, access: resolvedA2.access)
        #expect(reuseOutcome == .reusedHealthyMount)
        #expect(volume.mountToken(for: "pen-a") == originalTokenA)
        #expect(bridge.activeCount(for: penADir) == 1)

        // 3. Acquire an active transfer lease for Pen A, then switch to Pen B.
        let leaseA = registry.acquireLease(for: "pen-a")
        #expect(registry.hasActiveTransfers(for: "pen-a"))

        let resolvedB = try bookmarks.resolve(id: "pen-b", requireSecurityScopedAccess: true)
        let switchOutcome = registry.activate(treeId: "pen-b", url: resolvedB.url, access: resolvedB.access)
        #expect(switchOutcome == .mountedFresh)
        #expect(registry.currentTreeId == "pen-b")

        // Pen A's mount AND SecurityScopedAccess MUST remain alive while its lease is active so
        // the in-flight transfer can still access/clean up its staged file!
        #expect(volume.mountToken(for: "pen-a") == originalTokenA)
        #expect(bridge.activeCount(for: penADir) == 1)
        #expect(bridge.activeCount(for: penBDir) == 1)
        #expect(try volume.delete(docId: stageA.id) == true)

        // 4. Releasing Pen A's lease immediately unmounts Pen A and ends its SecurityScopedAccess!
        leaseA.release()
        #expect(volume.mountToken(for: "pen-a") == nil)
        #expect(bridge.activeCount(for: penADir) == 0)
        #expect(!registry.trackedTreeIds.contains("pen-a"))

        // 5. Retiring idle Pen B unmounts Pen B immediately (zero dirfd or scope leak).
        registry.retire()
        #expect(volume.mountedTreeIds.isEmpty)
        #expect(bridge.activeCount(for: penBDir) == 0)
    }

    @Test func reconnectEndsOldScopeBeforeResolvingAndMountingReplacement() throws {
        let root = try makeTempDir("mount-registry-scope-order")
        defer { try? FileManager.default.removeItem(at: root) }
        let penDir = root.appendingPathComponent("pen", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: false)

        struct RecordingBridge: BookmarkPlatformBridge {
            let volume: PosixPenVolume
            let events = LockedBox<[String]>([])

            func createBookmarkData(for url: URL) throws -> Data { Data(url.path.utf8) }

            func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
                record("resolve")
                return (URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), false)
            }

            func startAccessing(_ url: URL) -> Bool {
                record("start")
                return true
            }

            func stopAccessing(_ url: URL) {
                record("stop")
            }

            private func record(_ event: String) {
                let mount = volume.mountToken(for: "pen") == nil ? "unmounted" : "mounted"
                events.withLock { $0.append("\(event):\(mount)") }
            }
        }

        let volume = PosixPenVolume()
        let bridge = RecordingBridge(volume: volume)
        let store = BookmarkStore(fileURL: root.appendingPathComponent("bookmarks.json"), bridge: bridge)
        let registry = ActivePenMountRegistry(volume: volume)
        defer { registry.retire() }
        _ = try store.saveBookmark(for: penDir, id: "pen")
        let first = try registry.prepareReconnectMount(treeId: "pen") { try store.resolve(id: "pen") }
        let oldToken = try #require(volume.mountToken(for: "pen"))
        #expect(first == .mountedFresh(mountToken: oldToken))
        registry.promoteCurrent(treeId: "pen")

        let healthy = try registry.prepareReconnectMount(treeId: "pen") { try store.resolve(id: "pen") }
        #expect(healthy == .reusedHealthy)
        #expect(bridge.events.withLock { $0 } == ["resolve:unmounted", "start:unmounted"])

        let oldDir = root.appendingPathComponent("old-pen", isDirectory: true)
        try FileManager.default.moveItem(at: penDir, to: oldDir)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: false)
        let reconnect = try registry.prepareReconnectMount(treeId: "pen") { try store.resolve(id: "pen") }
        let replacementToken = try #require(volume.mountToken(for: "pen"))
        #expect(reconnect == .mountedFresh(mountToken: replacementToken))
        #expect(oldToken != replacementToken)
        #expect(volume.isMountHealthy(treeId: "pen"))
        #expect(bridge.events.withLock { $0 } == [
            "resolve:unmounted", "start:unmounted",
            "stop:unmounted", "resolve:unmounted", "start:unmounted",
        ])
    }

    @Test func adoptMountedPreservesActiveLeasesAndPrepareReconnectAtomicallyDefersBusyUnhealthyMount() throws {
        let root = try makeTempDir("mount-registry-adopt-leases")
        defer { try? FileManager.default.removeItem(at: root) }

        let penADir = root.appendingPathComponent("penA", isDirectory: true)
        let penAReplacedDir = root.appendingPathComponent("penA-moved", isDirectory: true)
        try FileManager.default.createDirectory(at: penADir, withIntermediateDirectories: true)

        final class CountingBridge: BookmarkPlatformBridge, @unchecked Sendable {
            struct Counts {
                var startedByPath: [String: Int] = [:]
                var stoppedByPath: [String: Int] = [:]
            }
            let counts = LockedBox(Counts())

            func createBookmarkData(for url: URL) throws -> Data { Data(url.path.utf8) }
            func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
                (URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), false)
            }
            func startAccessing(_ url: URL) -> Bool {
                counts.withLock { $0.startedByPath[url.path, default: 0] += 1 }
                return true
            }
            func stopAccessing(_ url: URL) {
                counts.withLock { $0.stoppedByPath[url.path, default: 0] += 1 }
            }
            func activeCount(for url: URL) -> Int {
                counts.withLock {
                    $0.startedByPath[url.path, default: 0] - $0.stoppedByPath[url.path, default: 0]
                }
            }
        }

        let bridge = CountingBridge()
        let bookmarks = BookmarkStore(fileURL: root.appendingPathComponent("bookmarks.json"), bridge: bridge)
        _ = try bookmarks.saveBookmark(for: penADir, id: "pen-a")

        let volume = PosixPenVolume()
        let registry = ActivePenMountRegistry(volume: volume)
        let drainedCount = LockedBox(0)
        registry.setOnAllLeasesDrained {
            drainedCount.withLock { $0 += 1 }
        }

        // 1. Mount pen-a and acquire an active lease.
        let resolved1 = try bookmarks.resolve(id: "pen-a", requireSecurityScopedAccess: true)
        #expect(registry.activate(treeId: "pen-a", url: resolved1.url, access: resolved1.access) == .mountedFresh)
        let token1 = try #require(volume.mountToken(for: "pen-a"))
        let lease1 = registry.acquireLease(for: "pen-a")
        #expect(bridge.activeCount(for: penADir) == 1)
        #expect(registry.inFlightTransferCount(for: "pen-a") == 1)

        // 2. Make the mount unhealthy by moving penADir away and recreating a fresh directory at penADir.
        try FileManager.default.moveItem(at: penADir, to: penAReplacedDir)
        try FileManager.default.createDirectory(at: penADir, withIntermediateDirectories: true)
        #expect(!volume.isMountHealthy(treeId: "pen-a", expectedURL: penADir))

        let busyOutcome = try registry.prepareReconnectMount(treeId: "pen-a") {
            Issue.record("A leased stale mount must defer bookmark resolution")
            return try bookmarks.resolve(id: "pen-a", requireSecurityScopedAccess: true)
        }
        #expect(busyOutcome == .deferredBusy)
        #expect(volume.mountToken(for: "pen-a") == token1)
        #expect(bridge.activeCount(for: penADir) == 1)

        // 4. Even if adoptMounted is called directly for the same treeId while lease1 is still active,
        //    it MUST NOT drop lease1's lease count or SecurityScopedAccess until lease1 releases!
        let resolved2 = try bookmarks.resolve(id: "pen-a", requireSecurityScopedAccess: true)
        volume.mount(treeId: "pen-a", at: resolved2.url)
        let token2 = try #require(volume.mountToken(for: "pen-a"))
        #expect(token2 != token1)
        registry.adoptMounted(treeId: "pen-a", url: resolved2.url, access: resolved2.access)

        #expect(registry.hasActiveTransfers(for: "pen-a"))
        #expect(registry.inFlightTransferCount(for: "pen-a") == 1)
        #expect(bridge.activeCount(for: penADir) == 2, "Both replaced mount's leased scope and new mount's scope must remain active")
        #expect(drainedCount.withLock { $0 } == 0)

        // 5. Releasing lease1 ends ONLY the replaced mount's scope, preserves the new mount, and fires onAllLeasesDrained!
        lease1.release()
        #expect(!registry.hasActiveTransfers(for: "pen-a"))
        #expect(registry.inFlightTransferCount(for: "pen-a") == 0)
        #expect(bridge.activeCount(for: penADir) == 1)
        #expect(volume.mountToken(for: "pen-a") == token2, "Releasing retired lease must never unmount newer mount for same treeId")
        #expect(drainedCount.withLock { $0 } == 1)

        // 6. Retiring the new idle mount ends the remaining scope cleanly.
        registry.retire()
        #expect(bridge.activeCount(for: penADir) == 0)
        #expect(volume.mountedTreeIds.isEmpty)
    }
}
