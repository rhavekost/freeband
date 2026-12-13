import Foundation
import HealthKit
import Testing
@testable import Freeband

/// What Freeband tells Apple Health: the HealthKit type, unit, sleep value and sync metadata that
/// `HealthKitWriter.object(_:version:)` builds for each export sample. Nothing here calls the HealthKit
/// store (no save, delete or authorization request), so a run never writes into anyone's Health data.
@Suite struct HealthKitMappingTests {
    private let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let writer = HealthKitWriter()

    private func sample(_ kind: HealthExportKind, value: Int, minutes: Double = 1) -> HealthExportSample {
        HealthExportSample(namespace: namespace, kind: kind, start: start,
                           end: start.addingTimeInterval(minutes * 60), value: value)
    }

    private func quantity(_ sample: HealthExportSample, version: Int = 1) throws -> HKQuantitySample {
        try #require(try writer.object(sample, version: version) as? HKQuantitySample)
    }

    private func expectMetadata(_ object: HKSample, _ sample: HealthExportSample, version: Int) {
        #expect(object.metadata?[HKMetadataKeySyncIdentifier] as? String == sample.identifier)
        #expect(object.metadata?[HKMetadataKeySyncVersion] as? Int == version)
        #expect(object.startDate == sample.start)
        #expect(object.endDate == sample.end)
    }

    // MARK: - Sleep stages

    static let stageValues: [(StageKind, HKCategoryValueSleepAnalysis)] = [
        (.awake, .awake), (.light, .asleepCore), (.deep, .asleepDeep), (.rem, .asleepREM),
    ]

    @Test(arguments: stageValues)
    func sleepStagesMapToHealthKitCategories(stage: StageKind, expected: HKCategoryValueSleepAnalysis) throws {
        let s = sample(.sleep, value: Int(stage.rawValue))
        let object = try #require(try writer.object(s, version: 4) as? HKCategorySample)
        #expect(object.categoryType.identifier == HKCategoryTypeIdentifier.sleepAnalysis.rawValue)
        #expect(object.value == expected.rawValue)
        #expect(object.value != HKCategoryValueSleepAnalysis.inBed.rawValue, "Freeband never writes an in-bed sample")
        expectMetadata(object, s, version: 4)
    }

    // MARK: - Sync metadata

    @Test(arguments: [1, 7])
    func syncIdentifierAndVersionAreSet(version: Int) throws {
        for kind in HealthExportKind.allCases {
            let value = kind == .sleep ? Int(StageKind.light.rawValue) : 72
            let minutes: Double = [.heartRate, .restingHeartRate, .oxygen].contains(kind) ? 0 : 1
            let object = try writer.object(sample(kind, value: value, minutes: minutes), version: version)
            let identifier = try #require(object.metadata?[HKMetadataKeySyncIdentifier] as? String, "\(kind)")
            #expect(identifier.hasPrefix("freeband.v1."), "\(kind)")
            #expect(object.metadata?[HKMetadataKeySyncVersion] as? Int == version, "\(kind)")
        }
    }

    // MARK: - Units

