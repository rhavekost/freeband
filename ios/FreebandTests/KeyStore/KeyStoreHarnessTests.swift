import Testing

@Suite struct KeyStoreHarnessTests {
    @Test func keyStoreHarnessMatchesUpstream() {
        let r = KeyStoreHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("keystore"))
    }
}
