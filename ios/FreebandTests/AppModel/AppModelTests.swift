import Combine
import Foundation
import SwiftData
import Testing
@testable import Freeband

/// `AppModel` (see `AppModelRig`) against what the band hands it: the Clear-the-band setting, keys, activity
/// files on their way to ingest and Health export, and a long history.
@MainActor
@Suite struct AppModelTests {
    private static let key = AppModelRig.key
    private static let otherKey = AppModelRig.otherKey
    private static let mac = AppModelRig.mac

    private typealias Rig = AppModelRig
    private static func eventually(_ seconds: Double = 20, _ condition: () throws -> Bool) async throws -> Bool {
        try await AppModelRig.eventually(seconds, condition)
    }

    // MARK: - clear the band after a sync

    /// What the stored copy of the file the band asks about looks like.
    enum StoredCopy: Sendable {
        case parsed, pending, failed, missing
    }

    struct AcknowledgeCase: CustomStringConvertible, Sendable {
        let clearBandAfterSync: Bool
        let copy: StoredCopy
        let acknowledge: Bool
        var description: String { "clear=\(clearBandAfterSync), \(copy) -> \(acknowledge)" }
    }

    nonisolated static let acknowledgeCases = [
        AcknowledgeCase(clearBandAfterSync: false, copy: .parsed, acknowledge: false),
        AcknowledgeCase(clearBandAfterSync: true, copy: .parsed, acknowledge: true),
        AcknowledgeCase(clearBandAfterSync: true, copy: .pending, acknowledge: false),
        AcknowledgeCase(clearBandAfterSync: true, copy: .failed, acknowledge: false),
        AcknowledgeCase(clearBandAfterSync: true, copy: .missing, acknowledge: false),
    ]

    @Test(arguments: acknowledgeCases)
    func canAcknowledgeRequiresClearSettingAndParsedBlob(_ row: AcknowledgeCase) async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.defaults.set(row.clearBandAfterSync, forKey: AppModel.clearBandKey)

        let file = try ActivityFixtureFiles.data("daily details v4")
        let id = try #require(ActivityFileID(file.prefix(7)))
        switch row.copy {
        case .parsed:
            try rig.receive(file, from: band)
            #expect(try await Self.eventually { try rig.blob(band, file)?.parseStatus == ParseStatus.parsed.rawValue })
        case .pending:
            try ActivityFixtureFiles.store(file, band: band.id, in: rig.context)
        case .failed:
            // A file whose closing CRC is wrong: stored as it came, then parsed to a failure.
            var bad = file
            bad[bad.count - 1] ^= 0xFF
            try rig.receive(bad, from: band)
            #expect(try await Self.eventually { try rig.blob(band, bad)?.parseStatus == ParseStatus.crc.rawValue })
        case .missing:
            break
        }

