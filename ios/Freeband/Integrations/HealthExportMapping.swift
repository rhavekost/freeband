import Foundation

/// Converts only explicitly eligible real-band inputs. Callers must establish provenance and
/// timestamp integrity before setting `eligible`; derived UI data alone does not establish either.
enum HealthExportMapping {
    static func minutes(_ series: MinuteSeries, namespace: UUID, eligible: Bool) -> [HealthExportSample] {
        guard eligible else { return [] }
        let start = series.day.start(offsetMinutes: series.tzOffsetMinutes)
        var samples: [HealthExportSample] = []
        for index in 0 ..< MinuteSeries.slots {
            let time = start.addingTimeInterval(TimeInterval(index * 60))
            if let steps = series.steps[index], steps > 0 {
                samples.append(.init(namespace: namespace, kind: .steps, start: time,
                                     end: time.addingTimeInterval(60), value: steps))
            }
            if let heartRate = ValidRange.hr(series.heartRate[index]) {
                samples.append(.init(namespace: namespace, kind: .heartRate, start: time,
                                     end: time, value: heartRate))
            }
            if let oxygen = ValidRange.spo2(series.spo2[index]) {
                samples.append(.init(namespace: namespace, kind: .oxygen, start: time, end: time, value: oxygen))
            }
        }
        return samples
    }

    /// Shortest sleep sample written; anything shorter after trimming is left out.
    static let minimumSleepSample: TimeInterval = 1

    /// One night's stages as Health samples, one per stage, in time order, none overlapping and all
    /// between bed time and wake time.
    ///
    /// A segment counts whole minutes, but the band's phase changes, bed time and wake time are to the
    /// second and its files do not line them up: a stage rounded up runs into the next change or past wake
    /// time, the first change can come before bed time (the band's bed time is when sleep really began),
    /// and two packets of one night may overlap ([UNVERIFIED]: repeats with the same packet time are
    /// measured and already removed by the parser; packets with different times overlapping are not). So a
    /// sample starts at the later of its change and bed time, and ends at the earliest of its own end, the
    /// next change and wake time: the later change wins. A stage rounded down ends up to half a minute
    /// before the next change, which leaves that gap in Health.
    /// Stages Health has no sample for (unknown, not asleep) still end the stage before them. Of two
    /// changes at the same second the later one in `segments` is kept.
    static func sleep(_ segments: [StageSegment], bed: Date, wake: Date,
                      namespace: UUID, eligible: Bool) -> [HealthExportSample] {
        guard eligible, bed < wake else { return [] }
        let ordered = segments.filter { $0.minutes > 0 }.sorted { $0.start < $1.start }  // stable
        var result: [HealthExportSample] = []
        for (index, segment) in ordered.enumerated() {
            let next = index + 1 < ordered.count ? ordered[index + 1].start : wake
            guard next > segment.start, segment.stage != .unknown, segment.stage != .notSleep else { continue }
            let start = max(segment.start, bed)
            let end = min(segment.end, next, wake)
            guard end.timeIntervalSince(start) >= minimumSleepSample else { continue }
            result.append(.init(namespace: namespace, kind: .sleep, start: start, end: end,
                                value: Int(segment.stage.rawValue)))
        }
        return result
    }

    /// The timelines of several sleeps (a night and a nap that overlaps it, say) as one timeline Health
    /// accepts. `sleeps` are in bed-time order, each from `sleep(...)`. An earlier sleep keeps its timeline
    /// whole; a later one goes on where everything before it ends: a sample that starts earlier is moved to
    /// start there, and one left shorter than `minimumSleepSample` is dropped. The result is in time order.
    /// A later sleep's stages that fall in a gap of an earlier one (its not-asleep span, say) are dropped
    /// too: "where everything before it ends" is the earlier sleep's last sample, not its coverage.
    static func withoutOverlaps(_ sleeps: [[HealthExportSample]]) -> [HealthExportSample] {
        var result: [HealthExportSample] = []
        var reached = Date.distantPast
        for sample in sleeps.flatMap({ $0.sorted { $0.start < $1.start } }) {
            let start = max(sample.start, reached)
            guard sample.end.timeIntervalSince(start) >= minimumSleepSample else { continue }
            result.append(start == sample.start ? sample
                          : .init(namespace: sample.namespace, kind: sample.kind, start: start, end: sample.end, value: sample.value))
            reached = sample.end
        }
        return result
    }

    /// SDNN in milliseconds, calculated from RR intervals rather than the nightly RMSSD.
    /// Require an independently placeable packet time; never invent a Health sample time.
    static func variability(_ segments: [RRSegment], bed: Date, wake: Date,
                            namespace: UUID, eligible: Bool) -> [HealthExportSample] {
        guard eligible, bed < wake else { return [] }
        var samples: [HealthExportSample] = []
        for segment in segments {
            let candidates = [1.0, 1000.0, 1_000_000_000.0].map {
                Date(timeIntervalSince1970: Double(segment.tsRaw) / $0)
            }.filter { $0 >= bed && $0 < wake }
            guard candidates.count == 1, let start = candidates.first else { continue }
            var elapsed = 0.0, windowStart = 0.0
            var beats: [Int] = []
            func close() {
                let duration = elapsed - windowStart
                defer { windowStart = elapsed; beats = [] }
                let begin = start.addingTimeInterval(windowStart), end = start.addingTimeInterval(elapsed)
                guard duration >= HRV.minWindowSeconds, end <= wake, beats.count >= 2 else { return }
                var valid = Set<Int>()
                var pairs = 0
                for i in 1 ..< beats.count {
                    let a = beats[i - 1], b = beats[i]
                    guard HRV.rrRange.contains(a), HRV.rrRange.contains(b),
                          Double(abs(b - a)) <= HRV.maxJump * Double(a) else { continue }
                    pairs += 1; valid.insert(i - 1); valid.insert(i)
                }
                guard pairs >= HRV.minDifferences,
                      Double(pairs) >= HRV.minValidFraction * Double(beats.count - 1) else { return }
                let values = valid.sorted().map { Double(beats[$0]) }
                let mean = values.reduce(0, +) / Double(values.count)
                let variance = values.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(values.count)
                let sdnn = variance.squareRoot()
                guard sdnn.isFinite else { return }
                samples.append(.init(namespace: namespace, kind: .heartRateVariability,
                                     start: begin, end: end, value: Int(sdnn.rounded())))
            }
            for rr in segment.intervalsMs {
                beats.append(rr)
                elapsed += Double(min(max(rr, 0), HRV.rrRange.upperBound)) / 1000
                if elapsed - windowStart >= HRV.windowSeconds { close() }
            }
            close()
        }
        // Overlapping packets do not represent independent time windows.
        let sorted = samples.sorted { $0.start < $1.start }
        var nonoverlapping: [HealthExportSample] = []
        for sample in sorted {
            if let last = nonoverlapping.last, sample.start < last.end { continue }
            nonoverlapping.append(sample)
        }
        return nonoverlapping
    }

}
