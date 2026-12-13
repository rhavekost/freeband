import Foundation
import SwiftData
import Testing
@testable import Freeband

/// How the store behaves when files arrive twice, when the parser changes, and when the store file
/// cannot be opened. The activity files are the synthetic fixtures (`Fixtures/activity/fixtures`).
@MainActor
@Suite struct StoreBehaviourTests {
    // MARK: - Fixtures

    /// The bytes of the first synthetic fixture file whose name contains `nameContains`, with a CRC
    /// when the fixture has none (as the assembler delivers them).
    private static func fixtureFile(_ nameContains: String) throws -> Data {
        let dir = Fixtures.url("activity/fixtures")
        for file in ["synthetic.json", "gb_daily_summary.json", "gb_manual_samples_v1.json"] {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent(file))) as? [String: Any]
            for c in json?["cases"] as? [[String: Any]] ?? [] where (c["name"] as? String ?? "").contains(nameContains) {
                let hex = (c["hex"] as? String ?? "").filter(\.isHexDigit)
                var bytes: [UInt8] = stride(from: 0, to: hex.count, by: 2).map { offset in
                    let i = hex.index(hex.startIndex, offsetBy: offset)
                    return UInt8(hex[i ..< hex.index(i, offsetBy: 2)], radix: 16)!
                }
                if c["has_crc"] as? Bool == false {
                    let crc = ActivityCRC32.checksum(bytes)
                    bytes += (0 ..< 4).map { UInt8(truncatingIfNeeded: crc >> (8 * UInt32($0))) }
                }
                return Data(bytes)
            }
        }
        throw FixtureMissing(name: nameContains)
    }

    private struct FixtureMissing: Error { let name: String }

    /// Files of every kind that fills a derived model: minute days, two sleep layouts (details with RR,
    /// stages), a day summary and manual readings.
    private static let fileNames = ["daily details v4", "sleep details v5 (SUMMARY)", "sleep stages v2, five",
                                    "daily summary v5 ending", "manual samples v2"]

    /// Stores a file as the app does (`AppModel.storeActivityFile`): a new row, or the existing one
    /// reset to unparsed when the same file arrives again.
    private static func store(_ data: Data, band: UUID, in context: ModelContext) throws {
        let id = try #require(ActivityFileID(data.prefix(7)))
        let existing = try context.fetch(FetchDescriptor<ActivityBlob>()).first { $0.bandID == band && $0.fileID == id.hex }
        if let existing {
            existing.data = data
            existing.fetchedAt = Date()
            existing.parsedAt = nil
            existing.parserVersion = 0
            existing.parseStatus = ParseStatus.pending.rawValue
        } else {
            context.insert(ActivityBlob(bandID: band, id: id, data: data))
        }
        try context.save()
    }

    // MARK: - Re-ingest

    /// Every derived row, as text, in a fixed order. `updatedAt` is left out: it is the clock, not the file.
    private static func snapshot(_ context: ModelContext) throws -> [String: [String]] {
        func lines<T: PersistentModel>(_ type: T.Type, _ describe: (T) -> String) throws -> [String] {
            try context.fetch(FetchDescriptor<T>()).map(describe).sorted()
        }
        return [
            "MinuteDay": try lines(MinuteDay.self) {
                "\($0.day) \($0.dayIndex) tz\($0.tzOffsetMinutes) n\($0.recordCount) \($0.sourceFileIDs.sorted()) "
                    + [$0.steps, $0.heartRate, $0.spo2, $0.stress, $0.kcal, $0.distance, $0.energy, $0.activity].map { $0.base64EncodedString() }.joined(separator: "|")
            },
            "DaySummary": try lines(DaySummary.self) {
                "\($0.day) \($0.sourceFileID) v\($0.fileVersion) steps\(String(describing: $0.steps)) kcal\(String(describing: $0.calories)) "
                    + "hr\(String(describing: $0.hrResting))/\(String(describing: $0.hrMin))/\(String(describing: $0.hrMax))/\(String(describing: $0.hrAvg))"
            },
            "SleepRecord": try lines(SleepRecord.self) {
                "\($0.sourceFileID) \($0.kind) \($0.bedTime.timeIntervalSince1970)-\($0.wakeTime.timeIntervalSince1970) \($0.day) "
                    + "d\(String(describing: $0.deepMinutes)) l\(String(describing: $0.lightMinutes)) r\(String(describing: $0.remMinutes)) "
                    + "a\(String(describing: $0.awakeMinutes)) nap\($0.isNap) primary\($0.isPrimary) rr\($0.hasRR) "
                    + [$0.stageTimeline, $0.hrValues, $0.spo2Values].map { $0.base64EncodedString() }.joined(separator: "|")
            },
            "SleepRR": try lines(SleepRR.self) {
                "\($0.sourceFileID) \($0.bedTime.timeIntervalSince1970) beats\($0.beatCount) \($0.segmentIndex.base64EncodedString()) \($0.intervals.base64EncodedString())"
            },
            "ManualReading": try lines(ManualReading.self) {
                "\($0.sourceFileID) \($0.ts.timeIntervalSince1970) \($0.kind) \($0.value) \(String(describing: $0.celsius))"
            },
            "Workout": try lines(Workout.self) {
                "\($0.sourceFileID) \($0.sport) \($0.start.timeIntervalSince1970) \($0.activeSeconds) \(String(describing: $0.distanceMeters))"
            },
        ]
    }

    @Test func reingestingSameFileGivesIdenticalRows() async throws {
        // The fixtures hold no dates built from a local clock; this pins the zone for anything that would.
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(utc.secondsFromGMT() == 0)
        let container = try inMemoryContainer()  // the context is only valid while its container lives
        let context = container.mainContext
        let band = UUID()
        let ingest = ActivityIngest(context: context)
        let files = try Self.fileNames.map(Self.fixtureFile)

        for data in files { try Self.store(data, band: band, in: context) }
        _ = await ingest.ingestPending()
        let first = try Self.snapshot(context)
        // Every kind of file produced rows, so equality below is not comparing empty with empty.
        for model in ["MinuteDay", "DaySummary", "SleepRecord", "SleepRR", "ManualReading"] {
            #expect(first[model]?.isEmpty == false, "\(model) has rows after the first ingest")
        }

        // The band sends the same files again: each blob is reset to unparsed and parsed once more.
        for data in files { try Self.store(data, band: band, in: context) }
        #expect(ingest.pendingBlobs().count == files.count)
        _ = await ingest.ingestPending()
        let second = try Self.snapshot(context)

        #expect(second == first)
        #expect(try context.fetchCount(FetchDescriptor<ActivityBlob>()) == files.count, "the same file is one blob, not two")
    }

    // MARK: - Parser version

    @Test func parserVersionBumpReparsesEveryBlob() async throws {
        let container = try inMemoryContainer()  // the context is only valid while its container lives
        let context = container.mainContext
        let band = UUID()
        let ingest = ActivityIngest(context: context)
        let files = try Self.fileNames.map(Self.fixtureFile)
        for data in files { try Self.store(data, band: band, in: context) }
        _ = await ingest.ingestPending()
        let blobs = try context.fetch(FetchDescriptor<ActivityBlob>())
        #expect(blobs.count == files.count)
        #expect(ingest.pendingBlobs().isEmpty)
        #expect(blobs.allSatisfy { $0.parserVersion == ActivityIngest.parserVersion })

        // The parser moves on: every stored file now carries the previous version.
        for blob in blobs { blob.parserVersion = ActivityIngest.parserVersion - 1 }
        try context.save()
        #expect(Set(ingest.pendingBlobs().map(\.fileID)) == Set(blobs.map(\.fileID)), "every blob is pending")

        _ = await ingest.ingestPending()
        #expect(blobs.allSatisfy { $0.parserVersion == ActivityIngest.parserVersion }, "every blob at the current parser")
        #expect(blobs.allSatisfy { $0.parsedAt != nil })
        #expect(ingest.pendingBlobs().isEmpty)
    }

    // MARK: - A store that cannot be opened

    @Test func unopenableStoreIsSetAsideNotCrashed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("freeband-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("default.store")
        let garbage = Data(repeating: 0xAB, count: 4096)
        try garbage.write(to: url)
        let defaults = isolatedDefaults()

        let container = AppSession.openStore(at: url, inMemory: false, defaults: defaults)

        // A usable container came back.
        container.mainContext.insert(Band(name: "Recovered", mac: nil))
        try container.mainContext.save()

        // The bad file was renamed, not deleted, and still holds its bytes.
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let setAside = names.filter { $0.hasPrefix("default.store.set-aside-") }
        #expect(setAside.count == 1, "set-aside files: \(setAside)")
        let kept = try #require(setAside.first)
        #expect(try Data(contentsOf: directory.appendingPathComponent(kept)) == garbage)

        // Diagnostics is told.
        #expect(defaults.string(forKey: AppSession.storeSetAsideKey) != nil)

        // The original path holds a fresh store that opens again, with what was saved into it.
        let reopened = try ModelContainer(for: Schema(AppSession.models), configurations: ModelConfiguration(url: url))
        #expect(try reopened.mainContext.fetch(FetchDescriptor<Band>()).map(\.name) == ["Recovered"])
    }
}
