import ComposableArchitecture
import Foundation

@testable import KageMobileKit

extension LivePhone {
  func send(_ action: TabsAction) { store.send(.projects(.tabs(action))) }

  func confirmClose(_ tab: ProjectsFeature.OpenTab) {
    store.send(.projects(.alert(.presented(.closeTabConfirmed(tab)))))
  }

  var worktree: String? { connection?.snapshot?.repositories.first?.worktrees.first?.id }

  var tabs: [MacSnapshot.Tab] { connection?.snapshot?.repositories.flatMap(\.worktrees).flatMap(\.tabs) ?? [] }

  var alertTitle: String? { store.withState { $0.projects.alert.map { String(state: $0.title) } } }

  var alertMessage: String? { store.withState { $0.projects.alert?.message.map { String(state: $0) } } }

  func startContent(_ tab: String) -> TabStartContent? {
    store.withState { state in
      state.projects.macs[id: mac.id].flatMap { TabStartContent($0, state.projects.tabs, tab: tab) }
    }
  }

  func hasSnapshot(within seconds: Double = 20) async -> Bool {
    await becomes(within: seconds) { self.connection?.snapshot != nil }
  }
}

/// What the Mac's fake Kage was asked, one request after the other.
struct AskedOfKage {
  let requests: [[String: Any]]

  init() throws {
    let text =
      (try? String(contentsOf: try KageE2E().folder.appending(path: "kage-queries.ndjson"), encoding: .utf8)) ?? ""
    requests = text.split(separator: "\n").compactMap {
      (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
    }
  }

  var deeplinks: [String] { requests.compactMap { $0["deeplink"] as? String } }

  func tabRequests(_ action: String, of tab: String) -> [[String: Any]] {
    requests.filter {
      $0["query"] as? String == "host-tab" && $0["action"] as? String == action
        && ($0["tabID"] as? String)?.uppercased() == tab.uppercased()
    }
  }

  func claudeTabRequests() -> [[String: Any]] { requests.filter { $0["query"] as? String == "host-claude-tab" } }
}

extension KageE2E {
  var tabs: URL { folder.appending(path: "tabs") }

  func tabFile(_ id: String) -> URL { tabs.appending(path: "\(id.uppercased()).json") }

  func addTab(_ title: String, running: Bool? = nil, session: String? = nil) throws -> String {
    let id = UUID().uuidString
    try LiveSession.showTab(
      MacTab(id: id, title: title, surfaceID: id, zmxSession: session, isSessionRunning: running), in: folder)
    return id
  }

  func removeTab(_ id: String) {
    for suffix in [".json", ".fail-start", ".fail-close"] {
      try? FileManager.default.removeItem(at: tabs.appending(path: id.uppercased() + suffix))
    }
  }

  func failNext(_ action: String, of id: String, saying reason: String) throws {
    try Data(reason.utf8).write(to: tabs.appending(path: "\(id.uppercased()).fail-\(action)"))
  }

  func succeedNext(_ action: String, of id: String) {
    try? FileManager.default.removeItem(at: tabs.appending(path: "\(id.uppercased()).fail-\(action)"))
  }
}
