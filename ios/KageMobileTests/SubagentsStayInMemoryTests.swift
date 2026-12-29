import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
import UserNotifications

@testable import KageMobileKit

/// What subagents are called, and which rows show it, is on the device in memory only and goes nowhere from there.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SubagentsStayInMemoryTests {
  /// After it started, a Simulator can take minutes to answer the first question about notifications.
  @Test(.timeLimit(.minutes(10)))
  func aWalkWithTwoMacsLeavesNoNameAndNoOpenRowAnywhere() async throws {
    #expect(!Self.hasPlanted, "a default another test changed can still be saved during the walk")
    let name = Self.word("kagename")
    let app = try await NamingApp()
    var traces = Traces(app.macs)
    var before: Stored?
    traces.marksInNotifications = ["kagefirst", "kagelast"].map(Self.word)
    try await Traces.leaveNotification(traces.marksInNotifications[0])
    traces.printed = try await Printed.during {
      try await app.arrives()
      try await app.leavesAndComesBack()
      before = try Stored.now()

      app.studio.answers(app.snapshot([name]).answer.output)
      try #require(await app.shows { $0 == [name] }, "the name never came")
      let reader = AccessibilityClient(app.window)
      #expect(await reader.act("Show Subagents"))
      #expect(await reader.finds { $0.contains(name) } != nil, "\(reader.labels)")
      #expect(await reader.act("Hide Subagents"))
      #expect(await app.window.becomes { app.open.isEmpty })
      #expect(await reader.act("Show Subagents"))
      #expect(await app.window.becomes { app.open.count == 1 })
      try await app.leavesAndComesBack()
      #expect(app.open.isEmpty)

      let page = ProjectPlace(mac: app.studio.paired.id, project: "/app")
      try await app.goes(to: [.project(page)], from: "Add Mac", showing: "New Tab in main")
      #expect(await reader.act("Show Subagents"))
      #expect(await app.window.becomes { app.open.map(\.page) == [page] })
      #expect(await reader.finds { $0.contains(name) } != nil, "\(reader.labels)")
      try await app.leavesAndComesBack()
      #expect(app.open.isEmpty)
      try await app.goes(to: [], from: "New Tab in main", showing: "Add Mac")

      #expect(await reader.act("Show Subagents"))
      #expect(await app.window.becomes { app.open.count == 1 })
      app.studio.answers(Data("no snapshot but \(name)".utf8))
      #expect(await app.window.becomes(within: 30) { app.connection?.snapshotProblem != nil })
      app.studio.answers(try app.snapshotWithAWrongType(name))
      let asked = app.studio.asked
      #expect(await app.window.becomes(within: 30) { app.studio.asked >= asked + 2 })
      #expect(app.connection?.snapshotProblem != nil)
    }
    let after = try Stored.now()
    try await Traces.leaveNotification(traces.marksInNotifications[1])
    let found = try await traces.places(holding: name, app.tab)
    #expect(found == [])
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    let left = after.differences(since: try #require(before))
    #expect(left == [])

    app.studio.answers(app.snapshot(nil).answer.output)
    let anew = app.launchedAnew()
    #expect(anew.withState { $0.projects.sessionList.openSubagents } == [])
    var everything = ""
    dump(anew.withState { $0 }, to: &everything)
    #expect(!everything.contains(name))
  }

  @Test(.timeLimit(.minutes(10)), arguments: Traces.Place.allCases)
  func theSearchFindsAWordPlantedInEachPlace(place: Traces.Place) async throws {
    Self.hasPlanted = true
    let mac = try await StandInMac("Studio")
    var traces = Traces([mac])
    for planted in Plant.all.filter({ $0.place == place }) {
      let word = Self.word("kageplanted")
      #expect(try await !traces.isHeld([word], in: place), "\(planted.name)")
      traces.printed = try await Printed.during { try await planted.plant(word, mac) }
      #expect(try await traces.isHeld([word], in: place), "\(planted.name) isn't searched")
      try await planted.remove(word)
    }
  }

  @Test
  func aNewFileAChangedDefaultAndANewKeychainItemAreNoticed() async throws {
    Self.hasPlanted = true
    let before = try Stored.now()
    let word = Self.word("kagestored")
    for planted in Plant.all.filter({ [.file, .userDefault, .keychain].contains($0.place) }) {
      try await planted.plant(word, nil)
      let added = try Stored.now().differences(since: before)
      let difference = try #require(planted.difference?(word))
      #expect(added.contains(difference), "\(planted.name) isn't noticed: \(added)")
      try await planted.remove(word)
      let left = try Self.stays(since: before)
      #expect(left == [], "\(planted.name) stays")
    }
  }

  @Test(arguments: [
    (file: "Library/Preferences/\(app).plist.V4juksA", counts: false),
    ("Library/Preferences/\(app).plist.V4juks", true),
    ("Library/Preferences/\(app).plist.V4juksAb", true),
    ("Library/Preferences/\(app).plist.V4juk-A", true),
    ("Library/Preferences/\(app).plist.V4juksé", true),
    ("Library/Preferences/\(app).other.plist.V4juksA", true),
    ("Documents/\(app).plist.V4juksA", true),
    ("Library/Preferences/below/\(app).plist.V4juksA", true),
  ])
  func onlyIOSsOwnCopyOfThePreferencesDoesNotCountAsStaying(file: String, counts: Bool) async throws {
    Self.hasPlanted = true
    let before = try Stored.now()
    let word = Self.word("kagesaved")
    let planted = Traces.home.appending(path: file)
    let below = Traces.home.appending(path: "Library/Preferences/below")
    try FileManager.default.createDirectory(at: below, withIntermediateDirectories: true)
    defer { for made in [planted, below] { try? FileManager.default.removeItem(at: made) } }
    try Data("x \(word)".utf8).write(to: planted)
    let left = try Self.stays(since: before).filter { !$0.hasSuffix("/Library/Preferences/below") }
    #expect(left == (counts ? ["new file \(planted.path)"] : []))
    let compared = try Stored.now().differences(since: before)
    #expect(compared.contains("new file \(planted.path)"), "the walk doesn't notice it: \(compared)")
    #expect(try await Traces([]).isHeld([word], in: .file), "its content isn't searched")
  }

  @Test
  func everythingTheAppLogsGoesThroughItsOwnLog() throws {
    var sources: [String: String] = [:]
    for folder in ["KageMobile", "KageMobileKit", "KageNotifications", "KagePush"] {
      sources.merge(try AppSources.sources(in: folder)) { $0 + $1 }
    }
    let project = try String(contentsOf: AppSources.project.appending(path: "Project.swift"), encoding: .utf8)
    for shared in project.matches(of: /"\.\.\/([^"*]+\.swift)"/) where !shared.1.hasPrefix("supacodeTests/") {
      let file = AppSources.project.appending(path: "../\(shared.1)")
      sources[file.lastPathComponent] = try String(contentsOf: file, encoding: .utf8)
    }
    #expect(sources["DeviceSubagents.swift"] != nil && sources["NotificationService.swift"] != nil)
    #expect(sources.filter { $0.value.contains(Self.logs) }.keys.sorted() == ["SupaLogger.swift"])
  }

  @Test(arguments: [
    "import os", "import OSLog", "import struct os.Logger", "Logger(subsystem: name, category: name)",
    "Logger.init(subsystem: name, category: name)", "AppFeature()._printChanges()", "print(name)", "dump(name)",
    "NSLog(name)", "fputs(name, stderr)", "FileHandle.standardError.write(name)", "Swift.print(name)",
    "os.Logger(subsystem: name, category: name)",
  ])
  func aLineThatLogsPastTheAppsOwnLogIsNoticed(line: String) {
    let isNoticed = "    \(line)\n".contains(Self.logs)
    #expect(isNoticed)
  }

  /// What a source says that logs or prints by itself.
  private static let logs =
    #/
    import\s(\w+\s)?(os|OSLog)\b
    | \b(os_log|os_signpost|NSLog|Logger|print|debugPrint|dump|puts|fputs|_printChanges)(\.init)?\(
    | \bstandard(Error|Output)\b
    /#.wordBoundaryKind(.simple)

  private nonisolated static let app = Bundle.main.bundleIdentifier ?? ""

  private static var hasPlanted = false

  private static func stays(since before: Stored) throws -> [String] {
    try Stored.now().exceptPreferencesBeingSaved.differences(since: before.exceptPreferencesBeingSaved)
  }

  /// ASCII letters and digits, another one in each run.
  private static func word(_ start: String) -> String { start + UUID().uuidString.filter { $0 != "-" }.lowercased() }
}

