import XCTest

@MainActor
final class PenLibraryAppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func tapElement(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func scrollUp(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.77))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
    }

    func testCaptureAppStoreScreenshots() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipIf(environment["TIPTOI_CAPTURE_SCREENSHOTS"] != "1", "App Store capture is opt-in")
        let language = try XCTUnwrap(environment["TIPTOI_SCREENSHOT_LOCALE"])
        XCTAssertTrue(["en", "de", "fr", "it", "nl", "ru"].contains(language))
        let path = try XCTUnwrap(environment["TIPTOI_SCREENSHOT_DIR"])
        XCTAssertTrue(path.hasPrefix("/tmp/"))
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--reset-state", "--language", language, "--usb-connector", "usbc", "--theme", "light"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        // The compact iPhone layout exposes a UITabBar. On iPad, SwiftUI puts
        // the same tabs in the top navigation chrome, outside that query.
        let tabLabels = try XCTUnwrap([
            "en": ["Pen", "Library", "More"],
            "de": ["Stift", "Bibliothek", "Mehr"],
            "fr": ["Stylet", "Bibliothèque", "Plus"],
            "it": ["Penna", "Libreria", "Altro"],
            "nl": ["Pen", "Bibliotheek", "Meer"],
            "ru": ["Ручка", "Библиотека", "Ещё"],
        ][language])

        func tab(_ index: Int) {
            let button = tabBar.exists ? tabBar.buttons.element(boundBy: index) : app.buttons[tabLabels[index]].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), "Missing tab \(tabLabels[index]): \(app.debugDescription)")
            tapElement(button)
        }

        func capture(_ name: String, whenReady element: XCUIElement) throws {
            XCTAssertTrue(element.waitForExistence(timeout: 8), "Screen did not load for \(name)")
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: output.appendingPathComponent(name))
        }

        func reveal(_ element: XCUIElement, scroll: () -> Void) {
            for _ in 0..<5 {
                if element.isHittable && (!tabBar.exists || !element.frame.intersects(tabBar.frame)) { break }
                scroll()
            }
            XCTAssertTrue(element.isHittable)
        }

        let connect = app.buttons["pen.welcome.connectButton"]
        XCTAssertTrue(connect.waitForExistence(timeout: 8))
        tapElement(connect)
        try capture("01-connect.png", whenReady: app.buttons["connect.openFilesPickerButton"])

        tab(2)
        let demo = app.switches["more.demoToggle"]
        reveal(demo) { scrollUp(app) }
        demo.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let banner = app.buttons["demo.exitButton"]
        XCTAssertTrue(banner.waitForExistence(timeout: 8))

        tab(1)
        let sample = app.descendants(matching: .any)["library.card.Sample_music.gme"].firstMatch
        try capture("02-library.png", whenReady: sample)
        tapElement(sample)
        try capture("03-title.png", whenReady: app.buttons["titleDetail.putOnPenButton"])

        tab(0)
        try capture("04-pen.png", whenReady: app.descendants(matching: .any)["pen.hero.storageGlance"].firstMatch)

        tab(2)
        let theme = app.segmentedControls["more.themePicker"]
        reveal(theme) { app.swipeDown() }
        tapElement(theme.buttons.element(boundBy: 2))
        tab(1)
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if app.staticTexts["titleDetail.title"].exists {
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            tapElement(back)
        }
        try capture("05-dark.png", whenReady: sample)
    }

    func testConnectWizardAdaptsToUsbConnector() {
        let app = XCUIApplication()
        let cases = [
            ("lightning", "Connect the pen with an Apple Lightning", "This accessory requires too much power"),
            ("usbc", "Connect the pen directly with a USB-C data cable", "can draw too much power on its own"),
            ("unknown", "For Lightning, use an Apple Lightning", "On USB-C, use a direct data cable"),
        ]

        for (connector, instructions, troubleshooting) in cases {
            app.launchArguments = [
                "--reset-state", "--language", "en", "--usb-connector", connector, "--battery-state", "unknown",
            ]
            app.launch()

            let connectButton = app.buttons["pen.welcome.connectButton"]
            XCTAssertTrue(connectButton.waitForExistence(timeout: 8))
            tapElement(connectButton)
            XCTAssertTrue(app.staticTexts.containing(
                NSPredicate(format: "label BEGINSWITH %@", instructions)
            ).firstMatch.waitForExistence(timeout: 5))

            let cableHelp = app.descendants(matching: .any)["connect.cableHelp"].firstMatch
            XCTAssertTrue(cableHelp.exists)
            tapElement(cableHelp)
            XCTAssertTrue(app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", troubleshooting)
            ).firstMatch.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testLightningPowerGuidanceKeepsFilesPickerEnabled() {
        let app = XCUIApplication()
        let cases: [(connector: String, batteryState: String, statusPrefix: String?)] = [
            ("lightning", "unplugged", "No external power detected yet."),
            ("lightning", "connected", "Your iPhone is charging."),
            ("lightning", "unknown", nil),
            ("usbc", "unplugged", nil),
        ]

        for (connector, batteryState, statusPrefix) in cases {
            let scenario = "\(connector), \(batteryState)"
            app.launchArguments = [
                "--reset-state", "--language", "en", "--usb-connector", connector, "--battery-state", batteryState,
            ]
            app.launch()

            let connectButton = app.buttons["pen.welcome.connectButton"]
            XCTAssertTrue(connectButton.waitForExistence(timeout: 8), scenario)
            tapElement(connectButton)

            let picker = app.buttons["connect.openFilesPickerButton"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5), scenario)

            let status = app.descendants(matching: .any)["connect.lightningPowerStatus"].firstMatch
            if let statusPrefix {
                XCTAssertTrue(status.waitForExistence(timeout: 5), scenario)
                XCTAssertTrue(status.label.hasPrefix(statusPrefix), scenario)
            } else {
                XCTAssertFalse(status.exists, scenario)
            }

            XCTAssertTrue(picker.isEnabled, scenario)
            app.terminate()
        }
    }

    func testMoreLanguageAdaptationTogglePersistsAcrossLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-state", "--language", "en"]
        app.launch()

        func showToggle() -> XCUIElement {
            let more = app.tabBars.buttons["More"]
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            tapElement(more)
            let toggle = app.switches["more.adaptForeignLanguageAudio"]
            let tabBar = app.tabBars.firstMatch
            for _ in 0..<3 where !toggle.isHittable || toggle.frame.maxY > tabBar.frame.minY { scrollUp(app) }
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            return toggle
        }

        let toggle = showToggle()
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.terminate()

        app.launchArguments = ["--language", "en"]
        app.launch()
        let restored = showToggle()
        XCTAssertEqual(restored.value as? String, "0")
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(restored.value as? String, "1")
    }

    func testLaunchThreeTabsDemoBrowseThemeAndLiveLanguageSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-state", "--language", "en", "--theme", "light"]
        app.launch()

        // 1. Verify initial Pen welcome screen & 3-tab shell
        let demoButton = app.buttons["pen.welcome.demoButton"]
        XCTAssertTrue(demoButton.waitForExistence(timeout: 8), "Expected Pen welcome Demo button")

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        XCTAssertEqual(tabBar.buttons.count, 3)

        // 2. Enter Demo mode from Pen tab and verify Demo banner + multi-pen switcher pill
        tapElement(demoButton)
        XCTAssertTrue(app.otherElements["demo.banner"].waitForExistence(timeout: 5) || app.buttons["demo.exitButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pen.switcherPill"].waitForExistence(timeout: 5))

        // 3. Switch to Library tab, toggle Grid/List, search, and open a Title Detail
        tapElement(tabBar.buttons.element(boundBy: 1))
        let layoutToggle = app.buttons["library.layoutToggle"]
        XCTAssertTrue(layoutToggle.waitForExistence(timeout: 5))
        tapElement(layoutToggle)

        let searchField = app.textFields["library.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        tapElement(searchField)
        searchField.typeText("901")

        let sampleCard = app.descendants(matching: .any)["library.row.Sample_forest.gme"].firstMatch
        XCTAssertTrue(sampleCard.waitForExistence(timeout: 5))
        tapElement(sampleCard)

        let detailTitle = app.staticTexts["titleDetail.title"]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 5))

        // 4. Switch to More and reveal the catalog and appearance controls.
        tapElement(tabBar.buttons.element(boundBy: 2))
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        let themePicker = app.segmentedControls["more.themePicker"]
        if !themePicker.exists || themePicker.frame.maxY > tabBar.frame.minY {
            scrollUp(app)
        }
        XCTAssertTrue(themePicker.waitForExistence(timeout: 5))

        let catalogRow = app.buttons["more.catalogLanguagesRow"]
        XCTAssertTrue(catalogRow.waitForExistence(timeout: 5))
        tapElement(catalogRow)
        let catalogDone = app.buttons["catalogLang.done"]
        XCTAssertTrue(catalogDone.waitForExistence(timeout: 5))
        for locale in ["DE", "FR", "IT", "NL", "RU"] {
            let row = app.buttons["catalogLang.row.\(locale)"]
            XCTAssertTrue(row.exists, "Expected \(locale) in the initial catalog sheet")
            XCTAssertLessThanOrEqual(row.frame.maxY, app.frame.maxY, "Expected all of \(locale) to be visible")
        }
        tapElement(catalogDone)

        // Toggle the appearance and switch the app language live.
        tapElement(themePicker.buttons.element(boundBy: 2)) // Dark
        tapElement(themePicker.buttons.element(boundBy: 1)) // Light

        let appLangRow = app.buttons["more.appLanguageRow"]
        XCTAssertTrue(appLangRow.waitForExistence(timeout: 5))
        tapElement(appLangRow)

        let italianOption = app.buttons["appLanguage.option.it"]
        XCTAssertTrue(italianOption.waitForExistence(timeout: 5))
        tapElement(italianOption)

        // Live language switch updates tab bar label to Italian ("Penna") immediately without restart
        XCTAssertTrue(tabBar.buttons["Penna"].waitForExistence(timeout: 5))

        // Switch back to English and verify Help & About loads
        tapElement(app.buttons["more.appLanguageRow"])
        let englishOption = app.buttons["appLanguage.option.en"]
        XCTAssertTrue(englishOption.waitForExistence(timeout: 5))
        tapElement(englishOption)
        XCTAssertTrue(tabBar.buttons["Pen"].waitForExistence(timeout: 5))

        let helpRow = app.buttons["more.helpAboutRow"]
        if !helpRow.exists || helpRow.frame.maxY > tabBar.frame.minY {
            scrollUp(app)
        }
        XCTAssertTrue(helpRow.waitForExistence(timeout: 5))
        tapElement(helpRow)
        XCTAssertTrue(app.descendants(matching: .any)["help.licensesDisclosure"].waitForExistence(timeout: 5))
    }
}
