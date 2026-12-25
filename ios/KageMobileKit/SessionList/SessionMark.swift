/// The one mark of a tab: the first that holds.
enum SessionMark: CaseIterable {
  case waiting
  case stopped
  case working
  case unread
  case idle

  /// Nil for a tab without an agent and with nothing unread.
  init?(_ tab: MacSnapshot.Tab, isUnread: Bool) {
    let activities = tab.agents.map(\.activity)
    if tab.isAwaitingInput {
      self = .waiting
    } else if activities.contains(.error) {
      self = .stopped
    } else if activities.contains(.busy) || activities.contains(.compacting) {
      self = .working
    } else if isUnread {
      self = .unread
    } else if !activities.isEmpty {
      self = .idle
    } else {
      return nil
    }
  }

  var needsSomebody: Bool { self == .waiting || self == .stopped }

  var word: String? {
    switch self {
    case .waiting: "Waiting"
    case .stopped: "Stopped"
    case .working: "Working"
    case .unread, .idle: nil
    }
  }

  var spoken: String {
    switch self {
    case .waiting: "Waiting for you"
    case .stopped: "Stopped with an error"
    case .working: "Working"
    case .unread: "Unread"
    case .idle: "Idle"
    }
  }
}
