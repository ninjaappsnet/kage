import ComposableArchitecture
import Foundation

/// The conversations this device starts in folders of its Macs, modelled in formal/ios-chat-start/Start.tla. Only in
/// memory.
@ObservableState
struct ChatStartState: Equatable {
  /// One folder's new conversation: from its box, through the tab the Mac opens for it, to its first message.
  struct Start: Equatable {
    enum Phase: Equatable {
      case writing
      /// The Mac was asked for the tab, and the answer to this request is the one the person waits for.
      case opening(TypingAction.ID)
      /// The tab is there, and its draft goes out by itself once Claude is ready.
      case waiting(Wait)
      /// The draft is on its way as this message, without a tap of its own.
      case sending(SentMessage.ID)
      /// The tab is there without a message, and its draft waits for a tap.
      case resting
    }

    var phase = Phase.writing
    var text = ""
    /// The one the person picked. Nil stands for the one the Mac itself would use.
    var account: String?
    var notice: ChatSendState.Notice?
    /// What the box of its tab was told when its message stayed there.
    var told: ChatSendState.Notice?
    /// The tab the Mac was asked for. A Send that opens none goes on with the same one.
    var tab: UUID?
    /// An answer about it never came, so it may be there.
    var mayBeThere = false
    /// How many snapshots had been asked for when the app learned that the tab is there.
    var knownAfterSnapshot: Int?
    /// The requests for the tab that weren't answered yet.
    var asks: Set<TypingAction.ID> = []

    var isKnown: Bool { knownAfterSnapshot != nil }
    /// A tab that is or may be there has its account already.
    var mayPickAccount: Bool { phase == .writing && !mayBeThere && !isKnown && asks.isEmpty }
    var isOpening: Bool { if case .opening = phase { true } else { false } }
    var isWaiting: Bool { if case .waiting = phase { true } else { false } }
  }

  struct Wait: Equatable {
    /// Typing's turn in which the tab came.
    var turn: Int
    var text: String
    let began: Date
    var wasOnScreen = false
    /// Until then the box is under the sheet it was written in, which is on its way out.
    var wasUncovered = false
  }

  /// What the box of a chat says about something in front of it.
  struct Look: Equatable {
    var tab: ProjectsFeature.OpenTab
    var isCovered: Bool
  }

  /// The folder whose new conversation is being written.
  var shown: MacWorktree?
  var starts: [MacWorktree: Start] = [:]
  var look: Look?
  /// The message that waits in typing though something came between.
  var withdrawn: SentMessage.ID?

  func start(of tab: ProjectsFeature.OpenTab) -> Start? {
    starts.first { $0.key.mac == tab.mac && $0.value.tab?.uuidString == tab.tab }?.value
  }
}

@CasePathable
public enum ChatStartAction: Equatable, Sendable {
  /// New Conversation in the menu of a worktree or folder.
  case newTapped(MacWorktree)
  case shownChanged(MacWorktree?)
  case textChanged(MacWorktree, String)
  case accountPicked(MacWorktree, String)
  case sendTapped(MacWorktree)
  /// Something came in front of the box of this tab's chat, or went away.
  case coverChanged(ProjectsFeature.OpenTab, Bool)
  case patienceOver(MacWorktree, tab: UUID)
}
