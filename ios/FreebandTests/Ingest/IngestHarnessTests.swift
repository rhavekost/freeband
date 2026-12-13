import Testing

@Suite struct IngestHarnessTests {
    @Test func ingestHarnessMatchesUpstream() {
        let r = IngestHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("ingest"))
    }
}
