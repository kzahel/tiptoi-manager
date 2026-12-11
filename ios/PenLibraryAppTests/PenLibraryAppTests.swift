import Foundation
@testable import PenLibraryApp
import PenLibraryCore
import XCTest

@MainActor
final class PenLibraryAppTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pen-app-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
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

    func testBundledThirdPartyNoticesReadableOffline() {
        let model = makeModel()
        let notices = model.loadThirdPartyNotices()
        XCTAssertFalse(notices.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(notices.contains("Pen Library") || notices.contains("MIT") || notices.contains("License"))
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
}