    @Test func quantityUnitsAreCorrect() throws {
        let stepSample = sample(.steps, value: 10)
        let steps = try quantity(stepSample, version: 3)
        #expect(steps.quantityType.identifier == HKQuantityTypeIdentifier.stepCount.rawValue)
        #expect(steps.quantity.doubleValue(for: .count()) == 10)
        expectMetadata(steps, stepSample, version: 3)

        let energySample = sample(.activeEnergy, value: 5)
        let energy = try quantity(energySample)
        #expect(energy.quantityType.identifier == HKQuantityTypeIdentifier.activeEnergyBurned.rawValue)
        #expect(energy.quantity.doubleValue(for: .kilocalorie()) == 5)
        expectMetadata(energy, energySample, version: 1)

        let perMinute = HKUnit(from: "count/min")
        let live = sample(.heartRate, value: 72, minutes: 0)
        let liveObject = try quantity(live)
        #expect(liveObject.quantityType.identifier == HKQuantityTypeIdentifier.heartRate.rawValue)
        #expect(liveObject.quantity.doubleValue(for: perMinute) == 72)
        expectMetadata(liveObject, live, version: 1)

        let resting = sample(.restingHeartRate, value: 55, minutes: 0)
        let restingObject = try quantity(resting, version: 2)
        #expect(restingObject.quantityType.identifier == HKQuantityTypeIdentifier.restingHeartRate.rawValue)
        #expect(restingObject.quantity.doubleValue(for: perMinute) == 55)
        expectMetadata(restingObject, resting, version: 2)

        let variabilitySample = sample(.heartRateVariability, value: 80)
        let variability = try quantity(variabilitySample)
        #expect(variability.quantityType.identifier == HKQuantityTypeIdentifier.heartRateVariabilitySDNN.rawValue)
        #expect(variability.quantity.doubleValue(for: .secondUnit(with: .milli)) == 80)
        #expect(abs(variability.quantity.doubleValue(for: .second()) - 0.08) < 1e-9)
        expectMetadata(variability, variabilitySample, version: 1)

        let oxygenSample = sample(.oxygen, value: 97, minutes: 0)
        let oxygen = try quantity(oxygenSample)
        #expect(oxygen.quantityType.identifier == HKQuantityTypeIdentifier.oxygenSaturation.rawValue)
        #expect(abs(oxygen.quantity.doubleValue(for: .percent()) - 0.97) < 1e-9)
        expectMetadata(oxygen, oxygenSample, version: 1)
    }

    // MARK: - A night across the clocks going back

    private struct Stretch {
        let minutes: Int
        let stage: SleepStage
    }

    /// 2026-11-01 02:00 CDT becomes 01:00 CST in America/Chicago, so the night from 23:30 to 07:00
    /// local lasts 510 real minutes, not the 450 the wall clock shows. One REM stretch spans the change,
    /// one awake stretch is mapped as awake, and one not-sleep stretch is the source's own gap.
    private let night: [Stretch] = [
        .init(minutes: 45, stage: .light), .init(minutes: 75, stage: .deep), .init(minutes: 10, stage: .awake),
        .init(minutes: 70, stage: .rem), .init(minutes: 100, stage: .light), .init(minutes: 60, stage: .deep),
        .init(minutes: 50, stage: .rem), .init(minutes: 10, stage: .notSleep), .init(minutes: 90, stage: .light),
    ]

