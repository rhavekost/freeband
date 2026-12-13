import XCTest

/// Smoke tests in demo mode: the app starts with seeded data and each main screen draws.
/// Elements are found by their visible text, in English: the simulator's language is forced with
/// `-AppleLanguages (en)` so a Turkish simulator finds the same labels.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 10

    @MainActor
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-freeband-demo", "full", "-freeband-uitest", "-AppleLanguages", "(en)"]
        app.launch()
    }

    /// The three score cards each carry a value ("96 of 100, Good"), which the tab bar buttons of
    /// the same names do not, so a card with a score is told apart from a tab.
    @MainActor
    func testTodayShowsScores() {
        for score in ["Sleep", "Recovery", "Strain"] {
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value CONTAINS ' of '", score)).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: timeout), "\(score) score card is missing from Today")
        }
    }

    /// The chart is labelled "Hypnogram" and only draws when the night has stage segments; each
    /// segment is a child element that names its stage.
    @MainActor
    func testSleepScreenShowsHypnogram() {
        app.tabBars.buttons["Sleep"].tap()
        let hypnogram = app.otherElements["Hypnogram"]
        XCTAssertTrue(hypnogram.waitForExistence(timeout: timeout), "the hypnogram did not draw")
        let deep = hypnogram.otherElements.matching(NSPredicate(format: "label CONTAINS 'Deep'")).firstMatch
        XCTAssertTrue(deep.exists, "the hypnogram has no deep-sleep segment")
    }

    /// "Every metric" is the last section of Trends: it only appears once the charts have loaded.
    @MainActor
    func testTrendsScreenLoads() {
        app.tabBars.buttons["Trends"].tap()
        XCTAssertTrue(app.navigationBars["Trends"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["Every metric"].waitForExistence(timeout: timeout), "the Trends charts did not load")
    }

    @MainActor
    func testSettingsOpens() {
        openSettings()
        XCTAssertTrue(app.navigationBars["Freeband settings"].waitForExistence(timeout: timeout))
    }

    @MainActor
    func testAppleHealthShowsDemoUnavailableMessage() {
        openSettings()
        let row = app.buttons["Apple Health"]
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "Settings has no Apple Health row")
        row.tap()
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: timeout))
        let message = app.staticTexts["Apple Health is unavailable on this device or with demo data."]
        XCTAssertTrue(message.waitForExistence(timeout: timeout), "the demo-mode unavailable message is missing")
    }

    /// Band tab, then "Freeband settings", as a user gets there.
    @MainActor
    private func openSettings() {
        app.tabBars.buttons["Band"].tap()
        let settings = app.buttons["Freeband settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: timeout), "the Band tab has no settings row")
        settings.tap()
    }
}