/// The app as it runs, over real SSH connections to two stand-in Macs.
@MainActor
private final class NamingApp {
  let studio: StandInMac
  let mini: StandInMac
  let tab = "kagetab" + UUID().uuidString.filter { $0 != "-" }.lowercased()
  let window: ShownWindow
  private let store: StoreOf<AppFeature>
  private let scene = AppWithMac.Scene(.active)
  private let list = PairedMacList(service: PairedMacList.liveService + ".test-" + UUID().uuidString)
  private let keys = SoftwareDeviceKeys.make()

  init() async throws {
    (studio, mini) = (try await StandInMac("Studio"), try await StandInMac("mini"))
    for mac in [studio, mini] { _ = try list.add(mac.paired) }
    store = Self.launch(list, keys)
    window = try ShownWindow(AppInScene(store: store, scene: scene))
    studio.answers(snapshot(nil).answer.output)
    mini.answers(MacSnapshot.made("mini", [.made("site", [.made("site", [.made("deploy", .busy)])])]).answer.output)
  }

  nonisolated deinit { MainActor.assumeIsolated { try? list.keychain.delete(list.service, PairedMacList.account) } }

  var macs: [StandInMac] { [studio, mini] }
  var connection: MacConnectionFeature.State? { store.withState { $0.projects.macs[id: studio.paired.id] } }
  var open: Set<SubagentsRow> { store.withState { $0.projects.sessionList.openSubagents } }

