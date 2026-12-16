struct ConnectionPulse: Equatable, Sendable {
  enum Step: Equatable, Sendable {
    case wait
    case ask
    case giveUp
  }

  static let interval: Duration = .seconds(5)
  private static let quietBeatsBeforeGivingUp = 2
  private static let beatsBetweenAsksOffTheList = 2
  private static let beatsInAMinute = 12

  private(set) var isAsking = false
  private var beats = 0
  private(set) var beatsSinceAsked = 0
  private(set) var quietBeats = 0

  var hasStayedUp: Bool { beats >= Self.beatsInAMinute }

  mutating func asked() {
    isAsking = true
    beatsSinceAsked = 0
    quietBeats = 0
  }

  mutating func answered() { isAsking = false }

  mutating func beat(isListShown: Bool, hasHeard: Bool) -> Step {
    beats += 1
    beatsSinceAsked = min(beatsSinceAsked + 1, Self.beatsBetweenAsksOffTheList)
    if isAsking {
      quietBeats = hasHeard ? 0 : quietBeats + 1
      return quietBeats >= Self.quietBeatsBeforeGivingUp ? .giveUp : .wait
    }
    return isListShown || beatsSinceAsked >= Self.beatsBetweenAsksOffTheList ? .ask : .wait
  }
}
