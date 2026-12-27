import SwiftUI

/// Decides on a phone on its side, over the keyboard on the screen, whether why a message came back stands whole beside
/// the message box, and whether the keyboard goes down for it.
struct ReasonJudgement: Equatable {
  /// The message box as it was measured, with the draft it held then.
  struct Box: Equatable {
    /// Nil while no message came back.
    var draft: String?
    var height: CGFloat
  }

  /// What says the reason, as it was measured, with the reason it said then.
  struct Whole: Equatable {
    var reason: ChatSendState.Notice?
    var height: CGFloat
  }

  /// What is on the screen besides the two heights.
  struct Now: Equatable {
    var room: WritingRoom?
    var reason: ChatSendState.Notice?
    var draft: String
    /// Above and below the message box together.
    var margins: CGFloat
    var isWriting: Bool

    var isOverTheKeyboard: Bool { room?.hasKeyboard == true }
  }

  struct Outcome: Equatable {
    var reason: ChatSendState.Notice
    var isAway: Bool
  }

  private(set) var box: Box?
  private(set) var whole: Whole?
  /// Judged already, and not again until it is gone.
  private(set) var told: ChatSendState.Notice?

  mutating func measured(_ box: Box) { self.box = box }

  mutating func measured(_ whole: Whole) { self.whole = whole }

  /// The reason is gone, so the same words are a new one when they come again.
  mutating func forgetsTheReason() {
    told = nil
    if whole?.reason != nil { whole = nil }
  }

  func isAway(_ now: Now) -> Bool {
    guard let room = now.room, room.hasKeyboard else { return false }
    guard now.reason != nil else { return true }
    guard now.isWriting else { return false }
    guard let whole, whole.reason == now.reason else { return true }
    return whole.height + (box?.height ?? 0) + now.margins > room.height
  }

  /// What Send's hint says of a reason that doesn't stand there.
  func untold(_ now: Now) -> ChatSendState.Notice? { isAway(now) ? now.reason : nil }

  /// Nil until it is known how much room the reason needs.
  func outcome(_ now: Now) -> Outcome? {
    guard let reason = now.reason, !now.isOverTheKeyboard || whole?.reason == reason else { return nil }
    return Outcome(reason: reason, isAway: isAway(now))
  }

  /// True when the keyboard goes down for a reason that has just come.
  mutating func tells(_ outcome: Outcome?) -> Bool {
    guard told != outcome?.reason else { return false }
    told = outcome?.reason
    return outcome?.isAway == true
  }
}
