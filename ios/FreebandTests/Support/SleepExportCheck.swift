import Foundation
@testable import Freeband

/// What Apple Health would get for one night: the draft's segments through `HealthExportMapping.sleep`,
/// then the check `HealthExportService` makes on the batch (it rejects the whole batch when a sleep sample
/// starts before the previous one ends). Shared by the synthetic test and the local recordings suite.
struct SleepExportCheck {
    private static let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!

    /// Segments that should reach Health: a positive length and an asleep or awake stage.
    let expected: Int
    let exported: [HealthExportSample]

    init(_ draft: SleepDraft) {
        expected = draft.segments.filter { $0.minutes > 0 && $0.stage != .unknown && $0.stage != .notSleep }.count
        exported = HealthExportMapping.sleep(draft.segments, bed: draft.bedTime, wake: draft.wakeTime,
                                             namespace: Self.namespace, eligible: true)
    }

    /// Segments the mapping left out (for example one that ends after wake time).
    var dropped: Int { expected - exported.count }

    /// Start times of samples that begin before the previous one ends.
    var overlaps: [Date] {
        let ordered = exported.sorted { $0.start < $1.start }
        return zip(ordered, ordered.dropFirst()).filter { $1.start < $0.end }.map { $1.start }
    }
}