        #expect(rig.link.canAcknowledge?(band.id, id.hex) == row.acknowledge)
    }

    // MARK: - settings and keys

    @Test func defaultsAreIsolated() async throws {
        let standardBefore = UserDefaults.standard.object(forKey: AppModel.clearBandKey)
        let monitoringBefore = UserDefaults.standard.dictionary(forKey: "monitoring") as? [String: Data]
        let rig = try await Rig()

        rig.defaults.set(true, forKey: AppModel.clearBandKey)
        rig.model.monitoring = ["band.1": Data([1, 2, 3])]

        #expect(rig.defaults.bool(forKey: AppModel.clearBandKey))
        #expect(rig.defaults.dictionary(forKey: "monitoring")?["band.1"] as? Data == Data([1, 2, 3]))
        #expect(UserDefaults.standard.object(forKey: AppModel.clearBandKey) as? Bool == standardBefore as? Bool)
        #expect(UserDefaults.standard.dictionary(forKey: "monitoring") as? [String: Data] == monitoringBefore)
    }

    @Test func identifiedBandStoresKeyInVault() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.vault.setBandKeys([Self.key, Self.otherKey], for: band.id)

        // The second key is the one that logged in: it moves to the front, and the band's name settles.
        rig.link.onIdentified?(band.id, 1, "Xiaomi Smart Band 10 Pro 5E6F")

        #expect(rig.vault.bandKeys(band.id) == [Self.otherKey, Self.key])
        #expect(band.name == "Xiaomi Smart Band 10 Pro 5E6F")
    }

    @Test func firstKeyWorkingLeavesTheVaultAlone() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.vault.setBandKeys([Self.key, Self.otherKey], for: band.id)

        rig.link.onIdentified?(band.id, 0, nil)

        #expect(rig.vault.bandKeys(band.id) == [Self.key, Self.otherKey])
    }

    @Test func addingKeysStoresThemInTheVaultAndAddsOneBandPerMAC() async throws {
        let rig = try await Rig()
        let keys = [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: Self.mac, hex: Self.key),
                    BandKey(name: "Xiaomi Smart Band 10 Pro 5E6F", mac: Self.mac, hex: Self.otherKey)]

        let added = rig.model.add(keys: keys)

        #expect(added.bands.count == 1)
        #expect(!added.hadRefusal)
        let band = try #require(added.bands.first)
        #expect(band.name.localizedCaseInsensitiveContains("pro"))
        #expect(rig.vault.bandKeys(band.id) == [Self.key, Self.otherKey])
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
    }

    @Test func failedVaultWriteIsSurfaced() async throws {
        let rig = try await Rig()
        rig.vault.failWrites = true

        let added = rig.model.add(keys: [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: Self.mac, hex: Self.key)])

        #expect(added.bands.isEmpty, "a band whose key was not saved is not added")
        #expect(added.refusedWrites == 1)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 0)
        #expect(rig.vault.stored.isEmpty)
        #expect(rig.link.log.lines.contains { $0.hasSuffix(AppModel.keySaveFailure) })
    }

    /// The key import reports a refused write when the keychain gives out part way: the onboarding step shows
    /// its keychain error from `hadRefusal`, stays on its screen, and Continue tries again.
    @Test func importReportsARefusedWriteWhenTheKeychainGivesOutPartWay() async throws {
        let rig = try await Rig()
        let keys = [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: Self.mac, hex: Self.key),
                    BandKey(name: "Xiaomi Smart Band 10 AB12", mac: "AA:BB:CC:DD:AB:12", hex: Self.otherKey)]
        rig.vault.allowedWrites = 1

        let added = rig.model.add(keys: keys)

        #expect(BandKey.groupedByBand(keys).count == 2)
        #expect(added.hadRefusal)
        #expect(added.refusedWrites == 1, "the second band's key was refused")
        #expect(added.bands.count == 1)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(rig.vault.bandKeys(try #require(added.bands.first).id) == [Self.key])

        // Continue is pressed again: the first band is matched, the second is added.
        rig.vault.allowedWrites = nil
        let again = rig.model.add(keys: keys)
        #expect(!again.hadRefusal)
        #expect(again.bands.count == 2)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 2)
    }

    /// A key group with a MAC and one without, under the same name, are two groups but one band (`add` matches
    /// by name when either side has no MAC). Every write succeeds, so nothing is refused; counting bands against
    /// groups used to report a keychain error here, and Continue repeated it.
    @Test func aMACGroupAndAMACLessGroupWithOneNameFoldIntoOneBandWithoutARefusal() async throws {
        let rig = try await Rig()
        let keys = [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: Self.mac, hex: Self.key),
                    BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: nil, hex: Self.otherKey)]
        #expect(BandKey.groupedByBand(keys).count == 2)

        let added = rig.model.add(keys: keys)

        #expect(!added.hadRefusal)
        #expect(added.refusedWrites == 0)
        #expect(added.bands.count == 1)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(rig.vault.bandKeys(try #require(added.bands.first).id) == [Self.key, Self.otherKey])
        #expect(!rig.link.log.lines.contains { $0.hasSuffix(AppModel.keySaveFailure) })
    }

    @Test func refusedKeyWriteWhenAddingToAKnownBandDeletesItsKeysAsTheKeychainDoes() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        rig.vault.setBandKeys([Self.key], for: band.id)
        rig.vault.failWrites = true

        let added = rig.model.add(keys: [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: Self.mac, hex: Self.otherKey)])

        #expect(added.bands.isEmpty)
        #expect(added.hadRefusal)
        #expect(rig.vault.bandKeys(band.id).isEmpty, "Vault.set deletes the old item before it adds the new one")
        #expect(rig.link.log.lines.contains { $0.hasSuffix(AppModel.keySaveFailure) })
    }

    @Test func refusedKeyWriteWhenIdentifiedIsLoggedAndTheKeychainHasDroppedTheKeys() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.vault.setBandKeys([Self.key, Self.otherKey], for: band.id)
        rig.vault.failWrites = true

        rig.link.onIdentified?(band.id, 1, nil)

        #expect(rig.vault.bandKeys(band.id).isEmpty, "Vault.set deletes the old item before it adds the new one")
        #expect(rig.link.log.lines.contains { $0.hasSuffix(AppModel.keySaveFailure) })
    }

    @Test func duplicateBandsStayApartWhileTheirKeysCantBeSavedAndMergeAfterwards() async throws {
        let rig = try await Rig()
        let first = rig.addBand()
        let second = Band(name: "Xiaomi Smart Band 10 Pro 5E6F", mac: Self.mac)
        second.addedAt = first.addedAt.addingTimeInterval(60)
        rig.context.insert(second)
        let namespace = UUID()
        second.healthExportNamespace = namespace
        rig.vault.setBandKeys([Self.key], for: first.id)
        rig.vault.setBandKeys([Self.otherKey], for: second.id)

        // The merge writes the keeper's keys first. Refused, nothing about either band has changed: the
        // namespaces are not shared, the rows stay, the duplicate keeps its key. The keeper's own key went
        // with the refused write, as in the Keychain.
        rig.vault.failWrites = true
        rig.model.mergeDuplicateBands()
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 2)
        #expect(first.healthExportNamespace == nil, "the keeper did not take the duplicate's export namespace")
        #expect(second.healthExportNamespace == namespace)
        #expect(rig.vault.bandKeys(first.id).isEmpty)
        #expect(rig.vault.bandKeys(second.id) == [Self.otherKey])
        #expect(rig.link.log.lines.contains { $0.hasSuffix(AppModel.keySaveFailure) })

        // The next launch merges them: the duplicate's key moves to the keeper, which takes the namespace.
        rig.vault.failWrites = false
        rig.model.mergeDuplicateBands()
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(first.healthExportNamespace == namespace)
        #expect(rig.vault.bandKeys(first.id) == [Self.otherKey])
        #expect(rig.vault.bandKeys(second.id).isEmpty)
    }

    // MARK: - activity files to ingest to export

    @Test func activityFileFlowsToIngestAndExport() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        rig.model.healthExport.resume()
        await rig.model.healthExport.enable()
        #expect(rig.model.healthExport.enabled)
        await rig.model.healthExport.waitUntilIdle()  // the first run finds nothing to write
        #expect(rig.writer.saved.isEmpty)

        // A run is a rising edge of the service's `busy`: count them from here on.
        var runs = 0
        let counting = rig.model.healthExport.$busy.removeDuplicates().sink { if $0 { runs += 1 } }
        defer { counting.cancel() }

        let names = AppModelRig.fileNames
        for name in names { try rig.receive(ActivityFixtureFiles.data(name), from: band) }
        #expect(try rig.context.fetchCount(FetchDescriptor<ActivityBlob>()) == names.count, "every file is stored as it arrives")

        #expect(try await Self.eventually { !rig.writer.saved.isEmpty })
        await rig.model.healthExport.waitUntilIdle()

        let blobs = try rig.context.fetch(FetchDescriptor<ActivityBlob>())
        #expect(blobs.allSatisfy { $0.parseStatus == ParseStatus.parsed.rawValue })
        #expect(try rig.context.fetchCount(FetchDescriptor<MinuteDay>()) > 0, "the minute day was ingested")
        #expect(try rig.context.fetchCount(FetchDescriptor<SleepRecord>()) > 0, "the night was ingested")

        #expect(runs == 1, "four files arriving together make one export run, not one each")
        let written = rig.writer.saved
        #expect(!written.isEmpty, "the ingested history reached the writer")
        #expect(Set(written.map(\.sample.identifier)).count == written.count, "no sample is written twice")
        let ledger = try rig.context.fetch(FetchDescriptor<HealthExportLedgerRow>())
        #expect(ledger.count == written.count)

        // Nothing changed since: asking again writes nothing.
        let batches = rig.writer.savedBatches.count
        rig.model.healthExport.schedule(onlyIfChanged: true)
        await rig.model.healthExport.waitUntilIdle()
        #expect(rig.writer.savedBatches.count == batches)
        #expect(runs == 1, "and no run was started for it")
    }

    // MARK: - background run

    /// Processing a long history, the work a background run leaves for the app: every stored file is
    /// parsed again (`reparseAll`, the same `ActivityIngest` pass a sync's files go through) and the last 90
    /// days are scored (`rescoreAll`). The sync itself needs a band, so it is not part of it.
    /// The BGTask path (`backgroundSync` with a band) waits for the BandLink seam (phase 5).
    @Test func reparsingNinetyDaysFinishesWithinBudget() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        let names = AppModelRig.fileNames
        let originals = try names.map { try ActivityFixtureFiles.data($0) }
        let today = Date()
        for back in 1 ... 90 {
            let day = today.addingTimeInterval(-Double(back) * 86_400)
            for original in originals {
                try ActivityFixtureFiles.store(ActivityFixtureFiles.shifted(original, toDayOf: day), band: band.id, in: rig.context)
            }
        }
        #expect(try rig.context.fetchCount(FetchDescriptor<ActivityBlob>()) == 90 * names.count)

        let elapsed = await ContinuousClock().measure { await rig.model.reparseAll() }

        #expect(elapsed < .seconds(25), "took \(elapsed)")
        #expect(try rig.context.fetch(FetchDescriptor<ActivityBlob>()).allSatisfy { $0.parseStatus == ParseStatus.parsed.rawValue })
        #expect(try rig.context.fetchCount(FetchDescriptor<MinuteDay>()) >= 60)
        #expect(try rig.context.fetchCount(FetchDescriptor<DailyScore>()) >= 60)
    }
}
