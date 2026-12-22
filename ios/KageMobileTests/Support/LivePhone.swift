import Combine
import ComposableArchitecture
import Foundation

@testable import KageMobileKit

@MainActor
final class LivePhone {
  let screens: TerminalScreens
  let mac: PairedMac
  let store: StoreOf<AppFeature>
  private(set) var sessionsSeen: [SessionContent] = []
  private var recording: AnyCancellable?

  init(
    _ phone: PairedPhone, viewKey: EnclaveKey? = nil, typingKey: EnclaveKey? = nil,
    screens: TerminalScreens = TerminalScreens(), link: MacLinkClient = .liveValue
  ) throws {
    mac = phone.mac
    self.screens = screens
    let keys = DeviceKeys(view: viewKey ?? phone.keys.view, typing: typingKey ?? phone.keys.typing)
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    _ = try list.add(phone.mac)
    store = AppFeature.store(deviceName: "Live iPhone") { [screens, keys, link] in
      $0.biometrics = ScriptedBiometrics.granting
      $0.continuousClock = ContinuousClock()
      $0.date = DateGenerator { Date() }
      $0.uuid = UUIDGenerator { UUID() }
      $0.deviceKeys = DeviceKeysClient(keys: { keys })
      $0.macLink = link
      $0.pairedMacList = list
      $0.terminalScreens = .live(screens)
    }
    recording = store.publisher.sink { [weak self] _ in self?.record() }
    store.send(.scenePhaseChanged(.active))
  }

  nonisolated deinit {}

  var screen: TerminalScreen { screens.screen(for: mac.id) }
  var lines: [String] { screen.picture().lines.map(\.text) }
  var connection: MacConnectionFeature.State? { store.withState { $0.projects.macs[id: mac.id] } }
  var session: SessionContent? { connection.map(SessionContent.init) }
  var chat: ChatContent? { connection.map { ChatContent($0) } }
  var chatTexts: [String] { chat?.lines.map(\.text) ?? [] }

  func open(_ tab: String?) {
    store.send(.projects(.tabOpened(tab.map { ProjectsFeature.OpenTab(mac: mac.id, tab: $0) })))
  }

  func send(_ action: MacConnectionFeature.Action) {
    store.send(.projects(.macs(.element(id: mac.id, action: action))))
  }

  func chats(_ texts: [String], within seconds: Double = 20) async -> Bool {
    await becomes(within: seconds) { self.chatTexts == texts }
  }

  func shows(_ lines: [String], within seconds: Double = 20) async -> Bool {
    await becomes(within: seconds) { self.session?.isLive == true && self.lines == lines }
  }

  func becomes(within seconds: Double = 20, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    let (events, event) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let changed = store.publisher.sink { _ in event.yield() }
    let drawn = Task { [screen] in for await _ in screen.changes() { event.yield() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { event.yield() }
    defer {
      changed.cancel()
      drawn.cancel()
    }
    for await _ in events {
      if condition() { return true }
      if ContinuousClock.now >= deadline { return false }
    }
    return false
  }

  func leave() async {
    store.send(.scenePhaseChanged(.background))
    _ = await becomes { self.connection?.isLinkOpen == false }
  }

  private func record() {
    guard let session, session != sessionsSeen.last else { return }
    sessionsSeen.append(session)
  }
}
