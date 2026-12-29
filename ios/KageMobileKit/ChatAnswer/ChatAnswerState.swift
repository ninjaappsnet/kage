import ComposableArchitecture
import Foundation

/// The card of what Claude asks in the chat on screen, and the answers sent from it, modelled in
/// formal/ios-chat-answer/Answer.tla. Only in memory.
@ObservableState
struct ChatAnswerState: Equatable {
  /// The `kage1 requests` channel of the chat on screen.
  struct Channel: Equatable, Sendable {
    var number: Int
    var place: Place
  }

  struct Place: Equatable, Sendable {
    var tab: ProjectsFeature.OpenTab
    var session: String
    var link: Int
    /// The Mac's Kage knows the word that asks for commands too.
    var listsCommands: Bool
    /// And the one that asks for file changes.
    var listsChanges: Bool
    /// And the one that asks why there is no card.
    var tellsReasons: Bool
    /// And the one that asks for plans.
    var listsPlans: Bool
    /// And the one that asks whether a plan can be approved.
    var listsApprovals: Bool
  }

  /// The one request drawn, as Kage's hook was handed it. It keeps its place once it is closed, without buttons, until
  /// the person puts it away.
  struct Card: Equatable, Sendable {
    var tab: ProjectsFeature.OpenTab
    var session: String
    var request: ClaudeRequest
    var picks: [ClaudeChoice]
    /// What Claude is told with Don't Allow, or sent back to its plan with.
    var refusalWords = ""
    var isLive = true
    /// The mode a plan's button names became another one while the card was there.
    private(set) var modeWasChanged = false
    private var latestMode: ClaudeModeAfterPlan?
    /// The view of it that is on the screen with nothing over it.
    private(set) var view: UUID?
    /// It has been on the screen, with nothing over it, for ``ChatAnswerPresenter/settling``.
    var isSettled = false
    /// The view of the button below a command's or a change's last line, wholly on the screen with nothing over it.
    private(set) var button: UUID?
    /// That button has been there for ``ChatAnswerPresenter/settling``.
    var isButtonSettled = false

    init(tab: ProjectsFeature.OpenTab, session: String, request: ClaudeRequest) {
      (self.tab, self.session, self.request) = (tab, session, request)
      picks = request.questions.map { _ in ClaudeChoice() }
      latestMode = request.plan?.approval?.mode
    }

    /// Whether a device may approve the plan follows the Mac. The plan stays the one that was drawn.
    mutating func follow(_ approval: ClaudePlanApproval?) {
      if let mode = approval?.mode {
        if let latestMode, latestMode != mode { modeWasChanged = true }
        if case .untried = request.plan?.approval { modeWasChanged = true }
        latestMode = mode
      }
      request = request.saying(approval)
      settlesAnew()
    }

    /// The settling time starts anew.
    mutating func seen(in view: UUID?) { (self.view, isSettled) = (view, false) }

    mutating func sawButton(in view: UUID?) { (button, isButtonSettled) = (view, false) }

    mutating func settlesAnew() { (isSettled, isButtonSettled) = (false, false) }

    /// Only spaces are no words.
    var hasRefusalWords: Bool { !refusalWords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var refusal: ClaudeDecision { .deny(words: hasRefusalWords ? refusalWords : nil) }

    /// What the button below the last line sends again counts only once that button has been in sight. The one for the
    /// words a plan goes back with stands below what scrolls.
    func takes(_ tapAgain: Tap) -> Bool {
      let isBelowWhatScrolls = request.plan != nil && !tapAgain.isAnApproval
      return isSettled && (!request.isDecided || isBelowWhatScrolls || isButtonSettled)
    }

    var isAnswered: Bool {
      !request.isDecided && picks.count == request.questions.count
        && zip(picks, request.questions).allSatisfy { $0.fits($1) }
    }
  }

  struct Times: Equatable, Sendable {
    enum Part: Hashable, Sendable {
      case card
      case lastButton
    }

    private var begun = 0
    private var latest: [Part: Int] = [:]

    mutating func begin(_ part: Part) -> Int {
      begun += 1
      latest[part] = begun
      return begun
    }

    mutating func stop(_ part: Part) { latest[part] = nil }

    mutating func stopAll() { latest = [:] }

    func isLatest(_ time: Int, of part: Part) -> Bool { latest[part] == time }
  }

  /// One tap on Send, Allow Once or Don't Allow, with the request and the choices it was made on.
  struct Tap: Equatable, Identifiable, Sendable {
    var answer: ClaudeRequestAnswer
    var mac: PairedMac.ID
    var session: String
    var says = Says.sending
    var tries = 1

    var id: UUID { answer.tap }

    var isAnApproval: Bool { answer.mode != nil }

    /// It approves the plan, and still counts or may count.
    var isAnOpenApproval: Bool { isAnApproval && !says.allowsAnotherTap }
  }

  enum Says: Equatable, Sendable {
    case sending
    /// Handed to the hook that asked. Whether Claude took it, or the Mac was faster, nobody knows.
    case sent
    case other
    case notSent(String)
    /// It may have been handed over or not.
    case unknown
    /// The file, or the plan, changed after it was shown, so Kage dropped the allowance and left the prompt to the Mac.
    case changed
    /// The Mac's choice was no longer the mode the approval named. The plan is still open.
    case otherMode

    /// A new answer to the same request may go out after this one.
    var isDone: Bool {
      switch self {
      case .other, .notSent, .otherMode, .unknown: true
      case .sending, .sent, .changed: false
      }
    }