  func snapshot(_ names: [String]?) -> MacSnapshot {
    var session = MacSnapshot.Tab.made("menu", .busy)
    session.id = tab
    session.subagents = names.map { .init($0 + [nil]) }
    return .made([.made("app", [.made("main", [session])])])
  }

  func snapshotWithAWrongType(_ name: String) throws -> Data {
    let right = try #require(String(bytes: snapshot([]).answer.output, encoding: .utf8))
    let wrong = right.replacing(#""title":"menu""#, with: #""title":"menu","subagents":"\#(name)","beside":"\#(name)""#)
      .replacing(/"subagents":\{[^}]*\},?/, with: "")
    #expect(wrong != right)
    return Data(wrong.utf8)
  }

  func shows(_ isWanted: ([String]?) -> Bool) async -> Bool {
    let row = SubagentsRow(tab: ProjectsFeature.OpenTab(mac: studio.paired.id, tab: tab))
    return await window.becomes(within: 30) { isWanted(self.store.withState { $0.projects.subagents(in: row)?.names }) }
  }

  func arrives() async throws {
    let ids = macs.map(\.paired.id)
    let isConnected = await window.becomes(within: 30) {
      self.store.withState { state in ids.allSatisfy { state.projects.macs[id: $0]?.snapshot != nil } }
    }
    try #require(isConnected, "the app never connected to both Macs")
  }

  /// Goes to other pages, until nothing of the one before is on the screen.
  func goes(to pages: [SessionListPage], from old: String, showing new: String) async throws {
    store.send(.projects(.sessionList(.pagesChanged(pages))))
    let reader = AccessibilityClient(window)
    let hasGone = await window.becomes { reader.element(new) != nil && reader.element(old) == nil }
    try #require(hasGone, "\(reader.labels)")
  }

  func leavesAndComesBack() async throws {
    scene.phase = .inactive
    scene.phase = .background
    try #require(await window.becomes(within: 30) { self.connection?.isLinkOpen == false }, "the app keeps its link")
    scene.phase = .active
    try #require(await window.becomes(within: 30) { self.connection?.phase == .connected }, "the app stays away")
    let asked = studio.asked
    try #require(await window.becomes(within: 30) { self.studio.asked > asked }, "the app asks no more")
  }

  /// The app launched again with everything the last one stored.
  func launchedAnew() -> StoreOf<AppFeature> { Self.launch(list, keys) }

