/// A tab the Mac opened for a new conversation of this device. It shows as a chat also while Kage itself knows of no
/// Claude in it, and before the Mac lists it.
struct StartedChat: Equatable {
  /// A snapshot had the tab.
  var wasListed = false
  /// Its Claude has ended, so from then on it is a tab like any other.
  var hasEnded = false
}

extension MacConnectionFeature.State {
  /// Whether the tab was opened for a conversation whose Claude hasn't ended since.
  func isStartedChat(_ id: MacSnapshot.Tab.ID) -> Bool { startedChats[id]?.hasEnded == false }

  /// The session whose conversation the tab shows as a chat.
  func chatSession(of id: MacSnapshot.Tab.ID) -> String? {
    let tab = snapshot?.tab(id)
    guard let started = startedChats[id], !started.hasEnded else { return tab?.claudeSession }
    guard tab == nil, !started.wasListed else { return tab?.runningSession }
    return Self.session(ofNewTab: id)
  }

  /// This Mac's Kage can tell why the Claude of a tab isn't ready.
  func reportsStart(of id: MacSnapshot.Tab.ID) -> Bool {
    startedChats[id] != nil || snapshot?.location(ofTab: id)?.worktree.newTabClaudeAccountID != nil
  }

  mutating func noteListedChats() {
    for id in startedChats.keys where snapshot?.tab(id) != nil { startedChats[id]?.wasListed = true }
  }

  /// Kage names the session of a tab after the tab.
  private static func session(ofNewTab id: MacSnapshot.Tab.ID) -> String { "supa-" + id.lowercased() }
}
