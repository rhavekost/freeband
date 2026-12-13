import Testing

@Suite struct ProtocolHarnessTests {
    @Test func protocolHarnessMatchesUpstream() {
        let r = ProtocolHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("protocol"))
    }
}
