import Foundation
import SwiftData
import Testing
@testable import Freeband

/// An `AppModel` with every outside dependency swapped: an in-memory store, a `UserDefaults` suite of its
/// own, a dictionary for the Keychain, a fake HealthKit writer and a `BandLink` that never starts Bluetooth.
/// The band's callbacks (`link.onIdentified`, `link.onActivityFile`, ...) are driven directly, as `BandLink` would.
@MainActor
struct AppModelRig {
    nonisolated static let key = "00112233445566778899aabbccddeeff"
    nonisolated static let otherKey = "ffeeddccbbaa99887766554433221100"
    nonisolated static let mac = "AA:BB:CC:DD:5E:6F"
    /// One file of each kind the band sends daily; a day of history is these four.
    nonisolated static let fileNames = ["daily details v4", "sleep details v5 (SUMMARY)", "daily summary v5 ending", "manual samples v2"]

    let container: ModelContainer  // the context is only valid while its container lives
    let defaults: UserDefaults
    let vault = InMemoryVault()
    let writer = FakeHealthKitWriter()
    let model: AppModel
    var context: ModelContext { container.mainContext }
    var link: BandLink { model.link }

    init(test: String = #function) async throws {
        #expect(!DemoData.isActive)
        container = try inMemoryContainer()
        defaults = isolatedDefaults(test)
        model = AppModel(context: container.mainContext, defaults: defaults, vault: vault,
                         healthWriter: writer, link: BandLink(restoresState: false))
        // The model starts a launch pass of its own; let it finish so it can't parse what a test stores.
        await Task.yield()
        while model.ingestBusy { try await Task.sleep(for: .milliseconds(20)) }
    }

    @discardableResult
    func addBand(name: String = "Band 10 Pro", mac: String = AppModelRig.mac) -> Band {
        let band = Band(name: name, mac: mac)
        context.insert(band)
        return band
    }

    /// The band sends `file`, as `BandLink` hands over a fetched activity file.
    func receive(_ file: Data, from band: Band) throws {
        let id = try #require(ActivityFileID(file.prefix(7)))
        link.onActivityFile?(band.id, id, file)
    }

    func blob(_ band: Band, _ file: Data) throws -> ActivityBlob? {
        let hex = try #require(ActivityFileID(file.prefix(7))).hex
        return try context.fetch(FetchDescriptor<ActivityBlob>()).first { $0.bandID == band.id && $0.fileID == hex }
    }

    /// Every diagnostics line so far.
    var logText: String { link.log.lines.joined(separator: "\n") }

    /// Polls `condition` every 20 ms until it holds; false after `seconds`.
    static func eventually(_ seconds: Double = 20, _ condition: () throws -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if try condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try condition()
    }
}
