import Foundation
import HealthKit
@testable import Freeband

/// A `HealthKitWriting` that records what it is asked to do and never touches `HKHealthStore`.
/// `saved` and `deleted` list every call's writes or identifiers in the order they were made, so a test
/// can count them and compare identifiers.
final class FakeHealthKitWriter: HealthKitWriting {
    struct Failure: Error, Equatable { let label: String }

    var available = true
    /// Kinds whose write permission is refused (`status(for:)` answers `.sharingDenied`).
    var denied: Set<HealthExportKind> = []
    /// Thrown by the next `save` (after the call is recorded), then cleared.
    var failNextSave: Error?
    private(set) var saved: [HealthExportWrite] = []
    private(set) var deleted: [(identifiers: [String], kind: HealthExportKind)] = []
    /// The same writes grouped by `save` call, in call order.
    private(set) var savedBatches: [[HealthExportWrite]] = []

    func status(for kind: HealthExportKind) -> HKAuthorizationStatus {
        denied.contains(kind) ? .sharingDenied : .sharingAuthorized
    }

    func requestAuthorization() async throws {}

    func save(_ writes: [HealthExportWrite]) async throws {
        savedBatches.append(writes)
        saved += writes
        if let error = failNextSave {
            failNextSave = nil
            throw error
        }
    }

    func delete(identifiers: [String], kind: HealthExportKind) async throws {
        deleted.append((identifiers, kind))
    }

    /// Every identifier passed to `delete`, in call order.
    var deletedIdentifiers: [String] { deleted.flatMap(\.identifiers) }
}
