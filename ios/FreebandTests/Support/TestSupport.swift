import Foundation
import SwiftData
@testable import Freeband

private final class BundleToken {}

/// A store in memory with every `@Model` type of the app (`AppSession.models`).
func inMemoryContainer() throws -> ModelContainer {
    try ModelContainer(
        for: Schema(AppSession.models),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
}

/// A `UserDefaults` suite of its own for one test, so tests neither share state nor touch the app's
/// defaults. The suite is named `freeband.tests.<test>.<UUID>` and starts empty; the UUID keeps every
/// call apart, so a leftover file from an earlier run never leaks into a test.
func isolatedDefaults(_ test: String = #function) -> UserDefaults {
    let name = "freeband.tests.\(test).\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// Files bundled with the test target, addressed by their path relative to the bundle's resources,
/// for example `activity/fixtures/synthetic.json`.
enum Fixtures {
    static func url(_ relativePath: String) -> URL {
        Bundle(for: BundleToken.self).resourceURL!.appendingPathComponent(relativePath)
    }
}
