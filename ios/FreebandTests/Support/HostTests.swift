import Foundation
import Testing
@testable import Freeband

@Suite struct HostTests {
    @Test func hostLaunchSkipsRealSession() { #expect(TestHost.isUnitTestHost) }

    @Test func inMemoryContainerOpens() throws { _ = try inMemoryContainer() }

    @Test func fixturesAreBundled() {
        #expect(FileManager.default.fileExists(atPath: Fixtures.url("activity/fixtures/synthetic.json").path))
    }
}
