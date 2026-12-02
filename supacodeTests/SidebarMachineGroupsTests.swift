import Foundation
import Testing

@testable import supacode

@MainActor
struct SidebarMachineGroupsTests {
  private let selection = RemoteKageSelection(
    hostID: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
    worktreeID: "/r/a"
  )

  // MARK: - Local sections.

  @Test func anExpandedThisMacShowsEverySection() {
    #expect(SidebarMachineGroups.visibleLocalSections([1, 2, 3], isThisMacExpanded: true) == [1, 2, 3])
  }

  @Test func aCollapsedThisMacHidesEverySection() {
    #expect(SidebarMachineGroups.visibleLocalSections([1, 2, 3], isThisMacExpanded: false).isEmpty)
  }

  // MARK: - Which group a selection lives in.

  @Test func localSelectionsBelongToThisMac() {
    #expect(SidebarMachineGroup.containing(.worktree("/w")) == .thisMac)
    #expect(SidebarMachineGroup.containing(.archivedWorktrees) == .thisMac)
    #expect(SidebarMachineGroup.containing(.failedRepository("/r")) == .thisMac)
  }

  @Test func aRemoteSelectionIsNotInThisMac() {
    // Each host is its own machine heading now; the reveal opens the host itself.
    #expect(SidebarMachineGroup.containing(.remoteKage(selection)) == nil)
  }

  @Test func noSelectionBelongsToNoGroup() {
    #expect(SidebarMachineGroup.containing(nil) == nil)
  }

  @Test func thisMacCarriesAStableTitleAndIcon() {
    #expect(SidebarMachineGroup.allCases == [.thisMac])
    #expect(SidebarMachineGroup.thisMac.title == "This Mac")
    #expect(SidebarMachineGroup.thisMac.systemImage == "laptopcomputer")
  }

  // MARK: - Collapsed summary.

  @Test func thisMacSummaryCountsProjects() {
    #expect(SidebarMachineGroup.thisMac.summary(count: 0) == "No projects")
    #expect(SidebarMachineGroup.thisMac.summary(count: 1) == "1 project")
    #expect(SidebarMachineGroup.thisMac.summary(count: 4) == "4 projects")
  }

  @Test func aCollapsedHostCountsItsProjectsLikeThisMac() {
    #expect(SidebarMachineGroup.projectSummary(count: 0) == "No projects")
    #expect(SidebarMachineGroup.projectSummary(count: 1) == "1 project")
    #expect(SidebarMachineGroup.projectSummary(count: 3) == "3 projects")
  }
}
