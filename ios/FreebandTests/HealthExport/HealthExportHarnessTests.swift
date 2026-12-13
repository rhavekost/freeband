import Testing

@Suite struct HealthExportHarnessTests {
    /// The number of checks in the port: 28 `check(...)` calls plus the 2 expected-throw checks of
    /// ios/tests/health-export/main.swift. It is not `HarnessCounts.expected("health-export")`: that
    /// file records how many "checks passed" lines the upstream program prints (2, one per group),
    /// not how many assertions it makes.
    static let portCheckCount = 30

    @Test func healthExportHarnessMatchesUpstream() {
        let r = HealthExportHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == Self.portCheckCount)
    }
}
