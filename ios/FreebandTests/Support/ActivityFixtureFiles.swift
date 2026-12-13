import Foundation
import SwiftData
@testable import Freeband

/// Builds activity files from the bundled synthetic fixtures (`activity/fixtures`) and stores them as the
/// app does, so tests can run `ActivityIngest` on real parser input without a band.
enum ActivityFixtureFiles {
    struct Missing: Error { let name: String }

    /// The bytes of the first fixture file whose name contains `nameContains`, with a CRC when the
    /// fixture has none (as the assembler delivers them).
    static func data(_ nameContains: String) throws -> Data {
        let dir = Fixtures.url("activity/fixtures")
        for file in ["synthetic.json", "gb_daily_summary.json", "gb_manual_samples_v1.json"] {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent(file))) as? [String: Any]
            for c in json?["cases"] as? [[String: Any]] ?? [] where (c["name"] as? String ?? "").contains(nameContains) {
                let hex = (c["hex"] as? String ?? "").filter(\.isHexDigit)
                var bytes: [UInt8] = stride(from: 0, to: hex.count, by: 2).map { offset in
                    let i = hex.index(hex.startIndex, offsetBy: offset)
                    return UInt8(hex[i ..< hex.index(i, offsetBy: 2)], radix: 16)!
                }
                if c["has_crc"] as? Bool == false {
                    bytes += crc(of: bytes)
                }
                return Data(bytes)
            }
        }
        throw Missing(name: nameContains)
    }

    /// The four CRC bytes (little endian) that close a file.
    static func crc(of body: [UInt8]) -> [UInt8] {
        let value = ActivityCRC32.checksum(body)
        return (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }
    }

    /// The same file with the byte at `index` replaced and the closing CRC recomputed.
    static func patched(_ data: Data, at index: Int, to byte: UInt8) -> Data {
        var bytes = Array(data)
        bytes[index] = byte
        let body = Array(bytes.dropLast(4))
        return Data(body + crc(of: body))
    }

    /// The same file moved to another day: its timestamps (the id's and every one inside the body, which
    /// all lie within three days of it) move by a whole number of days so the file's id falls on `day`
    /// (UTC) at the same time of day; the closing CRC is recomputed. For a long history built from one fixture.
    static func shifted(_ data: Data, toDayOf day: Date) -> Data {
        let base = (0 ..< 4).reduce(Int64(0)) { $0 | Int64(data[data.startIndex + $1]) << (8 * Int64($1)) }
        return shifted(data, bySeconds: (Int64(day.timeIntervalSince1970) / 86_400 - base / 86_400) * 86_400)
    }

    /// The same file with its id and every timestamp inside it (all within three days of the id's) moved by
    /// `delta` seconds; the closing CRC is recomputed. A different id, so it is stored as another file.
    static func shifted(_ data: Data, bySeconds delta: Int64) -> Data {
        var bytes = Array(data.dropLast(4))
        func word(_ i: Int) -> Int64 { (0 ..< 4).reduce(0) { $0 | Int64(bytes[i + $1]) << (8 * Int64($1)) } }
        let base = word(0)
        var i = 0
        while i + 4 <= bytes.count {
            if abs(word(i) - base) < 3 * 86_400 {
                let moved = word(i) + delta
                for k in 0 ..< 4 { bytes[i + k] = UInt8(truncatingIfNeeded: moved >> (8 * Int64(k))) }
                i += 4
            } else {
                i += 1
            }
        }
        return Data(bytes + crc(of: bytes))
    }

    /// Stores a file as the app does (`AppModel.storeActivityFile`): a new row, or the existing one
    /// reset to unparsed when the same file arrives again.
    static func store(_ data: Data, band: UUID, in context: ModelContext) throws {
        guard let id = ActivityFileID(data.prefix(7)) else { throw Missing(name: "a file id in the first 7 bytes") }
        let existing = try context.fetch(FetchDescriptor<ActivityBlob>()).first { $0.bandID == band && $0.fileID == id.hex }
        if let existing {
            existing.data = data
            existing.fetchedAt = Date()
            existing.parsedAt = nil
            existing.parserVersion = 0
            existing.parseStatus = ParseStatus.pending.rawValue
        } else {
            context.insert(ActivityBlob(bandID: band, id: id, data: data))
        }
        try context.save()
    }
}
