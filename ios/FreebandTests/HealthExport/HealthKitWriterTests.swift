import Foundation
import HealthKit
import Testing
@testable import Freeband

/// HealthKitWriter turns an export sample into a HealthKit object and refuses a sample HealthKit should
/// never hold. These tests call `object(_:version:)` and `type(_:)` directly and assert on what they
/// return; nothing here calls the HealthKit store (no save, delete or authorization request), so a run
/// never writes into, or asks about, anyone's Health data.
@Suite struct HealthKitWriterTests {
    private let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let writer = HealthKitWriter()

    private func sample(_ kind: HealthExportKind, value: Int, minutes: Double = 1) -> HealthExportSample {
        HealthExportSample(namespace: namespace, kind: kind, start: start,
                           end: start.addingTimeInterval(minutes * 60), value: value)
    }

    // MARK: - The type it chooses (the sample it builds is in HealthKitMappingTests)

    @Test func everyKindHasItsOwnHealthKitType() {
        let want: [HealthExportKind: String] = [
            .steps: HKQuantityTypeIdentifier.stepCount.rawValue,
            .activeEnergy: HKQuantityTypeIdentifier.activeEnergyBurned.rawValue,
            .heartRate: HKQuantityTypeIdentifier.heartRate.rawValue,
            .restingHeartRate: HKQuantityTypeIdentifier.restingHeartRate.rawValue,
            .heartRateVariability: HKQuantityTypeIdentifier.heartRateVariabilitySDNN.rawValue,
            .oxygen: HKQuantityTypeIdentifier.oxygenSaturation.rawValue,
            .sleep: HKCategoryTypeIdentifier.sleepAnalysis.rawValue,
        ]
        #expect(want.count == HealthExportKind.allCases.count)
        for kind in HealthExportKind.allCases {
            #expect(writer.type(kind).identifier == want[kind], "\(kind)")
        }
    }

    // MARK: - What it refuses

    @Test func refusesValuesOutsideWhatHealthKitShouldHold() {
        let invalid: [(String, HealthExportSample)] = [
            ("zero steps", sample(.steps, value: 0)),
            ("steps with no duration", sample(.steps, value: 10, minutes: 0)),
            ("zero energy", sample(.activeEnergy, value: 0)),
            ("heart rate 29", sample(.heartRate, value: 29, minutes: 0)),
            ("heart rate 221", sample(.heartRate, value: 221, minutes: 0)),
            ("resting heart rate 255", sample(.restingHeartRate, value: 255, minutes: 0)),
            ("negative variability", sample(.heartRateVariability, value: -1)),
            ("variability with no duration", sample(.heartRateVariability, value: 80, minutes: 0)),
            ("oxygen 69", sample(.oxygen, value: 69, minutes: 0)),
            ("oxygen 101", sample(.oxygen, value: 101, minutes: 0)),
            ("sleep with no duration", sample(.sleep, value: Int(StageKind.light.rawValue), minutes: 0)),
            ("sleep stage out of range", sample(.sleep, value: 300)),
            ("sleep stage unknown", sample(.sleep, value: Int(StageKind.unknown.rawValue))),
            ("sleep stage not sleep", sample(.sleep, value: Int(StageKind.notSleep.rawValue))),
            ("sleep stage not a stage", sample(.sleep, value: 9)),
            ("end before start", sample(.steps, value: 10, minutes: -1)),
        ]
        for (label, s) in invalid {
            #expect(throws: HealthKitWriter.WriterError.invalidSample, "\(label) was accepted") {
                _ = try writer.object(s, version: 1)
            }
        }
    }

    @Test func refusesVersionZero() {
        #expect(throws: HealthKitWriter.WriterError.invalidSample) {
            _ = try writer.object(sample(.steps, value: 10), version: 0)
        }
    }

    /// The guard runs before the store is reached, so this never touches HealthKit.
    @Test func deleteRefusesAnIdentifierThatIsNotFreebands() async {
        do {
            try await writer.delete(identifiers: ["com.other.app.1"], kind: .steps)
            Issue.record("expected invalidSample")
        } catch HealthKitWriter.WriterError.invalidSample {
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }
}
