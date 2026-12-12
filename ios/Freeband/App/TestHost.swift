import Foundation

/// True when the app process is only the host for the unit-test bundle (`xcodebuild test` loads the
/// bundle into the app). The launch then must not create the real store, the Bluetooth manager or
/// the background-refresh registration; the tests build what they need themselves. UI tests pass
/// `-freeband-uitest` and get the app as normal.
enum TestHost {
    static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            && !ProcessInfo.processInfo.arguments.contains("-freeband-uitest")
    }
}
