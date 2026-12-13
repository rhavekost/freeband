import Foundation
import SwiftData
import Testing
@testable import Freeband

/// Stores written by older releases open under the current schema without losing a row.
///
/// `Fixtures/migration/` holds one SwiftData store per old release (`store-v0.5.2.sqlite`,
/// `store-v0.5.3.sqlite`) and `expected-counts.json`, the rows per model that each store was made with.
/// `scripts/make-migration-fixtures.sh` writes all three (the counts come from `sqlite3`, not from this
/// file), because an old schema cannot be compiled next to the current models and an iOS test cannot run
/// a compiler. The full three-step migration (old store, migrate, reopen) stays in `make harness`.
@MainActor
@Suite struct MigrationTests {
    /// Row counts per model name, per release, from `expected-counts.json`.
    private static func expectedCounts() throws -> [String: [String: Int]] {
        let data = try Data(contentsOf: Fixtures.url("Fixtures/migration/expected-counts.json"))
        return try JSONDecoder().decode([String: [String: Int]].self, from: data)
    }

    /// How many rows the store holds of the model called `name`.
    private static func count(_ name: String, in context: ModelContext) throws -> Int {
        let model = try #require(AppSession.models.first { String(describing: $0) == name }, "unknown model \(name)")
        return try rowCount(of: model, in: context)
    }

    private static func rowCount<T: PersistentModel>(of type: T.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<T>())
    }

    /// A copy of a fixture store in a directory of its own, so opening it (SwiftData writes to a store
    /// it opens) never changes the bundled fixture.
    private static func copyOfFixture(_ version: String) throws -> (url: URL, directory: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("freeband-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("store.sqlite")
        try FileManager.default.copyItem(at: Fixtures.url("Fixtures/migration/store-\(version).sqlite"), to: url)
        return (url, directory)
    }

    @Test(arguments: ["v0.5.2", "v0.5.3"])
    func migratedRowCountsMatch(version: String) throws {
        let expected = try #require(Self.expectedCounts()[version], "no expected counts for \(version)")
        #expect(expected["Band"] == 1, "the fixture has no band; was it generated?")
        let (url, directory) = try Self.copyOfFixture(version)
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = try ModelContainer(for: Schema(AppSession.models), configurations: ModelConfiguration(url: url))
        let context = container.mainContext

        for (model, rows) in expected.sorted(by: { $0.key < $1.key }) {
            #expect(try Self.count(model, in: context) == rows, "\(version): \(model) rows after the migration")
        }
        // A model the old release did not have starts empty.
        for model in AppSession.models.map({ String(describing: $0) }) where expected[model] == nil {
            #expect(try Self.count(model, in: context) == 0, "\(version): \(model) is new and starts empty")
        }

        // Upstream's post-migration checks (ios/tests/health-export/migration/main.swift): the band is
        // kept, and the Health export namespace the old release never had is empty.
        let bands = try context.fetch(FetchDescriptor<Band>())
        #expect(bands.count == 1)
        #expect(bands.first?.name == "Migration Test")
        #expect(bands.first?.healthExportNamespace == nil)
    }
}