  private static func launch(_ list: PairedMacList, _ keys: DeviceKeys) -> StoreOf<AppFeature> {
    AppFeature.store(deviceName: "Contract iPhone") {
      $0.biometrics = ScriptedBiometrics.granting
      $0.continuousClock = ContinuousClock()
      $0.date = DateGenerator { Date() }
      $0.uuid = UUIDGenerator { UUID() }
      $0.deviceKeys = DeviceKeysClient(keys: { keys })
      $0.macLink = .liveValue
      $0.pairedMacList = list
      $0.pushKeys = .liveValue
      $0.pushNotifications = .liveValue
      $0.terminalScreens = .live(TerminalScreens())
    }
  }
}

/// A way to leave a word in one place, and to take it back.
@MainActor
private struct Plant {
  let place: Traces.Place
  let name: String
  let plant: (String, StandInMac?) async throws -> Void
  var remove: (String) async throws -> Void = { _ in }
  /// How `Stored` names it.
  var difference: ((String) -> String)?

  static var all: [Plant] { files + defaults + keychain + logs + [notification, mac] }

  private static var files: [Plant] {
    let folders = ["Documents", "Library", "Library/Caches", "tmp"]
    let contents = [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].flatMap { encoding in
      folders.map { folder in
        let file = Traces.home.appending(path: "\(folder)/planted")
        return Plant(
          place: .file, name: "\(encoding) in \(folder)",
          plant: { word, _ in try "x \(word) y".data(using: encoding)?.write(to: file) },
          remove: { _ in try FileManager.default.removeItem(at: file) },
          difference: { _ in "new file \(file.path)" })
      }
    }
    let named = Plant(
      place: .file, name: "a file's name",
      plant: { word, _ in try Data().write(to: Traces.home.appending(path: "tmp/x-\(word)")) },
      remove: { try FileManager.default.removeItem(at: Traces.home.appending(path: "tmp/x-\($0)")) },
      difference: { "new file \(Traces.home.appending(path: "tmp/x-\($0)").path)" })
    return contents + [named]
  }

  private static var defaults: [Plant] {
    let key = "planted-by-a-test"
    let values: [(String, (String) -> Any)] = [
      ("a text", { "x \($0)" }), ("a text with other letters", { "ş \($0)" }), ("data", { Data($0.utf8) }),
      ("a list", { [["x": $0]] }),
    ]
    return values.map { name, value in
      Plant(
        place: .userDefault, name: name,
        plant: { word, _ in UserDefaults.standard.set(value(word), forKey: key) },
        remove: { _ in UserDefaults.standard.removeObject(forKey: key) }, difference: { _ in "default \(key)" })
    }
  }

  private static var keychain: [Plant] {
    let shared = PushKeys.liveGroup ?? "no push group"
    return [shared.replacing(/\.push$/, with: ""), shared].map { group in
      let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "planted-by-a-test", kSecAttrAccessGroup: group,
      ]
      return Plant(
        place: .keychain, name: group,
        plant: { word, _ in
          let status = SecItemAdd(item.merging([kSecValueData: Data("x \(word)".utf8)]) { $1 } as CFDictionary, nil)
          #expect(status == errSecSuccess, "\(group)")
        },
        remove: { _ in #expect(SecItemDelete(item as CFDictionary) == errSecSuccess) },
        difference: { _ in "new Keychain item \(group) planted-by-a-test  " })
    }
  }

  private static var logs: [Plant] {
    Printed.ways.map { way in Plant(place: .log, name: way.name, plant: { word, _ in way.leave(word) }) }
  }

  private static var notification: Plant {
    Plant(
      place: .notification, name: "a notification that is still to come",
      plant: { word, _ in try await Traces.leaveNotification(word) },
      remove: { _ in UNUserNotificationCenter.current().removeAllPendingNotificationRequests() })
  }

  private static var mac: Plant {
    Plant(
      place: .mac, name: "a command",
      plant: { word, mac in
        let mac = try #require(mac)
        let key = SoftwareDeviceKeys.make().view.signingKey
        _ = try await KageSSH.run("kage1 \(word)", on: mac.paired.endpoint, key: key, permit: SendPermit())
      })
  }
}
