import ComposableArchitecture
import Foundation

/// A message written in a chat, from the tap on Send until the conversation shows it. Only in memory.
struct SentMessage: Equatable, Identifiable, Sendable {
  enum Phase: Equatable, Sendable {
    case sending
    /// Typed into Claude, with the Return.
    case returned
    /// It may be in the conversation or not.
    case unknown(Doubt)
    /// The text, or its beginning, stands in Claude's prompt on the Mac without a Return.
    case stands(DeviceSayObstacle)

    /// Nothing more comes from the Mac about the message by itself.
    var isOver: Bool {
      switch self {
      case .sending, .returned: false
      case .unknown, .stands: true
      }
    }
  }

  enum Doubt: Equatable, Sendable {
    case cutOff
    case notShown
    case movedOn
  }

  var id: UUID
  var tab: ProjectsFeature.OpenTab
  var conversation: String
  /// The file it was written over.
  var over: FilesFeature.NamedFile?
  var text: String
  /// Where the conversation ended when the message was written: only rows from there on can be it.
  var after: Int64
  var phase = Phase.sending
}

/// The messages on their way to a Claude, and why the last one of a tab came back to its box.
@ObservableState
struct ChatSendState: Equatable {
  struct Notice: Equatable, Sendable {
    var text: String
    var offersTerminal = false
    /// The Mac refused a message because Claude isn't ready for one.
    var isOfAClaudeNotReady = false
  }

  struct Taken: Equatable, Sendable {
    var conversation: String
    var rows: Set<Int64> = []
  }

  var messages: [SentMessage] = []
  var notices: [ProjectsFeature.OpenTab: Notice] = [:]
  /// The rows that already were one of the messages.
  var taken: [ProjectsFeature.OpenTab: Taken] = [:]

  func messages(in tab: ProjectsFeature.OpenTab) -> [SentMessage] { messages.filter { $0.tab == tab } }

  func isSending(in tab: ProjectsFeature.OpenTab) -> Bool {
    messages.contains { $0.tab == tab && $0.phase == .sending }
  }
}

@CasePathable
public enum ChatSendAction: Equatable, Sendable {
  case sendTapped(ProjectsFeature.OpenTab, over: FilesFeature.NamedFile? = nil)
  /// The message takes the place of the one that may have arrived or stands in the prompt.
  case sendAgainTapped(UUID, over: FilesFeature.NamedFile? = nil)
  case removeTapped(UUID)
  case patienceOver(UUID)
}
