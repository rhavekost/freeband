import Foundation
import SwiftData
import Testing
@testable import Freeband

/// `HealthExportService` against an in-memory store and a `FakeHealthKitWriter`: what reaches HealthKit,
/// what the ledger records, and what is never written twice. The history is two nights of sleep (with the
/// heart rate and oxygen readings inside them), a minute day, a daily summary and manual readings, all
/// built from the synthetic activity fixtures. Nothing here touches `HKHealthStore`.
@MainActor
@Suite struct HealthExportServiceTests {
    // MARK: - Fixtures

    /// Night A is 2025-10-14 (UTC), night B 2026-10-13; the minute day is 2025-10-13, the summary 2026-10-12.
    private static let nightA = "sleep details v5 (SUMMARY)"
    private static let files = ["daily details v4", nightA, "sleep details v6 (Band 10 Pro",
                                "daily summary v5 ending", "manual samples v2"]

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-14 00:00 up to 2025-10-15 00:00 UTC: night A's sleep, heart rate and oxygen start inside it,
    /// and nothing else in the history does.
    private static var nightAWindow: Range<Date> {
        let start = utc.date(from: DateComponents(year: 2025, month: 10, day: 14))!
        return start ..< start.addingTimeInterval(86_400)
    }

    /// Night A with its second stage turned into a stage Health has no sample for (not asleep: its sample
    /// goes away) and its third stage from REM to light (its sample is written again). The stage bytes are
    /// 94, 96, 98, ... of this file; the high nibble is the stage.
    private static func changedNightA() throws -> Data {
        let original = try ActivityFixtureFiles.data(nightA)
        let notSleep = ActivityFixtureFiles.patched(original, at: 96, to: 0x40)
        return ActivityFixtureFiles.patched(notSleep, at: 98, to: 0x10)
    }

    /// The stages the parser reads from a sleep file.
    private static func stages(of file: Data) -> [StageKind] {
        let parsed = ActivityParser.parse(file)
        guard let id = parsed.fileID, IngestMapper.status(of: parsed) == .parsed else { return [] }
        return IngestMapper.map(parsed, fileHex: id.hex).sleeps.first?.segments.map(\.stage) ?? []
    }

    /// One band with its files ingested, a service on a fake writer, and the store they share.
    @MainActor private struct Rig {
        let container: ModelContainer  // the context is only valid while its container lives
        let context: ModelContext
        let band: Band
        let writer = FakeHealthKitWriter()
        let service: HealthExportService

        init(demo: Bool = false) async throws {
            // The service is also unavailable while the app's demo mode is on; a leak from another test
            // would show up here, not as a puzzling empty export.
            #expect(!DemoData.isActive)
            container = try inMemoryContainer()
            context = container.mainContext
            band = Band(name: "Band 10 Pro", mac: "AA:BB:CC:DD:5E:6F")
            context.insert(band)
            for name in HealthExportServiceTests.files {
                try ActivityFixtureFiles.store(ActivityFixtureFiles.data(name), band: band.id, in: context)
            }
            _ = await ActivityIngest(context: context).ingestPending()
            service = HealthExportService(context: context, demo: demo, writer: writer)
        }

        /// Turns export on and waits for the first run to finish.
        func exportAll() async {
            await service.enable()
            await service.waitUntilIdle()
        }

        /// Asks for another export and waits for it.
        func resync() async {
            service.schedule()
            await service.waitUntilIdle()
        }

        /// The band sends `file` again, and it is parsed.
        func receive(_ file: Data) async throws {
            try ActivityFixtureFiles.store(file, band: band.id, in: context)
            _ = await ActivityIngest(context: context).ingestPending()
        }

        func ledger() throws -> [LedgerLine] {
            try context.fetch(FetchDescriptor<HealthExportLedgerRow>())
                .map { LedgerLine(identifier: $0.identifier, kind: $0.kind, start: $0.start, state: $0.state, version: $0.version) }
                .sorted { $0.identifier < $1.identifier }
        }
    }

    /// A ledger row as the tests compare it: identifier, state and version, plus what and when.
    private struct LedgerLine: Equatable {
        let identifier: String
        let kind: String
        let start: Date
        let state: String
        let version: Int
    }

