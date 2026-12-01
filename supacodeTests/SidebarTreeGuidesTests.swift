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
}
