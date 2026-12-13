import Foundation
import Testing
@testable import Freeband

/// The sleep timeline Freeband hands to Apple Health. A stored stage segment counts whole minutes, but
/// the band's phase changes, bed time and wake time are to the second, and the band's files do not
/// line them up: a stage rounded up runs into the next one or past wake time, the first change can come
/// before the band's bed time, and two packets of one night can overlap. Health must still get one
/// clean timeline: no samples that overlap, none outside bed time to wake time, and no stage dropped.
@Suite struct SleepExportTimelineTests {
    private let namespace = UUID(uuidString: "A75B0BF5-4F98-4FF1-B70D-EA7A1993F44E")!
    private let bed = Date(timeIntervalSince1970: 1_760_390_000)

    private func at(_ seconds: Int) -> Date { bed.addingTimeInterval(TimeInterval(seconds)) }

    private func segment(_ seconds: Int, _ minutes: Int, _ stage: StageKind) -> StageSegment {
        StageSegment(start: at(seconds), minutes: minutes, stage: stage)
    }

    private func export(_ segments: [StageSegment], wake: Int) -> [HealthExportSample] {
        HealthExportMapping.sleep(segments, bed: bed, wake: at(wake), namespace: namespace, eligible: true)
    }

    /// (start, end) of each sample, in seconds after bed time.
    private func spans(_ samples: [HealthExportSample]) -> [[Int]] {
        samples.map { [Int($0.start.timeIntervalSince(bed)), Int($0.end.timeIntervalSince(bed))] }
    }

    // MARK: - One night

    @Test func roundedUpStageEndsAtTheNextChangeToTheSecond() {
        // Upstream's "sleep stages v2, five" fixture: the light stage from +10800 s to +25000 s is
        // 236.67 minutes, stored as 237, so it reaches 20 s into the awake stage after it.
        let segments = [segment(0, 60, .light), segment(3600, 90, .deep), segment(9000, 30, .rem),
                        segment(10800, 237, .light), segment(25000, 3, .awake)]
        let samples = export(segments, wake: 25200)
        #expect(spans(samples) == [[0, 3600], [3600, 9000], [9000, 10800], [10800, 25000], [25000, 25180]])
    }

    @Test func lastStageRoundedPastWakeTimeEndsAtWakeTime() {
        // 40 min 40 s to wake time, stored as 41 minutes.
        let samples = export([segment(0, 30, .deep), segment(1800, 41, .light)], wake: 1800 + 40 * 60 + 40)
        #expect(spans(samples) == [[0, 1800], [1800, 4240]])
    }

    @Test func firstChangeBeforeBedTimeStartsAtBedTime() {
        // The band's bed time is when sleep really began, which can be after the first phase change
        // (docs/ACTIVITY.md, sleep stages: bedTime).
        let samples = export([segment(-600, 40, .light), segment(1800, 30, .deep)], wake: 3600)
        #expect(spans(samples) == [[0, 1800], [1800, 3600]])
    }

    @Test func stageEntirelyOutsideTheNightIsLeftOut() {
        let samples = export([segment(-1200, 10, .awake), segment(0, 30, .light), segment(3600, 20, .rem)], wake: 1800)
        #expect(spans(samples) == [[0, 1800]])
    }

    @Test func overlappingPacketsAreCutAtTheLaterChange() {
        // Two packets of a details file whose stages overlap: the later change wins.
        let samples = export([segment(0, 30, .light), segment(1500, 20, .deep), segment(2700, 30, .rem)], wake: 4500)
        #expect(spans(samples) == [[0, 1500], [1500, 2700], [2700, 4500]])
    }

    @Test func stageHealthHasNoSampleForStillEndsTheOneBefore() {
        let samples = export([segment(0, 31, .light), segment(1830, 10, .notSleep), segment(2430, 20, .deep)], wake: 3630)
        #expect(spans(samples) == [[0, 1830], [2430, 3630]])
        #expect(samples.map(\.value) == [Int(StageKind.light.rawValue), Int(StageKind.deep.rawValue)])
    }

    @Test func twoStagesAtTheSameSecondKeepTheLaterOne() {
        let samples = export([segment(0, 10, .light), segment(600, 10, .deep), segment(600, 10, .rem)], wake: 1200)
        #expect(spans(samples) == [[0, 600], [600, 1200]])
        #expect(samples.last?.value == Int(StageKind.rem.rawValue), "neither stage at the same second is lost")
        #expect(Set(samples.map(\.identifier)).count == samples.count)
    }

    @Test func aStageShorterThanASecondAfterTrimmingIsLeftOut() {
        let samples = export([segment(0, 10, .light), segment(600, 1, .deep)], wake: 600)
        #expect(spans(samples) == [[0, 600]])
    }

