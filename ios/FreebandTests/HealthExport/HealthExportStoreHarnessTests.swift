import Testing

@Suite struct HealthExportStoreHarnessTests {
    /// The number of `check(...)` calls in the port of ios/tests/health-export/store/main.swift. It is
    /// not `HarnessCounts.expected("health-export-store")`: that file records the one "checks passed"
    /// line the upstream program prints (1), not how many assertions it makes.
    static let portCheckCount = 43

    @MainActor @Test func healthExportStoreHarnessMatchesUpstream() async {
        let r = await HealthExportStoreHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == Self.portCheckCount)
    }
}
