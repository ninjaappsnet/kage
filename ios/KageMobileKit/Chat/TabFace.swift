import ComposableArchitecture

/// What a tab with Claude Code in it shows: the conversation as text, or the terminal it runs in.
public enum TabFace: Hashable, Sendable {
  case chat
  case terminal
}

extension MacConnectionFeature.State {
  var canSwitchFace: Bool {
    guard face != .chat, case .tab(let id) = viewed else { return face == .chat }
    return showsAsChat(id)
  }

  /// What the tab shows, or would show if it were opened now. Nil while no snapshot lists it.
  func face(of id: MacSnapshot.Tab.ID) -> TabFace? { viewed == .tab(id) ? face : faceToOpen(id) }

  func faceToOpen(_ id: MacSnapshot.Tab.ID) -> TabFace? {
    if showsAsChat(id) { return chosenFaces[id] ?? .chat }
    return snapshot?.tab(id) == nil ? nil : .terminal
  }

  private func showsAsChat(_ id: MacSnapshot.Tab.ID) -> Bool { chatSession(of: id) != nil }
}

extension MacSnapshot.Tab {
  private static let claude = "claude"

  var claudeAgents: [MacSnapshot.Agent] { agents.filter { $0.kind == Self.claude } }

  /// The tab's session while Claude Code runs in it.
  var claudeSession: String? { claudeAgents.isEmpty ? nil : runningSession }
}

/// Tells the chat which tab shows as one and how its Mac's connection goes.
struct ChatPresenter: Reducer {
  var body: some ReducerOf<MacConnectionFeature> {
    Scope(state: \.chat, action: \.chat) { ChatFeature() }
    Reduce { state, _ in
      if state.chat.problem == .ended, let tab = state.chat.surroundings.place?.tab {
        state.startedChats[tab]?.hasEnded = true
      }
      let surroundings = ChatFeature.Surroundings(state)
      guard surroundings != state.chat.surroundings else { return .none }
      return ChatFeature().reduce(into: &state.chat, action: .surroundingsChanged(surroundings))
        .map(MacConnectionFeature.Action.chat)
    }
  }
}

extension ChatFeature.Surroundings {
  init(_ mac: MacConnectionFeature.State) {
    (link, snapshotsAsked, snapshotsAnswered) = (mac.link, mac.snapshotsAsked, mac.snapshotsAnswered)
    guard case .tab(let tab) = mac.viewed, mac.face == .chat else { return }
    place = ChatFeature.Place(tab: tab, session: mac.chatSession(of: tab), reportsStart: mac.reportsStart(of: tab))
  }
}
