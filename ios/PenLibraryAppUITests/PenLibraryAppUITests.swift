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

        // 4. Switch to More tab, toggle Dark theme, switch App Language live to Italiano & Deutsch
        tapElement(tabBar.buttons.element(boundBy: 2))
        let themePicker = app.segmentedControls["more.themePicker"]
        XCTAssertTrue(themePicker.waitForExistence(timeout: 5))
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
        if !helpRow.exists {
            app.swipeUp()
        }
        XCTAssertTrue(helpRow.waitForExistence(timeout: 5))
        tapElement(helpRow)
        XCTAssertTrue(app.descendants(matching: .any)["help.licensesDisclosure"].waitForExistence(timeout: 5))
    }
}
