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

    /// Seconds: half the minute a segment's length is rounded to.
    static let roundingSlack: TimeInterval = 30

    @Test(arguments: recordings)
    func everyLocalFileParsesWithoutError(_ recording: LocalRecording) throws {
        let result = ActivityParser.parse(try recording.data())
        #expect(result.error == nil, "\(recording.name): \(result)")
    }

    @Test func localSleepFilesYieldStages() throws {
        for recording in Self.recordings {
            let result = ActivityParser.parse(try recording.data())
            // A sleep file is one the parser reads as sleep (decided by the file id's type, as in the app).
            switch result.payload {
            case let .sleepDetails(details) where details.sessionFromSpans:
                // No stage words and no summary: the session comes from the fell-asleep and woke-up
                // events, and has no stages by design.
                continue
            case .sleepDetails, .sleepStages:
                break
            default:
                continue
            }
            // The app's own mapping; no draft means no session (nothing to report, or wake before bed).
            for draft in IngestMapper.map(result).sleeps {
                #expect(draft.segments.contains { $0.stage.isSleep }, "\(recording.name): no deep, light or REM segment")

                // The mapper rounds each segment to whole minutes, so a phase change that does not fall on a
                // minute can overshoot the next one by up to half a minute. Anything more is a real overlap.
                let ordered = draft.segments.sorted { $0.start < $1.start }
                for (earlier, later) in zip(ordered, ordered.dropFirst()) {
                    #expect(earlier.end.timeIntervalSince(later.start) < Self.roundingSlack,
                            "\(recording.name): segments overlap at \(later.start)")
                }
            }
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