    // MARK: - No duplicates

    @Test func secondExportOfUnchangedHistoryWritesNothing() async throws {
        let rig = try await Rig()
        await rig.exportAll()

        let written = rig.writer.saved
        #expect(!written.isEmpty, "the history exports something")
        #expect(Set(written.map(\.sample.identifier)).count == written.count, "no sample is written twice in one export")
        #expect(rig.writer.deleted.isEmpty)
        let first = try rig.ledger()
        #expect(first.count == written.count)
        #expect(first.allSatisfy { $0.state == "saved" })

        let batches = rig.writer.savedBatches.count
        await rig.resync()
        #expect(rig.writer.saved.count == written.count, "no sample is saved on the second export")
        #expect(rig.writer.savedBatches.count == batches, "no save call on the second export")
        #expect(rig.writer.deleted.isEmpty, "no delete call on the second export")
        #expect(try rig.ledger() == first, "the ledger is as the first export left it")
        #expect(rig.service.status?.contains("up to date") == true)

        // A new service on a new context (the app opened again) finds the same ledger and writes nothing.
        let reopened = HealthExportService(context: ModelContext(rig.container), demo: false, writer: rig.writer)
        reopened.schedule()
        await reopened.waitUntilIdle()
        #expect(rig.writer.saved.count == written.count)
        #expect(rig.writer.deleted.isEmpty)
        #expect(try rig.ledger() == first)
    }

    // MARK: - A changed night

    @Test func changedNightRewritesOnlyThatRange() async throws {
        let rig = try await Rig()
        await rig.exportAll()
        let before = try rig.ledger()
        let nightRows = before.filter { Self.nightAWindow.contains($0.start) }
        let otherRows = before.filter { !Self.nightAWindow.contains($0.start) }
        let nightIDs = Set(nightRows.map(\.identifier))
        #expect(nightRows.contains { $0.kind == "sleep" } && nightRows.contains { $0.kind == "heartRate" })
        #expect(otherRows.contains { $0.kind == "sleep" }, "the other night is in the ledger")
        #expect(otherRows.contains { $0.kind == "steps" })
        let savedBefore = rig.writer.saved.count
        #expect(rig.writer.deleted.isEmpty)

        let changed = try Self.changedNightA()
        #expect(Self.stages(of: changed) == [.light, .notSleep, .light, .awake, .light], "the file changed as intended")
        try await rig.receive(changed)
        await rig.resync()

        let deletes = rig.writer.deletedIdentifiers
        let saves = rig.writer.saved.dropFirst(savedBefore)
        #expect(!deletes.isEmpty, "the sample of the stage that is no longer sleep is removed")
        #expect(!saves.isEmpty, "the sample of the changed stage is written again")
        #expect(Set(deletes).isSubset(of: nightIDs), "only night A's samples are deleted")
        #expect(saves.allSatisfy { nightIDs.contains($0.sample.identifier) }, "only night A's samples are written")
        let beforeByID = Dictionary(uniqueKeysWithValues: before.map { ($0.identifier, $0) })
        for write in saves {
            #expect(write.version == (beforeByID[write.sample.identifier]?.version ?? 0) + 1, "a rewrite carries the next version")
        }

        let after = try rig.ledger()
        #expect(after.filter { !Self.nightAWindow.contains($0.start) } == otherRows, "no other night's row changed")
        #expect(after.count == before.count, "nothing was added or dropped from the ledger")
        for id in deletes { #expect(after.first { $0.identifier == id }?.state == "deleted") }

        let writesAfterChange = rig.writer.saved.count
        let deletesAfterChange = rig.writer.deleted.count
        await rig.resync()
        #expect(rig.writer.saved.count == writesAfterChange && rig.writer.deleted.count == deletesAfterChange,
                "the rewritten night is not written again")
    }

    // MARK: - A stages night whose rounded minutes overlap

