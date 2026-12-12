import XCTest

/// Placeholder so the UI test bundle has a source; the real UI flows come with the UI-test task.
/// `-freeband-uitest` tells the app it is not a unit-test host, so it starts normally.
final class LaunchTests: XCTestCase {
    @MainActor
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launchArguments += ["-freeband-uitest"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }
}
