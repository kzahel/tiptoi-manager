import Foundation
import os
@testable import PenLibraryApp
import PenLibraryCore
import XCTest

@MainActor
final class PenLibraryAppTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pen-app-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testReleasePrivacyManifest() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual(manifest["NSPrivacyTrackingDomains"] as? [String], [])
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let APIs = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let expected: [String: Set<String>] = [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"],
            "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1", "85F4.1"],
        ]
        XCTAssertEqual(APIs.count, expected.count)
        for (category, reasons) in expected {
            let entry = try XCTUnwrap(APIs.first { $0["NSPrivacyAccessedAPIType"] as? String == category })
            let declared = try XCTUnwrap(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
            XCTAssertEqual(Set(declared), reasons)
        }
    }

    func testReleaseBundleIdentityVersionAndEncryptionDeclaration() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.graehlarts.penlibrary")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, "0.5.0")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, "1")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool, false)
    }

    func testHelpAboutPublicURLs() {
        let english = HelpAboutView.supportURL(languageCode: "en")
        let german = HelpAboutView.supportURL(languageCode: "de")
        for url in [HelpAboutView.privacyURL, HelpAboutView.sourceURL, english, german] {
            XCTAssertEqual(url.scheme, "https")
            XCTAssertNotNil(url.host)
            XCTAssertNil(url.user)
            XCTAssertNil(url.password)
        }
        XCTAssertEqual(english.absoluteString, "https://kzahel.github.io/tiptoi-manager/")
        XCTAssertEqual(german.absoluteString, "https://kzahel.github.io/tiptoi-manager/de/")
    }

    private func writeFreshCatalogCSV(_ csv: String) throws {
        let bytes = Data(csv.utf8)
        try bytes.write(to: tempDir.appendingPathComponent("catalog.csv"))
        let validator: [String: Any] = [
            "url": Catalog.url,
            "sha256": GmeFormat.sha256Hex(bytes),
            "checkedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
        ]
        try JSONSerialization.data(withJSONObject: validator)
            .write(to: tempDir.appendingPathComponent("catalog-v1-meta-de_DE.json"))
    }

    private func hostedCatalogData(_ language: CatalogLanguage, files: [(Int, String)]) throws -> Data {
        let catalog: [String: Any] = [
            "schemaVersion": 1,
            "locale": language.code,
            "files": files.map { id, filename -> [String: Any] in
                [
                    "audioId": id, "filename": filename, "version": "1",
                    "url": "https://files.tiptoi.ravensburger.cloud/applications/\(filename)", "sizeBytes": 128,
                ]
            },
            "products": [],
        ]
        return try JSONSerialization.data(withJSONObject: catalog)
    }

    private func writeFreshHostedCatalog(_ language: CatalogLanguage, files: [(Int, String)]) throws {
        let bytes = try hostedCatalogData(language, files: files)
        try bytes.write(to: tempDir.appendingPathComponent("catalog-v1-\(language.code).json"))
        let validator: [String: Any] = [
            "url": PublisherUrls.catalogIndexUrl(for: language),
            "sha256": GmeFormat.sha256Hex(bytes),
            "checkedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
        ]
        try JSONSerialization.data(withJSONObject: validator)
            .write(to: tempDir.appendingPathComponent("catalog-v1-meta-\(language.code).json"))
    }

    struct PathBookmarkBridge: BookmarkPlatformBridge, Sendable {
        var onEvent: @Sendable (String) -> Void = { _ in }

        func createBookmarkData(for url: URL) throws -> Data { Data(url.path.utf8) }
        func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
            onEvent("resolve")
            return (URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), false)
        }
        func startAccessing(_: URL) -> Bool {
            onEvent("start")
            return true
        }
        func stopAccessing(_: URL) { onEvent("stop") }
    }

    private func makeModel(
        args: [String] = [],
        preferences: InMemoryPreferences = InMemoryPreferences(),
        bookmarkBridge: any BookmarkPlatformBridge = FoundationBookmarkBridge(),
        transport: any HttpTransport = SecureHttpTransport()
    ) -> AppModel {
        let model = AppModel(
            storageRoot: tempDir,
            preferences: preferences,
            transport: transport,
            executionHooks: NoopTransferExecutionHooks(),
            bookmarkBridge: bookmarkBridge,
            processArguments: args
        )
        model.start()
        return model
    }

    func testLocalizationResolvesAllFourLanguagesAndPlurals() {
        let appBundle = Bundle(for: AppModel.self)
        let en = L10n(language: .en, mainBundle: appBundle)
        let de = L10n(language: .de, mainBundle: appBundle)
        let fr = L10n(language: .fr, mainBundle: appBundle)
        let it = L10n(language: .it, mainBundle: appBundle)

        XCTAssertEqual(en.s("app_tab_pen"), "Pen")
        XCTAssertEqual(de.s("app_tab_pen"), "Stift")
        XCTAssertEqual(fr.s("app_tab_pen"), "Stylet")
        XCTAssertEqual(it.s("app_tab_pen"), "Penna")

        // iOS-only keys exist and are translated in every locale
        for l10n in [en, de, fr, it] {
            let pickerBtn = l10n.s("ios_connect_picker_button")
            XCTAssertNotEqual(pickerBtn, "ios_connect_picker_button")
            XCTAssertFalse(pickerBtn.isEmpty)
        }

        // Positional multi-argument plurals via Localizable.stringsdict
        XCTAssertEqual(en.plural("msg_1_s_scanned_2_d_files", "Pen 1", 1), "Pen 1 scanned. 1 file.")
        XCTAssertEqual(en.plural("msg_1_s_scanned_2_d_files", "Pen 1", 4), "Pen 1 scanned. 4 files.")
        XCTAssertEqual(en.plural("pen_tap_ambiguous", 42, 1), "The pen asked for audio ID 42, which matches 1 file. Pick the right one in the Library — it is never installed automatically.")
        XCTAssertEqual(en.plural("pen_tap_ambiguous", 42, 3), "The pen asked for audio ID 42, which matches 3 files. Pick the right one in the Library — it is never installed automatically.")
        XCTAssertEqual(en.plural("catalog_feeds_unavailable_1_s_2_d", "French", 1), "Couldn’t refresh the publisher catalog: French.")
        XCTAssertEqual(en.plural("catalog_feeds_unavailable_1_s_2_d", "French, Italian", 2), "Couldn’t refresh 2 publisher catalogs: French, Italian.")
    }

    func testTitleDetailTransferHeadingMatchesActionInEveryLocale() {
        let expected: [(AppLanguage, [String])] = [
            (.en, ["Removing from Pen 1…", "Restoring to Pen 1…", "Downloading…", "Installing on Pen 1…"]),
            (.de, ["Wird von Pen 1 entfernt…", "Wird auf Pen 1 wiederhergestellt…", "Wird heruntergeladen…", "Wird auf Pen 1 installiert…"]),
            (.fr, ["Retrait de Pen 1…", "Restauration sur Pen 1…", "Téléchargement…", "Installation sur Pen 1…"]),
            (.it, ["Rimozione da Pen 1…", "Ripristino su Pen 1…", "Download in corso…", "Installazione su Pen 1…"]),
            (.nl, ["Verwijderen van Pen 1…", "Terugzetten op Pen 1…", "Downloaden…", "Installeren op Pen 1…"]),
            (.ru, ["Удаление с ручки «Pen 1»…", "Восстановление на ручку «Pen 1»…", "Загрузка…", "Установка на ручку «Pen 1»…"]),
        ]
        let actions: [TransferActionKind] = [.remove, .restore, .download, .install]
        for (language, headings) in expected {
            let l10n = L10n(language: language, mainBundle: Bundle(for: AppModel.self))
            for (action, heading) in zip(actions, headings) {
                XCTAssertEqual(titleDetailTransferHeading(action: action, penName: "Pen 1", l10n: l10n), heading)
            }
            for action: TransferActionKind? in [.installLocal, .sync, nil] {
                XCTAssertEqual(titleDetailTransferHeading(action: action, penName: "Pen 1", l10n: l10n), headings[3])
            }
        }
    }

    func testFreshInstallDefaults() {
        let model = makeModel()
        XCTAssertEqual(model.phoneState.audioRetention, .transferOnly)
        XCTAssertEqual(model.themePreference, .system)
        XCTAssertEqual(model.catalogLanguages, CatalogLanguage.defaultForLocale(Locale.preferredLanguages.first))
        XCTAssertTrue(model.libraryGridLayout)
        XCTAssertFalse(model.sessionState.demoMode)
        XCTAssertTrue(model.sessionState.knownProfiles.isEmpty)
    }

    func testMoreLanguageAdaptationTogglePersistsAndTitleDetailShowsMatchingCopy() {
        let preferences = InMemoryPreferences()
        let model = makeModel(args: ["--language", "en"], preferences: preferences)
        XCTAssertTrue(model.phoneState.adaptForeignLanguageAudio)
        XCTAssertEqual(model.l10n.s("ios_more_adapt_language"), "Play books in any language")
        XCTAssertEqual(model.l10n.penLanguageLabel("DE"), "Pen language: German")

        func note(_ language: CatalogLanguage = .fr, penLanguage: String? = "GERMAN") -> String? {
            titleDetailLanguageNote(
                catalogLanguage: language, penLanguage: penLanguage,
                adaptForeignLanguageAudio: model.phoneState.adaptForeignLanguageAudio, l10n: model.l10n
            )
        }
        XCTAssertEqual(note(), "French audio · Adapted on install if needed so your German pen can play it.")
        XCTAssertNil(note(.de))
        XCTAssertNil(note(penLanguage: nil))
        XCTAssertNil(note(penLanguage: "SPANISH"))

        model.setAdaptForeignLanguageAudio(false)
        XCTAssertFalse(model.phoneState.adaptForeignLanguageAudio)
        XCTAssertEqual(
            note(),
            "French audio may be ignored by your German pen. Turn on “Play books in any language” in More to adapt it on install."
        )
        let relaunched = makeModel(preferences: preferences)
        XCTAssertFalse(relaunched.phoneState.adaptForeignLanguageAudio)
        relaunched.setAdaptForeignLanguageAudio(true)
        XCTAssertTrue(relaunched.phoneState.adaptForeignLanguageAudio)
        XCTAssertTrue(makeModel(preferences: preferences).phoneState.adaptForeignLanguageAudio)
    }

    func testTapReviewAndAutoLoadUseActiveCatalogAndPenLanguage() throws {
        try writeFreshHostedCatalog(.de, files: [(274, "Musik.gme")])
        try writeFreshHostedCatalog(.fr, files: [(274, "Musique.gme"), (275, "Saisons.gme")])
        let model = makeModel()
        let log = Self.makeTestTiptoiLog(serial: "TAP-PEN-1")
        let identity = try PenIdentity.parse(log)
        let foreignFile = PenVolumeFile(
            docId: "foreign", name: "Musique.gme", size: 128,
            id: 274, problem: nil, modifiedAt: nil, language: "FRENCH"
        )
        let pen = PenVolumeSnapshot(
            treeId: "tap-test", fingerprint: PenIdentity.sessionFingerprint(log),
            files: [foreignFile], free: 64 * 1024 * 1024, identity: identity, pendingTapAudioIds: [274, 275]
        )
        try model.session.record(snapshot: pen, select: true)
        XCTAssertEqual(model.libraryState.cachedCatalog.count, 3)
        let german = try XCTUnwrap(model.libraryState.catalog.first)
        XCTAssertEqual(german.filename, "Musik.gme")
        XCTAssertEqual(model.resolvedTapRequests(), [.ready(audioId: 274, entry: german), .unknown(audioId: 275)])

        model.setCatalogLanguages([.de, .fr])
        let seasons = try XCTUnwrap(model.libraryState.catalog.first { $0.id == 275 })
        XCTAssertEqual(model.resolvedTapRequests(), [.ready(audioId: 274, entry: german), .ready(audioId: 275, entry: seasons)])
        let picks = model.session.claimAutoInstallsIfReady(
            catalog: model.libraryState.catalog, entryLanguages: model.libraryState.entryLanguages
        )
        XCTAssertEqual(picks, [
            AutoInstallPick(entry: german, source: .tapped),
            AutoInstallPick(entry: seasons, source: .tapped),
        ])
    }

    func testConnectionAutoLoadsOnlyActiveCatalogTaps() async throws {
        try writeFreshHostedCatalog(.de, files: [(274, "Musik.gme")])
        try writeFreshHostedCatalog(.fr, files: [(274, "Musique.gme"), (275, "Saisons.gme")])
        let model = makeModel(bookmarkBridge: PathBookmarkBridge())
        model.setAudioRetention(.keep)
        let german = try XCTUnwrap(model.libraryState.catalog.first)
        for entry in model.libraryState.cachedCatalog {
            let bytes = InMemoryPenVolume.gme(productId: entry.id, size: Int(entry.size))
            try bytes.write(to: model.phone.cacheURL(for: entry))
        }

        let pen = tempDir.appendingPathComponent("tap-pen", isDirectory: true)
        let system = pen.appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        // Both IDs were tapped. The second ID has a match only in the inactive French cache.
        let tapLog = Data([0x12, 0x01, 0x13, 0x01])
        try tapLog.write(to: system.appendingPathComponent("download.log"))
        let meta = Self.makeTestTiptoiLog(serial: "TAP-PEN-2")
        try meta.write(to: pen.appendingPathComponent(".tiptoi.log"))
        model.handlePickedPenFolder(pen)
        try await waitUntil {
            model.transferSnapshot.recent.contains { $0.automatic && $0.state == .completed }
        }

        XCTAssertEqual(model.transferSnapshot.recent.filter(\.automatic).map(\.filename), [german.filename])
        XCTAssertEqual(model.resolvedTapRequests(), [.unknown(audioId: 275)])
        XCTAssertEqual(try Data(contentsOf: system.appendingPathComponent("download.log")), tapLog)
        XCTAssertEqual(try Data(contentsOf: pen.appendingPathComponent(".tiptoi.log")), meta)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pen.appendingPathComponent("Saisons.gme").path))
    }

    func testDemoModeReadOnlyGuardsAndLiveLanguageSwitching() {
        let model = makeModel(args: ["--language", "en"])
        model.setDemoMode(true)

        XCTAssertTrue(model.sessionState.demoMode)
        XCTAssertEqual(model.sessionState.knownProfiles.count, 2)
        XCTAssertEqual(model.libraryState.catalog.count, 3)

        let firstPen = model.sessionState.knownProfiles[0]
        XCTAssertEqual(model.displayName(for: firstPen), model.l10n.s("demo_home"))

        // Live language switch updates localized demo pen names & book titles immediately without restart
        model.appLanguage = .de
        XCTAssertEqual(model.l10n.languageCode, "de")
        XCTAssertEqual(model.displayName(for: firstPen), model.l10n.s("demo_home"))
        let forest = DemoLibrary.entries[0]
        XCTAssertEqual(model.displayTitle(filename: forest.filename, audioId: forest.id, entry: forest), model.l10n.s("demo_forest"))

        // All mutations strictly blocked in Demo mode without touching TransferQueue
        model.putOnPen(entry: DemoLibrary.entries[2])
        XCTAssertFalse(model.transferSnapshot.isBusy)
        XCTAssertEqual(model.bannerMessage, model.l10n.s("ui_demo_readonly"))

        let renameErr = model.renamePen(profileId: firstPen.id, newName: "Changed")
        XCTAssertNotNil(renameErr)
        XCTAssertFalse(model.transferSnapshot.isBusy)
    }

    func testLibrarySearchAndFiltersWorkWithoutCap() {
        let model = makeModel(args: ["--demo", "--language", "en"])
        let all = model.buildLibraryRows()
        XCTAssertEqual(all.rows.count, 3)

        model.libraryFilter = .onPen
        XCTAssertEqual(model.buildLibraryRows().rows.count, 2)

        model.libraryFilter = .books
        XCTAssertEqual(model.buildLibraryRows().rows.count, 3)

        model.libraryFilter = .all
        model.libraryQuery = "902"
        let byId = model.buildLibraryRows().rows
        XCTAssertEqual(byId.count, 1)
        XCTAssertEqual(byId.first?.audioId, 902)
    }

    func testBundledThirdPartyNoticesReadableOffline() throws {
        let appBundle = Bundle(for: AppModel.self)
        let noticesURL = try XCTUnwrap(
            appBundle.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
            "THIRD_PARTY_NOTICES.md must be bundled in PenLibraryApp"
        )
        let bundledText = try String(contentsOf: noticesURL, encoding: .utf8)
        XCTAssertFalse(bundledText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        let model = makeModel()
        let loaded = model.loadThirdPartyNotices()
        XCTAssertEqual(loaded, bundledText)
        XCTAssertNotEqual(loaded, "Pen Library for tiptoi — MIT License.")
    }

    func testSyntheticDebugPenPreservesProtectedFileAndSafetyInvariants() async {
        let model = makeModel(args: ["--language", "en"])
        await model.mountSyntheticDebugPen(serial: "TESTPEN9876")

        XCTAssertNotNil(model.sessionState.writablePen)
        XCTAssertEqual(model.sessionState.writablePen?.files.count, 2)

        // Protected support file 14999 / WissenManage.gme MUST be refused for removal
        let protectedFile = model.sessionState.writablePen!.files.first { $0.id == 14999 }!
        model.removeFromPen(file: protectedFile)
        XCTAssertFalse(model.transferSnapshot.isBusy)
        XCTAssertTrue(model.bannerIsError)

        // Unmount cleans up cleanly
        model.unmountSyntheticDebugPen()
        XCTAssertNil(model.sessionState.pen)
    }

    // MARK: - M4 Slice 3.3 Code-Review Regression Tests

    func testUIKitExecutionHooksNeverDeadlockMainThreadEnqueueAndPreserveGenerationOrder() async {
        final class DriverState: @unchecked Sendable {
            private let lock = NSLock()
            private var idleStates: [Bool] = []
            private var nextTaskRaw = 100
            private var begunIds: [Int] = []
            private var endedIds: [Int] = []

            func recordIdle(_ enabled: Bool) {
                lock.lock()
                idleStates.append(enabled)
                lock.unlock()
            }

            func recordBegin() -> Int {
                lock.lock()
                nextTaskRaw += 1
                let raw = nextTaskRaw
                begunIds.append(raw)
                lock.unlock()
                return raw
            }

            func recordEnd(_ raw: Int) {
                lock.lock()
                endedIds.append(raw)
                lock.unlock()
            }

            func snapshot() -> (idleStates: [Bool], begun: [Int], ended: [Int]) {
                lock.lock()
                defer { lock.unlock() }
                return (idleStates, begunIds, endedIds)
            }
        }

        let recorded = DriverState()
        let driver = UIKitLifecycleDriver(
            setIdleTimerDisabled: { enabled in
                XCTAssertTrue(Thread.isMainThread)
                recorded.recordIdle(enabled)
            },
            beginBackgroundTask: { _, _ in
                XCTAssertTrue(Thread.isMainThread)
                return UIBackgroundTaskIdentifier(rawValue: recorded.recordBegin())
            },
            endBackgroundTask: { taskId in
                XCTAssertTrue(Thread.isMainThread)
                recorded.recordEnd(taskId.rawValue)
            }
        )

        final class CompletionTracker: @unchecked Sendable {
            private let lock = NSLock()
            private var completedTasks = 0
            private var fulfilled = false

            func markTaskCompleted() {
                lock.lock()
                completedTasks += 1
                lock.unlock()
            }

            func tryClaimAllIdle(expected: Int) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard completedTasks == expected, !fulfilled else { return false }
                fulfilled = true
                return true
            }
        }

        let tracker = CompletionTracker()
        let hooks = UIKitExecutionHooks(driver: driver)
        let workerDone = expectation(description: "worker transitions complete without deadlock")
        let queue = TransferQueue(
            executionHooks: hooks,
            onActiveChanged: { running, _ in
                if !running, tracker.tryClaimAllIdle(expected: 8) {
                    workerDone.fulfill()
                }
            }
        )

        // Repeatedly enqueue from the main thread while the worker thread drains transitions.
        // Previously calling DispatchQueue.main.sync from the worker deadlocked here.
        for i in 1...8 {
            _ = queue.enqueue(action: "Install", filename: "Book\(i).gme", title: "Book \(i)") { task in
                task.progress(stage: PenStorageStage.copyingToPen, percent: 50)
                tracker.markTaskCompleted()
                return "Done"
            }
        }

        await fulfillment(of: [workerDone], timeout: 5.0)
        // Drain all queued main-queue UIKit lifecycle callbacks deterministically.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        let snap1 = recorded.snapshot()
        XCTAssertEqual(snap1.idleStates.last, false, "Final idle-timer state must converge monotonically to false")
        XCTAssertEqual(Set(snap1.begun), Set(snap1.ended), "Every started UIBackgroundTaskIdentifier must be ended with zero leaks")
        XCTAssertEqual(snap1.begun.count, snap1.ended.count)

        // Rapid early-end before main queue runs beginBackgroundTask must never leak a task identifier.
        let handle = hooks.beginBackgroundExecution(name: "ephemeral") {}
        hooks.endBackgroundExecution(handle)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        let snap2 = recorded.snapshot()
        XCTAssertEqual(snap2.begun.count, snap2.ended.count)
    }

    func testForegroundReconnectReusesHealthyMountDuringActiveTransfer() async throws {
        let model = makeModel(args: ["--language", "en"])
        await model.mountSyntheticDebugPen(serial: "RECONNECT01")
        let treeId = try XCTUnwrap(model.mountRegistry.currentTreeId)
        let originalToken = try XCTUnwrap(model.posixVolume.mountToken(for: treeId))

        let started = expectation(description: "transfer active")
        let release = DispatchSemaphore(value: 0)
        let lease = model.mountRegistry.acquireLease(for: treeId)
        let done = expectation(description: "transfer done")

        _ = model.transferQueue.enqueue(action: "Install", filename: "Hold.gme", title: "Hold") { _ in
            defer {
                lease.release()
                done.fulfill()
            }
            started.fulfill()
            release.wait()
            return "Done"
        }
        await fulfillment(of: [started], timeout: 5.0)

        // Foreground reconnect while transfer is active MUST reuse the healthy mount without rotating token!
        model.reconnectSavedBookmarks()
        XCTAssertEqual(model.posixVolume.mountToken(for: treeId), originalToken)
        XCTAssertFalse(model.isScanningPen)

        release.signal()
        await fulfillment(of: [done], timeout: 5.0)
        model.unmountSyntheticDebugPen()
    }

    func testStaleConfirmationTargetRejectedWhenConnectedPenChanges() async throws {
        let model = makeModel(args: ["--language", "en"])
        await model.mountSyntheticDebugPen(serial: "PEN-ALPHA-1")
        let targetA = try XCTUnwrap(model.capturePenTarget())
        let fileA = try XCTUnwrap(model.sessionState.writablePen?.files.first { $0.id == 123 })
        let profileA = try XCTUnwrap(model.sessionState.viewedProfile)
        let planA = model.currentPlan(for: profileA)

        // Swap to a different pen -> connectionEpoch and profileId change!
        await model.mountSyntheticDebugPen(serial: "PEN-BETA-2")
        XCTAssertFalse(model.isConfirmationTargetValid(targetA))

        let dummyBackup = RemovalBackup(
            directory: tempDir,
            filename: "Debug_Book.gme",
            size: 64,
            audioId: 123,
            sourceDate: nil,
            fingerprint: targetA.approvedSnapshot.fingerprint,
            sha256: String(repeating: "a", count: 64),
            savedAt: 100
        )

        XCTAssertFalse(model.removeFromPen(file: fileA, target: targetA))
        XCTAssertFalse(model.restoreBackup(dummyBackup, target: targetA))
        XCTAssertFalse(model.syncPen(plan: planA, target: targetA))
        XCTAssertFalse(model.transferSnapshot.isBusy)
        XCTAssertTrue(model.bannerIsError)

        // Inspected custom .gme bound to targetA also refuses install on Pen B.
        let staged = tempDir.appendingPathComponent("custom.gme")
        try Self.makeTestGme(productId: 500).write(to: staged)
        let gme = try GmeFormat.inspect(fileURL: staged)
        let inspected = InspectedLocalGme(
            stagedURL: staged,
            filename: "Custom.gme",
            gme: gme,
            errorMessage: nil,
            confirmationTarget: targetA
        )
        XCTAssertEqual(model.verdictForLocalGme(inspected), .penChanged)
        XCTAssertFalse(model.installInspectedLocalGme(inspected))
        XCTAssertFalse(model.transferSnapshot.isBusy)

        model.unmountSyntheticDebugPen()
    }

    private struct CatalogFixtureTransport: HttpTransport {
        let payloads: [String: Data]

        func conditionalGet(
            url: String, maxBytes: Int, allowUrl: @escaping @Sendable (String) -> Bool,
            ifModifiedSince: String?, authorization: String?, cancel: any CancellationCheck
        ) throws -> PublisherResponse {
            try cancel.checkCancelled()
            guard allowUrl(url), let bytes = payloads[url], bytes.count <= maxBytes else {
                throw HttpTransportError.unexpectedStatusCode(404)
            }
            return PublisherResponse(notModified: false, body: bytes, lastModified: nil)
        }

        func downloadToFile(
            url: String, destination: URL, expectedSize: Int64?, maxBytes: Int64,
            allowUrl: @escaping @Sendable (String) -> Bool, cancel: any CancellationCheck,
            progress: @escaping @Sendable (Int64) -> Void
        ) throws {
            throw HttpTransportError.unexpectedStatusCode(404)
        }
    }

    func testPenScanAdoptsLanguageAndLoadsItsCatalogWithNoExistingCache() async throws {
        let initial = CatalogLanguage.defaultForLocale(Locale.preferredLanguages.first)
        let penLanguage: CatalogLanguage = initial == [.fr] ? .it : .fr
        let data = try hostedCatalogData(penLanguage, files: [(248, "Seasons.gme")])
        let transport = CatalogFixtureTransport(payloads: [PublisherUrls.catalogIndexUrl(for: penLanguage): data])
        let preferences = InMemoryPreferences()
        let model = makeModel(preferences: preferences, bookmarkBridge: PathBookmarkBridge(), transport: transport)
        XCTAssertEqual(model.catalogLanguages, initial)
        XCTAssertTrue(model.libraryState.cachedCatalog.isEmpty)

        let pen = tempDir.appendingPathComponent("locale-pen", isDirectory: true)
        try FileManager.default.createDirectory(at: pen, withIntermediateDirectories: true)
        let log = Self.makeTestTiptoiLog(serial: "LANG-DEFAULT", language: penLanguage == .fr ? "FRENCH" : "ITALIA")
        try log.write(to: pen.appendingPathComponent(".tiptoi.log"))
        model.handlePickedPenFolder(pen)
        try await waitUntil { model.libraryState.catalog.first?.filename == "Seasons.gme" }
        XCTAssertEqual(model.catalogLanguages, [penLanguage])
        XCTAssertEqual(model.libraryState.activeLanguages, [penLanguage])
        XCTAssertNil(preferences.string(forKey: PenSessionStore.catalogLanguagesKey))
    }

    func testTitleDetailResolvesInactiveVariantAndSwitchesAfterBoundConfirmation() async throws {
        try writeFreshHostedCatalog(.de, files: [(274, "Musik.gme")])
        try writeFreshHostedCatalog(.fr, files: [(274, "Musique.gme")])
        let preferences = InMemoryPreferences([PenSessionStore.catalogLanguagesKey: "de_DE"])
        let model = makeModel(
            args: ["--language", "en"], preferences: preferences, bookmarkBridge: PathBookmarkBridge(),
            transport: CatalogFixtureTransport(payloads: [:])
        )
        let pen = tempDir.appendingPathComponent("language-switch-pen", isDirectory: true)
        try FileManager.default.createDirectory(at: pen, withIntermediateDirectories: true)
        let metadata = Self.makeTestTiptoiLog(serial: "LANG-SWITCH-01")
        let oldBytes = InMemoryPenVolume.gme(productId: 274, size: 128)
        let oldURL = pen.appendingPathComponent("Musik.gme")
        let newURL = pen.appendingPathComponent("Musique.gme")
        try metadata.write(to: pen.appendingPathComponent(".tiptoi.log"))
        try oldBytes.write(to: oldURL)
        model.handlePickedPenFolder(pen)
        try await waitUntil { model.capturePenTarget() != nil && !model.isScanningPen }

        let germanRoute = TitleRoute(filename: "Musik.gme", audioId: 274)
        model.libraryPath = [.title(germanRoute)]
        let german = model.resolveTitleDetail(for: germanRoute)
        XCTAssertEqual(german.languageVariants.map(\.language), [.de, .fr])
        XCTAssertEqual(german.installedLanguages, [.de])
        XCTAssertNotNil(german.matchedPenFile)
        XCTAssertNil(german.languageSwitch)
        let frenchEntry = try XCTUnwrap(german.languageVariants.first { $0.language == .fr }?.entry)
        let frenchRoute = TitleRoute(filename: frenchEntry.filename, audioId: frenchEntry.id, catalogEntry: frenchEntry)
        let french = model.resolveTitleDetail(for: frenchRoute)
        XCTAssertEqual(french.catalogLanguage, .fr)
        XCTAssertEqual(french.entry, frenchEntry)
        XCTAssertNil(french.matchedPenFile)
        XCTAssertTrue(french.hasLanguageCollision)
        XCTAssertTrue(model.needsLanguageSwitchReview(for: frenchEntry))
        XCTAssertEqual(french.installedLanguages, [.de])
        XCTAssertEqual(model.libraryState.activeLanguages, [.de])
        XCTAssertEqual(model.libraryState.catalog.map(\.filename), ["Musik.gme"])
        XCTAssertEqual(model.libraryPath, [.title(germanRoute)])
        let option = try XCTUnwrap(french.languageSwitch)
        XCTAssertEqual(option.oldLanguage, .de)
        XCTAssertEqual(option.newLanguage, .fr)
        XCTAssertEqual(option.oldFile.name, "Musik.gme")

        let foreignBytes = InMemoryPenVolume.gme(productId: 274, size: 128, payload: 7, language: "FRENCH")
        try foreignBytes.write(to: model.phone.cacheURL(for: frenchEntry))
        let staleTarget = try XCTUnwrap(model.capturePenTarget())
        model.handlePickedPenFolder(pen)
        try await waitUntil { !model.isScanningPen && model.capturePenTarget()?.connectionEpoch != staleTarget.connectionEpoch }
        model.switchBookLanguage(option, target: staleTarget)
        XCTAssertTrue(model.transferSnapshot.recent.isEmpty)
        XCTAssertEqual(try Data(contentsOf: oldURL), oldBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: newURL.path))

        let currentOption = try XCTUnwrap(model.resolveTitleDetail(for: frenchRoute).languageSwitch)
        model.switchBookLanguage(currentOption, target: try XCTUnwrap(model.capturePenTarget()))
        try await waitUntil {
            model.transferSnapshot.recent.contains { $0.actionKind == .switchLanguage } &&
                model.sessionState.viewedPen?.files.contains { $0.name == frenchEntry.filename } == true
        }
        XCTAssertEqual(model.transferSnapshot.recent.first?.state, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
        XCTAssertEqual(try Data(contentsOf: newURL), InMemoryPenVolume.gme(productId: 274, size: 128, payload: 7))
        let backup = try XCTUnwrap(model.phoneState.backups.first)
        XCTAssertEqual(try Data(contentsOf: backup.file), oldBytes)
        XCTAssertTrue(model.backupHasLanguageCollision(backup))
        XCTAssertFalse(model.restoreBackup(backup, target: try XCTUnwrap(model.capturePenTarget())))
        XCTAssertEqual(model.transferSnapshot.recent.map(\.actionKind), [.switchLanguage])
        XCTAssertEqual(try Data(contentsOf: pen.appendingPathComponent(".tiptoi.log")), metadata)
        let installed = model.resolveTitleDetail(for: frenchRoute)
        XCTAssertEqual(installed.installedLanguages, [.fr])
        XCTAssertNotNil(installed.matchedPenFile)
        XCTAssertNil(installed.languageSwitch)
    }

    /// Synthetic fake pen: a German pen switched from DE to FR for 1-to-1 book 274, then replugged
    /// with a stale `download.log` tap for 274 and only the German catalog active.
    func testSwitchedLanguageVariantShowsOneLibraryRowAndSettlesStaleTap() async throws {
        let germanName = "Wir_entdecken_die_Musik.gme"
        let frenchName = "A_la_decouverte_de_la_musique.gme"
        let dutchName = "Wij_ontdekken_de_muziek.gme"
        try writeFreshHostedCatalog(.de, files: [(274, germanName), (200, "CompA.gme"), (200, "CompB.gme")])
        try writeFreshHostedCatalog(.fr, files: [(274, frenchName), (200, "CompFr.gme")])
        try writeFreshHostedCatalog(.nl, files: [(274, dutchName)])
        let preferences = InMemoryPreferences([PenSessionStore.catalogLanguagesKey: "de_DE"])
        let model = makeModel(
            args: ["--language", "en"], preferences: preferences, bookmarkBridge: PathBookmarkBridge(),
            transport: CatalogFixtureTransport(payloads: [:])
        )
        XCTAssertEqual(model.libraryState.activeLanguages, [.de])

        let pen = tempDir.appendingPathComponent("variant-pen", isDirectory: true)
        let system = pen.appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        let metadata = Self.makeTestTiptoiLog(serial: "VARIANT-PEN-1")
        try metadata.write(to: pen.appendingPathComponent(".tiptoi.log"))
        try InMemoryPenVolume.gme(productId: 274, size: 128).write(to: pen.appendingPathComponent(germanName))
        try InMemoryPenVolume.gme(productId: 200, size: 128).write(to: pen.appendingPathComponent("CompB.gme"))
        let tapLog = Data([0x12, 0x01]) // 274, little endian
        try tapLog.write(to: system.appendingPathComponent("download.log"))
        model.handlePickedPenFolder(pen)
        try await waitUntil { model.capturePenTarget() != nil && !model.isScanningPen }

        func rows274() -> [LibraryRowItem] { model.buildLibraryRows().rows.filter { $0.audioId == 274 } }
        XCTAssertEqual(rows274().count, 1)
        XCTAssertEqual(rows274().first?.installedLanguage, .de)
        XCTAssertEqual(model.resolvedTapRequests(), [])

        // Switch DE -> FR through the real bound confirmation flow.
        let frenchEntry = try XCTUnwrap(model.libraryState.cachedCatalog.first { $0.filename == frenchName })
        let frenchRoute = TitleRoute(filename: frenchName, audioId: 274, catalogEntry: frenchEntry)
        try InMemoryPenVolume.gme(productId: 274, size: 128, payload: 7, language: "FRENCH")
            .write(to: model.phone.cacheURL(for: frenchEntry))
        let option = try XCTUnwrap(model.resolveTitleDetail(for: frenchRoute).languageSwitch)
        model.switchBookLanguage(option, target: try XCTUnwrap(model.capturePenTarget()))
        try await waitUntil {
            model.transferSnapshot.recent.contains { $0.actionKind == .switchLanguage } &&
                model.sessionState.viewedPen?.files.contains { $0.name == frenchName } == true
        }
        XCTAssertEqual(model.transferSnapshot.recent.first?.state, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pen.appendingPathComponent(germanName).path))

        // Replug: the read-only download.log still asks for 274.
        let before = try XCTUnwrap(model.capturePenTarget())
        model.handlePickedPenFolder(pen)
        try await waitForReplug(model, after: before)
        XCTAssertEqual(model.sessionState.pendingTapAudioIds, [274])
        XCTAssertEqual(model.resolvedTapRequests(), [], "Adapted French settles the stale German tap")
        XCTAssertEqual(try Data(contentsOf: system.appendingPathComponent("download.log")), tapLog)
        XCTAssertEqual(try Data(contentsOf: pen.appendingPathComponent(".tiptoi.log")), metadata)

        // Exactly one Library row: no extra French pen-file row, no extra German backup row.
        let rows = rows274()
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertTrue(row.isOnPen)
        XCTAssertFalse(row.isQueued)
        XCTAssertEqual(row.installedLanguage, .fr)
        XCTAssertEqual(row.displayLanguage, .de)
        XCTAssertEqual(row.filename, germanName)
        XCTAssertEqual(row.penFile?.name, frenchName)
        XCTAssertEqual(row.backup?.filename, germanName)
        XCTAssertEqual(Set(row.languageVariants.map(\.filename)), [germanName, frenchName, dutchName])
        XCTAssertEqual(row.route.filename, frenchName)
        let detail = model.resolveTitleDetail(for: row.route)
        XCTAssertNotNil(detail.matchedPenFile)
        XCTAssertEqual(detail.catalogLanguage, .fr)
        XCTAssertEqual(detail.installedLanguages, [.fr])
        XCTAssertNil(detail.languageSwitch)

        model.libraryFilter = .backups
        XCTAssertEqual(rows274().count, 1)
        model.libraryFilter = .onPen
        XCTAssertEqual(rows274().count, 1)
        model.libraryFilter = .all
        for query in ["entdecken", "découverte", "decouverte", "Wij ontdekken", "274"] {
            model.libraryQuery = query
            XCTAssertEqual(model.buildLibraryRows().rows.map(\.id), [row.id], query)
        }
        model.libraryQuery = ""
        let frenchFile = try XCTUnwrap(model.sessionState.viewedPen?.files.first { $0.name == frenchName }).toSavedPenFile()
        XCTAssertTrue(model.penFileMatchesSearch(frenchFile, query: "entdecken"))
        XCTAssertTrue(model.penFileMatchesSearch(frenchFile, query: "DÉCOUVERTE"))
        XCTAssertFalse(model.penFileMatchesSearch(frenchFile, query: "Seasons"))

        // Companions sharing ID 200 stay separate rows.
        XCTAssertEqual(
            Set(model.buildLibraryRows().rows.filter { $0.audioId == 200 }.map(\.filename)), ["CompA.gme", "CompB.gme"]
        )

        // Display language: French UI with DE + FR active shows French, still one row on the French file.
        model.setCatalogLanguages([.de, .fr])
        model.appLanguage = .fr
        XCTAssertEqual(rows274().count, 1)
        XCTAssertEqual(rows274().first?.displayLanguage, .fr)
        XCTAssertEqual(rows274().first?.filename, frenchName)
        XCTAssertEqual(rows274().first?.route.filename, frenchName)
        // Russian UI: the German pen's language wins; English UI, NL + FR active: catalog order.
        model.appLanguage = .ru
        XCTAssertEqual(rows274().first?.displayLanguage, .de)
        model.appLanguage = .en
        model.setCatalogLanguages([.nl, .fr])
        XCTAssertEqual(rows274().first?.displayLanguage, .fr)
        // No variant active: the copy on the pen represents the book.
        model.setCatalogLanguages([.it])
        XCTAssertEqual(rows274().count, 1)
        XCTAssertEqual(rows274().first?.displayLanguage, .fr)
        XCTAssertEqual(rows274().first?.installedLanguage, .fr)
        model.setCatalogLanguages([.de])

        // An unlisted family file reusing ID 274 is never merged into the book.
        try InMemoryPenVolume.gme(productId: 274, size: 128, payload: 9).write(to: pen.appendingPathComponent("MyBook.gme"))
        let beforeCustom = try XCTUnwrap(model.capturePenTarget())
        model.handlePickedPenFolder(pen)
        try await waitForReplug(model, after: beforeCustom)
        XCTAssertEqual(Set(rows274().map(\.filename)), [germanName, "MyBook.gme"])
        XCTAssertEqual(rows274().first { $0.filename == "MyBook.gme" }?.languageVariants, [])
        XCTAssertEqual(model.resolvedTapRequests(), [])
    }

    /// Two languages of one book copied onto the pen by hand stay visible as two rows.
    func testHandCopiedLanguageVariantsOnPenStaySeparateRows() async throws {
        let german = "Wir_entdecken_die_Musik.gme"
        let french = "A_la_decouverte_de_la_musique.gme"
        let (model, _) = try await makeVariantPenModel(serial: "VARIANT-PEN-2", files: [(german, 274), (french, 274)])
        func rows274() -> [LibraryRowItem] { model.buildLibraryRows().rows.filter { $0.audioId == 274 } }

        XCTAssertEqual(Set(rows274().map(\.filename)), [german, french])
        XCTAssertTrue(rows274().allSatisfy { $0.isOnPen && $0.languageVariants.isEmpty })
        XCTAssertEqual(Set(rows274().compactMap(\.penFile?.name)), [german, french])
        XCTAssertEqual(Set(rows274().map(\.route.filename)), [german, french])
        model.libraryFilter = .onPen
        XCTAssertEqual(Set(rows274().map(\.filename)), [german, french])
        model.libraryFilter = .all
        model.libraryQuery = "decouverte"
        XCTAssertEqual(rows274().map(\.filename), [french])
    }

    /// The Library quick action never installs or queues a language other than the queued one.
    func testQueuedOtherLanguageQuickActionOpensBookDetails() async throws {
        let (model, _) = try await makeVariantPenModel(serial: "VARIANT-PEN-3", files: [])
        let cached = model.libraryState.cachedCatalog
        let german = try XCTUnwrap(cached.first { $0.filename == "Wir_entdecken_die_Musik.gme" })
        let french = try XCTUnwrap(cached.first { $0.filename == "A_la_decouverte_de_la_musique.gme" })
        let dutch = try XCTUnwrap(cached.first { $0.filename == "Wij_ontdekken_de_muziek.gme" })
        func row() throws -> LibraryRowItem {
            let rows = model.buildLibraryRows().rows.filter { $0.audioId == 274 }
            XCTAssertEqual(rows.count, 1)
            return try XCTUnwrap(rows.first)
        }

        // Nothing queued: the shown German title is the one the quick action installs.
        var item = try row()
        XCTAssertEqual(item.displayLanguage, .de)
        XCTAssertEqual(item.catalogEntry, german)
        XCTAssertFalse(item.isQueued)
        XCTAssertFalse(model.libraryQuickActionNeedsReview(item))

        // French queued while German is shown: open Book details on French, never act on either.
        model.toggleQueueForViewedPen(entry: french, forceSelect: true)
        item = try row()
        XCTAssertTrue(item.isQueued)
        XCTAssertTrue(item.needsLanguageChoice)
        XCTAssertTrue(model.libraryQuickActionNeedsReview(item))
        XCTAssertEqual(item.catalogEntry, german)
        XCTAssertEqual(item.route.filename, french.filename)

        // French and Dutch queued: still a choice, opened on the shown language.
        model.toggleQueueForViewedPen(entry: dutch, forceSelect: true)
        item = try row()
        XCTAssertTrue(item.isQueued)
        XCTAssertTrue(model.libraryQuickActionNeedsReview(item))
        XCTAssertEqual(item.route.filename, german.filename)
        let profile = try XCTUnwrap(model.sessionState.viewedProfile)
        XCTAssertEqual(Set(model.session.targets(for: profile).map(\.filename)), [french.filename, dutch.filename])

        // Only the shown language queued: the quick action toggles that same language.
        model.toggleQueueForViewedPen(entry: french, forceSelect: false)
        model.toggleQueueForViewedPen(entry: dutch, forceSelect: false)
        model.toggleQueueForViewedPen(entry: german, forceSelect: true)
        item = try row()
        XCTAssertTrue(item.isQueued)
        XCTAssertFalse(item.needsLanguageChoice)
        XCTAssertFalse(model.libraryQuickActionNeedsReview(item))
        XCTAssertEqual(item.catalogEntry, german)
        XCTAssertEqual(item.route.filename, german.filename)
    }

    func testLanguageSwitchInterruptionShowsBackupLocationInEveryLocale() {
        let locales: [(AppLanguage, String)] = [
            (.en, "Phone storage"), (.de, "Smartphone-Speicher"),
            (.fr, "Stockage du téléphone"), (.it, "Spazio sul telefono"),
            (.nl, "Telefoonopslag"), (.ru, "Память телефона"),
        ]
        var messages = Set<String>()
        for (language, storageLabel) in locales {
            let l10n = L10n(language: language, mainBundle: Bundle(for: AppModel.self))
            for state: TransferState in [.failed, .canceled] {
                let item = TransferItem(
                    id: 1, action: "Switch audio language", actionKind: .switchLanguage,
                    filename: "Book.gme", title: "Book", state: state, stage: "Copying to pen",
                    stageInfo: TransferStageInfo(code: .languageSwitchInterruptedAfterRemoval), errorCode: .readBackHashMismatch
                )
                let message = l10n.transferRecentSubtitle(item)
                XCTAssertTrue(message.contains(storageLabel))
                messages.insert(message)
            }
        }
        XCTAssertEqual(messages.count, locales.count)
    }

    func testTitleDetailResolutionSeparatesConflictingAudioIdsAndCompanions() throws {
        let csv = """
        100,1,https://cdn.ravensburger.de/db/applications/Story.gme,Story,64
        200,1,https://cdn.ravensburger.de/db/applications/CompA.gme,CompA,64
        200,1,https://cdn.ravensburger.de/db/applications/CompB.gme,CompB,64
        """
        try writeFreshCatalogCSV(csv)

        let model = makeModel(args: ["--language", "en"])
        // Create two backups with the same filename Story.gme but different audio IDs (100 vs 555).
        let gme100 = Self.makeTestGme(productId: 100)
        let gme555 = Self.makeTestGme(productId: 555)
        let fp = String(repeating: "a", count: 64)

        let dir100 = model.phone.backups.directory.appendingPathComponent("story-100", isDirectory: true)
        let dir555 = model.phone.backups.directory.appendingPathComponent("story-555", isDirectory: true)
        try FileManager.default.createDirectory(at: dir100, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir555, withIntermediateDirectories: true)
        try gme100.write(to: dir100.appendingPathComponent("content.gme"))
        try gme555.write(to: dir555.appendingPathComponent("content.gme"))
        try RemovalBackup(directory: dir100, filename: "Story.gme", size: 64, audioId: 100, sourceDate: nil, fingerprint: fp, sha256: GmeFormat.sha256Hex(gme100), savedAt: 1000).saveManifest()
        try RemovalBackup(directory: dir555, filename: "Story.gme", size: 64, audioId: 555, sourceDate: nil, fingerprint: fp, sha256: GmeFormat.sha256Hex(gme555), savedAt: 2000, sourceKind: .customImport).saveManifest()
        model.phone.backups.load()

        let officialRes = model.resolveTitleDetail(for: TitleRoute(filename: "Story.gme", audioId: 100))
        XCTAssertEqual(officialRes.entry?.id, 100)
        XCTAssertEqual(officialRes.backup?.audioId, 100)

        let customRes = model.resolveTitleDetail(for: TitleRoute(filename: "Story.gme", audioId: 555))
        XCTAssertNil(customRes.entry, "Custom audio ID 555 must NOT resolve to catalog entry 100")
        XCTAssertEqual(customRes.backup?.audioId, 555)

        let compA = model.resolveTitleDetail(for: TitleRoute(filename: "CompA.gme", audioId: 200))
        let compB = model.resolveTitleDetail(for: TitleRoute(filename: "CompB.gme", audioId: 200))
        XCTAssertEqual(compA.entry?.filename, "CompA.gme")
        XCTAssertEqual(compB.entry?.filename, "CompB.gme")
    }

    func testLocalGmeStagedFileOwnershipAndPreCopyFilenameValidation() async throws {
        let model = makeModel(args: ["--language", "en"])

        // 1. Invalid filename is rejected BEFORE copying into phone.temporary.
        let badFile = tempDir.appendingPathComponent("NotAGme.txt")
        try Data(repeating: 0xAA, count: 128).write(to: badFile)
        model.inspectLocalGme(url: badFile)
        XCTAssertFalse(model.isInspectingLocalGme)
        XCTAssertNil(model.inspectedLocalGme?.gme)
        let tempContents = (try? FileManager.default.contentsOfDirectory(at: model.phone.temporary, includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(tempContents.isEmpty, "Invalid filename must never copy bytes into temporary storage")
        model.dismissInspectedLocalGme()

        // 2. Cancel BEFORE handoff cleans up the staged file.
        let cancelSource = tempDir.appendingPathComponent("CancelMe.gme")
        try Self.makeTestGme(productId: 401).write(to: cancelSource)
        model.inspectLocalGme(url: cancelSource)
        try await waitUntil { model.inspectedLocalGme != nil }
        let cancelStaged = try XCTUnwrap(model.inspectedLocalGme?.stagedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cancelStaged.path))
        model.dismissInspectedLocalGme()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelStaged.path))

        // 3. Offline save takes exclusive ownership: sheet dismiss does NOT race cleanup,
        //    staged file is cleaned up upon completion, and backup records customImport provenance!
        let offlineSource = tempDir.appendingPathComponent("OfflineStory.gme")
        try Self.makeTestGme(productId: 402).write(to: offlineSource)
        model.inspectLocalGme(url: offlineSource)
        try await waitUntil { model.inspectedLocalGme != nil }
        let inspectedOffline = try XCTUnwrap(model.inspectedLocalGme)
        let offlineStaged = inspectedOffline.stagedURL

        model.saveInspectedLocalGmeOffline(inspectedOffline)
        // Attempting to dismiss while saving must not abort or delete staged file prematurely.
        model.dismissInspectedLocalGme()
        try await waitUntil { !model.isSavingLocalGmeOffline && model.phoneState.backups.contains(where: { $0.filename == "OfflineStory.gme" }) }

        XCTAssertFalse(FileManager.default.fileExists(atPath: offlineStaged.path), "Offline save must clean up staged file in defer")
        XCTAssertEqual(model.phoneState.audioUsage.temporary, 0, "Staged temporary file must be removed before publishing storage usage")
        let savedBackup = try XCTUnwrap(model.phoneState.backups.first { $0.filename == "OfflineStory.gme" })
        XCTAssertTrue(savedBackup.isCustomImport)

        // 4. Pen install transfers exclusive ownership so staged file is cleaned up after install completes.
        await model.mountSyntheticDebugPen(serial: "INSTALL-OWN-1")
        let target = try XCTUnwrap(model.capturePenTarget())
        let penSource = tempDir.appendingPathComponent("InstallStory.gme")
        try Self.makeTestGme(productId: 403).write(to: penSource)
        model.inspectLocalGme(url: penSource, capturedTarget: target)
        try await waitUntil { model.inspectedLocalGme != nil }
        let inspectedPen = try XCTUnwrap(model.inspectedLocalGme)
        let penStaged = inspectedPen.stagedURL

        XCTAssertTrue(model.installInspectedLocalGme(inspectedPen))
        model.dismissInspectedLocalGme() // Must not race the admitted queue item!
        try await waitUntil { !model.transferSnapshot.isBusy && model.transferSnapshot.recent.contains(where: { $0.filename == "InstallStory.gme" }) }

        XCTAssertEqual(model.transferSnapshot.recent.first(where: { $0.filename == "InstallStory.gme" })?.state, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: penStaged.path), "Pen install queue item must clean up staged file on completion")
        model.unmountSyntheticDebugPen()
    }

    func testDemoModeBlockedDuringActiveTransferAndMonotonicObserverDropsStaleSnapshots() async throws {
        let model = makeModel(args: ["--language", "en"])

        let started = expectation(description: "transfer running")
        let release = DispatchSemaphore(value: 0)
        let done = expectation(description: "transfer finished")

        _ = model.transferQueue.enqueue(action: "Install", filename: "Busy.gme", title: "Busy") { _ in
            defer { done.fulfill() }
            started.fulfill()
            release.wait()
            return "Done"
        }
        await fulfillment(of: [started], timeout: 5.0)

        // Entering Demo mode while a real transfer is active MUST be refused!
        XCTAssertFalse(model.setDemoMode(true))
        XCTAssertFalse(model.sessionState.demoMode)
        XCTAssertTrue(model.bannerIsError)

        release.signal()
        await fulfillment(of: [done], timeout: 5.0)
        try await waitUntil { !model.transferQueue.state.value.isBusy }

        // Monotonic observer delivery: publish an older real snapshot from a background thread,
        // then synchronously flip to Demo mode on the main thread -> stale async delivery MUST NOT overwrite Demo!
        let sessionRef = model.session
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                sessionRef.clearConnection()
                continuation.resume()
            }
        }
        XCTAssertTrue(model.setDemoMode(true))
        XCTAssertTrue(model.sessionState.demoMode)

        // Drain MainActor queue so any queued background observer Task runs.
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.sessionState.demoMode, "Stale background observer snapshot must never overwrite newer Demo state")
    }

    func testFailedTransferShowsErrorBannerEvenWhenQueueIsIdle() async throws {
        let model = makeModel(args: ["--language", "en"])
        XCTAssertNil(model.bannerMessage)

        let failure = PosixVolumeError.posixFailure(operation: "fsync", code: EIO)
        let id = model.transferQueue.enqueue(action: "Install", filename: "Failed.gme", title: "Failed") { _ in
            throw failure
        }

        try await waitUntil { model.transferSnapshot.recent.first?.id == id }
        let item = try XCTUnwrap(model.transferSnapshot.recent.first)
        XCTAssertFalse(model.transferSnapshot.isBusy)
        XCTAssertEqual(item.state, .failed)
        XCTAssertEqual(model.bannerMessage, failure.localizedDescription)
        XCTAssertTrue(model.bannerIsError)
    }

    func testCompletedManualTransferShowsSuccessBannerWithoutReplayingHistory() async throws {
        let model = makeModel(args: ["--language", "en"])
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "manual transfer running")
        let id = model.transferQueue.enqueue(action: "Install", filename: "Story.gme", title: "Story") { _ in
            started.fulfill()
            release.wait()
            return "Installed Story.gme"
        }
        await fulfillment(of: [started], timeout: 5.0)
        XCTAssertNil(model.bannerMessage)
        release.signal()

        try await waitUntil { model.transferSnapshot.recent.first?.id == id }
        let item = try XCTUnwrap(model.transferSnapshot.recent.first)
        XCTAssertFalse(model.transferSnapshot.isBusy)
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(model.bannerMessage, model.l10n.transferRecentSubtitle(item))
        XCTAssertFalse(model.bannerIsError)

        model.dismissBanner()
        let automaticID = model.transferQueue.enqueue(
            action: "Install", filename: "Automatic.gme", title: "Automatic", automatic: true
        ) { _ in
            "Installed Automatic.gme"
        }

        try await waitUntil { model.transferSnapshot.recent.first?.id == automaticID }
        XCTAssertEqual(model.transferSnapshot.recent.first?.state, .completed)
        XCTAssertNil(model.bannerMessage)
    }

    func testTransferMessagesUpdateLiveOnLanguageSwitch() {
        let appBundle = Bundle(for: AppModel.self)
        let en = L10n(language: .en, mainBundle: appBundle)
        let de = L10n(language: .de, mainBundle: appBundle)
        let fr = L10n(language: .fr, mainBundle: appBundle)
        let it = L10n(language: .it, mainBundle: appBundle)

        let runningItem = TransferItem(
            id: 1,
            action: "Install",
            actionKind: .install,
            filename: "Book.gme",
            title: "Book",
            state: .running,
            stage: PenStorageStage.copyingToPen,
            stageInfo: TransferStageInfo(code: .copyingToPen, stepIndex: 1, stepTotal: 2)
        )
        XCTAssertEqual(en.transferAction(runningItem), en.s("task_install"))
        XCTAssertEqual(de.transferAction(runningItem), de.s("task_install"))
        XCTAssertNotEqual(en.transferStage(runningItem), de.transferStage(runningItem))
        XCTAssertTrue(de.transferStage(runningItem).hasPrefix("1/2 · "))
        XCTAssertEqual(fr.transferStage(runningItem), "1/2 · " + fr.s("msg_copying_to_pen"))
        XCTAssertEqual(it.transferStage(runningItem), "1/2 · " + it.s("msg_copying_to_pen"))

        let failedItem = TransferItem(
            id: 2,
            action: "Restore",
            actionKind: .restore,
            filename: "Custom.gme",
            title: "Custom",
            state: .failed,
            stage: "Preparing",
            error: "English fallback",
            errorCode: .customProductIdInUse(id: 555, existingName: "Existing.gme")
        )
        XCTAssertEqual(en.transferRecentSubtitle(failedItem), en.f("error_custom_product_in_use", 555, "Existing.gme"))
        XCTAssertEqual(de.transferRecentSubtitle(failedItem), de.f("error_custom_product_in_use", 555, "Existing.gme"))
        XCTAssertNotEqual(en.transferRecentSubtitle(failedItem), de.transferRecentSubtitle(failedItem))
    }

    // MARK: - M4 Slice 3.3 Follow-Up Review Regression Tests

    func testSameFolderRepickEndsOldScopeBeforeResolvingAndMountingReplacement() async throws {
        let volume = OSAllocatedUnfairLock<PosixPenVolume?>(initialState: nil)
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let bridge = PathBookmarkBridge { event in
            let mounted = volume.withLock { $0 }?.mountedTreeIds.isEmpty == false
            events.withLock { $0.append("\(event):\(mounted ? "mounted" : "unmounted")") }
        }
        let model = makeModel(args: ["--language", "en"], bookmarkBridge: bridge)
        let posixVolume = model.posixVolume
        volume.withLock { $0 = posixVolume }
        defer { model.mountRegistry.retire() }

        let penDir = tempDir.appendingPathComponent("picked-pen", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: "REPICK-PEN-1").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        model.handlePickedPenFolder(penDir)
        try await waitUntil { model.sessionState.writablePen != nil && !model.isScanningPen }
        let oldTree = try XCTUnwrap(model.mountRegistry.currentTreeId)
        let oldToken = try XCTUnwrap(model.posixVolume.mountToken(for: oldTree))
        XCTAssertEqual(events.withLock { $0 }, ["resolve:unmounted", "start:unmounted"])
        events.withLock { $0.removeAll() }

        let sameFolder = penDir.appendingPathComponent(".", isDirectory: true)
        let lease = model.mountRegistry.acquireLease(for: oldTree)
        model.handlePickedPenFolder(sameFolder)
        try await waitUntil { !model.isScanningPen }
        XCTAssertEqual(model.connectErrorMessage, model.l10n.s("app_wait_for_transfer"))
        XCTAssertEqual(model.posixVolume.mountToken(for: oldTree), oldToken)
        XCTAssertTrue(events.withLock { $0.isEmpty })
        lease.release()

        model.handlePickedPenFolder(sameFolder)
        try await waitUntil {
            guard let treeId = model.sessionState.writablePen?.treeId else { return false }
            return treeId != oldTree && !model.isScanningPen
        }
        let newTree = try XCTUnwrap(model.mountRegistry.currentTreeId)
        XCTAssertEqual(events.withLock { $0 }, ["stop:unmounted", "resolve:unmounted", "start:unmounted"])
        XCTAssertEqual(model.posixVolume.mountedTreeIds, [newTree])
        XCTAssertTrue(model.posixVolume.isMountHealthy(treeId: newTree, expectedURL: penDir))
    }

    func testForegroundRevocationClearsConnectionAndAllowsBookmarkReconnect() async throws {
        let model = makeModel(args: ["--language", "en"], bookmarkBridge: PathBookmarkBridge())
        let penDir = tempDir.appendingPathComponent("usb-pen", isDirectory: true)
        let log = Self.makeTestTiptoiLog(serial: "REVOKED-PEN-1")
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try log.write(to: penDir.appendingPathComponent(".tiptoi.log"))
        let saved = try model.bookmarks.saveBookmark(for: penDir)
        model.reconnectSavedBookmarks()
        try await waitUntil { model.sessionState.writablePen != nil && !model.isScanningPen }
        let originalToken = try XCTUnwrap(model.posixVolume.mountToken(for: saved.id))

        try FileManager.default.removeItem(at: penDir)
        try await waitUntil {
            model.sessionState.pen == nil && model.mountRegistry.currentTreeId == nil && !model.isScanningPen
        }
        XCTAssertNil(model.posixVolume.mountToken(for: saved.id))

        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try log.write(to: penDir.appendingPathComponent(".tiptoi.log"))
        model.reconnectSavedBookmarks()
        try await waitUntil { model.sessionState.writablePen != nil && !model.isScanningPen }
        XCTAssertNotEqual(model.posixVolume.mountToken(for: saved.id), originalToken)
        model.mountRegistry.retire()
    }

    func testTransferPreflightRecoversStaleMountBeforeEnqueuingRemoval() async throws {
        let model = makeModel(args: ["--language", "en"], bookmarkBridge: PathBookmarkBridge())
        let penDir = tempDir.appendingPathComponent("usb-pen", isDirectory: true)
        let oldDir = tempDir.appendingPathComponent("usb-pen-old", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: "PREFLIGHT-PEN-1").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        try Self.makeTestGme(productId: 123).write(to: penDir.appendingPathComponent("Book.gme"))
        _ = try model.bookmarks.saveBookmark(for: penDir)
        model.reconnectSavedBookmarks()
        try await waitUntil { model.sessionState.writablePen != nil && !model.isScanningPen }
        let target = try XCTUnwrap(model.capturePenTarget())
        let file = try XCTUnwrap(target.approvedSnapshot.files.first)

        // A moved root gets no delete/revoke event. Transfer preflight must still catch it.
        try FileManager.default.moveItem(at: penDir, to: oldDir)
        try FileManager.default.copyItem(at: oldDir, to: penDir)
        XCTAssertFalse(model.removeFromPen(file: file, target: target))
        try await waitUntil {
            model.sessionState.connectionEpoch != target.connectionEpoch && !model.isScanningPen
        }
        XCTAssertTrue(model.transferQueue.state.value.recent.isEmpty)
        XCTAssertFalse(model.transferQueue.state.value.isBusy)
        XCTAssertFalse(model.isConfirmationTargetValid(target))
        XCTAssertEqual(model.sessionState.writablePen?.files.first?.name, file.name)
        model.mountRegistry.retire()
    }

    func testDeferredReconnectRetriesWhenPhoneOnlyTransferQueueDrains() async throws {
        let model = makeModel(args: ["--language", "en"], bookmarkBridge: PathBookmarkBridge())

        let penDir = tempDir.appendingPathComponent("usb-pen-reconnect", isDirectory: true)
        let movedOldDir = tempDir.appendingPathComponent("usb-pen-old", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: "DEFER-PEN-1").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        try Self.makeTestGme(productId: 123).write(to: penDir.appendingPathComponent("Book.gme"))

        let saved = try model.bookmarks.saveBookmark(for: penDir, id: "bookmark-defer-1", displayName: "tiptoi")
        model.reconnectSavedBookmarks()
        try await waitUntil { model.sessionState.writablePen != nil && !model.isScanningPen }

        let initialToken = try XCTUnwrap(model.posixVolume.mountToken(for: saved.id))
        let initialEpoch = model.sessionState.connectionEpoch

        // Make the active mount unhealthy by moving the pinned directory aside and recreating a fresh
        // valid pen directory at the exact same bookmark path (simulating USB unplug/replug).
        try FileManager.default.moveItem(at: penDir, to: movedOldDir)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: "DEFER-PEN-1").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        try Self.makeTestGme(productId: 123).write(to: penDir.appendingPathComponent("Book.gme"))
        XCTAssertFalse(model.posixVolume.isMountHealthy(treeId: saved.id))

        // Start a phone-only (non-mount-leased!) transfer on TransferQueue.
        let started = expectation(description: "phone-only transfer running")
        let release = DispatchSemaphore(value: 0)
        _ = model.transferQueue.enqueue(action: "Download", actionKind: .download, filename: "PhoneOnly.gme", title: "Phone Only") { _ in
            started.fulfill()
            release.wait()
            return "Saved offline"
        }
        await fulfillment(of: [started], timeout: 5.0)
        XCTAssertFalse(model.mountRegistry.hasActiveTransfers(), "Phone-only transfer must not hold a mount lease")

        // Trigger reconnect while unhealthy mount + phone-only transfer active -> must defer!
        model.reconnectSavedBookmarks()
        XCTAssertEqual(model.posixVolume.mountToken(for: saved.id), initialToken)
        XCTAssertFalse(model.isScanningPen)

        // Release the phone-only transfer -> TransferQueue idle notification MUST trigger deferred reconnect!
        release.signal()
        try await waitUntil {
            !model.transferSnapshot.isBusy &&
                !model.isScanningPen &&
                model.posixVolume.mountToken(for: saved.id) != initialToken &&
                model.posixVolume.isMountHealthy(treeId: saved.id, expectedURL: penDir)
        }
        XCTAssertGreaterThan(model.sessionState.connectionEpoch, initialEpoch, "Fresh remount of same pen must bump connectionEpoch")
        model.mountRegistry.retire()
    }

    func testLocalGmePickerDismissalPreservesCapturedPenTargetAndSamePenRemountInvalidatesIt() async throws {
        let model = makeModel(args: ["--language", "en"])
        await model.mountSyntheticDebugPen(serial: "PICKER-PEN-1")
        let initialEpoch = model.sessionState.connectionEpoch

        let customURL = tempDir.appendingPathComponent("MyCustom.gme")
        try Self.makeTestGme(productId: 505).write(to: customURL)

        // 1. Open picker -> captures pen target.
        model.beginLocalGmeImport()
        XCTAssertTrue(model.showLocalGmeImporter)

        // 2. Simulate SwiftUI .fileImporter sequence: isPresented flips to false BEFORE onCompletion runs!
        model.showLocalGmeImporter = false
        model.handleLocalGmePickerResult(.success([customURL]))

        try await waitUntil { model.inspectedLocalGme != nil }
        let inspected = try XCTUnwrap(model.inspectedLocalGme)
        let capturedTarget = try XCTUnwrap(inspected.confirmationTarget, "Captured pen target must survive picker dismissal into onCompletion")
        XCTAssertEqual(capturedTarget.connectionEpoch, initialEpoch)
        XCTAssertEqual(model.verdictForLocalGme(inspected), .readyToInstall)

        // 3. Freshly remount the EXACT SAME pen (same serial, same treeId, same fingerprint) ->
        //    connectionEpoch MUST bump and invalidate the previously captured confirmation target!
        await model.mountSyntheticDebugPen(serial: "PICKER-PEN-1")
        XCTAssertGreaterThan(model.sessionState.connectionEpoch, initialEpoch)
        XCTAssertFalse(model.isConfirmationTargetValid(capturedTarget))
        XCTAssertEqual(model.verdictForLocalGme(inspected), .penChanged)
        XCTAssertFalse(model.installInspectedLocalGme(inspected))
        XCTAssertFalse(model.transferSnapshot.isBusy)

        model.dismissInspectedLocalGme()
        model.unmountSyntheticDebugPen()
    }

    func testCorruptNilAudioIdPenFileDoesNotBindToOfficialCatalogActions() throws {
        let officialBytes = Self.makeTestGme(productId: 100)
        let csv = "100,1,https://cdn.ravensburger.de/db/applications/Story.gme,Story,\(officialBytes.count)\n"
        try writeFreshCatalogCSV(csv)

        let model = makeModel(args: ["--language", "en"])
        let officialEntry = try XCTUnwrap(model.library.catalogEntry(filename: "Story.gme", id: 100))

        // Seed BOTH a cached official download AND an official backup for Story.gme (id 100).
        try officialBytes.write(to: model.phone.cacheURL(for: officialEntry))
        let officialBackupDir = model.phone.backups.directory.appendingPathComponent("official-story-100", isDirectory: true)
        try FileManager.default.createDirectory(at: officialBackupDir, withIntermediateDirectories: true)
        try officialBytes.write(to: officialBackupDir.appendingPathComponent("content.gme"))
        try RemovalBackup(
            directory: officialBackupDir,
            filename: "Story.gme",
            size: Int64(officialBytes.count),
            audioId: 100,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: GmeFormat.sha256Hex(officialBytes),
            savedAt: 1000
        ).saveManifest()
        model.phone.backups.load()

        // Create a real pen directory containing a CORRUPT Story.gme (unreadable GME header -> id == nil).
        let penDir = tempDir.appendingPathComponent("corrupt-pen", isDirectory: true)
        try FileManager.default.createDirectory(at: penDir, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: "CORRUPT-PEN-1").write(to: penDir.appendingPathComponent(".tiptoi.log"))
        try Data("not-a-valid-gme-header".utf8).write(to: penDir.appendingPathComponent("Story.gme"))

        _ = model.mountRegistry.activate(treeId: "corrupt-pen", url: penDir, access: nil)
        let snapshot = try model.storage.scanPen(treeId: "corrupt-pen", details: true)
        _ = try model.session.record(snapshot: snapshot, select: true, mountToken: model.posixVolume.mountToken(for: "corrupt-pen"))

        let corruptPenFile = try XCTUnwrap(model.sessionState.writablePen?.files.first { $0.name == "Story.gme" })
        XCTAssertNil(corruptPenFile.id)
        XCTAssertEqual(corruptPenFile.problem, "unreadable_header")

        // Resolving the corrupt pen file (audioId == nil) MUST NOT bind to the official Story.gme (id 100)
        // catalog entry, official download, or official backup!
        let corruptDetail = model.resolveTitleDetail(for: TitleRoute(filename: "Story.gme", audioId: nil))
        XCTAssertNil(corruptDetail.entry, "Unreadable audioId == nil file must never bind to filename-only catalog entry")
        XCTAssertNil(corruptDetail.resolvedAudioId)
        XCTAssertFalse(corruptDetail.isDownloaded)
        XCTAssertNil(corruptDetail.backup)
        XCTAssertFalse(corruptDetail.isQueued)
        XCTAssertEqual(corruptDetail.livePenFile?.docId, corruptPenFile.docId)

        // Conversely, the official title (audioId == 100) MUST NOT bind to the corrupt pen file's remove action!
        let officialDetail = model.resolveTitleDetail(for: TitleRoute(filename: "Story.gme", audioId: 100))
        XCTAssertEqual(officialDetail.entry?.id, 100)
        XCTAssertNil(officialDetail.matchedPenFile)
        XCTAssertNil(officialDetail.livePenFile)
        XCTAssertTrue(officialDetail.isDownloaded)
        XCTAssertEqual(officialDetail.backup?.audioId, 100)

        model.mountRegistry.retire()
    }

    func testDemoModeBlockedDuringPhoneCleanupAndQueuedCleanupAbortsInDemoMode() async throws {
        let model = makeModel(args: ["--language", "en"])
        let gmeBytes = Self.makeTestGme(productId: 250)
        let entry = CatalogEntry(
            id: 250,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/Cleanup.gme",
            filename: "Cleanup.gme",
            size: Int64(gmeBytes.count)
        )

        func seedPhoneFiles() throws -> (download: URL, backupFile: URL) {
            let dl = model.phone.cacheURL(for: entry)
            try gmeBytes.write(to: dl)
            let bDir = model.phone.backups.directory.appendingPathComponent("cleanup-b1", isDirectory: true)
            try FileManager.default.createDirectory(at: bDir, withIntermediateDirectories: true)
            let bFile = bDir.appendingPathComponent("content.gme")
            try gmeBytes.write(to: bFile)
            try RemovalBackup(
                directory: bDir,
                filename: "Cleanup.gme",
                size: Int64(gmeBytes.count),
                audioId: 250,
                sourceDate: nil,
                fingerprint: String(repeating: "a", count: 64),
                sha256: GmeFormat.sha256Hex(gmeBytes),
                savedAt: 1000
            ).saveManifest()
            model.phone.load()
            return (dl, bFile)
        }

        // 1. Entering Demo mode MUST be rejected while a phone cleanup operation is pending/in flight.
        _ = try seedPhoneFiles()
        let hold1 = DispatchSemaphore(value: 0)
        let entered1 = expectation(description: "bgQueue held 1")
        model.bgQueue.async {
            entered1.fulfill()
            hold1.wait()
        }
        await fulfillment(of: [entered1], timeout: 5.0)

        model.clearAllPhoneAudio()
        XCTAssertEqual(model.activePhoneStorageOperations, 1)
        XCTAssertTrue(model.hasActiveRealOperations)
        XCTAssertFalse(model.setDemoMode(true), "Demo entry must be blocked while real phone cleanup is in flight")
        XCTAssertFalse(model.sessionState.demoMode)

        hold1.signal()
        try await waitUntil { model.activePhoneStorageOperations == 0 }
        XCTAssertFalse(model.hasActiveRealOperations)
        XCTAssertTrue(model.setDemoMode(true))
        XCTAssertTrue(model.setDemoMode(false))

        // 2. If Demo mode becomes active before a queued phone cleanup executes on bgQueue,
        //    the queued cleanup MUST abort under session.withNonDemoGuard and leave all real files untouched!
        let (dl2, bFile2) = try seedPhoneFiles()
        let hold2 = DispatchSemaphore(value: 0)
        let entered2 = expectation(description: "bgQueue held 2")
        model.bgQueue.async {
            entered2.fulfill()
            hold2.wait()
        }
        await fulfillment(of: [entered2], timeout: 5.0)

        model.clearAllPhoneAudio()
        XCTAssertEqual(model.activePhoneStorageOperations, 1)

        // Force authoritative Demo state active while clearAllPhoneAudio is queued behind hold2.
        model.session.setDemo(true)
        hold2.signal()

        try await waitUntil { model.activePhoneStorageOperations == 0 }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dl2.path), "Queued phone cleanup must not delete downloads once Demo mode is active")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bFile2.path), "Queued phone cleanup must not delete backups once Demo mode is active")
    }

    // MARK: - Helpers

    /// Waits for a finished rescan with a live, writable target on a strictly newer connection epoch.
    private func waitForReplug(_ model: AppModel, after previous: PenConfirmationTarget) async throws {
        try await waitUntil {
            guard !model.isScanningPen, let target = model.capturePenTarget() else { return false }
            return target.connectionEpoch > previous.connectionEpoch
        }
        let target = try XCTUnwrap(model.capturePenTarget())
        XCTAssertGreaterThan(target.connectionEpoch, previous.connectionEpoch)
    }

    /// German-only active catalog with French and Dutch cached for book 274, and a German pen
    /// holding `files` (name -> audio ID), scanned through the real picker path.
    private func makeVariantPenModel(
        serial: String, files: [(String, Int)]
    ) async throws -> (model: AppModel, pen: URL) {
        try writeFreshHostedCatalog(.de, files: [(274, "Wir_entdecken_die_Musik.gme")])
        try writeFreshHostedCatalog(.fr, files: [(274, "A_la_decouverte_de_la_musique.gme")])
        try writeFreshHostedCatalog(.nl, files: [(274, "Wij_ontdekken_de_muziek.gme")])
        let model = makeModel(
            args: ["--language", "en"],
            preferences: InMemoryPreferences([PenSessionStore.catalogLanguagesKey: "de_DE"]),
            bookmarkBridge: PathBookmarkBridge(),
            transport: CatalogFixtureTransport(payloads: [:])
        )
        let pen = tempDir.appendingPathComponent("pen-\(serial)", isDirectory: true)
        try FileManager.default.createDirectory(at: pen, withIntermediateDirectories: true)
        try Self.makeTestTiptoiLog(serial: serial).write(to: pen.appendingPathComponent(".tiptoi.log"))
        for (name, id) in files {
            try InMemoryPenVolume.gme(productId: id, size: 128).write(to: pen.appendingPathComponent(name))
        }
        model.handlePickedPenFolder(pen)
        try await waitUntil { model.capturePenTarget() != nil && !model.isScanningPen }
        return (model, pen)
    }

    private func waitUntil(timeout: TimeInterval = 5.0, condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    func testCanceledTransferSubtitleUsesPastTenseAcrossAllLocales() {
        let canceledItem = TransferItem(
            id: 42,
            action: "Put on pen",
            actionKind: .install,
            filename: "Weltatlas.gme",
            title: "Weltatlas",
            state: .canceled,
            stage: "Canceled",
            stageInfo: TransferStageInfo(code: .canceled)
        )
        for lang in [AppLanguage.en, .de, .fr, .it, .nl, .ru] {
            let l10n = L10n(language: lang)
            let subtitle = l10n.transferRecentSubtitle(canceledItem)
            let stage = l10n.transferStage(canceledItem)
            let cancelVerb = l10n.s("ios_cancel_transfer")
            XCTAssertEqual(subtitle, l10n.s("ui_transfer_canceled"))
            XCTAssertEqual(stage, l10n.s("ui_transfer_canceled"))
            XCTAssertNotEqual(subtitle, cancelVerb, "Canceled outcome must not reuse the action verb '\(cancelVerb)' in \(lang.rawValue)")
        }
    }

    private static func makeTestTiptoiLog(serial: String, language: String = "GERMAN") -> Data {
        var bytes = Data(repeating: 0, count: 64)
        let sData = Data(serial.utf8.prefix(16))
        bytes.replaceSubrange(0..<sData.count, with: sData)
        let fw = Data("V4.00".utf8)
        bytes.replaceSubrange(16..<(16 + fw.count), with: fw)
        let lang = Data(language.utf8)
        bytes.replaceSubrange(32..<(32 + lang.count), with: lang)
        return bytes
    }

    private static func makeTestGme(productId: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[8] = 0x8b
        bytes[9] = 0x23
        let pid = UInt32(productId)
        bytes[20] = UInt8(pid & 0xFF)
        bytes[21] = UInt8((pid >> 8) & 0xFF)
        bytes[22] = UInt8((pid >> 16) & 0xFF)
        bytes[23] = UInt8((pid >> 24) & 0xFF)
        var sum: UInt32 = 0
        for i in 0..<(bytes.count - 4) {
            sum = sum &+ UInt32(bytes[i])
        }
        let tail = bytes.count - 4
        bytes[tail] = UInt8(sum & 0xFF)
        bytes[tail + 1] = UInt8((sum >> 8) & 0xFF)
        bytes[tail + 2] = UInt8((sum >> 16) & 0xFF)
        bytes[tail + 3] = UInt8((sum >> 24) & 0xFF)
        return Data(bytes)
    }
}
