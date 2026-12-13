import Foundation
import Testing
@testable import PenLibraryCore

@Suite("PenStorageCore Unit and Fault Tests")
struct PenStorageCoreTests {
    private static let tree = "virtual-pen"
    private static let name = "Book.gme"
    private static let product = 301
    private static let spaceMargin: Int64 = 1_048_576
    private static let largeSize = 70_000

    private final class FakeLocalStorageOps: LocalStorageOps, @unchecked Sendable {
        private let state = LockedBox<(freeBytes: Int64, synced: [URL])>((32 * 1024 * 1024, []))

        var freeBytes: Int64 {
            get { state.withLock { $0.freeBytes } }
            set { state.withLock { $0.freeBytes = newValue } }
        }

        var syncedDirectories: [URL] {
            state.withLock { $0.synced }
        }

        func availableBytes(directory _: URL) throws -> Int64 {
            freeBytes
        }

        func syncDirectory(_ directory: URL) throws {
            var isDir: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir) && isDir.boolValue)
            state.withLock { $0.synced.append(directory) }
        }
    }

    private struct Harness {
        let root: URL
        let backupRoot: URL
        let volume = InMemoryPenVolume()
        let pen: InMemoryPenVolume.Pen
        let otherPen: InMemoryPenVolume.Pen
        let localOps = FakeLocalStorageOps()
        let core: PenStorageCore
        let content: Data
        let entry: CatalogEntry

        init(language: String? = nil) throws {
            let created = FileManager.default.temporaryDirectory
                .appendingPathComponent("pen-storage-core-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
            if let resolved = realpath(created.path, nil) {
                defer { free(resolved) }
                root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            } else {
                root = created
            }
            backupRoot = root.appendingPathComponent("backups", isDirectory: true)
            pen = volume.makePen(serial: "FAKE-A01")
            otherPen = volume.makePen(serial: "FAKE-B02")
            volume.attach(treeId: PenStorageCoreTests.tree, pen: pen)
            core = PenStorageCore(volume: volume, localOps: localOps)
            content = InMemoryPenVolume.gme(
                productId: PenStorageCoreTests.product, size: language == nil ? 64 : 128, language: language
            )
            entry = CatalogEntry(
                id: PenStorageCoreTests.product,
                version: "1",
                url: "https://cdn.ravensburger.de/db/applications/Book.gme",
                filename: PenStorageCoreTests.name,
                size: Int64(content.count)
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }

        func snapshot() throws -> PenVolumeSnapshot {
            try core.scanPen(treeId: PenStorageCoreTests.tree)
        }

        func writeCacheFile(_ data: Data) throws -> URL {
            let url = root.appendingPathComponent("cache-\(UUID().uuidString).gme")
            try data.write(to: url)
            return url
        }

        func legacyEntry() -> CatalogEntry {
            CatalogEntry(
                id: PenStorageCoreTests.product,
                version: "1",
                url: "https://cdn.ravensburger.de/db/applications/Fu%C3%9F.gme",
                filename: "Fuß.gme",
                size: Int64(content.count)
            )
        }

        func assertNoStageCreated() {
            #expect(volume.created.isEmpty)
            #expect(pen.names().allSatisfy { !$0.hasSuffix(".part") })
            #expect(volume.writes.isEmpty)
            #expect(volume.renameRequests.isEmpty)
        }

        func assertStageCleaned(remaining: Set<String> = [], renameAttempted: Bool = false) {
            #expect(volume.created.count == 1)
            #expect(pen.names().allSatisfy { !$0.hasSuffix(".part") })
            #expect(volume.deleteRequests == [volume.created[0].id])
            #expect(volume.renameRequests == (renameAttempted ? [PenStorageCoreTests.name] : []))
            #expect(pen.names() == Set([".tiptoi.log"]).union(remaining))
        }

        func assertNoDeleteOrBackup() {
            #expect(volume.deleteRequests.isEmpty)
            #expect(localOps.syncedDirectories.isEmpty)
            let files = (try? FileManager.default.contentsOfDirectory(atPath: backupRoot.path)) ?? []
            #expect(files.isEmpty)
        }

        @discardableResult
        func assertBackup(initial: PenVolumeSnapshot, expectedBytes: Data? = nil) throws -> RemovalBackup {
            let expected = expectedBytes ?? content
            let selected = try #require(initial.files.first(where: { $0.name == PenStorageCoreTests.name }))
            let store = RemovalBackups(directory: backupRoot)
            store.load()
            let backup = try #require(store.all.count == 1 ? store.all.first : nil)
            #expect(backup.filename == selected.name)
            #expect(backup.audioId == selected.id)
            #expect(backup.size == selected.size)
            #expect(backup.sourceDate == selected.modifiedAt)
            #expect(backup.fingerprint == initial.fingerprint)
            #expect(backup.identityKey == initial.identity.key)
            #expect(backup.sha256 == GmeFormat.sha256Hex(expected))
            #expect(try Data(contentsOf: backup.file) == expected)
            let contents = Set(try FileManager.default.contentsOfDirectory(atPath: backup.directory.path))
            #expect(contents == Set(["backup.json", "content.gme"]))
            #expect(localOps.syncedDirectories == [backup.directory, backupRoot])
            return backup
        }
    }

    @Test func scanIdentifiesPenKeepsCompanionsAndUnreadableHeaders() throws {
        let h = try Harness()
        defer { h.cleanup() }

        let metadata = InMemoryPenVolume.metadata(serial: "FAKE-A01")
        let expectedIdentity = try PenIdentity.parse(metadata)
        let bookEntry = h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
        h.pen.put(name: "a companion.gme", bytes: h.content)
        h.pen.put(name: "Broken.GME", bytes: Data([1]))
        h.pen.put(name: "notes.txt", bytes: Data([2]))
        h.pen.put(name: ".tiptoi-manager-interrupted.part", bytes: Data([3]))

        let identified = try h.core.identify(treeId: Self.tree)
        #expect(identified.fingerprint == GmeFormat.sha256Hex(metadata))
        #expect(identified.identity == expectedIdentity)

        let scanned = try h.snapshot()
        #expect(scanned.treeId == Self.tree)
        #expect(scanned.fingerprint == GmeFormat.sha256Hex(metadata))
        #expect(scanned.identity == expectedIdentity)
        #expect(scanned.free == h.pen.freeBytes)
        #expect(scanned.files.map(\.name) == ["a companion.gme", Self.name, "Broken.GME"])
        #expect(scanned.files.map(\.id) == [Self.product, Self.product, nil])
        #expect(scanned.files[1] == PenVolumeFile(docId: bookEntry.id, name: Self.name, size: Int64(h.content.count), id: Self.product, problem: nil, modifiedAt: 751))
        #expect(scanned.files.last?.problem == "unreadable_header")
    }

    @Test func scanCancelsMidHeaderAndClosesReader() throws {
        final class CancellingReader: PenVolumeReader {
            let base: any PenVolumeReader
            let cancel: TransferCancelToken
            let readCount: LockedBox<Int>
            let wasClosed: LockedBox<Bool>
            var usedNoCache: Bool { base.usedNoCache }

            init(base: any PenVolumeReader, volume: ScanVolume) {
                self.base = base
                cancel = volume.cancel
                readCount = volume.readCount
                wasClosed = volume.wasClosed
            }

            func read(maxBytes: Int) throws -> Data? {
                readCount.withLock { $0 += 1 }
                let chunk = try base.read(maxBytes: min(maxBytes, 4))
                cancel.cancel()
                return chunk
            }

            func close() {
                base.close()
                wasClosed.withLock { $0 = true }
            }
        }

        struct ScanVolume: PenVolume {
            let base: InMemoryPenVolume
            let bookId: String
            let cancel = TransferCancelToken()
            let readCount = LockedBox(0)
            let wasClosed = LockedBox(false)

            func list(treeId: String) throws -> [VolumeEntry] { try base.list(treeId: treeId) }

            func openRead(docId: String, bypassCache: Bool) throws -> (any PenVolumeReader)? {
                guard let reader = try base.openRead(docId: docId, bypassCache: bypassCache) else { return nil }
                return docId == bookId ? CancellingReader(base: reader, volume: self) : reader
            }

            func freeBytes(treeId: String, entries: [VolumeEntry]) throws -> Int64? {
                Issue.record("Cancellation should stop the scan before querying capacity")
                return nil
            }

            func createTemp(treeId: String, name: String) throws -> VolumeEntry { fatalError("Read-only scan") }
            func writeSynced(docId: String, writer: ((Data) throws -> Void) throws -> Void) throws {
                fatalError("Read-only scan")
            }
            func rename(docId: String, newName: String) throws -> VolumeEntry? { fatalError("Read-only scan") }
            func delete(docId: String) throws -> Bool { fatalError("Read-only scan") }
        }

        let h = try Harness()
        defer { h.cleanup() }
        let book = h.pen.put(name: Self.name, bytes: h.content)
        let volume = ScanVolume(base: h.volume, bookId: book.id)
        let core = PenStorageCore(volume: volume)
        #expect(throws: TransferCancelledError.self) {
            try core.scanPen(treeId: Self.tree, details: false, cancel: volume.cancel)
        }
        #expect(volume.readCount.withLock { $0 } == 1)
        #expect(volume.wasClosed.withLock { $0 })
    }

    @Test func scanReadsDownloadLogAndCapacityStrictlyReadOnly() throws {
        let h = try Harness()
        defer { h.cleanup() }

        #expect(try h.snapshot().pendingTapAudioIds.isEmpty)
        #expect(try h.snapshot().total == nil)

        let log = Data([0xd1, 0x00])
        h.pen.setSystemFile("system/download.log", data: log)
        h.pen.totalBytes = 3_900_000_000
        let namesBefore = h.pen.names()
        h.volume.clearSystemReads()

        let scanned = try h.snapshot()
        #expect(scanned.pendingTapAudioIds == [209])
        #expect(scanned.total == 3_900_000_000)
        #expect(scanned.free == h.pen.freeBytes)
        #expect(h.volume.systemReads == [PendingTapRequests.downloadLogPath])
        #expect(h.pen.systemFile("system/download.log") == log)
        #expect(h.pen.systemFileKeys() == ["system/download.log"])
        #expect(h.pen.names() == namesBefore)
        #expect(h.volume.created.isEmpty && h.volume.writes.isEmpty)
        #expect(h.volume.renameRequests.isEmpty && h.volume.deleteRequests.isEmpty)

        // Oversized or odd payloads are ignored; details: false skips download.log & total.
        h.pen.setSystemFile("system/download.log", data: Data(repeating: 1, count: PendingTapRequests.maxLogBytes + 2))
        #expect(try h.snapshot().pendingTapAudioIds.isEmpty)
        h.pen.setSystemFile("system/download.log", data: Data([0xd1]))
        #expect(try h.snapshot().pendingTapAudioIds.isEmpty)

        h.volume.clearSystemReads()
        let lean = try h.core.scanPen(treeId: Self.tree, details: false)
        #expect(h.volume.systemReads.isEmpty)
        #expect(lean.total == nil)
        #expect(try h.volume.readSystemFile(treeId: Self.tree, relativePath: "system/../.tiptoi.log") == nil)
        #expect(try h.volume.readSystemFile(treeId: Self.tree, relativePath: ".tiptoi.log") == nil)

        // Unreadable download.log does not invalidate the pen scan.
        h.pen.put(name: Self.name, bytes: h.content)
        h.volume.systemReadFailure = PosixVolumeError.posixFailure(operation: "open", code: EACCES)
        let resilient = try h.snapshot()
        #expect(resilient.identity.hasSerial)
        #expect(resilient.files.count == 1)
        #expect(resilient.pendingTapAudioIds.isEmpty)
    }

    @Test func attachDetachSwapAndFirmwareChangeGuards() throws {
        let h = try Harness()
        defer { h.cleanup() }

        let initial = try h.snapshot()
        h.volume.detach(treeId: Self.tree)
        #expect(throws: InMemoryPenVolume.FaultError.penDetached) {
            _ = try h.core.identify(treeId: Self.tree)
        }
        #expect(throws: InMemoryPenVolume.FaultError.penDetached) {
            _ = try h.core.scanPen(treeId: Self.tree)
        }

        h.volume.attach(treeId: Self.tree, pen: h.otherPen)
        let otherSnap = try h.snapshot()
        #expect(otherSnap.identity != initial.identity)
        #expect(otherSnap.fingerprint != initial.fingerprint)
        let cached = try h.writeCacheFile(h.content)
        #expect(throws: PenStorageError.penChangedSinceScan) {
            try h.core.installFile(snapshot: initial, entry: h.entry, cachedFile: cached)
        }
        #expect(h.otherPen.names() == [".tiptoi.log"])
        h.assertNoStageCreated()

        // Reattach original pen, change firmware: serial identity key stays same, fingerprint changes.
        h.volume.attach(treeId: Self.tree, pen: h.pen)
        #expect(try h.snapshot() == initial)
        h.pen.put(name: ".tiptoi.log", bytes: InMemoryPenVolume.metadata(serial: "FAKE-A01", firmware: "7GE0027"))
        let updated = try h.snapshot()
        #expect(updated.identity.key == initial.identity.key)
        #expect(updated.fingerprint != initial.fingerprint)
        #expect(throws: PenStorageError.penChangedSinceScan) {
            try h.core.installFile(snapshot: initial, entry: h.entry, cachedFile: cached)
        }
        h.assertNoStageCreated()
    }

    @Test func scanStoresHeaderLanguageAndLoadsOlderPenProfiles() throws {
        let h = try Harness(language: "FRENCH")
        defer { h.cleanup() }
        h.pen.put(name: Self.name, bytes: h.content)
        h.pen.put(name: "Short.gme", bytes: Data(h.content.prefix(96)))

        let snapshot = try h.snapshot()
        let files = snapshot.files.map { $0.toSavedPenFile() }
        #expect(files.first { $0.name == Self.name }?.language == "FRENCH")
        #expect(files.first { $0.name == "Short.gme" }?.language == nil)
        #expect(files.first { $0.name == "Short.gme" }?.id == Self.product)

        let profileURL = h.root.appendingPathComponent("pens.json")
        let profiles = PenProfilesStore(fileURL: profileURL)
        try profiles.load()
        try profiles.observe(
            identity: snapshot.identity, fingerprint: snapshot.fingerprint, tree: snapshot.treeId,
            files: files, free: snapshot.free, now: 1
        )
        let reloaded = PenProfilesStore(fileURL: profileURL)
        try reloaded.load()
        #expect(reloaded.all.first?.files == files)

        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: profileURL)) as? [String: Any])
        var pens = try #require(json["pens"] as? [[String: Any]])
        var savedFiles = try #require(pens[0]["files"] as? [[String: Any]])
        for index in savedFiles.indices { savedFiles[index].removeValue(forKey: "language") }
        pens[0]["files"] = savedFiles
        json["pens"] = pens
        try JSONSerialization.data(withJSONObject: json).write(to: profileURL)
        try reloaded.load()
        #expect(reloaded.all.first?.files.count == files.count)
        #expect(reloaded.all.first?.files.allSatisfy { $0.language == nil } == true)
    }

    @Test func adaptsBeforeStagingAndRejectsReadBackOfTheOriginal() throws {
        let h = try Harness(language: "FRENCH")
        defer { h.cleanup() }
        let source = try h.writeCacheFile(h.content)
        let temporary = h.root.appendingPathComponent("transfer-audio")
        let expected = InMemoryPenVolume.gme(productId: Self.product, size: h.content.count)

        h.volume.afterWrite = { _ in h.content }
        #expect(throws: PenStorageError.readBackHashMismatch) {
            try h.core.installFile(snapshot: h.snapshot(), entry: h.entry, cachedFile: source, adaptLanguageIn: temporary)
        }
        h.assertStageCleaned()
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)

        h.volume.afterWrite = nil
        let metadata = h.pen.bytes(named: ".tiptoi.log")
        let installed = try h.core.installFile(
            snapshot: h.snapshot(), entry: h.entry, cachedFile: source, adaptLanguageIn: temporary
        )
        #expect(installed.verifiedSha256 == GmeFormat.sha256Hex(expected))
        #expect(installed.usedNoCacheReadBack)
        #expect(h.volume.readBackNoCacheCalls == 2)
        #expect(h.pen.bytes(named: Self.name) == expected)
        #expect(h.pen.bytes(named: ".tiptoi.log") == metadata)
        #expect(try Data(contentsOf: source) == h.content)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)
    }

    @Test func restoreAdaptsForeignBackupAndRetainsItsOriginalBytes() throws {
        let h = try Harness(language: "FRENCH")
        defer { h.cleanup() }
        h.pen.put(name: Self.name, bytes: h.content)
        let snapshot = try h.snapshot()
        let file = try #require(snapshot.files.first)
        let backup = try h.core.removeFileWithVerifiedBackup(snapshot: snapshot, selected: file, backupRoot: h.backupRoot)
        let temporary = h.root.appendingPathComponent("transfer-audio")
        let installed = try h.core.restoreFromBackup(snapshot: h.snapshot(), backup: backup, adaptLanguageIn: temporary)
        let expected = InMemoryPenVolume.gme(productId: Self.product, size: h.content.count)
        #expect(h.pen.bytes(named: Self.name) == expected)
        #expect(installed.verifiedSha256 == GmeFormat.sha256Hex(expected))
        #expect(try Data(contentsOf: backup.file) == h.content)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)
    }

    @Test func installVerifiesAndRenamesWithCompanionAtExactSpaceThreshold() throws {
        let h = try Harness()
        defer { h.cleanup() }

        let companion = InMemoryPenVolume.gme(productId: Self.product, payload: 1)
        h.pen.put(name: "Companion.gme", bytes: companion)
        h.pen.freeBytes = h.entry.size + Self.spaceMargin

        var stages: [(String, Int64)] = []
        let cached = try h.writeCacheFile(h.content)
        let diagnostics = try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached) { stage, bytes in
            stages.append((stage, bytes))
        }

        #expect(diagnostics.usedNoCacheReadBack == true)
        #expect(diagnostics.verifiedSha256 == GmeFormat.sha256Hex(h.content))
        #expect(h.volume.readBackNoCacheCalls == 1)
        #expect(stages.map(\.0) == [
            PenStorageStage.checkingCachedFile,
            PenStorageStage.copyingToPen,
            PenStorageStage.readingBackFromPen,
            PenStorageStage.readingBackFromPen,
        ])
        let stage = try #require(h.volume.created.first)
        #expect(stage.name.hasPrefix(".tiptoi-manager-") && stage.name.hasSuffix(".part"))
        #expect(h.volume.writes == [stage.id])
        #expect(h.volume.renameRequests == [Self.name])
        #expect(h.volume.deleteRequests.isEmpty)
        #expect(h.pen.bytes(named: Self.name) == h.content)
        #expect(h.pen.bytes(named: "Companion.gme") == companion)
    }

    @Test func installRejectsCorruptChecksumSpaceDeficitAndCollisionsBeforeStaging() throws {
        let h = try Harness()
        defer { h.cleanup() }

        // Corrupt checksum
        var corrupt = h.content
        corrupt[24] = corrupt[24] &+ 1
        let corruptURL = try h.writeCacheFile(corrupt)
        #expect(throws: GmeError.checksumMismatch) {
            try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: corruptURL)
        }
        h.assertNoStageCreated()

        let validURL = try h.writeCacheFile(h.content)

        // Insufficient space (1 byte below 1 MiB threshold)
        h.pen.freeBytes = h.entry.size + Self.spaceMargin - 1
        #expect(throws: PenStorageError.insufficientPenSpace) {
            try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: validURL)
        }
        h.assertNoStageCreated()

        // Auto-install reserve (4 MiB) rejects nil and 4 MiB - 1
        let snap = try h.snapshot()
        for free in [nil, h.entry.size + autoInstallReserve - 1] as [Int64?] {
            h.pen.freeBytes = free
            #expect(throws: PenStorageError.insufficientPenSpace) {
                try h.core.installFile(snapshot: snap, entry: h.entry, cachedFile: validURL, requiredReserve: autoInstallReserve)
            }
        }
        h.pen.freeBytes = 32 * 1024 * 1024

        // Case-insensitive filename collision
        let existing = InMemoryPenVolume.gme(productId: Self.product + 1)
        h.pen.put(name: "bOOK.GME", bytes: existing)
        #expect(throws: PenStorageError.filenameAlreadyExists(Self.name)) {
            try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: validURL)
        }
        #expect(h.pen.bytes(named: "bOOK.GME") == existing)
        h.assertNoStageCreated()

        // Legacy Latin-1 filename collision (both readable and unreadable)
        let legacy = h.legacyEntry()
        let legacyName = try #require(legacy.legacyFilename)
        h.pen.put(name: legacyName, bytes: h.content)
        #expect(throws: PenStorageError.filenameAlreadyExists(legacy.filename)) {
            try h.core.installFile(snapshot: try h.snapshot(), entry: legacy, cachedFile: validURL)
        }
        h.pen.put(name: legacyName, bytes: Data([1]))
        #expect(throws: PenStorageError.filenameAlreadyExists(legacy.filename)) {
            try h.core.installFile(snapshot: try h.snapshot(), entry: legacy, cachedFile: validURL)
        }
        h.assertNoStageCreated()
    }

    @Test func installHandlesStagingRenameCorruptionAndSwapFaults() throws {
        // 1. supportsRename == false
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.supportsRename = false
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.providerCannotSafelyRename) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            #expect(h.volume.writes.isEmpty)
            h.assertStageCleaned()
        }

        // 2. Provider mutates temp name
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.tempName = { _ in ".provider-temp.part" }
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.providerChangedTempFilename) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            h.assertStageCleaned()
        }

        // 3. Provider refuses rename
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.refuseRename = true
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.renameRefused) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            h.assertStageCleaned(renameAttempted: true)
        }

        // 4. Provider mutates final name -> reports error, retains verified bytes
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.finalName = { _ in "Book renamed.gme" }
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.providerChangedFinalFilename) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: "Book renamed.gme") == h.content)
        }

        // 5. RenamedEntryUnavailable -> leaves finalized file intact
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.renamedEntryError = PosixVolumeError.posixFailure(operation: "lstat", code: EIO)
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PosixVolumeError.posixFailure(operation: "lstat", code: EIO)) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: Self.name) == h.content)
        }

        // 6. Silent write corruption detected on read-back -> cleans stage
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.volume.afterWrite = { data in
                var mutated = data
                mutated[24] = mutated[24] &+ 1
                return mutated
            }
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.readBackHashMismatch) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached)
            }
            h.assertStageCleaned()
        }

        // 7. Pen swap during read-back -> refuses finalize, leaves other pen untouched
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.penChangedDuringTransfer) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached) { stage, bytes in
                    if stage == PenStorageStage.readingBackFromPen && bytes == h.entry.size {
                        h.volume.attach(treeId: Self.tree, pen: h.otherPen)
                    }
                }
            }
            #expect(h.volume.renameRequests.isEmpty)
            #expect(h.otherPen.names() == [".tiptoi.log"])
        }

        // 8. Destination appears after copy (both exact and legacy Latin-1)
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let existing = InMemoryPenVolume.gme(productId: Self.product + 1)
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.destinationAppearedDuringTransfer(Self.name)) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: h.entry, cachedFile: cached) { stage, bytes in
                    if stage == PenStorageStage.readingBackFromPen && bytes == h.entry.size {
                        h.pen.put(name: "BOOK.GME", bytes: existing)
                    }
                }
            }
            h.assertStageCleaned(remaining: ["BOOK.GME"])
            #expect(h.pen.bytes(named: "BOOK.GME") == existing)
        }

        do {
            let h = try Harness()
            defer { h.cleanup() }
            let legacy = h.legacyEntry()
            let legacyName = try #require(legacy.legacyFilename)
            let existing = InMemoryPenVolume.gme(productId: Self.product, payload: 1)
            let cached = try h.writeCacheFile(h.content)
            #expect(throws: PenStorageError.destinationAppearedDuringTransfer(legacy.filename)) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: legacy, cachedFile: cached) { stage, bytes in
                    if stage == PenStorageStage.readingBackFromPen && bytes == legacy.size {
                        h.pen.put(name: legacyName, bytes: existing)
                    }
                }
            }
            h.assertStageCleaned(remaining: [legacyName])
            #expect(h.pen.bytes(named: legacyName) == existing)
        }
    }

    @Test func localInstallBoundsAndProductIdConflictChecks() throws {
        let h = try Harness()
        defer { h.cleanup() }

        h.pen.freeBytes = nil
        for id in [0, 999] {
            let bytes = InMemoryPenVolume.gme(productId: id)
            let source = try GmeFormat.inspect(data: bytes)
            let file = try h.writeCacheFile(bytes)
            try h.core.installLocal(snapshot: try h.snapshot(), filename: "Local-\(id).gme", stagedFile: file, source: source)
            #expect(h.pen.bytes(named: "Local-\(id).gme") == bytes)
        }

        let valid = try GmeFormat.inspect(data: h.content)
        let validURL = try h.writeCacheFile(h.content)
        for badId in [-1, 1000] {
            let invalidSource = GmeResult(id: badId, size: valid.size, sha256: valid.sha256)
            #expect(throws: PenStorageError.unsupportedCustomProductId(badId)) {
                try h.core.installLocal(snapshot: try h.snapshot(), filename: "Bad.gme", stagedFile: validURL, source: invalidSource)
            }
        }

        h.pen.put(name: "Other.gme", bytes: InMemoryPenVolume.gme(productId: Self.product, payload: 1))
        #expect(throws: PenStorageError.customProductIdInUse(id: Self.product, existingName: "Other.gme")) {
            try h.core.installLocal(snapshot: try h.snapshot(), filename: Self.name, stagedFile: validURL, source: valid)
        }
    }

    @Test func removalProtectsSupportFileVerifiesBackupAndRestoresOffline() throws {
        // 1. Protects 14999 and WissenManage.gme
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: "Support.gme", bytes: InMemoryPenVolume.gme(productId: 14999))
            h.pen.put(name: "wissenmanage.GME", bytes: h.content)
            let snap = try h.snapshot()
            for file in snap.files {
                #expect(throws: PenStorageError.protectedSupportFile) {
                    _ = try h.core.removeFileWithVerifiedBackup(snapshot: snap, selected: file, backupRoot: h.backupRoot)
                }
            }
            h.assertNoDeleteOrBackup()
        }

        // 2. Refuses file changed since scan & insufficient phone space
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let initial = try h.snapshot()
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 752)
            #expect(throws: PenStorageError.fileChangedSinceScan) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot)
            }
            h.assertNoDeleteOrBackup()

            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            h.localOps.freeBytes = h.entry.size + Self.spaceMargin - 1
            #expect(throws: PenStorageError.insufficientPhoneBackupSpace) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot)
            }
            h.assertNoDeleteOrBackup()
        }

        // 3. Pen file changes during backup -> retains verified backup, does not delete
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let original = InMemoryPenVolume.gme(productId: Self.product, size: Self.largeSize)
            let changed = InMemoryPenVolume.gme(productId: Self.product, size: Self.largeSize, payload: 1)
            h.pen.put(name: Self.name, bytes: original, modifiedAt: 751)
            let initial = try h.snapshot()
            #expect(throws: PenStorageError.penFileChangedDuringBackup) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot) { stage, bytes in
                    if stage == PenStorageStage.savingPhoneBackup && bytes > 0 && bytes < Int64(Self.largeSize) {
                        h.pen.put(name: Self.name, bytes: changed, modifiedAt: 751)
                    }
                }
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: Self.name) == changed)
            try h.assertBackup(initial: initial, expectedBytes: original)
        }

        // 4. Pen swaps during backup -> retains verified backup, deletes nothing
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let original = InMemoryPenVolume.gme(productId: Self.product, size: Self.largeSize)
            let onOther = InMemoryPenVolume.gme(productId: Self.product, size: Self.largeSize, payload: 1)
            h.pen.put(name: Self.name, bytes: original, modifiedAt: 751)
            h.otherPen.put(name: Self.name, bytes: onOther, modifiedAt: 751)
            let initial = try h.snapshot()
            #expect(throws: PenStorageError.penOrFileChangedAfterBackup) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot) { stage, bytes in
                    if stage == PenStorageStage.savingPhoneBackup && bytes > 0 && bytes < Int64(Self.largeSize) {
                        h.volume.attach(treeId: Self.tree, pen: h.otherPen)
                    }
                }
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: Self.name) == original)
            #expect(h.otherPen.bytes(named: Self.name) == onOther)
            try h.assertBackup(initial: initial, expectedBytes: original)
        }

        // 5. Delete refused -> retains verified backup
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let initial = try h.snapshot()
            h.volume.refuseDelete = true
            #expect(throws: PenStorageError.removalNotConfirmed) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot)
            }
            #expect(h.pen.bytes(named: Self.name) == h.content)
            try h.assertBackup(initial: initial)
        }

        // 5b. Backup verification failure before delete cleans incomplete backup & keeps pen file
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let initial = try h.snapshot()
            #expect(throws: PenStorageError.backupVerificationFailed) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot) { stage, _ in
                    if stage == PenStorageStage.checkingPhoneBackup,
                       let folder = (try? FileManager.default.contentsOfDirectory(at: h.backupRoot, includingPropertiesForKeys: nil))?.first {
                        try? InMemoryPenVolume.gme(productId: Self.product, payload: 9).write(to: folder.appendingPathComponent("content.part"))
                    }
                }
            }
            #expect(h.pen.bytes(named: Self.name) == h.content)
            h.assertNoDeleteOrBackup()
        }

        // 5c. Unexpected inventory change after delete reports error & keeps verified backup
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let initial = try h.snapshot()
            let unexpected = InMemoryPenVolume.gme(productId: Self.product + 1)
            h.volume.afterDelete = { _ in h.pen.put(name: "Unexpected.gme", bytes: unexpected) }
            #expect(throws: PenStorageError.unexpectedInventoryChangeAfterRemoval) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot)
            }
            #expect(h.pen.bytes(named: Self.name) == nil)
            #expect(h.pen.bytes(named: "Unexpected.gme") == unexpected)
            try h.assertBackup(initial: initial)
        }

        // 6. Full remove + reload backup + offline restore + refuse overwrite + refuse tampered backup
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let companion = InMemoryPenVolume.gme(productId: Self.product, payload: 1)
            h.pen.put(name: "Companion.gme", bytes: companion)
            let initial = try h.snapshot()
            h.localOps.freeBytes = h.entry.size + Self.spaceMargin
            let target = try #require(initial.files.first(where: { $0.name == Self.name }))

            let removed = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: target, backupRoot: h.backupRoot)
            #expect(h.pen.bytes(named: Self.name) == nil)
            #expect(h.pen.bytes(named: "Companion.gme") == companion)

            let loaded = try h.assertBackup(initial: initial)
            #expect(loaded == removed)

            try h.core.restoreFromBackup(snapshot: try h.snapshot(), backup: loaded)
            #expect(h.pen.bytes(named: Self.name) == h.content)

            // Cannot overwrite on second restore
            #expect(throws: PenStorageError.filenameAlreadyExists(Self.name)) {
                try h.core.restoreFromBackup(snapshot: try h.snapshot(), backup: loaded)
            }

            // Tampered phone backup refused before staging
            let h2 = try Harness()
            defer { h2.cleanup() }
            h2.pen.put(name: Self.name, bytes: h2.content, modifiedAt: 751)
            let snap2 = try h2.snapshot()
            let b2 = try h2.core.removeFileWithVerifiedBackup(snapshot: snap2, selected: snap2.files[0], backupRoot: h2.backupRoot)
            try InMemoryPenVolume.gme(productId: Self.product, payload: 2).write(to: b2.file)
            #expect(throws: PenStorageError.phoneBackupChanged) {
                try h2.core.restoreFromBackup(snapshot: try h2.snapshot(), backup: b2)
            }
            #expect(h2.pen.bytes(named: Self.name) == nil)
            h2.assertNoStageCreated()
        }
    }

    @Test func cancellationAtEveryPhaseCleansOrRetainsSafely() throws {
        let largeBytes = InMemoryPenVolume.gme(productId: Self.product, size: Self.largeSize)

        // 1. Cancel during install copy -> cleans .part only
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let token = TransferCancelToken()
            let largeEntry = CatalogEntry(id: Self.product, version: "1", url: h.entry.url, filename: Self.name, size: Int64(largeBytes.count))
            let cached = try h.writeCacheFile(largeBytes)
            #expect(throws: TransferCancelledError()) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: largeEntry, cachedFile: cached, cancel: token) { stage, copied in
                    if stage == PenStorageStage.copyingToPen && copied > 0 && copied < Int64(largeBytes.count) {
                        token.cancel()
                    }
                }
            }
            h.assertStageCleaned()
        }

        // 2. Cancel during install read-back -> cleans .part only
        do {
            let h = try Harness()
            defer { h.cleanup() }
            let token = TransferCancelToken()
            let largeEntry = CatalogEntry(id: Self.product, version: "1", url: h.entry.url, filename: Self.name, size: Int64(largeBytes.count))
            let cached = try h.writeCacheFile(largeBytes)
            #expect(throws: TransferCancelledError()) {
                try h.core.installFile(snapshot: try h.snapshot(), entry: largeEntry, cachedFile: cached, cancel: token) { stage, read in
                    if stage == PenStorageStage.readingBackFromPen && read > 0 && read < Int64(largeBytes.count) {
                        token.cancel()
                    }
                }
            }
            h.assertStageCleaned()
        }

        // 3. Cancel during backup copy -> discards incomplete backup & keeps pen file
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: largeBytes, modifiedAt: 751)
            let initial = try h.snapshot()
            let token = TransferCancelToken()
            #expect(throws: TransferCancelledError()) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot, cancel: token) { stage, copied in
                    if stage == PenStorageStage.savingPhoneBackup && copied > 0 && copied < Int64(largeBytes.count) {
                        token.cancel()
                    }
                }
            }
            h.assertNoDeleteOrBackup()
            #expect(h.pen.bytes(named: Self.name) == largeBytes)
        }

        // 4. Cancel during removal recheck (after backup is durable) -> retains verified backup & keeps pen file
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: largeBytes, modifiedAt: 751)
            let initial = try h.snapshot()
            let token = TransferCancelToken()
            #expect(throws: TransferCancelledError()) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot, cancel: token) { stage, read in
                    if stage == PenStorageStage.recheckingPenFile && read > 0 && read < Int64(largeBytes.count) {
                        token.cancel()
                    }
                }
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: Self.name) == largeBytes)
            try h.assertBackup(initial: initial, expectedBytes: largeBytes)
        }

        // 5. Cancel right at delete boundary -> retains verified backup & keeps pen file
        do {
            let h = try Harness()
            defer { h.cleanup() }
            h.pen.put(name: Self.name, bytes: h.content, modifiedAt: 751)
            let initial = try h.snapshot()
            let token = TransferCancelToken()
            #expect(throws: TransferCancelledError()) {
                _ = try h.core.removeFileWithVerifiedBackup(snapshot: initial, selected: initial.files[0], backupRoot: h.backupRoot, cancel: token) { stage, _ in
                    if stage == PenStorageStage.removingFromPen {
                        token.cancel()
                    }
                }
            }
            #expect(h.volume.deleteRequests.isEmpty)
            #expect(h.pen.bytes(named: Self.name) == h.content)
            try h.assertBackup(initial: initial)
        }
    }
}
