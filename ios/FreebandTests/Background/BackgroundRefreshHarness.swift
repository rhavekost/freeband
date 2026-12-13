import Foundation
@testable import Freeband

// Port of ios/tests/background-refresh/main.swift: BackgroundRefreshPolicy.isEnabled against a
// UserDefaults suite of its own. Conditions and messages are the upstream program's, unchanged. Only
// the runner plumbing differs:
//   - the program's top-level code is `BackgroundRefreshHarness.run()`.
//   - upstream's `precondition` (which would crash the app hosting the tests) records a failure
//     instead and counts a pass otherwise; the program printed nothing but one success line (dropped).
//   - the `defer` that removed the suite runs at the end of `run()`, as upstream's did at exit.
//
// The counters below are file-scope state: this file has exactly one test that calls `run()`, so
// nothing else touches them while it runs. Keep it that way.

fileprivate var passed = 0
fileprivate var failures: [String] = []

/// Upstream's `precondition(condition, message)`, recording the failure instead of trapping.
fileprivate func require(_ condition: Bool, _ message: @autoclosure () -> String) {
    if condition { passed += 1 } else { failures.append(message()) }
}

enum BackgroundRefreshHarness {
    /// Runs every check once and reports the passed count and the text of each failure.
    static func run() -> HarnessResult {
        passed = 0
        failures = []

        let suite = "dev.freeband.tests.background-refresh." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        require(BackgroundRefreshPolicy.isEnabled(defaults), "existing installs must default to enabled")
        defaults.set(false, forKey: BackgroundRefreshPolicy.key)
        require(!BackgroundRefreshPolicy.isEnabled(defaults), "explicit opt-out must be respected")
        defaults.set(true, forKey: BackgroundRefreshPolicy.key)
        require(BackgroundRefreshPolicy.isEnabled(defaults), "re-enabling must work")
        return HarnessResult(passed: passed, failures: failures)
    }
}
