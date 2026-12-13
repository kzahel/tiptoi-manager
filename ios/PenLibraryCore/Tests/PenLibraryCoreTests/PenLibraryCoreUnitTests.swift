import Foundation
import Testing
@testable import PenLibraryCore

@Suite("PenLibraryCore Unit Tests")
struct PenLibraryCoreUnitTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("penlibrary-core-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeGme(id: Int, length: Int = 65) -> Data {
        var bytes = [UInt8](repeating: 0, count: length)
        for i in 0..<length { bytes[i] = UInt8(i & 0xFF) }
        func writeLE(_ offset: Int, _ val: UInt32) {
            bytes[offset] = UInt8(val & 0xFF)
            bytes[offset + 1] = UInt8((val >> 8) & 0xFF)
            bytes[offset + 2] = UInt8((val >> 16) & 0xFF)
            bytes[offset + 3] = UInt8((val >> 24) & 0xFF)
        }
        writeLE(8, 0x238b)
        writeLE(20, UInt32(bitPattern: Int32(id)))
        var sum: UInt32 = 0
        for i in 0..<(length - 4) { sum = sum &+ UInt32(bytes[i]) }
        writeLE(length - 4, sum)
        return Data(bytes)
    }

    private func makeMetadata(serial: String, firmware: String = "7GE0026", language: String = "GERMAN") -> Data {
        var bytes = [UInt8](repeating: 0xFF, count: 64)
        for (idx, field) in [serial, firmware, language, "CPU"].enumerated() {
            let raw = Array(field.utf8)
            for (j, b) in raw.enumerated() {
                bytes[idx * 16 + j] = b
            }
        }
        return Data(bytes)
    }

    private func entry(_ name: String, id: Int = 77, size: Int64 = 30, version: String = "1") -> CatalogEntry {
        CatalogEntry(id: id, version: version, url: "https://cdn.ravensburger.de/db/applications/\(name)", filename: name, size: size)
    }

    // MARK: - GME Streaming, File Inspection & Cancellation

    @Test func gmeShortChunkStreamingFileInspectAndCancellation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gme = makeGme(id: 248, length: 65)
        var offset = 0
        var staged = Data()
        let result = try GmeFormat.inspectStream(
            readChunk: {
                guard offset < gme.count else { return nil }
                let end = min(offset + 7, gme.count)
                let slice = Data(gme[offset..<end])
                offset = end
                return slice
            },
            expectedSize: Int64(gme.count),
            expectedId: 248,
            copyTo: { staged.append($0) }
        )
        #expect(result.id == 248)
        #expect(staged == gme)
        #expect(result.sha256 == GmeFormat.sha256Hex(gme))

        let srcURL = dir.appendingPathComponent("Book.gme")
        let dstURL = dir.appendingPathComponent("Copy.gme")
        try gme.write(to: srcURL)
        FileManager.default.createFile(atPath: dstURL.path, contents: nil)
        let dstHandle = try FileHandle(forWritingTo: dstURL)
        defer { try? dstHandle.close() }
        let fileResult = try GmeFormat.inspect(fileURL: srcURL, expectedSize: Int64(gme.count), expectedId: 248, copyTo: dstHandle)
        #expect(fileResult == result)
        #expect(try GmeFormat.sha256Hex(fileURL: dstURL) == result.sha256)

        // Cooperative cancellation aborts inspection.
        #expect(throws: GmeError.cancelled) {
            _ = try GmeFormat.inspect(fileURL: srcURL, isCancelled: { true })
        }

        // LocalGmeInspector enforces safeFilename and validates header/checksum.
        let inspected = try LocalGmeInspector.inspect(fileURL: srcURL)
        #expect(inspected.filename == "Book.gme")
        #expect(inspected.gme == result)
        #expect(throws: PhoneAudioError.invalidLocalFilename("../evil.gme")) {
            _ = try LocalGmeInspector.inspect(data: gme, filename: "../evil.gme")
        }
    }

    // MARK: - Content, Safe Filenames & Legacy Umlaut Spellings

    @Test func contentSafeFilenameTitleAndGermanUmlautLegacySpellings() {
        #expect(Catalog.safeFilename("Book.gme"))
        #expect(Catalog.safeFilename("BOOK.GME"))
        #expect(!Catalog.safeFilename(""))
        #expect(!Catalog.safeFilename("   "))
        #expect(!Catalog.safeFilename(".hidden.gme"))
        #expect(!Catalog.safeFilename("a/b.gme"))
        #expect(!Catalog.safeFilename("a\\b.gme"))
        #expect(!Catalog.safeFilename("a\nb.gme"))
        #expect(!Catalog.safeFilename("book.mp3"))
        #expect(!Catalog.safeFilename(String(repeating: "a", count: 197) + ".gme"))
        #expect(Catalog.safeFilename(String(repeating: "a", count: 196) + ".gme"))

        // CamelCase splitting respects German umlauts.
        #expect(entry("MärchenBuch.gme").title == "Märchen Buch")
        #expect(entry("WissenManage.gme").title == "Wissen Manage")
        #expect(entry("Die_Jahreszeiten.gme").title == "Die Jahreszeiten")

        // Every German umlaut / ß produces a corroborated legacy Latin-1-as-UTF-8 spelling.
        let umlautEntry = CatalogEntry(
            id: 193,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/%C3%84%C3%96%C3%9C_%C3%A4%C3%B6%C3%BC%C3%9F.gme",
            filename: "ÄÖÜ_äöüß.gme",
            size: 40
        )
        let legacy = umlautEntry.legacyFilename
        #expect(legacy != nil)
        #expect(legacy?.contains("\u{FFFD}") == true)
        #expect(umlautEntry.matchesFile(name: legacy!, audioId: 193))
        #expect(!umlautEntry.matchesFile(name: legacy!, audioId: 209))
    }

    // MARK: - BookMetadata Page Parsing & Caching Store

    @Test func parsesPublisherPageAndValidatesArticleAndIsbn() throws {
        let html = """
        <script type="application/ld+json">{"@type":"Product","mpn":"49230","image":"https://ravensburger.cloud/images/book.webp"}</script>
        <div><div class="subtitle-1">ISBN:</div><div>978-3-473-49230-5</div></div>
        <div><div>Anzahl der Seiten:</div><div>16</div></div>
        """
        let page = try BookMetadataParser.parsePage(html: html, article: "49230", now: 123)
        #expect(page.isbn == "978-3-473-49230-5")
        #expect(page.pages == 16)
        #expect(page.coverUrl == "https://ravensburger.cloud/images/book.webp")
        #expect(page.fetchedAt == 123)

        #expect(throws: BookMetadataError.pageDidNotMatchEdition) {
            _ = try BookMetadataParser.parsePage(html: html, article: "32918", now: 123)
        }
        let badIsbn = try BookMetadataParser.parsePage(
            html: html.replacingOccurrences(of: "49230-5", with: "49230-6"),
            article: "49230",
            now: 123
        )
        #expect(badIsbn.isbn == nil)

        #expect(PublisherUrls.validHttpDate("Fri, 04 Dec 2026 13:56:22 GMT"))
        #expect(!PublisherUrls.validHttpDate("Fri\r\nX-Injected: 1"))
        #expect(!PublisherUrls.validHttpDate(""))
    }

    @Test func metadataStoreRefreshesAnonymouslyAndHonorsIfModifiedSinceAndRegionalSkip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let catalogJson = """
        {"products":[{"id":"49230","name":"Seasons","gameFiles":[{"id":"459","fileName":"Seasons.gme"}]}]}
        """
        let stamp = "Fri, 04 Dec 2026 13:56:22 GMT"
        let requests = LockedBox<[(String, String?)]>([])
        let responses = LockedBox<[PublisherResponse]>([
            PublisherResponse(notModified: false, body: Data(catalogJson.utf8), lastModified: stamp),
            PublisherResponse(notModified: true, body: Data(), lastModified: stamp),
        ])

        let store = BookMetadataStore(directory: dir) { url, since in
            requests.withLock { $0.append((url, since)) }
            return responses.withLock { $0.removeFirst() }
        }

        // Regional-only refresh makes zero requests.
        let regional = try store.refresh(languages: [.fr, .it])
        #expect(requests.withLock { $0.isEmpty })
        #expect(regional.refreshed.isEmpty)
        #expect(regional.unavailable == [.fr, .it])

        // First DE refresh fetches unconditionally, second sends If-Modified-Since and honors 304.
        let first = try store.refresh(languages: [.de, .fr])
        #expect(first.refreshed == [.de])
        #expect(first.unavailable == [.fr])
        #expect(store.books.count == 1)
        store.markPageAttempted("49230")
        _ = try store.refresh(languages: [.de])
        #expect(store.attemptedPages.isEmpty)

        let recorded = requests.withLock { $0 }
        try #require(recorded.count == 2)
        #expect(recorded[0].0 == PublisherUrls.catalog && recorded[0].1 == nil)
        #expect(recorded[1].0 == PublisherUrls.catalog && recorded[1].1 == stamp)

        // Empty or invalid refresh preserves existing cached catalog.
        responses.withLock {
            $0.append(PublisherResponse(notModified: false, body: Data("{\"products\":[]}".utf8), lastModified: nil))
        }
        #expect(throws: BookMetadataError.unexpectedCatalogSize(0)) {
            _ = try store.refresh(languages: [.de])
        }
        #expect(store.books.count == 1)

        // Truncating catalog.json forces an unconditional refetch rather than sending a stale validator.
        try Data("{\"products\":".utf8).write(to: dir.appendingPathComponent("catalog.json"))
        responses.withLock {
            $0.append(PublisherResponse(notModified: false, body: Data(catalogJson.utf8), lastModified: stamp))
        }
        _ = try store.refresh(languages: [.de])
        #expect(requests.withLock { $0.last?.1 } == nil)

        // Cached page details reload offline and freshness uses 7-day window.
        try Data("""
        {"isbn":"978-3-473-49230-5","pages":16,"cover":"https://ravensburger.cloud/images/49230.jpg","fetchedAt":1000}
        """.utf8).write(to: dir.appendingPathComponent("page-49230.json"))
        let offline = BookMetadataStore(directory: dir) { _, _ in
            Issue.record("No network expected when loading cache")
            return PublisherResponse(notModified: false, body: Data(), lastModified: nil)
        }
        offline.loadCached()
        #expect(offline.books.count == 1)
        #expect(offline.forFile(filename: "SEASONS.GME").map(\.article) == ["49230"])
        #expect(offline.page(article: "49230")?.isbn == "978-3-473-49230-5")
        #expect(offline.pageFresh(article: "49230", now: 1000 + 6 * 86_400_000) == true)
        #expect(offline.pageFresh(article: "49230", now: 1000 + 8 * 86_400_000) == false)
    }

    // MARK: - PenProfilesStore Persistence, Checkboxes & Edge Cases

    @Test func penProfilesPersistCheckboxesDefaultsAndCorruptGuard() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("pens.json")

        let store = PenProfilesStore(fileURL: file)
        try store.load()
        let m1 = makeMetadata(serial: "AB123456")
        let m2 = makeMetadata(serial: "CD654321")
        let m3 = makeMetadata(serial: "EF987654")
        let one = try store.observe(identity: try PenIdentity.parse(m1), fingerprint: PenIdentity.sessionFingerprint(m1), tree: "t1", files: [], free: 1_000, now: 1, totalBytes: 4_000_000_000)
        let two = try store.observe(identity: try PenIdentity.parse(m2), fingerprint: PenIdentity.sessionFingerprint(m2), tree: "t2", files: [], free: 1_000, now: 2)
        let three = try store.observe(identity: try PenIdentity.parse(m3), fingerprint: PenIdentity.sessionFingerprint(m3), tree: "t3", files: [], free: 1_000, now: 3)

        // Default auto-install settings: tapped ON, queued OFF (D19).
        #expect(one.autoInstallTapped == true)
        #expect(one.autoInstallQueued == false)

        // Raw serial must never appear in persisted pens.json.
        let rawText = try String(contentsOf: file, encoding: .utf8)
        #expect(!rawText.contains("AB123456"))

        let a = entry("A.gme")
        try store.setAllPensSelection(entry: a, selected: true)
        #expect(store.family == [a])

        // Unchecking one pen demotes the family title into the other pens' additions.
        try store.setPenSelection(entry: a, profileId: two.id, selected: false)
        #expect(store.family.isEmpty)
        #expect(store.all.first(where: { $0.id == one.id })?.additions == [a])
        #expect(store.all.first(where: { $0.id == two.id })?.additions.isEmpty == true)
        #expect(store.all.first(where: { $0.id == three.id })?.additions == [a])

        // Re-selecting opted-out pen leaves family intact when unchecking it.
        try store.setAllPensSelection(entry: a, selected: false)
        try store.useFamily(id: two.id, enabled: false)
        try store.setAllPensSelection(entry: a, selected: true)
        try store.setPenSelection(entry: a, profileId: two.id, selected: false)
        #expect(store.family == [a])
        #expect(store.targets(for: store.all.first(where: { $0.id == one.id })!) == [a])
        #expect(store.targets(for: store.all.first(where: { $0.id == two.id })!).isEmpty)

        // Forget keeps family collection intact.
        try store.forget(id: three.id)
        #expect(store.all.count == 2)
        #expect(store.family == [a])

        try store.setAutoInstallQueued(id: one.id, enabled: true)
        try store.setAutoInstallTapped(id: one.id, enabled: false)
        try store.rename(id: one.id, name: " Bedroom ")

        let reloaded = PenProfilesStore(fileURL: file)
        try reloaded.load()
        let r1 = try #require(reloaded.all.first(where: { $0.id == one.id }))
        #expect(r1.name == "Bedroom")
        #expect(r1.autoInstallQueued == true)
        #expect(r1.autoInstallTapped == false)
        #expect(r1.totalBytes == 4_000_000_000)

        // Plan destination binding rejects swapped pen or fingerprint.
        let plan = PenPlan.create(profile: r1, targets: [a])
        try plan.requireDestination(profileId: r1.id, identityKey: r1.identity.key, fingerprint: r1.fingerprint)
        #expect(throws: PenProfilesError.destinationChanged) {
            try plan.requireDestination(profileId: two.id, identityKey: r1.identity.key, fingerprint: r1.fingerprint)
        }
        #expect(throws: PenProfilesError.destinationChanged) {
            try plan.requireDestination(profileId: r1.id, identityKey: r1.identity.key, fingerprint: "changed-fp")
        }

        // Legacy schema 1 JSON missing optional fields loads with safe defaults.
        let legacyFile = dir.appendingPathComponent("legacy-pens.json")
        let key = "serial:" + String(repeating: "a", count: 64)
        try Data("""
        {"schema":1,"family":[],"pens":[{"id":"00000000-0000-4000-8000-000000000001",
        "identity":{"key":"\(key)","serialSuffix":"3456","firmware":null,"language":null,"processor":null},
        "name":"Bedroom","lastSeen":1,"fingerprint":"f","tree":"demo://tree","free":10,
        "useFamily":true,"additions":[],"files":[]}]}
        """.utf8).write(to: legacyFile)
        let legacyStore = PenProfilesStore(fileURL: legacyFile)
        try legacyStore.load()
        let lp = try #require(legacyStore.all.first)
        #expect(lp.totalBytes == nil)
        #expect(lp.autoInstallQueued == false)
        #expect(lp.autoInstallTapped == true)
        #expect(lp.fingerprints == ["f"])

        // Corrupt profiles file is never silently overwritten.
        let corruptFile = dir.appendingPathComponent("corrupt.json")
        try Data("broken".utf8).write(to: corruptFile)
        let corruptStore = PenProfilesStore(fileURL: corruptFile)
        #expect(throws: (any Error).self) { try corruptStore.load() }
        #expect(throws: PenProfilesError.notLoaded) {
            _ = try corruptStore.observe(identity: try PenIdentity.parse(m1), fingerprint: "fp", tree: "t", files: [], free: 1, now: 1)
        }
        #expect(try String(contentsOf: corruptFile, encoding: .utf8) == "broken")
        #expect(throws: PenProfilesError.invalidPenName) { _ = try PenProfilesStore.validName("   ") }
        #expect(throws: PenProfilesError.invalidPenName) { _ = try PenProfilesStore.validName("a\nb") }
    }

    // MARK: - RawIntegrity, RemovalBackups & PhoneAudioStore

    @Test func rawIntegrityBackupsAndPhoneAudioIsolation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sample = Data((0..<130_001).map { UInt8($0 % 251) })
        let digest = try RawIntegrity.inspect(data: sample, expectedSize: Int64(sample.count))
        #expect(digest.bytes == Int64(sample.count))
        #expect(digest.sha256 == GmeFormat.sha256Hex(sample))
        #expect(throws: FileManagementError.fileEndedEarly(expected: Int64(sample.count + 1), actual: Int64(sample.count))) {
            _ = try RawIntegrity.inspect(data: sample, expectedSize: Int64(sample.count + 1))
        }
        #expect(throws: FileManagementError.fileGrewBeyondExpectedSize) {
            _ = try RawIntegrity.inspect(data: sample, expectedSize: Int64(sample.count - 1))
        }

        let downloads = dir.appendingPathComponent("downloads", isDirectory: true)
        let temporary = dir.appendingPathComponent("temporary", isDirectory: true)
        let backupsDir = dir.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let backups = RemovalBackups(directory: backupsDir)
        let phoneAudio = PhoneAudioStore(downloads: downloads, temporary: temporary, backups: backups)

        let outside = dir.appendingPathComponent("catalog.csv")
        try Data([1, 2, 3]).write(to: outside)
        #expect(throws: PhoneAudioError.outsideManagedRoot) {
            try phoneAudio.deleteDownload(outside)
        }

        // Symlink inside downloads pointing outside must be rejected.
        let escapeLink = downloads.appendingPathComponent("escape.gme")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outside)
        #expect(throws: PhoneAudioError.unexpectedLinkInAudioStorage) {
            _ = try phoneAudio.usage()
        }
        try FileManager.default.removeItem(at: escapeLink)

        let umlautEntry = CatalogEntry(id: 42, version: "1", url: "https://cdn.ravensburger.de/db/applications/%C3%9Cbung.gme", filename: "Übung.gme", size: 3)
        let legacyName = try #require(umlautEntry.legacyFilename)

        func saveBackup(folder: String, name: String, audioId: Int) throws -> RemovalBackup {
            let folderURL = backupsDir.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: folderURL.appendingPathComponent("content.gme"))
            let b = RemovalBackup(
                directory: folderURL,
                filename: name,
                size: 3,
                audioId: audioId,
                sourceDate: nil,
                fingerprint: String(repeating: "a", count: 64),
                sha256: String(repeating: "b", count: 64),
                savedAt: 123
            )
            try b.saveManifest()
            return b
        }

        let official = try saveBackup(folder: "official", name: umlautEntry.filename, audioId: 42)
        let legacy = try saveBackup(folder: "legacy", name: legacyName, audioId: 42)
        let custom = try saveBackup(folder: "custom", name: umlautEntry.filename, audioId: 43)
        let companion = try saveBackup(folder: "companion", name: "Companion.gme", audioId: 42)
        // Incomplete folder without manifest is skipped cleanly.
        try FileManager.default.createDirectory(at: backupsDir.appendingPathComponent("incomplete"), withIntermediateDirectories: true)
        backups.load()
        #expect(backups.all.count == 4)

        try phoneAudio.deleteTitleBackups(confirmed: official, entry: umlautEntry)
        #expect(!FileManager.default.fileExists(atPath: official.file.path))
        #expect(!FileManager.default.fileExists(atPath: legacy.file.path))
        #expect(FileManager.default.fileExists(atPath: custom.file.path))
        #expect(FileManager.default.fileExists(atPath: companion.file.path))
        #expect(FileManager.default.fileExists(atPath: outside.path))

        // Temporary transfer file is deleted on both success and failure.
        let tempFile = temporary.appendingPathComponent("staging.gme")
        try Data([1, 2]).write(to: tempFile)
        struct SimulatedFailure: Error {}
        #expect(throws: SimulatedFailure.self) {
            try AudioTransfers.temporary(tempFile) { _ in throw SimulatedFailure() }
        }
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))

        // Transfer-only install keeps download on error and deletes after verified success.
        let dl = downloads.appendingPathComponent("source.gme")
        try Data([9, 8, 7]).write(to: dl)
        #expect(throws: SimulatedFailure.self) {
            try AudioTransfers.install(dl, retention: .transferOnly) { _ in throw SimulatedFailure() }
        }
        #expect(FileManager.default.fileExists(atPath: dl.path))
        #expect(try AudioTransfers.install(dl, retention: .keep) { _ in } == true)
        #expect(FileManager.default.fileExists(atPath: dl.path))
        #expect(try AudioTransfers.install(dl, retention: .transferOnly) { _ in } == true)
        #expect(!FileManager.default.fileExists(atPath: dl.path))
    }

    // MARK: - LocalUsageStats & ForegroundSessionTracker

    @Test func localUsageStatsRoundTripsAllCountersAndRecoversFromCorruption() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("usage-stats.json")
        let clockBox = LockedBox<Int64>(1_796_464_800_000) // 2026-12-05T10:00:00Z
        let utc = TimeZone(secondsFromGMT: 0)!
        let stats = LocalUsageStats(fileURL: file, clock: { clockBox.withLock { $0 } }, timeZone: utc)
        stats.load()

        stats.recordKnownPenCount(2)
        stats.recordKnownPenCount(1)
        #expect(stats.snapshot.maxKnownPensSeen == 2)
        #expect(stats.snapshot.penConnectionCount == 0)

        stats.recordLaunch(versionCode: 109)
        stats.recordDemoEntered()
        stats.recordPickerCanceled()
        stats.recordPickerFailed()
        stats.recordPenScanFailed()
        stats.recordCatalogRefresh(success: true)
        stats.recordCatalogRefresh(success: false)
        stats.recordCoverOverride()
        stats.recordPenConnected(knownPenCount: 1)
        stats.recordTransfer(kind: .install, outcome: .success)
        stats.recordTransfer(kind: .autoInstall, outcome: .success)
        stats.recordTransfer(kind: .localGmeInstall, outcome: .success)
        stats.recordTransfer(kind: .install, outcome: .canceled)
        stats.recordTransfer(kind: .download, outcome: .success)
        stats.recordTransfer(kind: .download, outcome: .failure)
        stats.recordTransfer(kind: .remove, outcome: .success)
        stats.recordTransfer(kind: .restore, outcome: .success)
        stats.recordSyncBookInstalled()
        stats.recordTransfer(kind: .sync, outcome: .success)

        #expect(stats.snapshot.installSuccessCount == 4)
        #expect(stats.snapshot.autoInstallSuccessCount == 1)
        #expect(stats.snapshot.localGmeInstallSuccessCount == 1)
        #expect(stats.snapshot.consecutivePenSuccesses == 6)
        #expect(stats.snapshot.distinctActiveDays == 1)

        // Backward clock jump must not inflate day counters.
        clockBox.withLock { $0 -= 86_400_000 }
        stats.recordLaunch(versionCode: 109)
        #expect(stats.snapshot.distinctActiveDays == 1)

        // Forward day advances counters cleanly.
        clockBox.withLock { $0 += 2 * 86_400_000 }
        stats.recordTransfer(kind: .autoInstall, outcome: .failure)
        #expect(stats.snapshot.distinctActiveDays == 2)
        #expect(stats.snapshot.consecutivePenSuccesses == 0)
        #expect(stats.snapshot.consecutivePenFailures == 1)

        let reloaded = LocalUsageStats(fileURL: file, clock: { clockBox.withLock { $0 } }, timeZone: utc)
        reloaded.load()
        #expect(reloaded.snapshot == stats.snapshot)

        // Corrupt JSON or unsupported schema resets cleanly; unwritable path swallows errors.
        try Data("{broken".utf8).write(to: file)
        let corrupt = LocalUsageStats(fileURL: file, clock: { 5_000 }, timeZone: utc)
        corrupt.load()
        #expect(corrupt.snapshot == UsageStatsSnapshot())

        try Data("{\"schema\":999,\"launchCount\":42}".utf8).write(to: file)
        let future = LocalUsageStats(fileURL: file, clock: { 5_000 }, timeZone: utc)
        future.load()
        #expect(future.snapshot == UsageStatsSnapshot())

        let unwritable = LocalUsageStats(fileURL: dir, clock: { 5_000 }, timeZone: utc)
        unwritable.recordLaunch(versionCode: 110)
        #expect(unwritable.snapshot.launchCount == 1)
        var dirStillIsDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: dir.path, isDirectory: &dirStillIsDir) && dirStillIsDir.boolValue)

        #expect(transferKindFor(action: "Install", automatic: false) == .install)
        #expect(transferKindFor(action: "Install", automatic: true) == .autoInstall)
        #expect(transferKindFor(action: "Install local") == .localGmeInstall)
        #expect(transferKindFor(action: "Sync") == .sync)
        #expect(transferKindFor(action: "Download") == .download)
        #expect(transferKindFor(action: "Remove") == .remove)
        #expect(transferKindFor(action: "Restore") == .restore)
        #expect(transferKindFor(action: "Unknown") == nil)

        // Foreground session tracker ignores short background trips (< 5 min).
        let fgClock = LockedBox<Int64>(1_000_000)
        let tracker = ForegroundSessionTracker(gapMs: 5 * 60_000) { fgClock.withLock { $0 } }
        #expect(tracker.onForeground() == true)
        tracker.onBackground()
        fgClock.withLock { $0 += 45_000 }
        #expect(tracker.onForeground() == false)
        tracker.onBackground()
        fgClock.withLock { $0 += 5 * 60_000 }
        #expect(tracker.onForeground() == true)
    }

    // MARK: - UiDecisions, MultiPenDisclosure, AutoInstall Planner & DemoLibrary

    @Test func catalogDefaultsUseLocalePrefixesAndPenLanguageNormalization() {
        let locales: [(String?, CatalogLanguage)] = [
            ("de-AT", .de), ("fr-CA", .fr), ("it_CH", .it), (" NL-nl ", .nl),
            ("ru", .ru), ("en-US", .de), ("fra", .de), ("", .de), (nil, .de),
        ]
        for (tag, expected) in locales {
            #expect(CatalogLanguage.defaultForLocale(tag) == [expected])
        }
        let penLanguages: [(String?, CatalogLanguage?)] = [
            ("GERMAN", .de), (" french\0 ", .fr), ("ITALIA", .it), ("ITALIAN", .it),
            ("DUTCH", .nl), ("RUSSIA", .ru), ("RUSSIAN", .ru), ("ENGLISH", nil), ("unknown", nil), (nil, nil),
        ]
        for (name, expected) in penLanguages {
            #expect(CatalogLanguage.fromPenLanguage(name) == expected)
        }
    }

    @Test func penLanguageAdoptionStaysAutomaticUntilTheUserSavesASelection() {
        let p = InMemoryPreferences()
        let profiles = PenProfilesStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let store = PenSessionStore(profiles: profiles, preferences: p, defaultLocaleIdentifier: { "it-CH" })
        #expect(store.catalogLanguages.value == [.it])
        #expect(!store.adoptPenLanguageIfDefault("ITALIA"))
        #expect(!store.adoptPenLanguageIfDefault("ENGLISH"))
        #expect(store.adoptPenLanguageIfDefault("FRENCH"))
        #expect(store.catalogLanguages.value == [.fr])
        #expect(store.adoptPenLanguageIfDefault("DUTCH"))
        #expect(store.catalogLanguages.value == [.nl])
        #expect(p.string(forKey: PenSessionStore.catalogLanguagesKey) == nil)

        // Explicitly saving the same selection also turns off the automatic default.
        store.setCatalogLanguages([.nl])
        #expect(!store.adoptPenLanguageIfDefault("RUSSIA"))
        #expect(p.string(forKey: PenSessionStore.catalogLanguagesKey) == "nl_NL")
        let restarted = PenSessionStore(profiles: profiles, preferences: p, defaultLocaleIdentifier: { "it-CH" })
        #expect(restarted.catalogLanguages.value == [.nl])
        #expect(!restarted.adoptPenLanguageIfDefault("FRENCH"))
    }

    @Test func languageVariantsAreOrderedAndReplaceOnlyAnUnambiguousCatalogFile() {
        func entry(_ name: String, id: Int = 53) -> CatalogEntry {
            CatalogEntry(id: id, version: "1", url: "https://cdn.ravensburger.de/db/applications/\(name)", filename: name, size: 128)
        }
        func saved(_ name: String, id: Int? = 53) -> SavedPenFile {
            SavedPenFile(name: name, size: 128, id: id, problem: nil, modifiedAt: nil)
        }
        let german = entry("Wald.gme")
        let french = entry("Foret.gme")
        let dutch = entry("Bos.gme")
        let germanFile = saved("WALD.GME") // A universal/adapted header still resolves by filename and ID.
        let catalogs: [CatalogLanguage: [CatalogEntry]] = [.nl: [dutch], .fr: [french, entry("Autre.gme", id: 52)], .de: [german]]
        let variants = CatalogLanguageVariants.variants(audioId: 53, cachedEntriesByLanguage: catalogs)
        #expect(variants.map(\.language) == [.de, .fr, .nl])
        #expect(variants.map(\.entry) == [german, french, dutch])
        #expect(CatalogLanguageVariants.variants(audioId: nil, cachedEntriesByLanguage: catalogs).isEmpty)
        #expect(CatalogLanguageVariants.variants(audioId: 52, cachedEntriesByLanguage: catalogs).isEmpty)

        func other(_ penFiles: [SavedPenFile], using map: [CatalogLanguage: [CatalogEntry]]? = nil)
            -> (language: CatalogLanguage?, file: SavedPenFile)? {
            CatalogLanguageVariants.otherLanguageOnPen(viewing: french, cachedEntriesByLanguage: map ?? catalogs, penFiles: penFiles)
        }
        #expect(other([germanFile])?.language == .de)
        #expect(other([germanFile])?.file == germanFile)
        #expect(other([germanFile, saved(french.filename)]) == nil)
        #expect(other([saved(german.filename, id: 54)]) == nil)
        #expect(other([saved(german.filename, id: nil)]) == nil)
        #expect(other([saved("Custom.gme")]) == nil)
        #expect(other([germanFile, saved("Custom.gme")]) == nil)

        var withCompanion = catalogs
        withCompanion[.de]?.append(entry("Wald-Figur.gme"))
        #expect(CatalogLanguageVariants.variants(audioId: 53, cachedEntriesByLanguage: withCompanion).isEmpty)
        #expect(other([germanFile], using: withCompanion) == nil)
        var withSharedFilename = catalogs
        withSharedFilename[.fr] = [entry("WALD.GME")]
        #expect(CatalogLanguageVariants.variants(audioId: 53, cachedEntriesByLanguage: withSharedFilename).isEmpty)
    }

    @Test func languageVariantIndexMatchesPerIdVariantsAndSkipsCompanionsAndSupport() {
        func entry(_ name: String, id: Int) -> CatalogEntry {
            CatalogEntry(id: id, version: "1", url: "https://cdn.ravensburger.de/db/applications/\(name)", filename: name, size: 128)
        }
        let support = entry("WissenManage.gme", id: 14999)
        let catalogs: [CatalogLanguage: [CatalogEntry]] = [
            .de: [entry("Musik.gme", id: 274), entry("CompA.gme", id: 200), entry("CompB.gme", id: 200), support,
                  entry("OnlyGerman.gme", id: 300)],
            .fr: [entry("Musique.gme", id: 274), entry("CompFr.gme", id: 200), entry("Wissen_FR.gme", id: 14999)],
            .nl: [entry("Muziek.gme", id: 274)],
        ]
        let index = CatalogLanguageVariants.variantsByAudioId(cachedEntriesByLanguage: catalogs)
        #expect(Set(index.keys) == [274])
        #expect(index[274]?.map(\.language) == [.de, .fr, .nl])
        #expect(index[274]?.map(\.entry) == CatalogLanguageVariants.variants(audioId: 274, cachedEntriesByLanguage: catalogs).map(\.entry))
        // The shared support ID never qualifies, even with distinct filenames per feed.
        #expect(CatalogLanguageVariants.variants(audioId: 14999, cachedEntriesByLanguage: catalogs).isEmpty)

        let variants = index[274] ?? []
        #expect(CatalogLanguageVariants.matching(variants, name: "MUSIQUE.GME", audioId: 274)?.language == .fr)
        #expect(CatalogLanguageVariants.matching(variants, name: "Musique.gme", audioId: 275) == nil)
        #expect(CatalogLanguageVariants.matching(variants, name: "MyBook.gme", audioId: 274) == nil)
    }

    @Test func languageVariantDisplayPriority() {
        func entry(_ name: String) -> CatalogEntry {
            CatalogEntry(id: 274, version: "1", url: "https://cdn.ravensburger.de/db/applications/\(name)", filename: name, size: 128)
        }
        let catalogs: [CatalogLanguage: [CatalogEntry]] = [
            .de: [entry("Musik.gme")], .fr: [entry("Musique.gme")], .nl: [entry("Muziek.gme")],
        ]
        let variants = CatalogLanguageVariants.variants(audioId: 274, cachedEntriesByLanguage: catalogs)
        func display(
            active: Set<CatalogLanguage>, ui: CatalogLanguage?, pen: String? = nil,
            installed: CatalogLanguage? = nil, backedUp: CatalogLanguage? = nil
        ) -> CatalogLanguage? {
            CatalogLanguageVariants.displayVariant(
                variants, activeLanguages: active, uiLanguage: ui, penLanguage: pen, installed: installed, backedUp: backedUp
            )?.language
        }
        // 1. UI language among the active catalogs.
        #expect(display(active: [.de, .fr], ui: .fr, pen: "GERMAN") == .fr)
        // 2. Pen firmware language when the UI language isn't an active variant (English/Russian UI).
        #expect(display(active: [.de, .fr, .nl], ui: nil, pen: "DUTCH") == .nl)
        #expect(display(active: [.de, .fr, .nl, .ru], ui: .ru, pen: "FRENCH") == .fr)
        // 3. German, 4. catalog order.
        #expect(display(active: [.fr, .de, .nl], ui: .it, pen: "ITALIA") == .de)
        #expect(display(active: [.nl, .fr], ui: nil) == .fr)
        // The active catalog wins over the language on the pen.
        #expect(display(active: [.de], ui: .fr, pen: "GERMAN", installed: .fr) == .de)
        // 5. No active variant: the installed one, else the backed-up one.
        #expect(display(active: [.it], ui: .it, installed: .nl, backedUp: .fr) == .nl)
        #expect(display(active: [.it], ui: .it, backedUp: .fr) == .fr)
        #expect(display(active: [.ru], ui: nil) == .de)
        #expect(CatalogLanguageVariants.displayVariant([], activeLanguages: [.de], uiLanguage: .de, penLanguage: nil) == nil)
    }

    @Test func tapRequestSettledByPlayableLanguageVariantOnPen() {
        func entry(_ name: String, id: Int = 274) -> CatalogEntry {
            CatalogEntry(id: id, version: "1", url: "https://cdn.ravensburger.de/db/applications/\(name)", filename: name, size: 128)
        }
        func saved(_ name: String, id: Int? = 274, language: String? = nil) -> SavedPenFile {
            SavedPenFile(name: name, size: 128, id: id, problem: nil, modifiedAt: nil, language: language)
        }
        let german = entry("Wir_entdecken_die_Musik.gme")
        let french = entry("A_la_decouverte_de_la_musique.gme")
        let dutch = entry("Wij_ontdekken_de_muziek.gme")
        let cached: [CatalogLanguage: [CatalogEntry]] = [.de: [german], .fr: [french], .nl: [dutch]]
        func resolve(_ files: [SavedPenFile], cache: [CatalogLanguage: [CatalogEntry]]? = nil, pen: String? = "GERMAN")
            -> [ResolvedTapRequest] {
            resolveTapRequests(
                audioIds: [274], catalog: [german], installedFiles: files, penLanguage: pen,
                entryLanguages: [german: .de], cachedEntriesByLanguage: cache ?? cached
            )
        }
        // DE-only active catalog, adapted (universal) French on the German pen: settled.
        #expect(resolve([saved(french.filename)]).isEmpty)
        #expect(resolve([saved(french.filename.uppercased(), language: "GERMAN")]).isEmpty)
        #expect(resolve([saved(french.filename, language: "FRENCH")], pen: nil).isEmpty)
        // An unadapted FRENCH header on a German pen is ignored by the pen, so German is still offered.
        #expect(resolve([saved(french.filename, language: "FRENCH")]) == [.ready(audioId: 274, entry: german)])
        // Without the cached feeds (or with a companion set) nothing qualifies as a variant.
        #expect(resolve([saved(french.filename)], cache: [:]) == [.ready(audioId: 274, entry: german)])
        var companions = cached
        companions[.fr]?.append(entry("Musique-Figur.gme"))
        #expect(resolve([saved(french.filename)], cache: companions) == [.ready(audioId: 274, entry: german)])
        // An unlisted file reusing the ID never settles it, nor does the right name with another ID.
        #expect(resolve([saved("MyBook.gme")]) == [.ready(audioId: 274, entry: german)])
        #expect(resolve([saved(french.filename, id: 275)]) == [.ready(audioId: 274, entry: german)])
        // The exact file still settles it as before.
        #expect(resolve([saved(german.filename, language: "GERMAN")]).isEmpty)

        // A companion sharing the audio ID does not block a distinct catalog filename.
        let compA = entry("CompA.gme", id: 200)
        let compB = entry("CompB.gme", id: 200)
        let companionCache: [CatalogLanguage: [CatalogEntry]] = [.de: [compA, compB], .fr: [entry("CompFr.gme", id: 200)]]
        #expect(resolveTapRequests(
            audioIds: [200], catalog: [compA], installedFiles: [saved("CompB.gme", id: 200)], penLanguage: "GERMAN",
            cachedEntriesByLanguage: companionCache
        ) == [.ready(audioId: 200, entry: compA)])
    }

    @Test func uiDecisionsPreferencesClassificationStorageMultiPenAndAutoInstall() {
        #expect(ThemePreference.parse(" dark ") == .dark)
        #expect(ThemePreference.parse("bogus") == .system)

        #expect(CatalogLanguage.parseSet(nil) == [.de])
        #expect(CatalogLanguage.parseSet("it_IT, fr_fr") == [.fr, .it])
        #expect(CatalogLanguage.serializeSet([.it, .de, .fr]) == "de_DE,fr_FR,it_IT")
        let all = Set(CatalogLanguage.allCases)
        #expect(CatalogLanguage.allCases.map(\.code) == ["de_DE", "fr_FR", "it_IT", "nl_NL", "ru_RU"])
        #expect(CatalogLanguage.parseSet(CatalogLanguage.serializeSet(all)) == all)
        #expect(CatalogLanguage.parseSet("nl_NL,RU") == [.nl, .ru])
        #expect(CatalogLanguage.onlySelectable(all) == all)
        #expect(CatalogLanguage.onlySelectable([.fr, .it]) == [.fr, .it])

        // Product kind classification prefers categories and keeps demo titles as BOOK.
        for demoEntry in DemoLibrary.entries {
            let demoBook = DemoLibrary.book(filename: demoEntry.filename)!
            #expect(classifyProductKind(book: demoBook, filename: demoEntry.filename, audioId: demoEntry.id, inCatalog: true) == .book)
        }
        #expect(classifyProductKind(book: nil, filename: "My_Own.gme", audioId: 512, inCatalog: false) == .custom)
        #expect(classifyProductKind(book: nil, filename: "WissenManage.gme", audioId: 14999, inCatalog: true) == .title)
        #expect(classifyProductKind(book: nil, filename: "Wettstreit im Hexenwald.gme", audioId: 1, inCatalog: true) == .game)
        #expect(classifyProductKind(book: nil, filename: "Spielplatz_der_Tiere.GME", audioId: 4, inCatalog: true) == .title)
        #expect(classifyProductKind(book: BookInfo(article: "1", title: "TKKG", series: nil, description: "", shortDescription: "", ageFrom: nil, ageTo: nil, thumbUrl: nil, coverUrl: nil, audioFiles: [], categories: ["Hörbücher"]), filename: "a.gme", audioId: 5, inCatalog: true) == .audio)

        // Storage summary overflow-safe ceiling percentage.
        let mib: Int64 = 1024 * 1024
        let summary = summarizePenStorage(freeBytes: 900 * mib, audioBytes: 2_000 * mib, totalBytes: 3_000 * mib)
        #expect(summary.percentFree == 30)
        #expect(summary.estimatedTitlesRemaining == 20)
        #expect(summarizePenStorage(freeBytes: Int64.max, audioBytes: 0, totalBytes: Int64.max).percentFree == 100)
        #expect(summarizePenStorage(freeBytes: Int64.max - 1, audioBytes: 0, totalBytes: Int64.max).percentFree == 99)
        #expect(summarizePenStorage(freeBytes: nil, audioBytes: 5, totalBytes: 1_000).percentFree == nil)

        // Connect step & primary action.
        #expect(resolveConnectStep(volumeMounted: false, reading: false, needsRetry: false, penReady: false) == .plugIn)
        #expect(resolveConnectStep(volumeMounted: true, reading: false, needsRetry: false, penReady: false) == .allowAccess)
        #expect(resolveConnectStep(volumeMounted: false, reading: false, needsRetry: true, penReady: true) == .allowAccess)
        #expect(resolveConnectStep(volumeMounted: true, reading: false, needsRetry: false, penReady: true) == .ready)
        #expect(ConnectStep.allCases.map(\.number) == [1, 2, 3])

        #expect(resolvePrimaryTitleAction(installedOnPen: true, queuedForPen: false, isTransferring: true, penConnected: true, hasOfflineBackup: false) == .transferring)
        #expect(resolvePrimaryTitleAction(installedOnPen: true, queuedForPen: true, isTransferring: false, penConnected: true, hasOfflineBackup: true) == .installed)
        #expect(resolvePrimaryTitleAction(installedOnPen: false, queuedForPen: false, isTransferring: false, penConnected: true, hasOfflineBackup: true) == .restoreOffline)
        #expect(resolvePrimaryTitleAction(installedOnPen: false, queuedForPen: false, isTransferring: false, penConnected: true, hasOfflineBackup: false) == .installNow)
        #expect(resolvePrimaryTitleAction(installedOnPen: false, queuedForPen: true, isTransferring: false, penConnected: false, hasOfflineBackup: false) == .queuedForPen)
        #expect(resolvePrimaryTitleAction(installedOnPen: false, queuedForPen: false, isTransferring: false, penConnected: false, hasOfflineBackup: true) == .queueForPen)

        // MultiPenDisclosure.
        #expect(!MultiPenDisclosure.showMultiPenControls(knownPenCount: 1))
        #expect(MultiPenDisclosure.showMultiPenControls(knownPenCount: 2))
        let a = entry("A.gme", id: 1, size: 40 * mib)
        let b = entry("B.gme", id: 2, size: 40 * mib)
        let p1 = PenProfile(
            id: "1",
            identity: PenIdentity(key: "serial:" + String(repeating: "a", count: 64), serialSuffix: "1234", firmware: nil, language: nil, processor: nil),
            name: "Bedroom",
            lastSeen: 0,
            fingerprint: "fp1",
            tree: "t1",
            files: [SavedPenFile(name: "a.gme", size: 40 * mib, id: 1, problem: nil, modifiedAt: nil)],
            free: 80 * mib,
            useFamily: true
        )
        let p2 = PenProfile(
            id: "2",
            identity: PenIdentity(key: "serial:" + String(repeating: "b", count: 64), serialSuffix: "5678", firmware: nil, language: nil, processor: nil),
            name: "Travel",
            lastSeen: 0,
            fingerprint: "fp2",
            tree: "t2",
            files: [],
            free: 80 * mib,
            useFamily: false
        )
        let opts = MultiPenDisclosure.penSelectionOptions(entry: a, profiles: [p1, p2], family: [a])
        #expect(opts == [
            MultiPenDisclosure.PenSelectionOption(profileId: "1", name: "Bedroom", installed: true, selected: true),
            MultiPenDisclosure.PenSelectionOption(profileId: "2", name: "Travel", installed: false, selected: false),
        ])
        #expect(!MultiPenDisclosure.isSelectedForAllPens(opts))

        // Batch auto-install planner never overcommits free space, refuses unverified serials, and deduplicates.
        let pen = PenProfile(
            id: "p",
            identity: PenIdentity(key: "serial:" + String(repeating: "a", count: 64), serialSuffix: "1234", firmware: nil, language: nil, processor: nil),
            name: "Blue",
            lastSeen: 0,
            fingerprint: "fp",
            tree: "tree",
            files: [],
            free: 80 * mib,
            useFamily: false,
            additions: [a, b],
            autoInstallQueued: true,
            autoInstallTapped: true
        )
        let plan = PenPlan.create(profile: pen, targets: pen.additions)
        let tight = planAutoInstalls(
            profile: pen,
            liveFiles: [],
            freeBytes: 80 * mib,
            plan: plan,
            targets: pen.additions,
            tapRequests: [.ready(audioId: 1, entry: a)],
            catalog: [a, b]
        )
        #expect(tight == [AutoInstallPick(entry: a, source: .queued)])

        let roomy = planAutoInstalls(
            profile: pen,
            liveFiles: [],
            freeBytes: 90 * mib,
            plan: plan,
            targets: pen.additions,
            tapRequests: [.ready(audioId: 1, entry: a)],
            catalog: [a, b]
        )
        #expect(roomy == [AutoInstallPick(entry: a, source: .queued), AutoInstallPick(entry: b, source: .queued)])

        // Unverified serial (metadata fallback) refuses all auto-installs.
        let unverified = PenProfile(
            id: "u",
            identity: PenIdentity(key: "metadata:" + String(repeating: "a", count: 64), serialSuffix: nil, firmware: nil, language: nil, processor: nil),
            name: "Unknown",
            lastSeen: 0,
            fingerprint: "fp",
            tree: "tree",
            files: [],
            free: 500 * mib,
            useFamily: false,
            additions: [a],
            autoInstallQueued: true,
            autoInstallTapped: true
        )
        #expect(planAutoInstalls(
            profile: unverified,
            liveFiles: [],
            freeBytes: 500 * mib,
            plan: PenPlan.create(profile: unverified, targets: [a]),
            targets: [a],
            tapRequests: [.ready(audioId: 1, entry: a)],
            catalog: [a]
        ).isEmpty)

        // Session guard claims once per connection.
        let guardObj = AutoInstallSessionGuard()
        #expect(guardObj.claim(connectionId: "conn-1") == true)
        #expect(guardObj.claim(connectionId: "conn-1") == false)
        #expect(guardObj.claim(connectionId: "conn-2") == true)

        // Demo library sanity.
        #expect(DemoLibrary.entries.count == 3)
        #expect(DemoLibrary.pens().count == 2)
        #expect(DemoLibrary.connected().files.count == 2)
        #expect(DemoLibrary.coverAssetName(article: "sample-0") == "cover_forest")
    }

    // MARK: - Review Finding Regressions (Blocking 1–6 & Minor 1–3)

    @Test func regionalProductCategories() {
        let categories: [(ProductKind, [String])] = [
            (.book, ["Bücher", "Adventskalender", "Livres", "Boeken", "Libri", "КНИГИ"]),
            (.game, ["Spiele", "Spielwelten", "Spielfiguren", "Puzzle", "Jeux", "Figurines", "Puzzles",
                     "Spellen", "Speelfiguren", "Puzzels", "Giochi", "Animali", "Игры", "Пазлы"]),
        ]
        for (kind, labels) in categories {
            for label in labels {
                let book = BookInfo(
                    article: "1", title: "Example", series: nil, description: "", shortDescription: "",
                    ageFrom: nil, ageTo: nil, thumbUrl: nil, coverUrl: nil, audioFiles: [], categories: [label]
                )
                #expect(classifyProductKind(book: book, filename: "Example.gme", audioId: 1, inCatalog: true) == kind)
            }
        }
    }

    @Test func atomicWriteHandlesConcurrentWritersAndRejectsDirectoriesAndSymlinks() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Hammer concurrent writes to the same destination: zero collisions, zero leftover .part files, no torn reads.
        let target = dir.appendingPathComponent("concurrent.json")
        let validPayloads: Set<Data> = Set((0..<16).map { worker in
            Data(String(repeating: String(format: "%02x", worker), count: 256).utf8)
        })
        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in 0..<16 {
                let payload = Data(String(repeating: String(format: "%02x", worker), count: 256).utf8)
                group.addTask {
                    for _ in 0..<20 {
                        try atomicWriteFile(data: payload, to: target)
                    }
                }
            }
            try await group.waitForAll()
        }
        let finalBytes = try Data(contentsOf: target)
        #expect(validPayloads.contains(finalBytes))
        let remainingFiles = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(remainingFiles == ["concurrent.json"])

        // 2. Reject an existing directory destination without touching its children.
        let subdir = dir.appendingPathComponent("existing-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        let child = subdir.appendingPathComponent("keep.txt")
        try Data("precious".utf8).write(to: child)
        #expect(throws: CatalogError.atomicWriteFailed) {
            try atomicWriteFile(data: Data("overwrite".utf8), to: subdir)
        }
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: subdir.path, isDirectory: &isDir) && isDir.boolValue)
        #expect(try String(contentsOf: child, encoding: .utf8) == "precious")

        // 3. Reject an existing symlink destination without touching the symlink target.
        let realTarget = dir.appendingPathComponent("real-target.txt")
        try Data("untouched".utf8).write(to: realTarget)
        let link = dir.appendingPathComponent("symlink.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realTarget)
        #expect(throws: CatalogError.atomicWriteFailed) {
            try atomicWriteFile(data: Data("hijack".utf8), to: link)
        }
        #expect(try String(contentsOf: realTarget, encoding: .utf8) == "untouched")
    }

    @Test func metadataStoreSerializesConcurrentRefreshesWithoutStaleInterleaving() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = """
        {"products":[{"id":"10001","name":"First","gameFiles":[{"id":"1","fileName":"First.gme"}]}]}
        """
        let v2 = """
        {"products":[{"id":"10002","name":"Second","gameFiles":[{"id":"2","fileName":"Second.gme"}]}]}
        """
        let callCounter = LockedBox(0)
        let inFlight = LockedBox(0)
        let maxConcurrent = LockedBox(0)

        let store = BookMetadataStore(directory: dir) { _, _ in
            let current = inFlight.withLock { val -> Int in
                val += 1
                return val
            }
            maxConcurrent.withLock { $0 = max($0, current) }
            defer { inFlight.withLock { $0 -= 1 } }
            Thread.sleep(forTimeInterval: 0.02)
            let idx = callCounter.withLock { c -> Int in
                c += 1
                return c
            }
            let body = (idx % 2 == 1) ? v1 : v2
            let stamp = (idx % 2 == 1) ? "Thu, 03 Dec 2026 10:00:00 GMT" : "Fri, 04 Dec 2026 10:00:00 GMT"
            return PublisherResponse(notModified: false, body: Data(body.utf8), lastModified: stamp)
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    _ = try store.refresh(languages: [.de])
                }
            }
            try await group.waitForAll()
        }

        #expect(maxConcurrent.withLock { $0 } == 1)
        let diskBytes = try Data(contentsOf: dir.appendingPathComponent("catalog.json"))
        let metaData = try Data(contentsOf: dir.appendingPathComponent("catalog-meta.json"))
        let metaObj = try #require(try JSONSerialization.jsonObject(with: metaData) as? [String: Any])
        #expect((metaObj["sha256"] as? String) == GmeFormat.sha256Hex(diskBytes))
        let parsedDisk = try BookMetadataParser.parseCatalog(try #require(String(data: diskBytes, encoding: .utf8)))
        #expect(store.books == parsedDisk)
    }

    @Test func unicodeRawScalarEqualityLeadingDotCombiningMarkAndCaseFoldingParity() throws {
        // Leading '.' followed by combining acute accent must be rejected.
        #expect(!Catalog.safeFilename(".\u{0301}hidden.gme"))
        #expect(!Catalog.safeFilename("book.gme\u{0301}"))

        // NFC vs NFD distinct spellings must never collapse in CatalogEntry equality/hashing or tap deduplication.
        let nfc = CatalogEntry(
            id: 193,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/%C3%9Cbung.gme",
            filename: "\u{00DC}bung.gme",
            size: 40
        )
        let nfd = CatalogEntry(
            id: 193,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/%C3%9Cbung.gme",
            filename: "U\u{0308}bung.gme",
            size: 40
        )
        #expect(nfc != nfd)
        #expect(Set([nfc, nfd]).count == 2)
        #expect(nfc.legacyFilename != nil)
        #expect(nfd.legacyFilename == nil)
        #expect(!nfc.occupiesDestination(name: nfd.filename))
        #expect(nfc.occupiesDestination(name: "\u{00FC}bung.gme"))

        let resolved = resolveTapRequests(audioIds: [193], catalog: [nfc, nfd], installedFiles: [])
        try #require(resolved.count == 1)
        if case .ambiguous(let audioId, let candidates) = resolved[0] {
            #expect(audioId == 193)
            try #require(candidates.count == 2)
            #expect(candidates[0].filename.rawScalarEqual("\u{00DC}bung.gme"))
            #expect(candidates[1].filename.rawScalarEqual("U\u{0308}bung.gme"))
        } else {
            Issue.record("Expected ambiguous for distinct NFC/NFD spellings")
        }

        // Case-folding parity with JVM equals(ignoreCase = true): ı / İ match i; ß does not expand to ss.
        let iEntry = entry("item.gme", id: 80)
        #expect(iEntry.occupiesDestination(name: "\u{0131}tem.gme"))
        #expect(iEntry.occupiesDestination(name: "\u{0130}tem.gme"))
        let szEntry = CatalogEntry(id: 193, version: "1", url: "https://cdn.ravensburger.de/db/applications/Fu%C3%9F.gme", filename: "Fu\u{00DF}.gme", size: 40)
        #expect(!szEntry.occupiesDestination(name: "FUSS.gme"))
    }

    @Test func titleAndBackupLookupsNeverDiscardAudioId() throws {
        // 1. latestBackup refuses a same-filename backup when catalogEntry or audioId disagrees.
        let wrongIdBackup = RemovalBackup(
            directory: URL(fileURLWithPath: "/tmp/wrong"),
            filename: "Book.gme",
            size: 100,
            audioId: 209,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: String(repeating: "b", count: 64),
            savedAt: 200
        )
        let nilIdBackup = RemovalBackup(
            directory: URL(fileURLWithPath: "/tmp/nil-id"),
            filename: "Book.gme",
            size: 100,
            audioId: nil,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: String(repeating: "c", count: 64),
            savedAt: 300
        )
        let entry193 = entry("Book.gme", id: 193, size: 100)
        let entry209 = entry("Book.gme", id: 209, size: 100)

        #expect(latestBackup(backups: [nilIdBackup, wrongIdBackup], filename: "Book.gme", catalogEntry: entry193) == nil)
        #expect(latestBackup(backups: [nilIdBackup, wrongIdBackup], filename: "Book.gme", audioId: 193) == nil)
        #expect(latestBackup(backups: [nilIdBackup, wrongIdBackup], filename: "Book.gme", catalogEntry: entry209)?.audioId == 209)
        #expect(latestBackup(backups: [nilIdBackup, wrongIdBackup], filename: "Book.gme", catalogEntry: entry209, audioId: 193) == nil)

        // 2. Catalog.parse preserves rows with identical filename/version/URL when audio IDs differ.
        let csv = """
        101,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
        102,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
        101,1,https://cdn.ravensburger.de/db/applications/Shared.gme,Shared,50
        """
        let parsed = try Catalog.parse(csv)
        #expect(parsed.map(\.id) == [101, 102])
    }

    @Test func slicedDataWithNonZeroStartIndexInspectsCleanly() throws {
        let gme = makeGme(id: 248, length: 65)
        var prefixedGme = Data([0xDE, 0xAD, 0xBE, 0xEF])
        prefixedGme.append(gme)
        let gmeSlice = prefixedGme[4..<prefixedGme.count]
        try #require(gmeSlice.startIndex == 4)

        #expect(try GmeFormat.productId(header: gmeSlice) == 248)
        let inspectedGme = try GmeFormat.inspect(data: gmeSlice, expectedSize: Int64(gme.count), expectedId: 248)
        #expect(inspectedGme.id == 248)
        #expect(inspectedGme.size == Int64(gme.count))
        #expect(inspectedGme.sha256 == GmeFormat.sha256Hex(gme))

        let payload = Data((0..<70_000).map { UInt8($0 % 251) })
        var prefixedPayload = Data([0x11, 0x22, 0x33, 0x44, 0x55])
        prefixedPayload.append(payload)
        let payloadSlice = prefixedPayload[5..<prefixedPayload.count]
        try #require(payloadSlice.startIndex == 5)

        let digest = try RawIntegrity.inspect(data: payloadSlice, expectedSize: Int64(payload.count))
        #expect(digest.bytes == Int64(payload.count))
        #expect(digest.sha256 == GmeFormat.sha256Hex(payload))
    }

    @Test func extremeAndCorruptJsonNumbersNeverTrapAndRejectInvalidTypes() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let utc = TimeZone(secondsFromGMT: 0)!

        // 1. LocalUsageStats saturates at Int.max and survives extreme clock timestamps without trapping.
        let statsFile = dir.appendingPathComponent("stats-max.json")
        let maxJson = """
        {"schema":1,"launchCount":\(Int.max),"distinctActiveDays":\(Int.max),"totalFailureCount":\(Int.max),"consecutivePenSuccesses":\(Int.max),"lastActiveDay":"2026-01-01"}
        """
        try Data(maxJson.utf8).write(to: statsFile)
        let maxStats = LocalUsageStats(fileURL: statsFile, clock: { Int64.max }, timeZone: utc)
        maxStats.load()
        #expect(maxStats.snapshot.launchCount == Int.max)
        maxStats.recordLaunch(versionCode: 110)
        maxStats.recordTransfer(kind: .install, outcome: .success)
        maxStats.recordPickerFailed()
        #expect(maxStats.snapshot.launchCount == Int.max)
        #expect(maxStats.snapshot.distinctActiveDays == Int.max)
        #expect(maxStats.snapshot.totalFailureCount == Int.max)
        #expect(maxStats.snapshot.lastActiveDay == "9999-12-31")

        // LocalUsageStats rejects negative, fractional, and boolean JSON values on load.
        let corruptStatsPayloads = [
            "{\"schema\":1,\"launchCount\":-1}",
            "{\"schema\":1,\"launchCount\":12.5}",
            "{\"schema\":1,\"launchCount\":true}",
            "{\"schema\":1,\"lastLaunchAt\":true}",
            "{\"schema\":1,\"lastLaunchAt\":123.5}",
            "{\"schema\":true,\"launchCount\":1}",
        ]
        for payload in corruptStatsPayloads {
            try Data(payload.utf8).write(to: statsFile)
            let stats = LocalUsageStats(fileURL: statsFile, clock: { 1_000 }, timeZone: utc)
            stats.load()
            #expect(stats.snapshot == UsageStatsSnapshot(), Comment(rawValue: payload))
        }

        // ForegroundSessionTracker survives extreme Int64 clock jumps without overflow.
        let extremeClock = LockedBox<Int64>(Int64.min)
        let tracker = ForegroundSessionTracker(gapMs: 5 * 60_000) { extremeClock.withLock { $0 } }
        #expect(tracker.onForeground() == true)
        tracker.onBackground()
        extremeClock.withLock { $0 = Int64.max }
        #expect(tracker.onForeground() == true)

        // 2. BookMetadataStore.pageFresh handles Int64.min / Int64.max without trapping and rejects corrupt page JSON.
        let metaDir = dir.appendingPathComponent("meta", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)
        try Data("{\"isbn\":\"978-3-473-49230-5\",\"pages\":16,\"fetchedAt\":\(Int64.min)}".utf8)
            .write(to: metaDir.appendingPathComponent("page-10001.json"))
        try Data("{\"isbn\":\"978-3-473-49230-5\",\"pages\":16,\"fetchedAt\":\(Int64.max)}".utf8)
            .write(to: metaDir.appendingPathComponent("page-10002.json"))
        try Data("{\"isbn\":\"978-3-473-49230-5\",\"pages\":16,\"fetchedAt\":true}".utf8)
            .write(to: metaDir.appendingPathComponent("page-10003.json"))
        try Data("{\"isbn\":\"978-3-473-49230-5\",\"pages\":12.5,\"fetchedAt\":1000}".utf8)
            .write(to: metaDir.appendingPathComponent("page-10004.json"))

        let metaStore = BookMetadataStore(directory: metaDir) { _, _ in
            PublisherResponse(notModified: false, body: Data(), lastModified: nil)
        }
        metaStore.loadCached()
        #expect(metaStore.pageFresh(article: "10001", now: 1_000) == false)
        #expect(metaStore.pageFresh(article: "10002", now: 1_000) == false)
        #expect(metaStore.page(article: "10003") == nil)
        #expect(metaStore.page(article: "10004") == nil)

        // 3. RemovalBackups rejects boolean and fractional numeric fields in backup.json.
        let backupsDir = dir.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let sha = String(repeating: "a", count: 64)
        let fp = String(repeating: "b", count: 64)
        let badManifests: [(String, Int, String)] = [
            ("frac-size", 3, "{\"filename\":\"Book.gme\",\"size\":3.5,\"audioId\":248,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100}"),
            ("bool-size", 1, "{\"filename\":\"Book.gme\",\"size\":true,\"audioId\":248,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100}"),
            ("bool-audio-id", 3, "{\"filename\":\"Book.gme\",\"size\":3,\"audioId\":true,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100}"),
            ("frac-audio-id", 3, "{\"filename\":\"Book.gme\",\"size\":3,\"audioId\":42.5,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100}"),
            ("bool-saved-at", 3, "{\"filename\":\"Book.gme\",\"size\":3,\"audioId\":248,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":true}"),
            ("frac-saved-at", 3, "{\"filename\":\"Book.gme\",\"size\":3,\"audioId\":248,\"sourceDate\":null,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100.5}"),
            ("bool-source-date", 3, "{\"filename\":\"Book.gme\",\"size\":3,\"audioId\":248,\"sourceDate\":false,\"fingerprint\":\"\(fp)\",\"sha256\":\"\(sha)\",\"savedAt\":100}"),
        ]
        for (folder, contentLen, manifest) in badManifests {
            let folderURL = backupsDir.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try Data(repeating: 1, count: contentLen).write(to: folderURL.appendingPathComponent("content.gme"))
            try Data(manifest.utf8).write(to: folderURL.appendingPathComponent("backup.json"))
        }
        let backups = RemovalBackups(directory: backupsDir)
        backups.load()
        #expect(backups.all.isEmpty)
    }

    @Test func singleDownloadDeleteRequiresRegularFileAndRefusesNonemptyDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let downloads = dir.appendingPathComponent("downloads", isDirectory: true)
        let temporary = dir.appendingPathComponent("temporary", isDirectory: true)
        let backupsDir = dir.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let store = PhoneAudioStore(downloads: downloads, temporary: temporary, backups: RemovalBackups(directory: backupsDir))

        // Nonempty directory inside downloads must be refused and its child left untouched.
        let nestedDir = downloads.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let nestedChild = nestedDir.appendingPathComponent("keep.gme")
        try Data([1, 2, 3, 4]).write(to: nestedChild)

        #expect(throws: PhoneAudioError.notARegularFile) {
            try store.deleteDownload(nestedDir)
        }
        #expect(FileManager.default.fileExists(atPath: nestedDir.path))
        #expect(FileManager.default.fileExists(atPath: nestedChild.path))

        // Symlink inside downloads pointing to another file inside downloads must also be refused.
        let regularFile = downloads.appendingPathComponent("real.gme")
        try Data([5, 6, 7]).write(to: regularFile)
        let innerLink = downloads.appendingPathComponent("alias.gme")
        try FileManager.default.createSymbolicLink(at: innerLink, withDestinationURL: regularFile)
        #expect(throws: PhoneAudioError.unexpectedLinkInAudioStorage) {
            try store.deleteDownload(innerLink)
        }
        #expect(FileManager.default.fileExists(atPath: regularFile.path))

        // Regular file deletion succeeds cleanly.
        try store.deleteDownload(regularFile)
        #expect(!FileManager.default.fileExists(atPath: regularFile.path))
        // Deleting an already-absent file is a no-op.
        try store.deleteDownload(regularFile)
    }

    @Test func strictUrlValidationAndMetadataHtmlEntityParity() {
        // Reject percent-encoded hostnames, malformed percent escapes, spaces, and control chars.
        #expect(!Catalog.allowedUrl("https://cdn%2Eravensburger.de/db/tiptoi2.csv"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de/db/applications/bad%2.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de/db/applications/bad%ZZ.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de/db/applications/a b.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de/db/applications/a\u{00A0}b.gme"))
        #expect(!PublisherUrls.catalog("https://api%2Etiptoi.ravensburger.com/api/v2/catalog/de_DE"))
        #expect(!PublisherUrls.image("https://cdn%2Eravensburger.de/images/210/book.jpg"))
        #expect(!PublisherUrls.page("https://www%2Eravensburger.de/de-DE/pdp/49230"))
        #expect(BookMetadataParser.basename("https://files.tiptoi.ravensburger.cloud/applications/bad%2.gme") == nil)
        #expect(BookMetadataParser.basename("https://files.tiptoi.ravensburger.cloud/applications/a b.gme") == nil)

        // ISBN whitespace parity with Kotlin Char.isWhitespace(): ASCII/Unicode spaces accepted; U+0085 NEL rejected.
        #expect(BookMetadataParser.validIsbn("978 3 473 49230 5"))
        #expect(BookMetadataParser.validIsbn("978\u{00A0}3473492305"))
        #expect(!BookMetadataParser.validIsbn("978\u{0085}3473492305"))

        // HTML entity parity across German, French, Italian, typography, and numeric refs.
        let decoded = BookMetadataParser.plainText(
            fromHTML: "<p>Caf&eacute; &amp; &laquo;l&rsquo;&eacute;t&eacute;&raquo;&hellip; &Auml;&Ouml;&Uuml;&szlig; &ccedil;&oelig;ur &agrave; &#233; &#xE8; &#XE9; &frac12;</p>"
        )
        #expect(decoded == "Café & «l’été»… ÄÖÜß çœur à é è é ½")
    }

    @Test func catalogMetaRefreshRefusesDirectoryAndSymlinkWithoutDeleting() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let catalogJson = """
        {"products":[{"id":"49230","name":"Seasons","gameFiles":[{"id":"459","fileName":"Seasons.gme"}]}]}
        """
        let metaDir = dir.appendingPathComponent("catalog-meta.json", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)
        let sentinel = metaDir.appendingPathComponent("keep.txt")
        try Data("do-not-delete".utf8).write(to: sentinel)

        let store = BookMetadataStore(directory: dir) { _, _ in
            PublisherResponse(notModified: false, body: Data(catalogJson.utf8), lastModified: "Fri, 04 Dec 2026 13:56:22 GMT")
        }
        #expect(throws: CatalogError.atomicWriteFailed) {
            _ = try store.refresh(languages: [.de])
        }
        #expect(FileManager.default.fileExists(atPath: metaDir.path))
        #expect(FileManager.default.fileExists(atPath: sentinel.path))

        // Symlink at catalog-meta.json must also be refused without removing the symlink or target.
        try FileManager.default.removeItem(at: metaDir)
        let targetFile = dir.appendingPathComponent("target.txt")
        try Data("target".utf8).write(to: targetFile)
        try FileManager.default.createSymbolicLink(at: metaDir, withDestinationURL: targetFile)
        #expect(throws: CatalogError.atomicWriteFailed) {
            _ = try store.refresh(languages: [.de])
        }
        #expect(FileManager.default.fileExists(atPath: targetFile.path))
    }

    @Test func unicodeParityAudioReferenceRawScalarsAndSupplementaryCaseFolding() {
        // AudioReference must preserve distinct NFC vs NFD filenames in Sets.
        let nfc = AudioReference(filename: "\u{00DC}bung.gme", catalogFileId: "1")
        let nfd = AudioReference(filename: "U\u{0308}bung.gme", catalogFileId: "1")
        #expect(nfc != nfd)
        #expect(Set([nfc, nfd]).count == 2)

        // Supplementary-plane case pairs (Deseret 𐐀 U+10400 / 𐐨 U+10428) match case-insensitively.
        let upperDeseret = "\u{10400}book.gme"
        let lowerDeseret = "\u{10428}BOOK.GME"
        #expect(upperDeseret.caseInsensitiveEqual(lowerDeseret))
        let book = BookInfo(
            article: "12345",
            title: "Deseret",
            series: nil,
            description: "",
            shortDescription: "",
            ageFrom: nil,
            ageTo: nil,
            thumbUrl: nil,
            coverUrl: nil,
            audioFiles: [AudioReference(filename: upperDeseret)]
        )
        #expect(BookMetadataParser.matching(books: [book], filename: lowerDeseret).map(\.article) == ["12345"])
    }

    @Test func strictUrlAllowlistRejectsFullwidthHostsAndInvalidPorts() {
        // Non-ASCII / fullwidth hostnames must be rejected before URLComponents IDNA normalization.
        #expect(!Catalog.allowedUrl("https://\u{FF43}\u{FF44}\u{FF4E}.ravensburger.de/db/applications/Book.gme"))
        #expect(!PublisherUrls.image("https://\u{FF43}\u{FF44}\u{FF4E}.ravensburger.de/images/210/book.jpg"))
        #expect(!PublisherUrls.catalog("https://\u{FF41}\u{FF50}\u{FF49}.tiptoi.ravensburger.com/api/v2/catalog/de_DE"))
        #expect(!PublisherUrls.page("https://\u{FF57}\u{FF57}\u{FF57}.ravensburger.de/de-DE/pdp/49230"))

        // Out-of-range, zero, empty, and non-digit explicit ports must be rejected rather than becoming nil.
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:0/db/applications/Book.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:65536/db/applications/Book.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:99999999999999999999/db/applications/Book.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:abc/db/applications/Book.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:/db/applications/Book.gme"))
        #expect(!Catalog.allowedUrl("https://cdn.ravensburger.de:443:443/db/applications/Book.gme"))
        #expect(Catalog.allowedUrl("https://cdn.ravensburger.de:443/db/applications/Book.gme"))
    }

    @Test func html5NamedEntitiesDecodeForDisplayAndIsbnExtraction() throws {
        #expect(BookMetadataParser.plainText(fromHTML: "10&micro;m&NewLine;Line&Tab;2&sol;3&colon; &Alpha;&beta;&gamma;") == "10µm Line 2/3: Αβγ")

        let html = """
        <script type="application/ld+json">{"@type":"Product","mpn":"49230"}</script>
        <div><div>ISBN:</div><div>978&Tab;3473492305</div></div>
        <div><div>Anzahl der Seiten:</div><div>16&NewLine;</div></div>
        """
        let page = try BookMetadataParser.parsePage(html: html, article: "49230", now: 123)
        #expect(page.isbn == "978 3473492305")
        #expect(page.pages == 16)
    }

    @Test func cachedDownloadChecksGmeHeaderProductIdForConflictingAudioIds() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let downloads = dir.appendingPathComponent("downloads", isDirectory: true)
        let temporary = dir.appendingPathComponent("temporary", isDirectory: true)
        let backupsDir = dir.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let store = PhoneAudioStore(downloads: downloads, temporary: temporary, backups: RemovalBackups(directory: backupsDir))

        let gme101 = makeGme(id: 101, length: 65)
        let entry101 = CatalogEntry(id: 101, version: "1", url: "https://cdn.ravensburger.de/db/applications/Shared.gme", filename: "Shared.gme", size: Int64(gme101.count))
        let entry102 = CatalogEntry(id: 102, version: "1", url: "https://cdn.ravensburger.de/db/applications/Shared.gme", filename: "Shared.gme", size: Int64(gme101.count))
        #expect(entry101.cacheKey == entry102.cacheKey)

        try gme101.write(to: store.cacheURL(for: entry101))
        #expect(store.isCached(entry101))
        #expect(!store.isCached(entry102))
        #expect(!store.isCached(entry101, demoMode: true))
    }

    @Test func catalogEntryAndUnlistedBackupsKeyByFilenameAndAudioId() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Setup catalog with Story.gme (id 100) + official companions CompanionA.gme & CompanionB.gme (both id 200)
        let csv = """
        100,1,https://cdn.ravensburger.de/db/applications/Story.gme,Story,64
        200,1,https://cdn.ravensburger.de/db/applications/CompanionA.gme,CompanionA,64
        200,1,https://cdn.ravensburger.de/db/applications/CompanionB.gme,CompanionB,64
        """
        try Data(csv.utf8).write(to: dir.appendingPathComponent("catalog.csv"))

        let metaDir = dir.appendingPathComponent("metadata", isDirectory: true)
        let meta = BookMetadataStore(directory: metaDir, transport: SecureHttpTransport())
        let library = LibraryStore(directory: dir, metadata: meta, transport: SecureHttpTransport())
        library.load()

        // 1. Same filename + conflicting audio ID (or nil audio ID from corrupt header) MUST NOT match catalog entry.
        #expect(library.catalogEntry(filename: "Story.gme", id: 100)?.id == 100)
        #expect(library.catalogEntry(filename: "Story.gme", id: 555) == nil)
        #expect(library.catalogEntry(filename: "Story.gme", id: nil) == nil)
        #expect(library.books(filename: "Story.gme", id: 555).isEmpty)

        // 2. Official companions sharing one audio ID stay distinct by filename + audio ID.
        #expect(library.catalogEntry(filename: "CompanionA.gme", id: 200)?.filename == "CompanionA.gme")
        #expect(library.catalogEntry(filename: "CompanionB.gme", id: 200)?.filename == "CompanionB.gme")
        #expect(library.catalogEntry(filename: "CompanionA.gme", id: 999) == nil)

        // 3. Unlisted backups with identical filename and different audio IDs stay separate in latestCopies() and backup().
        let phone = PhoneStorageStore(directory: dir, retention: .keep)
        let gme555 = makeGme(id: 555, length: 64)
        let gme556 = makeGme(id: 556, length: 64)
        let fp = String(repeating: "a", count: 64)

        let b555Dir = phone.backups.directory.appendingPathComponent("backup-555", isDirectory: true)
        try FileManager.default.createDirectory(at: b555Dir, withIntermediateDirectories: true)
        try gme555.write(to: b555Dir.appendingPathComponent("content.gme"))
        let b555 = RemovalBackup(
            directory: b555Dir,
            filename: "Story.gme",
            size: Int64(gme555.count),
            audioId: 555,
            sourceDate: nil,
            fingerprint: fp,
            sha256: GmeFormat.sha256Hex(gme555),
            savedAt: 1000,
            sourceKind: .customImport
        )
        try b555.saveManifest()

        let b556Dir = phone.backups.directory.appendingPathComponent("backup-556", isDirectory: true)
        try FileManager.default.createDirectory(at: b556Dir, withIntermediateDirectories: true)
        try gme556.write(to: b556Dir.appendingPathComponent("content.gme"))
        let b556 = RemovalBackup(
            directory: b556Dir,
            filename: "Story.gme",
            size: Int64(gme556.count),
            audioId: 556,
            sourceDate: nil,
            fingerprint: fp,
            sha256: GmeFormat.sha256Hex(gme556),
            savedAt: 2000,
            sourceKind: .customImport
        )
        try b556.saveManifest()

        phone.backups.load()
        let latestCopies = phone.backups.latestCopies()
        #expect(latestCopies.count == 2)
        #expect(Set(latestCopies.compactMap(\.audioId)) == [555, 556])

        #expect(phone.backup(filename: "Story.gme", audioId: 555, entry: nil, profile: nil, demoMode: false)?.audioId == 555)
        #expect(phone.backup(filename: "Story.gme", audioId: 556, entry: nil, profile: nil, demoMode: false)?.audioId == 556)
        #expect(phone.backup(filename: "Story.gme", audioId: 100, entry: library.catalogEntry(filename: "Story.gme", id: 100), profile: nil, demoMode: false) == nil)
        #expect(phone.backup(filename: "Story.gme", audioId: nil, entry: nil, profile: nil, demoMode: false) == nil)
    }

    @Test func deletingSingleBackupRecordLeavesOtherBackupsForSameFilenameAndAudioIdIntact() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let phone = PhoneStorageStore(directory: dir, retention: .keep)
        let bytes = makeGme(id: 209, length: 64)
        let sha = GmeFormat.sha256Hex(bytes)

        let dir1 = phone.backups.directory.appendingPathComponent("pen1-backup", isDirectory: true)
        let dir2 = phone.backups.directory.appendingPathComponent("pen2-backup", isDirectory: true)
        try FileManager.default.createDirectory(at: dir1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true)
        try bytes.write(to: dir1.appendingPathComponent("content.gme"))
        try bytes.write(to: dir2.appendingPathComponent("content.gme"))

        let b1 = RemovalBackup(
            directory: dir1,
            filename: "Book.gme",
            size: Int64(bytes.count),
            audioId: 209,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: sha,
            savedAt: 1000,
            identityKey: "pen-1"
        )
        let b2 = RemovalBackup(
            directory: dir2,
            filename: "Book.gme",
            size: Int64(bytes.count),
            audioId: 209,
            sourceDate: nil,
            fingerprint: String(repeating: "b", count: 64),
            sha256: sha,
            savedAt: 2000,
            identityKey: "pen-2"
        )
        try b1.saveManifest()
        try b2.saveManifest()
        phone.backups.load()
        #expect(phone.backups.all.count == 2)

        // Deleting ONLY backup b1 must leave b2 intact on disk and in PhoneStorageStore.
        try phone.deleteBackup(b1)
        #expect(!FileManager.default.fileExists(atPath: dir1.path))
        #expect(FileManager.default.fileExists(atPath: dir2.path))
        #expect(phone.backups.all.count == 1)
        #expect(phone.backups.all.first?.directory.lastPathComponent == "pen2-backup")
        #expect(phone.state.value.backups.count == 1)
    }

    @Test func symlinkedBackupDirectoryIgnoredByLoaderAndRefusedByErase() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let phone = PhoneStorageStore(directory: dir, retention: .keep)
        let bytes = makeGme(id: 305, length: 64)
        let sha = GmeFormat.sha256Hex(bytes)

        // Create a real sibling backup inside pen-backups/.
        let siblingDir = phone.backups.directory.appendingPathComponent("real-sibling", isDirectory: true)
        try FileManager.default.createDirectory(at: siblingDir, withIntermediateDirectories: true)
        try bytes.write(to: siblingDir.appendingPathComponent("content.gme"))
        let siblingBackup = RemovalBackup(
            directory: siblingDir,
            filename: "RealBook.gme",
            size: Int64(bytes.count),
            audioId: 305,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: sha,
            savedAt: 1000,
            identityKey: "pen-1"
        )
        try siblingBackup.saveManifest()

        // Create an outside backup directory too.
        let outsideDir = dir.appendingPathComponent("outside-precious", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        try bytes.write(to: outsideDir.appendingPathComponent("content.gme"))
        try RemovalBackup(
            directory: outsideDir,
            filename: "Outside.gme",
            size: Int64(bytes.count),
            audioId: 306,
            sourceDate: nil,
            fingerprint: String(repeating: "b", count: 64),
            sha256: sha,
            savedAt: 2000
        ).saveManifest()

        // Plant symlinks inside pen-backups/: one pointing to the sibling backup and one pointing outside.
        let siblingSymlink = phone.backups.directory.appendingPathComponent("evil-sibling-link")
        let outsideSymlink = phone.backups.directory.appendingPathComponent("evil-outside-link")
        try FileManager.default.createSymbolicLink(at: siblingSymlink, withDestinationURL: siblingDir)
        try FileManager.default.createSymbolicLink(at: outsideSymlink, withDestinationURL: outsideDir)

        // 1. Loader MUST ignore both symlinked backup directories and load ONLY real-sibling.
        phone.backups.load()
        #expect(phone.backups.all.count == 1)
        #expect(phone.backups.all.first?.directory.lastPathComponent == "real-sibling")

        // 2. deleteBackupDirectory MUST refuse to follow or delete either symlink (and leave targets intact).
        #expect(throws: PhoneAudioError.unexpectedLinkInAudioStorage) {
            try phone.deleteBackupDirectory(id: "evil-sibling-link")
        }
        #expect(throws: PhoneAudioError.unexpectedLinkInAudioStorage) {
            try phone.deleteBackupDirectory(id: "evil-outside-link")
        }
        #expect(FileManager.default.fileExists(atPath: siblingDir.appendingPathComponent("content.gme").path))
        #expect(FileManager.default.fileExists(atPath: siblingDir.appendingPathComponent("backup.json").path))
        #expect(FileManager.default.fileExists(atPath: outsideDir.appendingPathComponent("content.gme").path))

        // 3. clearAll MUST also refuse symlinks rather than recursing into the sibling or outside targets.
        #expect(throws: PhoneAudioError.unexpectedLinkInAudioStorage) {
            try phone.clearAll()
        }
        #expect(FileManager.default.fileExists(atPath: siblingDir.appendingPathComponent("content.gme").path))
        #expect(FileManager.default.fileExists(atPath: outsideDir.appendingPathComponent("content.gme").path))
    }
}