    /// Upstream's "sleep stages v2, five" fixture: a stage of 236.67 minutes is stored as 237, which reaches
    /// 20 s into the next stage. Once one stored night did that, the whole band's export fell back to daily
    /// totals: no sleep for any night, and no heart rate or oxygen from inside a sleep.
    @Test func aStagesNightWithRoundedOverlapsStillExportsEverySleep() async throws {
        let rig = try await Rig()
        try await rig.receive(ActivityFixtureFiles.data("sleep stages v2, five"))
        await rig.exportAll()

        let bed = Date(timeIntervalSince1970: 1_760_390_000), wake = Date(timeIntervalSince1970: 1_760_415_200)
        let sleep = rig.writer.saved.map(\.sample).filter { $0.kind == .sleep }.sorted { $0.start < $1.start }
        let stagesNight = sleep.filter { $0.start >= bed && $0.end <= wake }
        #expect(stagesNight.map { Int($0.end.timeIntervalSince(bed)) } == [3600, 9000, 10800, 25000, 25180])
        #expect(sleep.contains { Self.nightAWindow.contains($0.start) && $0.start > wake }, "night A is exported too")
        for (a, b) in zip(sleep, sleep.dropFirst()) { #expect(b.start >= a.end, "overlap at \(b.start)") }
        #expect(rig.service.status?.contains("ambiguous") != true, "not the daily-totals fallback: \(rig.service.status ?? "")")
    }

    /// The stages night with the band's bed time 10 minutes after its first phase change (bed time is when
    /// sleep really began, docs/ACTIVITY.md) and its wake time before its last stage's rounded end. Stored
    /// stages outside bed..wake used to send the whole band to the fallback; Health now gets the night cut
    /// to bed..wake.
    @Test func aStagesNightReachingOutsideBedAndWakeIsCutToThem() async throws {
        let bed = Date(timeIntervalSince1970: 1_760_390_000)
        var night = try ActivityFixtureFiles.data("sleep stages v2, five")
        // u32 LE bed time at byte 17 and wake time at byte 21 (file id, pad, then the stages header).
        for (offset, value) in [(17, UInt32(1_760_390_600)), (21, UInt32(1_760_415_100))] {
            for k in 0 ..< 4 { night = ActivityFixtureFiles.patched(night, at: offset + k, to: UInt8(truncatingIfNeeded: value >> (8 * UInt32(k)))) }
        }
        let rig = try await Rig()
        try await rig.receive(night)
        await rig.exportAll()

        let sleep = rig.writer.saved.map(\.sample).filter { $0.kind == .sleep }.sorted { $0.start < $1.start }
        let stagesNight = sleep.filter { $0.end <= bed.addingTimeInterval(25_200) && $0.start >= bed }
        #expect(stagesNight.map { [Int($0.start.timeIntervalSince(bed)), Int($0.end.timeIntervalSince(bed))] }
                == [[600, 3600], [3600, 9000], [9000, 10800], [10800, 25000], [25000, 25100]])
        #expect(sleep.contains { Self.nightAWindow.contains($0.start) && $0.start > bed.addingTimeInterval(25_200) },
                "night A is exported too")
    }

    /// The stages night and the same night 5 hours later: they overlap by 2 of their 7 hours, less than half,
    /// so both are sleeps of their own (IngestMapper.sameSleep) and Health gets both, the later one starting
    /// where the earlier one ends. Before, overlapping sleeps also sent the whole band to the fallback.
    @Test func twoSleepsThatPartlyOverlapAreBothExportedWithoutOverlap() async throws {
        let rig = try await Rig()
        let night = try ActivityFixtureFiles.data("sleep stages v2, five")
        try await rig.receive(night)
        try await rig.receive(ActivityFixtureFiles.shifted(night, bySeconds: 5 * 3600))
        await rig.exportAll()

        let bed = Date(timeIntervalSince1970: 1_760_390_000)
        let sleep = rig.writer.saved.map(\.sample).filter { $0.kind == .sleep }.sorted { $0.start < $1.start }
        for (a, b) in zip(sleep, sleep.dropFirst()) { #expect(b.start >= a.end, "overlap at \(b.start)") }
        let both = sleep.filter { $0.start >= bed && $0.end <= bed.addingTimeInterval(43_200) }
        // First night as it is, to +25180 s; the second (stages at +18000, +21600, +27000, +28800, +43000 s)
        // goes on from there: its first stage lies inside the first night, its second is cut to start at +25180.
        #expect(both.map { [Int($0.start.timeIntervalSince(bed)), Int($0.end.timeIntervalSince(bed))] }
                == [[0, 3600], [3600, 9000], [9000, 10800], [10800, 25000], [25000, 25180],
                    [25180, 27000], [27000, 28800], [28800, 43000], [43000, 43180]])
        #expect(rig.service.status?.contains("ambiguous") != true, "not the daily-totals fallback: \(rig.service.status ?? "")")
    }

    // MARK: - A failed save

    @Test func failedSaveLeavesLedgerUnchanged() async throws {
        let rig = try await Rig()
        // The service journals each batch (state `savePending`) before it calls HealthKit and marks it
        // `saved` after, so a failed batch stays pending with the version it will be retried with.
        rig.writer.failNextSave = FakeHealthKitWriter.Failure(label: "first")
        await rig.exportAll()

        let attempted = try #require(rig.writer.savedBatches.first)
        let attemptedIDs = Set(attempted.map(\.sample.identifier))
        let afterFailure = try rig.ledger()
        for write in attempted {
            let row = afterFailure.first { $0.identifier == write.sample.identifier }
            #expect(row?.state == "savePending", "a failed save is not recorded as saved")
            #expect(row?.version == write.version, "the pending row keeps the version it will retry with")
        }
        #expect(afterFailure.filter { !attemptedIDs.contains($0.identifier) }.allSatisfy { $0.state == "saved" },
                "the other kinds are not held back by the failure")
        #expect(rig.service.lastSuccess == nil, "an export with a failed save is not a success")

        // Failing again changes nothing in the ledger: no version bump, no state change.
        rig.writer.failNextSave = FakeHealthKitWriter.Failure(label: "second")
        await rig.resync()
        #expect(try rig.ledger() == afterFailure)
        #expect(try #require(rig.writer.savedBatches.last).map(\.sample.identifier) == attempted.map(\.sample.identifier))
        #expect(try #require(rig.writer.savedBatches.last).map(\.version) == attempted.map(\.version))

        // The next export writes the same samples with the same versions, and only those.
        let batchesBefore = rig.writer.savedBatches.count
        await rig.resync()
        let retried = Array(rig.writer.savedBatches.dropFirst(batchesBefore)).flatMap { $0 }
        #expect(retried.map(\.sample.identifier) == attempted.map(\.sample.identifier))
        #expect(retried.map(\.version) == attempted.map(\.version))
        #expect(retried.map(\.sample.value) == attempted.map(\.sample.value))
        let final = try rig.ledger()
        #expect(final.allSatisfy { $0.state == "saved" })
        #expect(final.map(\.identifier) == afterFailure.map(\.identifier))
        #expect(final.map(\.version) == afterFailure.map(\.version), "no version moved")
        #expect(rig.writer.deleted.isEmpty)
        #expect(rig.service.lastSuccess != nil)
    }

    // MARK: - Permissions

    @Test func deniedKindIsSkippedOthersExported() async throws {
        let rig = try await Rig()
        rig.writer.denied = [.oxygen]
        await rig.exportAll()

        let kinds = Set(rig.writer.saved.map(\.sample.kind))
        #expect(!kinds.contains(.oxygen), "no oxygen is written without permission")
        #expect(kinds.isSuperset(of: [.steps, .heartRate, .sleep, .activeEnergy, .restingHeartRate]))
        let ledger = try rig.ledger()
        #expect(!ledger.contains { $0.kind == "oxygen" }, "no oxygen is journaled either")
        #expect(ledger.allSatisfy { $0.state == "saved" })
        #expect(rig.service.lastSuccess == nil, "an export that withheld a kind is not a success")
        #expect(rig.service.permissions[.oxygen] == .sharingDenied)

        // Permission granted later: the oxygen samples are written, and nothing else is written again.
        let writtenBefore = rig.writer.saved.count
        rig.writer.denied = []
        await rig.resync()
        let later = rig.writer.saved.dropFirst(writtenBefore)
        #expect(!later.isEmpty && later.allSatisfy { $0.sample.kind == .oxygen })
        #expect(rig.writer.deleted.isEmpty)
        #expect(rig.service.lastSuccess != nil)
    }

    // MARK: - Off and demo

    @Test func exportOffWritesNothing() async throws {
        let rig = try await Rig()
        #expect(!rig.service.enabled)
        rig.service.schedule()
        rig.service.schedule(onlyIfChanged: true)
        await rig.service.waitUntilIdle()
        #expect(rig.writer.saved.isEmpty && rig.writer.deleted.isEmpty, "never turned on")
        #expect(try rig.ledger().isEmpty)

        // Turned on, then off again: a changed night no longer reaches HealthKit.
        await rig.exportAll()
        let written = rig.writer.saved.count
        #expect(written > 0)
        rig.service.disable()
        #expect(!rig.service.enabled)
        try await rig.receive(Self.changedNightA())
        await rig.resync()
        #expect(rig.writer.saved.count == written)
        #expect(rig.writer.deleted.isEmpty)
        let reopened = HealthExportService(context: ModelContext(rig.container), demo: false, writer: rig.writer)
        #expect(!reopened.enabled, "off survives a restart")
    }

    @Test func demoModeNeverWrites() async throws {
        let rig = try await Rig(demo: true)
        #expect(!rig.service.available)
        await rig.service.enable()
        #expect(!rig.service.enabled, "export cannot be turned on in demo mode")
        rig.service.schedule()
        await rig.service.waitUntilIdle()
        #expect(rig.writer.saved.isEmpty && rig.writer.deleted.isEmpty)
        #expect(try rig.ledger().isEmpty)
        #expect(try rig.context.fetchCount(FetchDescriptor<HealthExportSettings>()) == 0)
        #expect(rig.service.permissions.isEmpty, "demo mode does not even ask Health for its permissions")

        let unavailable = try await Rig()
        unavailable.writer.available = false
        await unavailable.service.enable()
        #expect(!unavailable.service.enabled, "no Health on this device")
        #expect(unavailable.writer.saved.isEmpty)
    }

    // MARK: - Local deletion

    @Test func deletingLocalDataDoesNotDeleteOutsideRebuiltRanges() async throws {
        let rig = try await Rig()
        await rig.exportAll()
        let exported = try rig.ledger()
        let written = rig.writer.saved.count

        // What the app's "delete all data" does: the cutoff and tombstones first, then every stored row.
        try rig.service.suppressHistory()
        try rig.context.delete(model: Sample.self)
        try rig.context.delete(model: ActivityBlob.self)
        ActivityIngest.deleteDerived(context: rig.context, bandID: nil, includingScores: true)
        try rig.context.save()
        await rig.resync()
        #expect(rig.writer.deleted.isEmpty, "deleting the local copy removes nothing from Health")
        #expect(rig.writer.saved.count == written)
        let tombstoned = try rig.ledger()
        #expect(tombstoned.map(\.identifier) == exported.map(\.identifier), "every sample is still on record")
        #expect(tombstoned.map(\.version) == exported.map(\.version))
        #expect(tombstoned.allSatisfy { $0.state == "suppressed" })

        // The band sends the same history again: it is older than the cutoff, so it is not written again.
        for name in Self.files { try await rig.receive(ActivityFixtureFiles.data(name)) }
        await rig.resync()
        #expect(rig.writer.saved.count == written, "history before the deletion is not exported a second time")
        #expect(rig.writer.deleted.isEmpty)
        #expect(try rig.ledger() == tombstoned)
    }

    // MARK: - Incremental parsing

    @Test func incrementalExportParsesOnlyChangedFiles() async throws {
        let rig = try await Rig()
        await rig.exportAll()
        #expect(rig.service.parsedFileCount == Self.files.count, "the first export parses every file")

        await rig.resync()
        #expect(rig.service.parsedFileCount == 0, "nothing changed, nothing is parsed")

        try await rig.receive(Self.changedNightA())
        await rig.resync()
        #expect(rig.service.parsedFileCount == 1, "only the file that changed is parsed again")

        await rig.resync()
        #expect(rig.service.parsedFileCount == 0)
    }
}
