/// What the chat of a tab shows.
struct ChatContent: Equatable {
  enum Place: Equatable {
    case lines
    case loading
    case empty
    /// The Claude of the tab isn't ready for a message, and why as far as the Mac knows.
    case starting(String?)
    case unavailable(String)
  }

  struct Status: Equatable {
    var text: String
    var isWorking = false
    var offersTerminal = false
    var isOfStart = false
    /// The words of a plan that waits have the button.
    var leavesTerminalToPlan = false

    static let claudeWaits = Status(text: "Claude is waiting for you.", offersTerminal: true)
    static let claudeWorks = Status(text: "Claude is working…", isWorking: true)
    static let claudeCompacts = Status(text: "Compacting the conversation…", isWorking: true)
  }

  var title: String
  var place: Place
  var lines: [ChatLine]
  var hasOlder: Bool
  /// What is said under the chat.
  var status: Status?
  /// It says that Claude is starting, why it isn't ready as far as the Mac knows, and has a way to the terminal.
  let tellsOfStart: Bool
  /// Why Claude isn't ready, for the box under a chat that says so. Nil beside a card, which says it itself, and until
  /// the Mac has said that Claude is starting.
  let startReason: String?
  /// The place of a start has a way to the terminal.
  private(set) var offersTerminalAtStart: Bool
  /// Where it is said that a plan waits for its answer.
  private(set) var planLine: ChatPlanLine?

  /// With a card for what Claude asks, a starting chat doesn't send the person to the terminal.
  init(_ mac: MacConnectionFeature.State, hasCard: @autoclosure () -> Bool = false) {
    let chat = mac.chat
    title = mac.viewedTab?.title ?? "Chat"
    lines = chat.rows?.lines ?? []
    hasOlder = chat.rows?.hasOlder ?? false
    let isStarting = chat.start != nil || mac.isWaitingForItsClaude
    let hasCard = isStarting && hasCard()
    let reason = chat.start?.because == .asks && hasCard ? nil : chat.start?.reason
    offersTerminalAtStart = !hasCard
    if !lines.isEmpty {
      (place, status) = (.lines, Self.status(mac, startsLate: reason))
    } else if let problem = chat.problem, !(isStarting && problem.goesAwayOnceClaudeStarts) {
      place = .unavailable(problem.message)
    } else if let offline = Self.offline(mac) {
      (place, status) = (chat.rows == nil ? .loading : .empty, offline)
    } else if isStarting {
      place = .starting(reason)
    } else if chat.rows != nil, !hasOlder {
      (place, status) = (.empty, Self.status(mac, startsLate: reason))
    } else {
      place = .loading
    }
    tellsOfStart = if case .starting = place { true } else { status?.isOfStart == true }
    let hasWordOfTheMac = tellsOfStart && chat.start != nil
    startReason = hasWordOfTheMac ? reason ?? (hasCard ? nil : DeviceClaudeStart.noReason) : nil
  }

  /// What the chat of the tab shows above its box: what the box says already isn't said twice.
  init(_ mac: MacConnectionFeature.State, in projects: ProjectsFeature.State, _ tab: ProjectsFeature.OpenTab) {
    self.init(mac, hasCard: projects.hasLiveCard(in: tab))
    let isUnsaid = projects.chatAnswer.keepsWaitingUnsaid(in: tab, snapshotsAnswered: mac.snapshotsAnswered)
    if status == .claudeWaits, isUnsaid { status = nil }
    let isInTheWay = projects.chatAnswer.tellsOfAnApproval(in: tab)
    if isInTheWay, [.claudeWorks, .claudeCompacts].contains(status) { status = nil }
    sayPlanAnswer(ChatPlanLine.place(after: lines, mac, projects.chatAnswer, in: tab))
    guard let notice = projects.chatSend.notices[tab] else { return }
    if case .starting(let reason?) = place, notice.text.contains(reason) { place = .starting(nil) }
    if notice.offersTerminal { (status, offersTerminalAtStart) = (nil, false) }
  }

  private mutating func sayPlanAnswer(_ place: ChatPlanLine?) {
    planLine = place
    guard let place else { return }
    status?.leavesTerminalToPlan = true
    if case .step(let id) = place, let index = lines.lastIndex(where: { $0.id == id }) {
      lines[index].saysPlanAnswer = true
    }
  }

  private static func status(_ mac: MacConnectionFeature.State, startsLate reason: String?) -> Status? {
    if let problem = mac.chat.problem { return Status(text: problem.message, offersTerminal: true) }
    if let offline = offline(mac) { return offline }
    if mac.chat.start != nil {
      let text = ["Claude is starting…", reason].compactMap(\.self).joined(separator: " ")
      return Status(text: text, isWorking: true, offersTerminal: true, isOfStart: true)
    }
    guard mac.chat.channel?.hasOpened == true else { return Status(text: "Loading the chat…", isWorking: true) }
    return activity(mac.viewedTab?.claudeAgents.map(\.activity) ?? [])
  }

  private static func offline(_ mac: MacConnectionFeature.State) -> Status? {
    guard mac.phase != .connected else { return nil }
    let connection = ConnectionStatus(mac)
    return Status(
      text: ["Not live.", connection?.text].compactMap(\.self).joined(separator: " "),
      isWorking: connection?.isWorking == true)
  }

  private static func activity(_ activities: [MacSnapshot.Activity]) -> Status? {
    if activities.contains(.awaitingInput) { return .claudeWaits }
    if activities.contains(.error) { return Status(text: "Claude stopped with an error.", offersTerminal: true) }
    if activities.contains(.compacting) { return .claudeCompacts }
    return activities.contains(.busy) ? .claudeWorks : nil
  }
}

extension ProjectsFeature.State {
  /// A card for what Claude asks can be answered in the chat of the tab.
  func hasLiveCard(in tab: ProjectsFeature.OpenTab) -> Bool { chatAnswer.card(in: tab)?.isLive == true }
}

extension MacConnectionFeature.State {
  /// The tab on screen was opened for a conversation, and its Claude has never been ready.
  fileprivate var isWaitingForItsClaude: Bool {
    guard case .tab(let id) = viewed else { return false }
    return isStartedChat(id) && chat.rows == nil
  }
}

extension ChatFeature.Problem {
  fileprivate var goesAwayOnceClaudeStarts: Bool { self == .failed || self == .noClaude }

  var message: String {
    switch self {
    case .ended: "Claude has ended."
    case .unreadable:
      "This conversation can't be read. Claude Code on this Mac may have changed its format."
    case .kageTooOld: "Update Kage on this Mac to see chats."
    case .noClaude: "Kage found no running Claude in this tab."
    case .refused(let reason): reason
    case .failed: "The Mac couldn't show this chat. Trying again…"
    }
  }
}
