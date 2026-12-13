import Testing

@Suite struct AnalyticsHarnessTests {
    @Test func analyticsHarnessMatchesUpstream() {
        let r = AnalyticsHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("analytics"))
    }
}
