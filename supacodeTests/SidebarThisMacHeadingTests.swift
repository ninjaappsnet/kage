import ComposableArchitecture
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SidebarThisMacHeadingTests {
  @Test func collapsingThisMacWithoutAnyRemoteHostHidesItsProjects() {
    let sections = SidebarMachineGroups.visibleLocalSections([1, 2, 3], isThisMacExpanded: false)
    #expect(sections.isEmpty)
  }

  @Test func collapsingThisMacWithoutAnyRemoteHostTakesTheNumbersOffItsRows() {
    var state = ActiveProjectsFixture.state([ActiveProjectsFixture.repository("alpha", branches: ["x"])])
    let row = WorktreeID("/tmp/alpha/x")
    state.sidebarItems[id: row]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)
    #expect(SidebarHotkeyTargets.localSlotIDs(structure, isThisMacExpanded: false).isEmpty)
    #expect(SidebarHotkeyTargets.localSlotIDs(structure, isThisMacExpanded: true) == [row])
  }

  @Test func thisMacStaysUncolouredWithoutAnyRemoteHost() {
    let style = SidebarMachineColors.thisMacStyle(hasRemoteHosts: false, choice: .tint(.green), visuals: .init())
    #expect(style == nil)
  }
}
