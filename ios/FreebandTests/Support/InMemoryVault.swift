import Foundation
@testable import Freeband

/// A `KeyVaulting` that keeps the keys in a dictionary and never touches the Keychain. It stores keys the
/// way `Vault` does (lowercased, without repeats, 32 hex characters each) so a test sees what the app would.
final class InMemoryVault: KeyVaulting {
    private(set) var stored: [UUID: [String]] = [:]
    /// While true, `setBandKeys` stores nothing and answers false, as a Keychain that refuses an item.
    var failWrites = false

    func bandKeys(_ bandID: UUID) -> [String] { stored[bandID] ?? [] }

    @discardableResult
    func setBandKeys(_ keys: [String], for bandID: UUID) -> Bool {
        guard !failWrites else { return false }
        var unique: [String] = []
        for key in keys.map({ $0.lowercased() }) where key.count == 32 && !unique.contains(key) { unique.append(key) }
        stored[bandID] = unique.isEmpty ? nil : unique
        return true
    }

    func removeBandKey(_ bandID: UUID) { stored[bandID] = nil }
    func bandKey(_ bandID: UUID) -> String? { bandKeys(bandID).first }
}
