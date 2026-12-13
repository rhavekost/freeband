import Testing

@Suite struct BackgroundRefreshHarnessTests {
    /// The number of checks in the port: the 3 `precondition`s of ios/tests/background-refresh/main.swift.
    /// It is not `HarnessCounts.expected("background-refresh")`: that file records 1 for the whole
    /// program (it prints one line on success), not how many assertions it makes.
    static let portCheckCount = 3

    @Test func backgroundRefreshHarnessMatchesUpstream() {
        let r = BackgroundRefreshHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == Self.portCheckCount)
    }
}
