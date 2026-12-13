import Foundation
import HealthKit
import Testing
@testable import Freeband

/// HealthKitWriter turns an export sample into a HealthKit object before it talks to the store, and
/// refuses a sample HealthKit should never hold. The checks below reach that step through `save`:
/// a refused sample throws `WriterError.invalidSample` before HealthKit is touched; an accepted one
/// goes on to the store, which in a test run is not authorized, so only the absence of
/// `invalidSample` is asserted (never that anything was written).
@Suite struct HealthKitWriterTests {
    private let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func sample(_ kind: HealthExportKind, value: Int, minutes: Double = 1) -> HealthExportSample {
        HealthExportSample(namespace: namespace, kind: kind, start: start,
                           end: start.addingTimeInterval(minutes * 60), value: value)
    }

    /// True when the writer refused the sample as invalid.
    private func refused(_ sample: HealthExportSample, version: Int = 1) async -> Bool {
        do {
            try await HealthKitWriter().save([HealthExportWrite(sample: sample, version: version)])
            return false
        } catch HealthKitWriter.WriterError.invalidSample {
            return true
        } catch {
            return false
        }
    }

    @Test func acceptsEachKindWithAValidValue() async {
        let valid: [HealthExportSample] = [
            sample(.steps, value: 10),
            sample(.activeEnergy, value: 5),
            sample(.heartRate, value: 72, minutes: 0),
            sample(.restingHeartRate, value: 55, minutes: 0),
            sample(.heartRateVariability, value: 80),
            sample(.oxygen, value: 97, minutes: 0),
            sample(.sleep, value: Int(StageKind.light.rawValue)),
            sample(.sleep, value: Int(StageKind.deep.rawValue)),
            sample(.sleep, value: Int(StageKind.rem.rawValue)),
            sample(.sleep, value: Int(StageKind.awake.rawValue)),
        ]
        for s in valid {
            #expect(await !refused(s), "\(s.kind) \(s.value) was refused")
        }
    }

    @Test func refusesValuesOutsideWhatHealthKitShouldHold() async {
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
            #expect(await refused(s), "\(label) was accepted")
        }
    }

    @Test func refusesVersionZero() async {
        #expect(await refused(sample(.steps, value: 10), version: 0))
    }

    @Test func deleteRefusesAnIdentifierThatIsNotFreebands() async {
        do {
            try await HealthKitWriter().delete(identifiers: ["com.other.app.1"], kind: .steps)
            Issue.record("expected invalidSample")
        } catch HealthKitWriter.WriterError.invalidSample {
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func statusIsAnAnswerForEveryKind() {
        let writer = HealthKitWriter()
        for kind in HealthExportKind.allCases {
            // Nothing is authorized in a test run; the point is that every kind maps to a HealthKit type.
            #expect(writer.status(for: kind) != .sharingAuthorized, "\(kind)")
        }
        _ = writer.available
    }
}
