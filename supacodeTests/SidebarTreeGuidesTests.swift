import Testing

@testable import supacode

struct SidebarTreeGuidesTests {
  private let tee = SidebarTreeGuide(continuingLevels: [], isLast: false)
  private let corner = SidebarTreeGuide(continuingLevels: [], isLast: true)

  @Test func flatRowsEndInACorner() {
    #expect(SidebarTreeGuides.guides(depths: [0, 0, 0]) == [tee, tee, corner])
  }

  @Test func rowsFollowedByALaterGroupDoNotEnd() {
    #expect(SidebarTreeGuides.guides(depths: [0, 0], continuesAfter: true) == [tee, tee])
  }

  @Test func aBranchGroupCarriesItsParentsLine() {
    #expect(
      SidebarTreeGuides.guides(depths: [0, 1, 1, 0]) == [
        tee,
        SidebarTreeGuide(continuingLevels: [true], isLast: false),
        SidebarTreeGuide(continuingLevels: [true], isLast: true),
        corner,
      ])
  }

  @Test func aLastBranchGroupDropsItsParentsLine() {
    #expect(
      SidebarTreeGuides.guides(depths: [0, 0, 1, 1]) == [
        tee,
        corner,
        SidebarTreeGuide(continuingLevels: [false], isLast: false),
        SidebarTreeGuide(continuingLevels: [false], isLast: true),
      ])
  }

  @Test func deepNestingTracksEveryLevel() {
    #expect(
      SidebarTreeGuides.guides(depths: [0, 1, 2, 1, 0]) == [
        tee,
        SidebarTreeGuide(continuingLevels: [true], isLast: false),
        SidebarTreeGuide(continuingLevels: [true, true], isLast: true),
        SidebarTreeGuide(continuingLevels: [true], isLast: true),
        corner,
      ])
  }

  @MainActor
  @Test func aProjectsMainRowIsFollowedByItsPinnedRows() {
    let alpha = ActiveProjectsFixture.repository("alpha", branches: ["x", "y"])
    var state = ActiveProjectsFixture.state([alpha])
    ActiveProjectsFixture.pin(WorktreeID("/tmp/alpha/x"), in: alpha.id, state: &state)
    let structure = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)
    let groups = structure.sections.flatMap { section -> [SidebarItemGroup] in
      if case .repository(_, let groups) = section { return groups }
      return []
    }
    let shown = groups.filter { !$0.rowIDs.isEmpty }
    #expect(shown.count >= 2)

    let follow = SidebarItemGroup.rowsFollow(groups)

    #expect(shown.dropLast().allSatisfy { follow[$0.id] == true })
    #expect(follow[shown.last!.id] == false)
  }
}
