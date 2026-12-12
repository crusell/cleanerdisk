import Testing
@testable import DiskScan

@Suite struct CloudPolicyTests {
    @Test func applySetsTheProcessPolicy() {
        CloudPolicy.apply()
        #expect(CloudPolicy.isApplied)
    }
}
