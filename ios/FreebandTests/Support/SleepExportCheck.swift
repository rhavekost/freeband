import Foundation
@testable import Freeband

/// What Apple Health would get for one night: the draft's segments through `HealthExportMapping.sleep`,
/// then the check `HealthExportService` makes on the batch (it falls back to daily totals when a sleep
/// sample starts before the previous one ends). Shared by the synthetic test and the local recordings suite.
struct SleepExportCheck {
    private static let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!

    /// Start times of the stages that must reach Health: a positive length, an asleep or awake stage, a
    /// start inside the night (bed time up to a second before wake time) and no other segment of positive
    /// length starting at the same second. A stage before bed time, or one a later change at the same
    /// second replaces, may be left out.
    let expectedStarts: [Date]
    let exported: [HealthExportSample]

    init(_ draft: SleepDraft) {
        let starts = Dictionary(grouping: draft.segments.filter { $0.minutes > 0 }, by: \.start)
        let lastStart = draft.wakeTime.addingTimeInterval(-HealthExportMapping.minimumSleepSample)
        expectedStarts = draft.segments.filter {
            $0.minutes > 0 && $0.stage != .unknown && $0.stage != .notSleep && starts[$0.start]?.count == 1
                && $0.start >= draft.bedTime && $0.start <= lastStart
        }.map(\.start)
        exported = HealthExportMapping.sleep(draft.segments, bed: draft.bedTime, wake: draft.wakeTime,
                                             namespace: Self.namespace, eligible: true)
    }

    /// Stages that begin during the night but have no sample starting with them.
    var dropped: Int { expectedStarts.filter { start in !exported.contains { $0.start == start } }.count }

    /// Start times of samples that begin before the previous one ends.
    var overlaps: [Date] {
        let ordered = exported.sorted { $0.start < $1.start }
        return zip(ordered, ordered.dropFirst()).filter { $1.start < $0.end }.map { $1.start }
    }
}
