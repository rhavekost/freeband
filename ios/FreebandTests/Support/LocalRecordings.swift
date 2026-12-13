import Foundation

/// The maintainer's own band files, kept out of the repository (ios/FreebandTests/LocalRecordings/ is
/// git-ignored and a pre-commit hook refuses it; see the README in that folder).
///
/// The test plans set `FREEBAND_LOCAL_RECORDINGS` to the folder in the source tree. With nothing in it
/// but the README (CI, a fresh clone) `available` is false and the suites that read it are skipped.
enum LocalRecordings {
    static let environmentKey = "FREEBAND_LOCAL_RECORDINGS"
    static let readmeName = "README.md"

    /// The folder the test plan points at; nil when the variable is unset or empty.
    static var folder: URL? {
        guard let path = ProcessInfo.processInfo.environment[environmentKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The recordings, sorted by name: regular files in the folder, without the README and dotfiles.
    static var files: [URL] {
        guard let folder,
              let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        return urls
            .filter { $0.lastPathComponent != readmeName && !$0.lastPathComponent.hasPrefix(".") }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// True when the folder holds at least one recording.
    static var available: Bool { !files.isEmpty }
}