    /// The app is stricter than the model: while it is unknown, only the same tap goes again.
    var allowsAnotherTap: Bool { isDone && self != .unknown }
  }

  struct Listed: Equatable, Sendable {
    var tab: ProjectsFeature.OpenTab
    var session: String
    var list: ClaudeRequestList
  }

  /// Where a channel ended by itself, and how many snapshots had come by then.
  struct Ended: Equatable, Sendable {
    var place: Place
    var snapshots: Int
    /// The Mac doesn't know `kage1 requests`.
    var isFinal: Bool
  }

  /// The latest plan a chat had a card for, and what the app had asked of the Mac when it learned that the plan was
  /// closed.
  struct LatestPlan: Equatable, Sendable {
    var request: UUID
    var closedAfterSnapshot: Int?
  }

  var channelsOpened = 0
  var channel: Channel?
  var ended: Ended?
  /// The latest whole list, for the chat it was listed for.
  var listed: Listed?
  var card: Card?
  var times = Times()
  /// Plans whose chat isn't on screen, with words that weren't sent. They come back with the same request alone.
  var kept: [Card] = []
  var taps: [Tap] = []
  var latestPlans: [ProjectsFeature.OpenTab: LatestPlan] = [:]

  /// A plan's card says itself that Claude waits. Once the plan is closed, only a snapshot asked for later can say that
  /// Claude waits again.
  func keepsWaitingUnsaid(in tab: ProjectsFeature.OpenTab, snapshotsAnswered: Int) -> Bool {
    if let card = card(in: tab), card.isLive, card.request.plan != nil { return true }
    guard let closed = latestPlans[tab]?.closedAfterSnapshot else { return false }
    return snapshotsAnswered <= closed
  }

  /// An approval was tapped on the open card. What becomes of it is told at the plan's end and needs the card's room
  /// until the card closes.
  func tellsOfAnApproval(in tab: ProjectsFeature.OpenTab) -> Bool {
    guard let card = card(in: tab), card.isLive else { return false }
    return taps.contains { $0.answer.request == card.request.id && $0.isAnApproval }
  }

  /// The latest tap on the request.
  func tap(on request: UUID) -> Tap? { taps.last { $0.answer.request == request } }

  /// What Claude waits for that has no card: no request of Kage's hook covers it.
  func waiting(in tab: ProjectsFeature.OpenTab) -> ClaudeWaiting? {
    guard card == nil, let listed, listed.tab == tab, listed.list.requests.isEmpty else { return nil }
    return listed.list.waiting
  }

  /// The card of the chat, while it is on screen.
  func card(in tab: ProjectsFeature.OpenTab) -> Card? { card?.tab == tab ? card : nil }

  /// Every question has its answer, the card is live and has settled, and no earlier tap on it may still count.
  func mayAnswer(_ card: Card) -> Bool {
    card.isLive && card.isSettled && card.isAnswered && tap(on: card.request.id).map(\.says.allowsAnotherTap) != false
  }

  /// Allow Once needs the whole command or change to have been read past, and no words for a refusal beside it. A plan
  /// only goes back, with words the Mac takes.
  func mayDecide(_ decision: ClaudeDecision, on card: Card) -> Bool {
    guard card.request.isDecided, card.isLive, card.isSettled, decision.isSayable,
      tap(on: card.request.id).map(\.says.allowsAnotherTap) != false
    else { return false }
    if card.request.plan != nil {
      return ClaudePlan.words(in: .decision(decision)).map(PlanCardWords.fitInOneQuery) == true
    }
    return decision == .allow ? card.isButtonSettled && !card.hasRefusalWords : true
  }

  func mayApprove(_ card: Card) -> Bool {
    card.request.plan?.approval?.mode.map { mayApprove(with: $0, card) } == true
  }

  /// Like Allow Once, and only with the mode the card names.
  func mayApprove(with mode: ClaudeModeAfterPlan, _ card: Card) -> Bool {
    card.request.plan?.approval == .offered(mode) && card.isLive && card.isSettled && card.isButtonSettled
      && !card.hasRefusalWords && tap(on: card.request.id).map(\.says.allowsAnotherTap) != false
  }
}

@CasePathable
public enum ChatAnswerAction: Equatable, Sendable {
  public struct Listed: Equatable, Sendable {
    var channel: Int
    var list: ClaudeRequestList
  }

  public struct Approval: Equatable, Sendable {
    var mode: ClaudeModeAfterPlan
  }

  case listed(Listed)
  case channelEnded(channel: Int, isFinal: Bool)
  /// The card is on the screen with nothing over it, drawn by this view.
  case cardShown(UUID, view: UUID)
  /// Something covers the card, or this view of it is gone: it waits the settling time again.
  case cardHidden(UUID, view: UUID)
  case cardSettled(time: Int)
  /// The button below a command's or a change's last line is wholly on the screen with nothing over it, drawn by this
  /// view.
  case buttonShown(UUID, view: UUID)
  case buttonHidden(UUID, view: UUID)
  case buttonSettled(time: Int)
  case optionTapped(question: Int, label: String)
  case ownWordsChanged(question: Int, String)
  case sendTapped
  case refusalWordsChanged(String)
  case allowTapped
  case denyTapped
  /// Approves the plan with the mode that stood on the button.
  case approveTapped(Approval)
  /// The same tap goes out again: the same request, the same choices and the same id.
  case sendAgainTapped(UUID)
  case putAwayTapped
}