    @Test func aLineOfCleanStagesIsUnchanged() {
        let segments = [segment(0, 30, .light), segment(1800, 45, .deep), segment(4500, 20, .rem), segment(5700, 5, .awake)]
        #expect(spans(export(segments, wake: 6000)) == [[0, 1800], [1800, 4500], [4500, 5700], [5700, 6000]])
    }

    // MARK: - Any night

    /// Random nights in the shapes the band's files take: off-minute changes, rounding either way, a first
    /// change before bed time, overlapping packets, repeated seconds, stages Health skips, a last stage past
    /// wake time. Seeded, so a failure names the night that broke.
    @Test func everyNightGivesAValidTimelineThatKeepsEveryStage() {
        var random = SplitMix64(seed: 0x5EED_F00D)
        for night in 0 ..< 2000 {
            let wakeSeconds = Int(random.next(in: 600 ... 12 * 3600))
            var cursor = -Int(random.next(in: 0 ... 900))
            var segments: [StageSegment] = []
            while cursor < wakeSeconds + 300 {
                let seconds = Int(random.next(in: 1 ... 5400))
                let jitter = Int(random.next(in: 0 ... 3))  // 0 down, 1 nearest, 2 up, 3 overlapping packet
                let minutes: Int
                switch jitter {
                case 0: minutes = max(seconds / 60, 1)
                case 1: minutes = max(Int((Double(seconds) / 60).rounded()), 1)
                case 2: minutes = (seconds + 59) / 60
                default: minutes = (seconds + 59) / 60 + Int(random.next(in: 1 ... 15))
                }
                let stages: [StageKind] = [.light, .deep, .rem, .awake, .notSleep, .unknown]
                segments.append(segment(cursor, minutes, stages[Int(random.next(in: 0 ... 5))]))
                if random.next(in: 0 ... 19) == 0 { segments.append(segment(cursor, minutes, .light)) }  // same second
                cursor += seconds
            }
            let samples = export(segments.shuffled(using: &random), wake: wakeSeconds)
            let wake = at(wakeSeconds)
            let ordered = samples.sorted { $0.start < $1.start }
            let label = "night \(night), wake +\(wakeSeconds) s"

            for (a, b) in zip(ordered, ordered.dropFirst()) {
                #expect(b.start >= a.end, "overlap at \(b.start) (\(label))")
            }
            for s in samples {
                #expect(s.start >= bed && s.end <= wake && s.end > s.start, "sample outside the night (\(label))")
                #expect(s.value != Int(StageKind.unknown.rawValue) && s.value != Int(StageKind.notSleep.rawValue))
                let source = segments.contains { $0.start <= s.start && s.end <= $0.end && Int($0.stage.rawValue) == s.value }
                #expect(source, "sample longer than its stage (\(label))")
            }
            #expect(Set(samples.map(\.identifier)).count == samples.count, "repeated identifier (\(label))")
            // No stage that begins during the night is lost, unless a later one begins at the same second.
            let starts = Dictionary(grouping: segments, by: \.start)
            for s in segments where s.start >= bed && s.start <= wake.addingTimeInterval(-HealthExportMapping.minimumSleepSample)
                && s.stage != .unknown && s.stage != .notSleep && starts[s.start]?.count == 1 {
                #expect(samples.contains { $0.start == s.start }, "stage at \(s.start) dropped (\(label))")
            }
            if samples.contains(where: { !($0.start >= bed && $0.end <= wake) }) { break }
        }
    }

    // MARK: - Across nights

    @Test func anEarlierSleepKeepsItsTimelineWhole() {
        // The later sleep's deep stage starts before the earlier sleep's last stage, but the earlier sleep
        // keeps that stage; the later one goes on from where it ends.
        let night = export([segment(0, 60, .light), segment(3600, 10, .awake)], wake: 4200)
        let next = HealthExportMapping.sleep([segment(3000, 30, .deep)], bed: at(3000), wake: at(4800),
                                             namespace: namespace, eligible: true)
        #expect(spans(HealthExportMapping.withoutOverlaps([night, next])) == [[0, 3600], [3600, 4200], [4200, 4800]])
    }

    @Test func twoSleepsThatOverlapLeaveTheEarlierAsItIs() {
        let first = export([segment(0, 60, .light)], wake: 3600)
        let nap = HealthExportMapping.sleep([segment(3000, 30, .deep), segment(4800, 10, .rem)], bed: at(3000), wake: at(5400),
                                            namespace: namespace, eligible: true)
        let inside = HealthExportMapping.sleep([segment(600, 10, .rem)], bed: at(600), wake: at(1200),
                                               namespace: namespace, eligible: true)
        let merged = HealthExportMapping.withoutOverlaps([first, inside, nap])  // in bed-time order
        #expect(spans(merged) == [[0, 3600], [3600, 4800], [4800, 5400]])
        let values: [Int] = [StageKind.light, StageKind.deep, StageKind.rem].map { Int($0.rawValue) }
        #expect(merged.map { $0.value } == values)
    }
}

/// A small seeded generator, so a random test fails the same way every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(in range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
}
