import AppKit
import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct SidebarMachineColorsTests {
  private let alpha = RemoteKageHost(id: UUID(1), name: "Alpha", username: "u", address: "alpha.local")
  private let bravo = RemoteKageHost(id: UUID(2), name: "Bravo", username: "u", address: "bravo.local")
  private let charlie = RemoteKageHost(id: UUID(3), name: "Charlie", username: "u", address: "charlie.local")
  private let allOn = SidebarMachineVisuals()

  private func host(_ number: Int, color: SidebarMachineColor? = nil) -> RemoteKageHost {
    RemoteKageHost(id: UUID(number), name: "Host \(number)", username: "u", address: "h\(number).local", color: color)
  }

  private func settings(hosts: [RemoteKageHost]) -> RemoteKageSettingsFeature.State {
    let state = RemoteKageSettingsFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: hosts) }
    return state
  }

  private func savedColors(_ state: RemoteKageSettingsFeature.State) -> [UUID: SidebarMachineColor?] {
    Dictionary(uniqueKeysWithValues: state.file.hosts.map { ($0.id, $0.color) })
  }

  @Test func everyMachineHeadingShowsItsOwnColor() {
    let styles = SidebarMachineColors.styles(hosts: [alpha, bravo], thisMac: nil, visuals: allOn)
    #expect(styles.thisMac?.headingTint == .blue)
    #expect(styles.hosts[alpha.id]?.headingTint == .purple)
    #expect(styles.hosts[bravo.id]?.headingTint == .green)
  }

  @Test func aMachineSetToNoneHasANeutralHeading() {
    var quiet = alpha
    quiet.color = SidebarMachineColor.none
    let styles = SidebarMachineColors.styles(hosts: [quiet, bravo], thisMac: SidebarMachineColor.none, visuals: allOn)
    #expect(styles.thisMac != nil)
    #expect(styles.thisMac?.headingTint == nil)
    #expect(styles.hosts[quiet.id] != nil)
    #expect(styles.hosts[quiet.id]?.headingTint == nil)
    #expect(styles.hosts[bravo.id]?.headingTint == .blue)
  }

  @Test func headingColorSwitchedOffDrawsEveryHeadingNeutral() {
    let visuals = SidebarMachineVisuals(headingColor: false, rowTint: true, guideColor: true)
    let styles = SidebarMachineColors.styles(hosts: [alpha], thisMac: nil, visuals: visuals)
    #expect(styles.thisMac?.headingTint == nil)
    #expect(styles.hosts[alpha.id]?.headingTint == nil)
    #expect(styles.hosts[alpha.id]?.color == .purple)
    #expect(SidebarMachineColors.rowFill(band: 0, style: styles.hosts[alpha.id]) != .quinary)
  }

  @Test func withoutAnyChoiceEveryMachineGetsADifferentColor() {
    let hosts = (1...6).map { host($0) }
    let styles = SidebarMachineColors.styles(hosts: hosts, thisMac: nil, visuals: allOn)
    let colors = [styles.thisMac?.color] + hosts.map { styles.hosts[$0.id]?.color }
    #expect(colors.allSatisfy { $0 != nil })
    #expect(Set(colors.compactMap(\.self)).count == 7)
    #expect(Set(colors.compactMap(\.self)) == Set(RepositoryColor.predefined))
  }

  @Test func anEighthMachineStillGetsAColor() {
    let hosts = (1...7).map { host($0) }
    let assigned = SidebarMachineColors.assigningColors(to: hosts, thisMac: nil)
    #expect(assigned.allSatisfy { $0.color?.color != nil })
    #expect(assigned.last?.color == .tint(.blue))
  }

  @Test func aDefaultSkipsColorsOtherMachinesChose() {
    let chosen = host(1, color: .tint(.purple))
    let assigned = SidebarMachineColors.assigningColors(to: [chosen, host(2)], thisMac: .tint(.green))
    #expect(assigned[0].color == .tint(.purple))
    #expect(assigned[1].color == .tint(.blue))
  }

  @Test(.dependencies) func addingAHostSavesAColorNoOtherMachineUses() async {
    let store = TestStore(initialState: settings(hosts: [host(1, color: .tint(.purple))])) {
      RemoteKageSettingsFeature()
    } withDependencies: {
      $0.uuid = .constant(UUID(9))
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.addButtonTapped)
    await store.send(.binding(.set(\.draft.name, "New")))
    await store.send(.binding(.set(\.draft.address, "new.local")))
    await store.send(.saveEditorTapped)
    #expect(store.state.file.hosts.last?.id == UUID(9))
    #expect(store.state.file.hosts.last?.color == .tint(.green))
  }

  @Test(.dependencies) func removingAHostKeepsTheOtherHostsColors() async {
    let store = TestStore(initialState: settings(hosts: [alpha, bravo, charlie])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.removeButtonTapped(alpha.id))
    await store.send(.alert(.presented(.confirmRemove(alpha.id))))
    #expect(savedColors(store.state) == [bravo.id: .tint(.green), charlie.id: .tint(.orange)])
    let styles = SidebarMachineColors.styles(hosts: store.state.file.hosts, thisMac: nil, visuals: allOn)
    #expect(styles.hosts[bravo.id]?.color == .green)
    #expect(styles.hosts[charlie.id]?.color == .orange)
  }

  @Test(.dependencies) func reorderingHostsKeepsTheirColors() {
    let assigned = SidebarMachineColors.assigningColors(to: [alpha, bravo], thisMac: nil)
    let reordered = SidebarMachineColors.assigningColors(to: assigned.reversed(), thisMac: nil)
    #expect(reordered.first { $0.id == alpha.id }?.color == .tint(.purple))
    #expect(reordered.first { $0.id == bravo.id }?.color == .tint(.green))
  }

  @Test(.dependencies) func hostsWithoutSavedColorsKeepThemWhenTheFileIsReorderedByHand() async {
    let store = TestStore(initialState: settings(hosts: [alpha, bravo])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.assignMissingHostColors)
    let saved = store.state.file.hosts
    let swapped = SidebarMachineColors.styles(hosts: saved.reversed(), thisMac: nil, visuals: allOn)
    #expect(swapped.hosts[alpha.id]?.color == .purple)
    #expect(swapped.hosts[bravo.id]?.color == .green)
    let inserted = SidebarMachineColors.styles(hosts: [charlie] + saved, thisMac: nil, visuals: allOn)
    #expect(inserted.hosts[alpha.id]?.color == .purple)
    #expect(inserted.hosts[bravo.id]?.color == .green)
    #expect(inserted.hosts[charlie.id]?.color == .orange)
  }

  @Test(.dependencies) func assigningMissingColorsLeavesChosenColorsAlone() async {
    let store = TestStore(
      initialState: settings(hosts: [host(1, color: .tint(.red)), host(2, color: SidebarMachineColor.none), host(3)])
    ) {
      RemoteKageSettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.assignMissingHostColors)
    #expect(store.state.file.hosts.map(\.color) == [.tint(.red), SidebarMachineColor.none, .tint(.purple)])
  }

  @Test(.dependencies) func changingThisMacsColorKeepsTheHostsColors() async {
    let store = TestStore(initialState: settings(hosts: [alpha, bravo])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.thisMacColorChanged(.tint(.purple)))
    #expect(savedColors(store.state) == [alpha.id: .tint(.purple), bravo.id: .tint(.green)])
  }

  @Test(.dependencies) func editingAHostKeepsItsColor() async {
    let store = TestStore(initialState: settings(hosts: [host(1, color: .tint(.teal))])) {
      RemoteKageSettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.editButtonTapped(UUID(1)))
    await store.send(.binding(.set(\.draft.address, "other.local")))
    await store.send(.saveEditorTapped)
    #expect(store.state.file.hosts.first?.color == .tint(.teal))
    #expect(store.state.file.hosts.first?.address == "other.local")
  }

  @Test func rowsTakeTheMachinesColorAlternatingFromProjectToProject() {
    let style = SidebarMachineStyle(color: .purple, visuals: allOn)
    let even = SidebarMachineColors.rowFill(band: 0, style: style)
    let odd = SidebarMachineColors.rowFill(band: 1, style: style)
    #expect(even == .tint(.purple, opacity: SidebarMachineColors.evenRowTintOpacity))
    #expect(odd == .tint(.purple, opacity: SidebarMachineColors.oddRowTintOpacity))
    #expect(SidebarMachineColors.rowFill(band: 2, style: style) == even)
    #expect(even != odd)
    #expect(style.guideTint == .purple)
  }

  @Test func rowTintSwitchedOffShadesRowsAsBefore() {
    let style = SidebarMachineStyle(
      color: .purple, visuals: .init(headingColor: true, rowTint: false, guideColor: true))
    #expect(SidebarMachineColors.rowFill(band: 0, style: style) == .quinary)
    #expect(SidebarMachineColors.rowFill(band: 1, style: style) == .quaternary)
    #expect(style.guideTint == .purple)
  }

  @Test func guideColorSwitchedOffDrawsGuidesGrey() {
    let style = SidebarMachineStyle(
      color: .purple, visuals: .init(headingColor: true, rowTint: true, guideColor: false))
    #expect(style.guideTint == nil)
    #expect(
      SidebarMachineColors.rowFill(band: 0, style: style)
        == .tint(.purple, opacity: SidebarMachineColors.evenRowTintOpacity))
  }

  @Test func aMachineWithoutColorShadesRowsAsBefore() {
    let style = SidebarMachineStyle(color: nil, visuals: allOn)
    #expect(SidebarMachineColors.rowFill(band: 0, style: style) == .quinary)
    #expect(SidebarMachineColors.rowFill(band: 1, style: style) == .quaternary)
    #expect(style.guideTint == nil)
  }

  @Test func eachMachinesRowsCarryThatMachinesColor() {
    let styles = SidebarMachineColors.styles(hosts: [alpha], thisMac: .tint(.teal), visuals: allOn)
    #expect(
      SidebarMachineColors.rowFill(band: 0, style: styles.thisMac)
        == .tint(.teal, opacity: SidebarMachineColors.evenRowTintOpacity))
    #expect(
      SidebarMachineColors.rowFill(band: 0, style: styles.hosts[alpha.id])
        == .tint(.blue, opacity: SidebarMachineColors.evenRowTintOpacity))
  }

  @Test(.dependencies) func pickingAHostsColorSavesItWithTheHost() async throws {
    let store = TestStore(initialState: settings(hosts: [alpha, bravo])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.hostColorChanged(bravo.id, .tint(.red)))
    #expect(savedColors(store.state) == [alpha.id: .tint(.purple), bravo.id: .tint(.red)])
    await store.send(.hostColorChanged(alpha.id, SidebarMachineColor.none))
    #expect(store.state.file.hosts.first?.color == SidebarMachineColor.none)
    let json = try #require(String(bytes: try JSONEncoder().encode(store.state.file), encoding: .utf8))
    #expect(json.contains("\"color\":\"red\""))
    #expect(json.contains("\"color\":\"none\""))
  }

  @Test(.dependencies) func pickingThisMacsColorSavesItInAppStorage() async {
    let store = TestStore(initialState: settings(hosts: [alpha])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.thisMacColorChanged(.tint(.orange)))
    @Shared(.sidebarThisMacColor) var thisMac
    #expect(thisMac == .tint(.orange))
    #expect(store.state.thisMacShownColor == .tint(.orange))
    await store.send(.thisMacColorChanged(SidebarMachineColor.none))
    #expect(thisMac == SidebarMachineColor.none)
    #expect(store.state.thisMacShownColor == SidebarMachineColor.none)
  }

  @Test(.dependencies) func eachVisualSwitchesOnItsOwn() async {
    let store = TestStore(initialState: settings(hosts: [alpha])) { RemoteKageSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    #expect(store.state.visuals == SidebarMachineVisuals(headingColor: true, rowTint: true, guideColor: true))
    await store.send(.visualsChanged(.init(headingColor: true, rowTint: false, guideColor: true)))
    @Shared(.sidebarMachineHeadingColor) var heading
    @Shared(.sidebarMachineRowTint) var rowTint
    @Shared(.sidebarMachineGuideColor) var guide
    #expect(heading && !rowTint && guide)
    await store.send(.visualsChanged(.init(headingColor: false, rowTint: false, guideColor: true)))
    #expect(!heading && !rowTint && guide)
    await store.send(.visualsChanged(.init(headingColor: false, rowTint: true, guideColor: false)))
    #expect(!heading && rowTint && !guide)
  }

  @Test func aSavedHostColorSurvivesARelaunch() throws {
    let file = RemoteKageHostsFile(hosts: [host(1, color: .tint(.teal)), host(2, color: SidebarMachineColor.none)])
    let decoded = try JSONDecoder().decode(RemoteKageHostsFile.self, from: JSONEncoder().encode(file))
    #expect(decoded == file)
  }

  @Test func aFileFromBeforeColorsLoadsWithDefaultColors() throws {
    let json = """
      {"hosts":[
        {"id":"00000000-0000-0000-0000-000000000001","name":"Alpha","username":"u","address":"alpha.local"},
        {"id":"00000000-0000-0000-0000-000000000002","name":"Bravo","username":"u","address":"bravo.local"}
      ]}
      """
    let file = try JSONDecoder().decode(RemoteKageHostsFile.self, from: Data(json.utf8))
    #expect(file.hosts.map(\.name) == ["Alpha", "Bravo"])
    #expect(file.hosts.allSatisfy { $0.color == nil })
    let styles = SidebarMachineColors.styles(hosts: file.hosts, thisMac: nil, visuals: allOn)
    #expect(styles.hosts[UUID(1)]?.color == .purple)
    #expect(styles.hosts[UUID(2)]?.color == .green)
  }

  @Test func anUnknownColorDoesNotLoseTheHost() throws {
    let json = """
      {"hosts":[{"id":"00000000-0000-0000-0000-000000000001","name":"Alpha","username":"u",
        "address":"alpha.local","color":"plaid"}]}
      """
    let file = try JSONDecoder().decode(RemoteKageHostsFile.self, from: Data(json.utf8))
    #expect(file.hosts.map(\.name) == ["Alpha"])
    #expect(
      SidebarMachineColors.styles(hosts: file.hosts, thisMac: nil, visuals: allOn).hosts[UUID(1)]?.color == .purple)
  }

  @Test func withoutRemoteHostsTheSidebarHasNoMachineColors() {
    let styles = SidebarMachineColors.styles(hosts: [], thisMac: .tint(.teal), visuals: allOn)
    #expect(styles.thisMac == nil)
    #expect(styles.hosts.isEmpty)
    #expect(SidebarMachineColors.thisMacStyle(hasRemoteHosts: false, choice: .tint(.teal), visuals: allOn) == nil)
    #expect(
      SidebarMachineColors.thisMacStyle(hasRemoteHosts: true, choice: .tint(.teal), visuals: allOn)?.color == .teal)
    #expect(SidebarMachineColors.rowFill(band: 0, style: nil) == .quinary)
    #expect(SidebarMachineColors.rowFill(band: 1, style: nil) == .quaternary)
    #expect(SidebarMachineColors.rowFill(band: nil, style: nil) == .clear)
  }

  @Test func aHeadingDrawsItsGlyphAndNameInTheMachineColor() throws {
    let heading = SidebarMachineHeading(title: "WWWWWW", systemImage: "desktopcomputer", isExpanded: .constant(true))
      .environment(\.sidebarMachineStyle, SidebarMachineStyle(color: .purple, visuals: allOn))
    let bitmap = try render(heading, width: 260, height: 44)
    #expect(count(in: bitmap, columns: glyphPixels, matching: isPurple) > 40)
    #expect(count(in: bitmap, columns: titlePixels, matching: isPurple) > 20)
  }

  @Test func aHeadingWithoutAMachineColorIsDrawnNeutral() throws {
    let heading = SidebarMachineHeading(title: "WWWWWW", systemImage: "desktopcomputer", isExpanded: .constant(true))
      .environment(\.sidebarMachineStyle, SidebarMachineStyle(color: .purple, visuals: .init(headingColor: false)))
    let bitmap = try render(heading, width: 260, height: 44)
    #expect(count(in: bitmap, columns: 0..<520, matching: isPurple) == 0)
    #expect(count(in: bitmap, columns: titlePixels, matching: { $0.alphaComponent > 0.8 }) > 20)
  }

  @Test func aRowBackgroundTakesTheMachineColorAndItsGuideToo() throws {
    let backdrop = SidebarProjectBackdrop(
      band: 0, guide: SidebarTreeGuide(continuingLevels: [], isLast: false), depth: 0,
      machineStyle: SidebarMachineStyle(color: .purple, visuals: allOn))
    let bitmap = try render(backdrop, width: 200, height: 30)
    let fill = try #require(bitmap.colorAt(x: 300, y: 30))
    #expect(isPurpleHue(fill))
    #expect((0.05...0.2).contains(fill.alphaComponent))
    #expect(count(in: bitmap, columns: 18..<26, matching: isPurple) > 10)
  }

  @Test func aRowBackgroundWithTintAndGuideColorOffIsGrey() throws {
    let backdrop = SidebarProjectBackdrop(
      band: 0, guide: SidebarTreeGuide(continuingLevels: [], isLast: false), depth: 0,
      machineStyle: SidebarMachineStyle(
        color: .purple, visuals: .init(headingColor: true, rowTint: false, guideColor: false)))
    let bitmap = try render(backdrop, width: 200, height: 30)
    let fill = try #require(bitmap.colorAt(x: 300, y: 30))
    #expect(fill.alphaComponent > 0)
    #expect(!isPurpleHue(fill))
    #expect(count(in: bitmap, columns: 0..<400, matching: isPurple) == 0)
    #expect(count(in: bitmap, columns: 18..<26, matching: { $0.alphaComponent > fill.alphaComponent + 0.1 }) > 10)
  }

  @Test func aMachineRowAndGuideRenderGreyWithoutRemoteHosts() throws {
    let backdrop = SidebarProjectBackdrop(
      band: 0, guide: SidebarTreeGuide(continuingLevels: [], isLast: false), depth: 0
    )
    .environment(
      \.sidebarMachineStyle,
      SidebarMachineColors.thisMacStyle(hasRemoteHosts: false, choice: .tint(.purple), visuals: allOn))
    let bitmap = try render(backdrop, width: 200, height: 30)
    #expect(count(in: bitmap, columns: 0..<400, matching: isPurple) == 0)
  }

  /// At scale 2: the 22 pt glyph, then the title after 6 pt of spacing.
  private let glyphPixels = 0..<44
  private let titlePixels = 60..<320

  private func render(_ view: some View, width: CGFloat, height: CGFloat) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(
      content: view.frame(width: width, height: height).environment(\.colorScheme, .light))
    renderer.scale = 2
    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
  }

  private func count(in bitmap: NSBitmapImageRep, columns: Range<Int>, matching: (NSColor) -> Bool) -> Int {
    var total = 0
    for column in columns where column < bitmap.pixelsWide {
      for row in 0..<bitmap.pixelsHigh {
        if let color = bitmap.colorAt(x: column, y: row), matching(color) { total += 1 }
      }
    }
    return total
  }

  private func isPurple(_ color: NSColor) -> Bool {
    color.alphaComponent > 0.5 && isPurpleHue(color)
  }

  private func isPurpleHue(_ color: NSColor) -> Bool {
    guard let rgb = color.usingColorSpace(.sRGB) else { return false }
    let hue = rgb.hueComponent * 360
    return rgb.saturationComponent > 0.35 && (255...310).contains(hue)
  }
}
