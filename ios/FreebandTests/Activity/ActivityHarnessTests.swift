import Testing

@Suite struct ActivityHarnessTests {
    @Test func activityHarnessMatchesUpstream() {
        let r = ActivityHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("activity"))
    }
}
