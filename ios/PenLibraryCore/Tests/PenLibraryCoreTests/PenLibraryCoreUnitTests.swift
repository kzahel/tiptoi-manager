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
        #expect(recorded.count == 2)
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

    @Test func uiDecisionsPreferencesClassificationStorageMultiPenAndAutoInstall() {
        #expect(ThemePreference.parse(" dark ") == .dark)
        #expect(ThemePreference.parse("bogus") == .system)

        #expect(CatalogLanguage.parseSet(nil) == [.de])
        #expect(CatalogLanguage.parseSet("it_IT, fr_fr") == [.fr, .it])
        #expect(CatalogLanguage.serializeSet([.it, .de, .fr]) == "de_DE,fr_FR,it_IT")
        #expect(CatalogLanguage.onlySelectable([.fr, .it]) == [.de])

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
}
