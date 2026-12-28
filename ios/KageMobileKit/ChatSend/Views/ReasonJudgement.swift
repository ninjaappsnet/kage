import SwiftUI

/// Decides on a phone on its side, over the keyboard on the screen, whether why a message came back stands whole beside
/// the message box, and whether the keyboard goes down for it. Each height is told with what it was measured for, and
/// a reason is judged once, when its own height and that of the box with its draft are known.
struct ReasonJudgement: Equatable {
  /// Part of what is told with each height, so that SwiftUI tells it anew when this changes.
  struct Asking: Hashable {
    /// Another one for each reason, so that nothing measured for one before counts, though it said the same.
    fileprivate(set) var reason = 0
    /// How often SwiftUI was asked once more for a height that didn't come.
    fileprivate(set) var again = 0
  }

  /// The message box as it was measured, with the draft it held then.
  struct Box: Equatable {
    /// Nil while no message came back.
    var draft: String?
    var asking: Asking
    var height: CGFloat
  }

  /// What says the reason, as it was measured, with the reason it said then.
  struct Whole: Equatable {
    var reason: ChatSendState.Notice?
    var asking: Asking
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

  enum Outcome: Equatable {
    case noReason
    /// Over the keyboard, until both heights are known.
    case notKnown
    case stands(ChatSendState.Notice)
    case isAway(ChatSendState.Notice)
  }

  /// What there is to look at.
  struct Look: Equatable {
    var now: Now
    var asking: Asking
  }

  static let mostAskings = 2

  private(set) var asking = Asking()
  private(set) var box: Box?
  private(set) var whole: Whole?
  /// Judged already, and not again until it is gone.
  private(set) var told: ChatSendState.Notice?
  /// The last one while a reason was there.
  private(set) var look: Look?

  mutating func measured(_ box: Box) { self.box = box }

  mutating func measured(_ whole: Whole) { self.whole = whole }

  /// The reason is gone, so the same words are a new one when they come again.
  mutating func forgetsTheReason() {
    asking = Asking(reason: asking.reason + 1)
    (told, look) = (nil, nil)
    if whole?.reason != nil { whole = nil }
  }

  func isAway(_ now: Now) -> Bool {
    guard let room = now.room, room.hasKeyboard else { return false }
    guard now.reason != nil else { return true }
    guard now.isWriting else { return false }
    guard let (whole, box) = heights(now) else { return true }
    return whole + box + now.margins > room.height
  }

  /// What Send's hint says of a reason that doesn't stand there.
  func untold(_ now: Now) -> ChatSendState.Notice? { isAway(now) ? now.reason : nil }

  func outcome(_ now: Now) -> Outcome {
    guard let reason = now.reason else { return .noReason }
    if now.isOverTheKeyboard, heights(now) == nil { return .notKnown }
    return isAway(now) ? .isAway(reason) : .stands(reason)
  }

  /// After each height that is told and each change on the screen. True when the keyboard goes down for a reason that
  /// has just come.
  mutating func looks(_ now: Now) -> Bool {
    guard now.reason != nil else { return false }
    if let look, look.now.reason != now.reason { forgetsTheReason() }
    look = Look(now: now, asking: asking)
    switch outcome(now) {
    case .noReason, .notKnown: return false
    case .stands(let reason):
      told = reason
      return false
    case .isAway(let reason):
      defer { told = reason }
      return told != reason
    }
  }

  /// What was laid out and looked at is still without a height, which SwiftUI dropped.
  var missesAHeight: Bool {
    guard let look, look.asking == asking, asking.again < Self.mostAskings else { return false }
    return look.now.isWriting && told != look.now.reason && outcome(look.now) == .notKnown
  }

  mutating func asksAgain() { asking.again += 1 }

  /// Of the reason that is there and of the message box with the draft that came back with it.
  private func heights(_ now: Now) -> (whole: CGFloat, box: CGFloat)? {
    guard let whole, whole.reason == now.reason, whole.asking.reason == asking.reason else { return nil }
    guard let box, box.draft == now.draft, box.asking.reason == asking.reason else { return nil }
    return (whole.height, box.height)
  }
}
