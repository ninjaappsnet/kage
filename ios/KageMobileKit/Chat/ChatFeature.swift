import ComposableArchitecture
import Foundation

/// The chat of the tab on screen: what one Mac sends about its conversation, modelled in formal/ios-chat/Chat.tla.
@Reducer
public struct ChatFeature {
  struct Place: Equatable, Sendable {
    var tab: MacSnapshot.Tab.ID
    /// Nil while no Claude runs in the tab.
    var session: String?
  }

  public struct Surroundings: Equatable, Sendable {
    var link: MacConnectionFeature.OpenLink?
    /// Nil while no chat is on screen.
    var place: Place?
    var snapshotsAsked = 0
    /// How many snapshots had been asked for when the latest one came.
    var snapshotsAnswered = 0
  }

  struct Channel: Equatable, Sendable {
    var number: Int
    var session: String
    var chat: MacChat
    var hasOpened = false

    static func == (first: Self, second: Self) -> Bool {
      first.number == second.number && first.hasOpened == second.hasOpened
    }
  }

  public struct ChannelFrame: Equatable, Sendable {
    var channel: Int
    var frame: DeviceChatFrame
  }

  public struct ChannelEnd: Equatable, Sendable {
    var channel: Int
    var problem: Problem
  }

  enum Problem: Equatable, Sendable {
    case ended
    case unreadable
    case kageTooOld
    case noClaude
    case refused(String)
    case failed
  }

  struct StepDetails: Equatable, Sendable {
    struct Question: Equatable, Sendable {
      var resultAt: DeviceChatEntry.ID?
    }

    var question: Question?
    var isAnswered = false
    var shown: DeviceChatDetails?
  }

  @ObservableState
  public struct State: Equatable {
    var surroundings = Surroundings()
    var channelsOpened = 0
    var channel: Channel?
    var rows: ChatRows?
    var isAskingForOlder = false
    var problem: Problem?
    /// Set when a channel ended by itself: how many snapshots had been asked for by then.
    var endedAfterSnapshot: Int?
    var openSteps: Set<String> = []
    var details: [String: StepDetails] = [:]

    public init() {}
  }

  public enum Action: Sendable {
    case surroundingsChanged(Surroundings)
    case frame(ChannelFrame)
    case channelEnded(ChannelEnd)
    case olderWanted
    case stepTapped(String)
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { _, _ in .none }
  }
}

extension ChatFeature.Problem {
  init(_ error: any Error) { self = .failed }
}
