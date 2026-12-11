import Foundation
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

    private func makeModel(args: [String] = []) -> AppModel {
        let model = AppModel(
            storageRoot: tempDir,
            preferences: InMemoryPreferences(),
            transport: SecureHttpTransport(),
            executionHooks: NoopTransferExecutionHooks(),
            bookmarkBridge: FoundationBookmarkBridge(),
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
        XCTAssertEqual(en.plural("catalog_feeds_unavailable_1_s_2_d", "French", 1), "Publisher catalog not available yet: French.")
        XCTAssertEqual(en.plural("catalog_feeds_unavailable_1_s_2_d", "French, Italian", 2), "2 publisher catalogs not available yet: French, Italian.")
    }

    func testFreshInstallDefaults() {
        let model = makeModel()
        XCTAssertEqual(model.phoneState.audioRetention, .transferOnly)
        XCTAssertEqual(model.themePreference, .system)
        XCTAssertEqual(model.catalogLanguages, [.de])
        XCTAssertTrue(model.libraryGridLayout)
        XCTAssertFalse(model.sessionState.demoMode)
        XCTAssertTrue(model.sessionState.knownProfiles.isEmpty)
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

    func testSyntheticDebugPenPreservesProtectedFileAndSafetyInvariants() {
        let model = makeModel(args: ["--language", "en"])
        model.mountSyntheticDebugPen(serial: "TESTPEN9876")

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

        let hooks = UIKitExecutionHooks(driver: driver)
        let workerDone = expectation(description: "worker transitions complete without deadlock")
        let queue = TransferQueue(
            executionHooks: hooks,
            onActiveChanged: { running, _ in
                if !running {
                    workerDone.fulfill()
                }
            }
        )

        // Repeatedly enqueue from the main thread while the worker thread drains transitions.
        // Previously calling DispatchQueue.main.sync from the worker deadlocked here.
        for i in 1...8 {
            _ = queue.enqueue(action: "Install", filename: "Book\(i).gme", title: "Book \(i)") { task in
                task.progress(stage: PenStorageStage.copyingToPen, percent: 50)
                return "Done"
            }
        }

        await fulfillment(of: [workerDone], timeout: 5.0)
        // Drain main queue so all async UIKit lifecycle callbacks execute.
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))

        let snap1 = recorded.snapshot()
        XCTAssertEqual(snap1.idleStates.last, false, "Final idle-timer state must converge monotonically to false")
        XCTAssertEqual(Set(snap1.begun), Set(snap1.ended), "Every started UIBackgroundTaskIdentifier must be ended with zero leaks")
        XCTAssertEqual(snap1.begun.count, snap1.ended.count)

        // Rapid early-end before main queue runs beginBackgroundTask must never leak a task identifier.
        let handle = hooks.beginBackgroundExecution(name: "ephemeral") {}
        hooks.endBackgroundExecution(handle)
        try? await Task.sleep(for: .milliseconds(50))

        let snap2 = recorded.snapshot()
        XCTAssertEqual(snap2.begun.count, snap2.ended.count)
    }

    func testForegroundReconnectReusesHealthyMountDuringActiveTransfer() async throws {
        let model = makeModel(args: ["--language", "en"])
        model.mountSyntheticDebugPen(serial: "RECONNECT01")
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

    func testStaleConfirmationTargetRejectedWhenConnectedPenChanges() throws {
        let model = makeModel(args: ["--language", "en"])
        model.mountSyntheticDebugPen(serial: "PEN-ALPHA-1")
        let targetA = try XCTUnwrap(model.capturePenTarget())
        let fileA = try XCTUnwrap(model.sessionState.writablePen?.files.first { $0.id == 123 })
        let profileA = try XCTUnwrap(model.sessionState.viewedProfile)
        let planA = model.currentPlan(for: profileA)

        // Swap to a different pen -> connectionEpoch and profileId change!
        model.mountSyntheticDebugPen(serial: "PEN-BETA-2")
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

    func testTitleDetailResolutionSeparatesConflictingAudioIdsAndCompanions() throws {
        let csv = """
        100,1,https://cdn.ravensburger.de/db/applications/Story.gme,Story,64
        200,1,https://cdn.ravensburger.de/db/applications/CompA.gme,CompA,64
        200,1,https://cdn.ravensburger.de/db/applications/CompB.gme,CompB,64
        """
        try Data(csv.utf8).write(to: tempDir.appendingPathComponent("catalog.csv"))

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
        let savedBackup = try XCTUnwrap(model.phoneState.backups.first { $0.filename == "OfflineStory.gme" })
        XCTAssertTrue(savedBackup.isCustomImport)

        // 4. Pen install transfers exclusive ownership so staged file is cleaned up after install completes.
        model.mountSyntheticDebugPen(serial: "INSTALL-OWN-1")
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

    // MARK: - Helpers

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