    @Test func sleepStagesAcrossDSTAreContiguous() throws {
        let chicago = TimeZone(identifier: "America/Chicago")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = chicago
        let bed = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23, minute: 30)))
        let wake = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 7, minute: 0)))
        // The fixture must really span the change.
        #expect(chicago.isDaylightSavingTime(for: bed))
        #expect(!chicago.isDaylightSavingTime(for: wake))
        let change = try #require(chicago.nextDaylightSavingTimeTransition(after: bed))
        #expect(change > bed && change < wake)
        #expect(wake.timeIntervalSince(bed) == 510 * 60)

        // The producer: phase changes in a band sleep-stages file, as IngestMapper turns them into segments.
        var cursor = bed
        var changes: [SleepStageSample] = []
        for stretch in night {
            changes.append(SleepStageSample(ts: cursor, stage: stretch.stage, raw: 0, durationMinutes: nil))
            cursor = cursor.addingTimeInterval(TimeInterval(stretch.minutes * 60))
        }
        #expect(cursor == wake)
        let file = SleepStages(version: 2, unknown1: [], totalMinutes: 510, bedTime: bed, wakeTime: wake,
                               unknown2: [], deepMinutes: 135, lightMinutes: 235, remMinutes: 120, awakeMinutes: 10,
                               unknown3: 0, noData: false, stages: changes, trailingBytes: 0)
        let offset = chicago.secondsFromGMT(for: wake) / 60
        let draft = try #require(IngestMapper.sleepDraft(stages: file, tzOffsetMinutes: offset, hex: "00"))
        #expect(draft.segments.map(\.minutes) == night.map(\.minutes))

        // The mapping and the HealthKit objects.
        let samples = HealthExportMapping.sleep(draft.segments, bed: bed, wake: wake, namespace: namespace, eligible: true)
        let objects = try samples.map { try #require(try writer.object($0, version: 1) as? HKCategorySample) }
        #expect(objects.count == night.filter { $0.stage != .notSleep }.count)
        #expect(objects.allSatisfy { $0.value != HKCategoryValueSleepAnalysis.inBed.rawValue })

        let starts = objects.map(\.startDate)
        #expect(starts == starts.sorted())
        var gaps: [TimeInterval] = []
        for (earlier, later) in zip(objects, objects.dropFirst()) {
            #expect(earlier.endDate <= later.startDate, "overlap at \(later.startDate)")
            if later.startDate > earlier.endDate { gaps.append(later.startDate.timeIntervalSince(earlier.endDate)) }
        }
        #expect(gaps == [10 * 60], "the only gap is the source's 10-minute not-sleep stretch")
        #expect(objects.first?.startDate == bed)
        #expect(objects.last?.endDate == wake)

        let asleep = objects.filter { $0.value != HKCategoryValueSleepAnalysis.awake.rawValue }
        let asleepSeconds = asleep.reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
        let sourceAsleep = night.filter { [.light, .deep, .rem].contains($0.stage) }.reduce(0) { $0 + $1.minutes }
        #expect(asleepSeconds == Double(sourceAsleep * 60))
        // The stretch that spans the change keeps its real length.
        let spanning = try #require(objects.first { $0.startDate < change && $0.endDate > change })
        #expect(spanning.endDate.timeIntervalSince(spanning.startDate) == 70 * 60)
    }

    // MARK: - Phase changes that are not on a whole minute

    /// A sleep-stages file's phase changes are second-accurate. `IngestMapper.sleepDraft` rounds each
    /// segment's length to whole minutes, so a segment can end after the next one starts, or after wake
    /// time, and Health export would reject the night. Both expectations fail today; the known issues flip
    /// to failures once the mapper is fixed, which is the cue to remove them.
    @Test func offMinuteSleepStagesStayContiguousInHealth() throws {
        let bed = Date(timeIntervalSince1970: 1_700_000_040)  // 40 s past a minute
        // Seconds per stretch: three round up (.67 of a minute), the last one rounds up past wake time.
        let night: [(SleepStage, Int)] = [(.light, 45 * 60 + 40), (.deep, 30 * 60 + 40), (.rem, 20 * 60 + 40),
                                          (.light, 40 * 60 + 40)]
        var cursor = bed
        var changes: [SleepStageSample] = []
        for (stage, seconds) in night {
            changes.append(SleepStageSample(ts: cursor, stage: stage, raw: 0, durationMinutes: nil))
            cursor = cursor.addingTimeInterval(TimeInterval(seconds))
        }
        let file = SleepStages(version: 2, unknown1: [], totalMinutes: 138, bedTime: bed, wakeTime: cursor,
                               unknown2: [], deepMinutes: 31, lightMinutes: 87, remMinutes: 21, awakeMinutes: 0,
                               unknown3: 0, noData: false, stages: changes, trailingBytes: 0)
        let draft = try #require(IngestMapper.sleepDraft(stages: file, tzOffsetMinutes: 0, hex: "00"))
        #expect(draft.segments.count == night.count)

        let check = SleepExportCheck(draft)
        withKnownIssue("IngestMapper.sleepDraft rounds stage minutes, so off-minute phase changes overlap in Apple Health; HealthExportService rejects the batch") {
            #expect(check.overlaps.isEmpty, "samples overlap at \(check.overlaps)")
        }
        withKnownIssue("IngestMapper.sleepDraft rounds the last stage past wake time, so Health export drops it") {
            #expect(check.dropped == 0, "\(check.dropped) segment(s) dropped")
        }
    }
}
