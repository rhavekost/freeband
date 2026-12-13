import Foundation
import SQLite3
@testable import Freeband

// Port of ios/tests/keystore/main.swift: checks KeyLoader against synthetic Mi Fitness caches.
// Conditions and values are the upstream program's. What differs:
//   - the runner plumbing: top-level code is `KeyStoreHarness.run()`; upstream's `precondition`
//     (which would crash the app hosting the tests) records a failure instead, and each `OK` line
//     it printed is one counted pass (5).
//   - the device identifiers: upstream's synthetic band carries a real band's Bluetooth address and
//     name suffix. They are replaced by the made-up `AA:BB:CC:DD:5E:6F` / `5E6F` (and the lower-case
//     `aa:bb:cc:dd:5e:6f`) in the data and in the expectation alike, as the repo rules require.
//     `AA:BB:CC:DD:8F:89` is upstream's own made-up address and stays.
//
// The counters below are file-scope state: this file has exactly one test that calls `run()`, so
// nothing else touches them while it runs. Keep it that way.

@objc(MHWFakeDevice) fileprivate final class FakeDevice: NSObject, NSCoding {
    let name: String, key: String, mac: String
    init(_ name: String, _ key: String, _ mac: String) { self.name = name; self.key = key; self.mac = mac }
    func encode(with c: NSCoder) { c.encode(name, forKey: "name"); c.encode(key, forKey: "encryptKey"); c.encode(mac, forKey: "mac"); c.encode(42, forKey: "did") }
    init?(coder: NSCoder) { nil }
}

fileprivate var passed = 0
fileprivate var failures: [String] = []

/// Upstream's `precondition(condition, message)`, recording the failure instead of trapping.
/// Returns whether the condition held.
@discardableResult
fileprivate func require(_ condition: Bool, _ message: @autoclosure () -> String) -> Bool {
    if !condition { failures.append(message()) }
    return condition
}

enum KeyStoreHarness {
    /// Runs every check once and reports the passed count and the text of each failure.
    static func run() -> HarnessResult {
        passed = 0
        failures = []

let hex = "00112233445566778899aabbccddeeff"
func check(_ label: String, _ keys: [BandKey], name: String) {
    if require(keys.count == 1 && keys[0].hex == hex && keys[0].name == name && keys[0].data.count == 16, "\(label): \(keys)") {
        passed += 1
    }
}

// 1. custom class objects
let custom = try! NSKeyedArchiver.archivedData(withRootObject: [FakeDevice("Xiaomi Smart Band 10 Pro 5E6F", "0x" + hex.uppercased(), "AA:BB:CC:DD:5E:6F"), FakeDevice("Other", "nope", "")], requiringSecureCoding: false)
check("custom-class archive", KeyLoader.parseRegisterList(custom), name: "Xiaomi Smart Band 10 Pro 5E6F")

// 2. NSDictionary with the key as 16 bytes of NSData
let keyData = Data((0..<16).map { UInt8($0 * 0x11) })
let dictArchive = try! NSKeyedArchiver.archivedData(withRootObject: [["name": "Band Dict", "encryptKey": keyData] as NSDictionary], requiringSecureCoding: false)
check("NSDictionary archive", KeyLoader.parseRegisterList(dictArchive), name: "Band Dict")

// 3. whole folder: region-specific entry stored in data/<filename>, not inline
let root = FileManager.default.temporaryDirectory.appendingPathComponent("mifit-\(UUID().uuidString)")
let cache = root.appendingPathComponent("MHWCahe/123/VirtualDevice_registerList")
try! FileManager.default.createDirectory(at: cache.appendingPathComponent("data"), withIntermediateDirectories: true)
try! custom.write(to: cache.appendingPathComponent("data/f1"))
var db: OpaquePointer?
sqlite3_open(cache.appendingPathComponent("manifest.sqlite").path, &db)
sqlite3_exec(db, "CREATE TABLE manifest (key text, filename text, size integer, inline_data blob, modification_time integer, last_access_time integer, extended_data blob, primary key(key)); INSERT INTO manifest(key, filename, size) VALUES ('registerList_sg', 'f1', \(custom.count)); INSERT INTO manifest(key, inline_data) VALUES ('other', x'00');", nil, nil, nil)
sqlite3_close(db)
check("folder, registerList_sg in data/ file", try! KeyLoader.load(from: root), name: "Xiaomi Smart Band 10 Pro 5E6F")

// 4. diagnostics when nothing matches never include key material
sqlite3_open(cache.appendingPathComponent("manifest.sqlite").path, &db)
sqlite3_exec(db, "DELETE FROM manifest WHERE key LIKE 'registerList%';", nil, nil, nil)
sqlite3_close(db)
do {
    _ = try KeyLoader.load(from: root)
    require(false, "diagnostics: expected failure")
} catch {
    let message = error.localizedDescription
    if require(!message.contains(hex) && message.contains("other"), message) { passed += 1 }
}
try? FileManager.default.removeItem(at: root)

// 5. one band per MAC, a Pro name wins
let dupes = [BandKey(name: "Xiaomi Smart Band 10", mac: "AA:BB:CC:DD:5E:6F", hex: String(repeating: "a", count: 32)),
             BandKey(name: "Xiaomi Smart Band 10 Pro   ", mac: "aa:bb:cc:dd:5e:6f", hex: String(repeating: "b", count: 32)),
             BandKey(name: "Xiaomi Smart Band 10", mac: "AA:BB:CC:DD:8F:89", hex: String(repeating: "c", count: 32)),
             BandKey(name: "Xiaomi Smart Band 10", mac: "AA:BB:CC:DD:8F:89", hex: String(repeating: "d", count: 32))]
let groups = BandKey.groupedByBand(dupes)
let grouped = require(groups.count == 2 && groups[0].count == 2 && groups[1].count == 2, "\(groups)")
let named = grouped && require(BandKey.bestName(groups[0]) == "Xiaomi Smart Band 10 Pro", BandKey.bestName(groups[0]))
if named { passed += 1 }

        return HarnessResult(passed: passed, failures: failures)
    }
}
