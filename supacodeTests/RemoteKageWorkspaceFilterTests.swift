import Foundation
import Testing

@testable import supacode

/// Which workspace each remote host's sidebar shows, the same model as the
/// "This Mac" workspace picker: one workspace at a time, or all projects.
@MainActor
struct RemoteKageWorkspaceFilterTests {
  private let hostA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
  private let hostB = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!

  @Test func everyHostShowsAllProjectsByDefault() {
    let filter = RemoteKageWorkspaceFilter()

    #expect(filter.workspaceID(for: hostA) == nil)
    #expect(filter.workspaceID(for: hostB) == nil)
  }

  @Test func eachHostKeepsItsOwnWorkspace() {
    var filter = RemoteKageWorkspaceFilter()

    filter.setWorkspace("w1", for: hostA)

    #expect(filter.workspaceID(for: hostA) == "w1")
    #expect(filter.workspaceID(for: hostB) == nil)
  }

  @Test func choosingAllProjectsForgetsTheWorkspace() {
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("w1", for: hostA)

    filter.setWorkspace(nil, for: hostA)

    #expect(filter == RemoteKageWorkspaceFilter())
  }

  @Test func revealingARowInAnotherWorkspaceSwitchesToThatWorkspace() {
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("w1", for: hostA)
    filter.setWorkspace("w9", for: hostB)

    let revealed = filter.revealing(host: hostA, group: .workspace("w2"))

    #expect(revealed.workspaceID(for: hostA) == "w2")
    #expect(revealed.workspaceID(for: hostB) == "w9")
  }

  @Test func revealingARowInNoWorkspaceShowsAllProjects() {
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("w1", for: hostA)

    let revealed = filter.revealing(host: hostA, group: .ungrouped)

    #expect(revealed.workspaceID(for: hostA) == nil)
  }

  @Test func revealingAVisibleRowChangesNothing() {
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("w1", for: hostA)

    #expect(filter.revealing(host: hostA, group: .workspace("w1")) == filter)
    #expect(filter.revealing(host: hostB, group: .workspace("w5")) == filter)
    #expect(filter.revealing(host: hostA, group: nil) == filter)
  }

  @Test func roundTripsThroughItsPersistedRawValue() throws {
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("w1", for: hostA)
    filter.setWorkspace("w/2", for: hostB)

    let restored = try #require(RemoteKageWorkspaceFilter(rawValue: filter.rawValue))

    #expect(restored == filter)
  }

  @Test func garbageRawValueIsRejectedSoStorageFallsBackToDefault() {
    #expect(RemoteKageWorkspaceFilter(rawValue: "not json") == nil)
    #expect(RemoteKageWorkspaceFilter(rawValue: "") == nil)
  }
}
