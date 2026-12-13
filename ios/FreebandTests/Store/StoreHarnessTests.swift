import Testing

@Suite struct StoreHarnessTests {
    @MainActor @Test func storeHarnessMatchesUpstream() async {
        let r = await StoreHarness.run()
        #expect(r.failures.isEmpty, "\(r.failures)")
        #expect(r.passed == HarnessCounts.expected("store"))
    }
}
