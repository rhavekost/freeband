import Foundation
import SwiftData

// Writes a synthetic SwiftData store in the schema of an old release, for
// ios/FreebandTests/Fixtures/migration/ (scripts/make-migration-fixtures.sh builds and runs it).
//
//   -D OLD       schema of v0.5.2 (Models-v0.5.2.swift): ten models
//   -D UPSTREAM  schema of v0.5.3 (Models-v0.5.3.swift): the same ten plus Workout
//
// Environment: FREEBAND_MIGRATION_STORE = the .sqlite file to create, FREEBAND_FIXTURES = the directory
// with the activity fixtures (ios/tests/activity/fixtures). The rows are made from those synthetic
// files and made-up values: nothing here comes from a band. The band address is the made-up
// AA:BB:CC:DD:5E:6F.
//
// The expected row counts are not written here: the script reads them back from the finished store
// with sqlite3, so they do not depend on this program or on the Swift test code.

@main struct Seed {
    /// A file from the activity fixtures, by a part of its case name, with a CRC when the fixture has none.
    static func fixtureBytes(_ nameContains: String, in dir: URL) -> Data {
        for file in ["synthetic.json", "gb_daily_summary.json", "gb_manual_samples_v1.json", "gb_workout_summary_blobs.json"] {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(file)),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cases = json["cases"] as? [[String: Any]] else { continue }
            for c in cases where (c["name"] as? String ?? "").contains(nameContains) && (c["kind"] as? String) == "file" {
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
        fatalError("no activity fixture named '\(nameContains)'")
    }

    @MainActor static func main() throws {
        #if OLD
        let schema = Schema([Band.self, Sample.self, Webhook.self, ActivityBlob.self, MinuteDay.self, DaySummary.self, SleepRecord.self, SleepRR.self, ManualReading.self, DailyScore.self])
        #else
        let schema = Schema([Band.self, Sample.self, Webhook.self, ActivityBlob.self, MinuteDay.self, DaySummary.self, SleepRecord.self, SleepRR.self, ManualReading.self, DailyScore.self, Workout.self])
        #endif
        let env = ProcessInfo.processInfo.environment
        guard let path = env["FREEBAND_MIGRATION_STORE"], let fixtures = env["FREEBAND_FIXTURES"] else {
            fatalError("set FREEBAND_MIGRATION_STORE and FREEBAND_FIXTURES")
        }
        let dir = URL(fileURLWithPath: fixtures)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: URL(fileURLWithPath: path)))
        let context = container.mainContext

        let band = Band(name: "Migration Test", mac: "AA:BB:CC:DD:5E:6F")
        context.insert(band)
        context.insert(Webhook(url: "https://example.invalid/hook", secret: "synthetic-not-a-secret"))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        for (i, bpm) in [62, 64, 71].enumerated() {
            context.insert(Sample(bandID: band.id, draft: SampleDraft(kind: "live", ts: t0.addingTimeInterval(Double(i) * 5), heartRate: bpm)))
        }
        context.insert(Sample(bandID: band.id, draft: SampleDraft(kind: "battery", ts: t0, level: 80)))

        // One row of every derived model, from the synthetic files through the app's own parser and mapper.
        var files = ["daily details v4", "sleep details v5 (SUMMARY)", "daily summary v5 ending", "manual samples v2"]
        #if UPSTREAM
        files.append("TREADMILL_V11_24APR")
        #endif
        for name in files {
            let data = fixtureBytes(name, in: dir)
            guard let id = ActivityFileID(data.prefix(7)) else { fatalError("no file id in '\(name)'") }
            let blob = ActivityBlob(bandID: band.id, id: id, data: data)
            context.insert(blob)
            let out = IngestMapper.map(ActivityParser.parse(data), fileHex: id.hex)
            blob.parsedAt = t0
            blob.parserVersion = 1
            blob.parseStatus = out.status.rawValue
            for part in out.minuteParts { context.insert(MinuteDay(bandID: band.id, draft: part)) }
            if let summary = out.summary { context.insert(DaySummary(bandID: band.id, draft: summary)) }
            for sleep in out.sleeps {
                context.insert(SleepRecord(bandID: band.id, draft: sleep))
                if sleep.rrBeats > 0 { context.insert(SleepRR(bandID: band.id, draft: sleep)) }
            }
            for reading in out.manual { context.insert(ManualReading(bandID: band.id, draft: reading)) }
            #if UPSTREAM
            for workout in out.workouts { context.insert(Workout(bandID: band.id, draft: workout)) }
            #endif
        }
        let result = DayScoreResult(day: DayKey(index: 20_000), algoVersion: 1, sleep: .missing,
                                    recovery: RecoveryResult(score: 62, usesHRV: false, contributors: [], confidence: Confidence(.medium)),
                                    strain: nil, strainConfidence: .none, restingHR: nil, hrv: nil, hrvWindows: 0,
                                    hasRR: false, stress: nil, spo2: nil, naps: [])
        context.insert(DailyScore(bandID: band.id, result: result))
        try context.save()
    }
}
