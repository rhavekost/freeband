import Foundation
@testable import Freeband

/// A `KeyVaulting` that keeps the keys in a dictionary and never touches the Keychain. It stores keys the
/// way `Vault` does (lowercased, without repeats, 32 hex characters each) and fails the way `Vault.set`
/// does: a refused write has already deleted what was stored for that band (`Vault.set` deletes the item
/// before it adds the new one).
final class InMemoryVault: KeyVaulting {
    private(set) var stored: [UUID: [String]] = [:]
    /// While true, every `setBandKeys` that has keys to store fails.
    var failWrites = false
    /// When set, this many more writes succeed and every one after them fails (a Keychain that gives out
    /// part way through an import).
    var allowedWrites: Int?

    func bandKeys(_ bandID: UUID) -> [String] { stored[bandID] ?? [] }

    @discardableResult
    func setBandKeys(_ keys: [String], for bandID: UUID) -> Bool {
        var unique: [String] = []
        for key in keys.map({ $0.lowercased() }) where key.count == 32 && !unique.contains(key) { unique.append(key) }
        guard !unique.isEmpty else {
            stored[bandID] = nil  // like Vault: no keys means the item is removed, which succeeds
            return true
        }
        stored[bandID] = nil  // like Vault.set: the old item goes first
        if let left = allowedWrites {
            allowedWrites = max(0, left - 1)
            if left == 0 { return false }
        } else if failWrites {
            return false
        }
        stored[bandID] = unique
        return true
    }

    func removeBandKey(_ bandID: UUID) { stored[bandID] = nil }
    func bandKey(_ bandID: UUID) -> String? { bandKeys(bandID).first }
}
