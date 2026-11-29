import Foundation
import Testing

@testable import supacode

@MainActor
struct RemoteKageSidebarExpansionTests {
  private let hostA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
  private let hostB = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!

  @Test func everythingIsExpandedByDefault() {
    let expansion = RemoteKageSidebarExpansion()

    #expect(expansion.isHostExpanded(hostA))
    #expect(expansion.collapsedBranchGroups(host: hostA, repository: "/r/a").isEmpty)
  }

  @Test func collapsingAHostLeavesOtherHostsAlone() {
    var expansion = RemoteKageSidebarExpansion()

    expansion.setHost(hostA, expanded: false)

    #expect(!expansion.isHostExpanded(hostA))
    #expect(expansion.isHostExpanded(hostB))
  }

  @Test func expandingAgainForgetsTheCollapse() {
    var expansion = RemoteKageSidebarExpansion()
    expansion.setHost(hostA, expanded: false)

    expansion.setHost(hostA, expanded: true)

    #expect(expansion == RemoteKageSidebarExpansion())
  }

  @Test func revealingOpensTheHostAndTheBranchGroupsAboveTheWorktreeButNothingElse() {
    var expansion = RemoteKageSidebarExpansion()
    expansion.setHost(hostA, expanded: false)
    expansion.setHost(hostB, expanded: false)
    let feature = RemoteKageBranchNesting.GroupKey(bucket: .unpinned, prefix: "feature")
    let other = RemoteKageBranchNesting.GroupKey(bucket: .unpinned, prefix: "other")
    expansion.setBranchGroup(host: hostA, repository: "/r/a", feature, expanded: false)
    expansion.setBranchGroup(host: hostA, repository: "/r/a", other, expanded: false)

    let revealed = expansion.revealing(
      .init(hostID: hostA, groupID: .workspace("w1"), repositoryID: "/r/a", branch: "feature/login"))

    #expect(revealed.isHostExpanded(hostA))
    #expect(!revealed.isHostExpanded(hostB))
    #expect(revealed.collapsedBranchGroups(host: hostA, repository: "/r/a") == [other])
  }

  @Test func revealingSomethingAlreadyVisibleChangesNothing() {
    var expansion = RemoteKageSidebarExpansion()
    expansion.setHost(hostB, expanded: false)

    let revealed = expansion.revealing(.init(hostID: hostA, groupID: .workspace("w1")))

    #expect(revealed == expansion)
  }

  @Test func roundTripsThroughItsPersistedRawValue() throws {
    var expansion = RemoteKageSidebarExpansion()
    expansion.setHost(hostA, expanded: false)
    expansion.setBranchGroup(
      host: hostB, repository: "/r/b", .init(bucket: .pinned, prefix: "feat"), expanded: false)

    let restored = try #require(RemoteKageSidebarExpansion(rawValue: expansion.rawValue))

    #expect(restored == expansion)
  }

  @Test func rawValueIsStableRegardlessOfInsertionOrder() {
    var first = RemoteKageSidebarExpansion()
    first.setHost(hostA, expanded: false)
    first.setHost(hostB, expanded: false)
    var second = RemoteKageSidebarExpansion()
    second.setHost(hostB, expanded: false)
    second.setHost(hostA, expanded: false)

    #expect(first.rawValue == second.rawValue)
  }

  @Test func garbageRawValueIsRejectedSoStorageFallsBackToDefault() {
    #expect(RemoteKageSidebarExpansion(rawValue: "not json") == nil)
    #expect(RemoteKageSidebarExpansion(rawValue: "") == nil)
  }
}
