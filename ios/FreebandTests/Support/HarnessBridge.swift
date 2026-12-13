import Foundation

/// What one ported upstream program (`ios/tests/<name>/main.swift`) reports: how many assertions
/// passed, and the text of every failed one.
struct HarnessResult {
    let passed: Int
    let failures: [String]
}

/// The assertion counts the upstream programs reach, recorded by `make harness --counts` in
/// `harness-counts.txt` (lines `count <name> <passed>`). A ported harness must reach the same count,
/// so a port that silently drops or adds assertions fails its test.
enum HarnessCounts {
    private static let fileName = "harness-counts.txt"

    /// The recorded count for `name`. A missing file, a malformed line or an unknown name stops the
    /// test run with a message: a count that quietly became 0 would make a broken port look green.
    static func expected(_ name: String) -> Int {
        let url = Fixtures.url(fileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("HarnessCounts: cannot read \(fileName) at \(url.path)")
        }
        var found: Int?
        for (index, line) in text.split(whereSeparator: \.isNewline).enumerated() {
            let fields = line.split(separator: " ")
            guard fields.count == 3, fields[0] == "count", let count = Int(fields[2]) else {
                fatalError("HarnessCounts: malformed line \(index + 1) in \(fileName): '\(line)'")
            }
            if fields[1] == name { found = count }
        }
        guard let found else { fatalError("HarnessCounts: no count for '\(name)' in \(fileName)") }
        return found
    }
}
