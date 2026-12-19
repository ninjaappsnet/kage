import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

@MainActor
final class AppWithMac {
  @MainActor @Observable
  final class Scene {
    var phase: ScenePhase

    init(_ phase: ScenePhase) { self.phase = phase }

    nonisolated deinit {}
  }

  let mac = ScriptedMac()
  let paired: PairedMac
  let window: ShownWindow
  private let store: StoreOf<AppFeature>
  private let scene: Scene

  init(phase: ScenePhase = .active, biometrics: ScriptedBiometrics = ScriptedBiometrics(isGranting: true)) throws {
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    paired = try list.add(.studio())
    let store = AppFeature.store(deviceName: "Contract iPhone") { [mac] in
      $0.biometrics = biometrics.client
      $0.continuousClock = TestClock()
      $0.uuid = .incrementing
      $0.date = .constant(TypingPhone.start)
      $0.deviceKeys = DeviceKeysClient(keys: { ScriptedMac.deviceKeys })
      $0.macLink = mac.clientWithoutKeys
      $0.pairedMacList = list
      $0.terminalScreens = .live(.shared)
    }
    let scene = Scene(phase)
    (self.store, self.scene) = (store, scene)
    window = try ShownWindow(AppInScene(store: store, scene: scene))
  }

  nonisolated deinit {}

  var state: AppFeature.State { store.withState { $0 } }
  var connection: MacConnectionFeature.State? { state.projects.macs[id: paired.id] }

  func enter(_ phase: ScenePhase) { scene.phase = phase }

  func send(_ action: AppFeature.Action) { store.send(action) }

  func connects(answering snapshot: MacSnapshot = .studio()) async -> Bool {
    guard await window.becomes({ self.mac.stage == .opening }) else { return false }
    mac.accept()
    guard await window.becomes({ self.mac.asksInFlight > 0 }) else { return false }
    mac.answer(.success(snapshot.answer))
    return await window.becomes { self.connection?.snapshot != nil }
  }

  func open(_ tab: MacSnapshot.Tab.ID) {
    store.send(.projects(.tabOpened(ProjectsFeature.OpenTab(mac: paired.id, tab: tab))))
  }

  /// Puts the chat of the open tab on screen with files its lines don't name themselves.
  func showChat(naming files: [ChatLine.ID: [ChatFile]]) throws {
    let projects = store.scope(state: \.projects, action: \.projects)
    let tab = try #require(projects.openTab)
    let found: StoreOf<MacConnectionFeature>? = projects.scope(
      state: \.macs[id: tab.mac], action: \.macs[id: tab.mac])
    let connection = try #require(found)
    window.window.rootViewController = UIHostingController(
      rootView: NavigationStack { ChatView(store: connection, projects: projects, tab: tab, files: files) })
  }

  func browseFiles() {
    send(.projects(.filesTapped(FilesFeature.Worktree(mac: paired.id, name: "main", path: "/app"))))
  }

  func shows(_ screen: DeviceWatchScreen, in tab: MacSnapshot.Tab.ID = MacSnapshot.firstTab) async -> Bool {
    open(tab)
    guard await window.becomes({ !self.mac.channels.isEmpty }) else { return false }
    mac.send(.screen(screen))
    return await window.becomes { self.connection.map(SessionContent.init)?.isLive == true }
  }
}

struct AppInScene: View {
  let store: StoreOf<AppFeature>
  let scene: AppWithMac.Scene

  var body: some View { KageMobileApp.content(store).environment(\.scenePhase, scene.phase) }
}
