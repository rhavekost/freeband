import Foundation
import Testing
@testable import Freeband

/// Runs the app's own parser and sleep mapping over the maintainer's real band files in
/// ios/FreebandTests/LocalRecordings/ (see the README there). Skipped when the folder holds nothing but
/// the README, so CI and a fresh clone never run it. The files are health data: failure messages name a
/// file and what went wrong, never its contents.
@Suite(.enabled(if: LocalRecordings.available))
struct LocalRecordingTests {
    /// The folder's files as test arguments. Arguments are read before the suite's condition is
    /// looked at, so with an empty folder this is an empty list, which runs no cases.
    static let recordings: [LocalRecording] = LocalRecordings.files.map(LocalRecording.init)

    @Test(arguments: recordings)
    func everyLocalFileParsesWithoutError(_ recording: LocalRecording) throws {
        let result = ActivityParser.parse(try recording.data())
        #expect(result.error == nil, "\(recording.name): \(result)")
    }

    @Test(arguments: recordings)
    func localSleepFilesYieldStages(_ recording: LocalRecording) throws {
        let result = ActivityParser.parse(try recording.data())
        // A sleep file is one the parser reads as sleep (decided by the file id's type, as in the app).
        switch result.payload {
        case let .sleepDetails(details) where details.sessionFromSpans:
            // Skipped on purpose: no stage words and no summary, so the session comes from the
            // fell-asleep and woke-up events and has no stages by design.
            return
        case .sleepDetails, .sleepStages:
            break
        default:
            return
        }
        // The app's own mapping. A sleep file that gives no draft has no session (nothing to report, or
        // wake before bed): that is recorded, so a real night the mapper loses does not pass silently.
        let drafts = IngestMapper.map(result).sleeps
        try #require(!drafts.isEmpty, "\(recording.name): parsed as sleep but the mapper gave no sleep draft")
        for draft in drafts {
            #expect(draft.segments.contains { $0.stage.isSleep }, "\(recording.name): no deep, light or REM segment")

            // A segment counts whole minutes, so it may run under a minute into the next change (Health
            // export trims that); a minute or more means two of the file's packets overlap.
            let ordered = draft.segments.sorted { $0.start < $1.start }
            for (earlier, later) in zip(ordered, ordered.dropFirst()) {
                #expect(earlier.end.timeIntervalSince(later.start) < 60,
                        "\(recording.name): segments overlap by a minute or more at \(later.start)")
            }
            // No tolerance for what reaches Health.
            let export = SleepExportCheck(draft)
            #expect(export.overlaps.isEmpty, "\(recording.name): Health export samples overlap at \(export.overlaps)")
            #expect(export.dropped == 0, "\(recording.name): Health export drops \(export.dropped) stage(s) that begin during the night")
        }
    }
}

/// One file of the folder as a test argument; reads its bytes only when a test asks, and prints as its name.
struct LocalRecording: Sendable, CustomTestStringConvertible {
    let url: URL
    var name: String { url.lastPathComponent }
    var testDescription: String { name }

    func data() throws -> Data { try Data(contentsOf: url) }
}
