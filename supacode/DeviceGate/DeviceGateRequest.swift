import Foundation

nonisolated enum DeviceAccess: String, Codable, Sendable, CaseIterable {
  case view
  case typing

  func covers(_ needed: DeviceAccess) -> Bool { self == .typing || needed == .view }
}

nonisolated enum DeviceGateRefusal: String, Error, Equatable, Sendable {
  case noCommand
  case malformed
  case unknownAction
  case needsTypingKey
  case unknownTarget
  case otherPullRequest
  case unknownDevice
  case needsTerminal
  case notAnImage
  case kageNotRunning
  case connectionNotRecorded
  case kageUnreadable
  case imageTooLarge
  case imageStoppedArriving
  case sessionTooOld
  case unknownFolder
  case failed

  var message: String {
    switch self {
    case .noCommand: "This key can't open a shell."
    case .malformed: "The request isn't valid."
    case .unknownAction: "This key can only be used by Kage."
    case .needsTypingKey: "This key can only view."
    case .unknownTarget: "Kage has no such session, tab or pull request."
    case .otherPullRequest: "That worktree has another pull request now, so nothing was done."
    case .unknownDevice: "This device isn't paired with this Mac."
    case .needsTerminal: "Attaching needs a terminal."
    case .notAnImage: "Only images can be sent."
    case .kageNotRunning: "Kage isn't running on this Mac."
    case .connectionNotRecorded: "This Mac couldn't record the connection, so it was refused."
    case .kageUnreadable: "Kage on this Mac couldn't answer the request."
    case .imageTooLarge: "The image is over 25 MB."
    case .imageStoppedArriving: "The rest of the image didn't arrive."
    case .sessionTooOld:
      "This session was started by an older Kage, so its size can't be changed from here. "
        + "Close and open the tab again on the Mac."
    case .unknownFolder: "Kage has no such folder or Claude account any more."
    case .failed: "This Mac couldn't carry out the request."
    }
  }
}

nonisolated enum DeviceImageFormat: String, Sendable, CaseIterable {
  case png
  case jpg
  case gif
  case webp
  case heic
}

nonisolated enum DevicePullRequestAction: String, Sendable, CaseIterable {
  case merge
  case close
  case markReady = "mark-ready"
  case rerunFailedJobs = "rerun-failed-jobs"
}

nonisolated enum DeviceNewTab: Equatable, Sendable {
  case shell
  case claude
  case claudeAccount(String)
}

nonisolated enum DeviceGateRequest: Equatable, Sendable {
  case snapshot
  case watch(session: String)
  /// With `reportsStart` also for a tab whose Claude is still to come. See ``DeviceClaudeStart``.
  case chat(session: String, lastRow: DeviceChatLastRow? = nil, reportsStart: Bool = false)
  case named(session: String)
  case files
  case attach(session: String)
  /// Carries what is typed to the session and never changes its size. See ``DeviceTypingSignal``.
  case type(session: String)
  /// Gives the session this size, once. Rows and columns must lie in ``fittingSides``.
  case fit(session: String, rows: Int, columns: Int)
  case say(session: String)
  case image(DeviceImageFormat)
  case startTab(worktreeID: String, tabID: UUID)
  case closeTab(worktreeID: String, tabID: UUID)
  case newTab(worktreeID: String, tabID: UUID, DeviceNewTab)
  case readNotifications(worktreeID: String, notificationID: UUID?)
  /// The number is that of the pull request the user was asked about, not whichever one the worktree has by then.
  case pullRequest(worktreeID: String, number: Int, DevicePullRequestAction)
  /// Changes the notifications of the device whose key asks, and of no other.
  case push(DevicePushChange)
  /// Removes the device whose key asks from this Mac, and no other: its keys, its notifications and its record.
  case forgetThisDevice
  /// What Claude asks in the session's tab through Kage's hook, as whole lists while they change. With `listsCommands`
  /// also the shell commands it asks permission for, with `listsChanges` the file changes too, which an app from before
  /// can't read. With `tellsReasons` it also hears why there is no card, where Kage may tell. With `listsPlans` also
  /// the plans Claude waits with, and the reasons for those, and with `listsApprovals` whether a plan can be approved.
  case requests(
    session: String, listsCommands: Bool = false, listsChanges: Bool = false, tellsReasons: Bool = false,
    listsPlans: Bool = false, listsApprovals: Bool = false)
  /// One answer to one of those requests, by its id, and Kage's reply.
  case answer(session: String)
  /// Starts Claude Code as that account in a new tab of the worktree. The same id never opens a second tab.
  case startClaude(worktreeID: String, tabID: UUID, accountID: String)

  static let protocolWord = "kage1"
  static let longestCommand = 4096
  static let fittingSides = 2...1000
  static let startWord = "starting"
  static let commandsWord = "commands"
  static let changesWord = "changes"
  static let reasonsWord = "reasons"
  static let plansWord = "plans"
  static let approvalsWord = "approvals"

  static func parse(_ command: String?) -> Result<DeviceGateRequest, DeviceGateRefusal> {
    guard let command, !command.isEmpty else { return .failure(.noCommand) }
    let words = command.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    guard words.first == protocolWord else { return .failure(.unknownAction) }
    guard command.utf8.count <= longestCommand, words.count > 1, words.allSatisfy(DeviceGateWord.isPlain) else {
      return .failure(.malformed)
    }
    var arguments: [String] = []
    for word in words.dropFirst(2) {
      guard let decoded = DeviceGateWord.decode(word) else { return .failure(.malformed) }
      arguments.append(decoded)
    }
    guard let action = DeviceGateAction(rawValue: words[1]) else { return .failure(.unknownAction) }
    guard let request = action.request(arguments) else { return .failure(.malformed) }
    return .success(request)
  }
}

nonisolated enum DeviceGateAction: String, Sendable, CaseIterable {
  case snapshot
  case watch
  case chat
  case named
  case files
  case attach
  case type
  case fit
  case say
  case image
  case startTab = "tab-start"
  case closeTab = "tab-close"
  case newTab = "tab-new"
  case readNotifications = "notifications-read"
  case pullRequest = "pull-request"
  case registerPush = "push-register"
  case turnOffPush = "push-off"
  case forgetDevice = "forget-device"
  case requests
  case answer
  case startClaude = "claude-new"

  var neededAccess: DeviceAccess {
    switch self {
    case .snapshot, .watch, .chat, .named, .files: .view
    case .attach, .type, .fit, .say, .image, .startTab, .closeTab, .newTab, .readNotifications, .pullRequest: .typing
    case .registerPush, .turnOffPush, .forgetDevice: .typing
    case .requests: .view
    case .answer, .startClaude: .typing
    }
  }

  func request(_ arguments: [String]) -> DeviceGateRequest? {
    switch self {
    case .snapshot, .files, .forgetDevice: arguments.isEmpty ? Self.withoutArguments[self] : nil
    case .watch, .named, .attach, .type, .say, .answer: Self.session(arguments).flatMap(ofSession)
    case .chat: Self.chat(arguments)
    case .requests: Self.requests(arguments)
    case .fit: Self.fit(arguments)
    case .image: arguments.count == 1 ? DeviceImageFormat(rawValue: arguments[0]).map { .image($0) } : nil
    case .startTab, .closeTab: tab(arguments)
    case .newTab: Self.newTab(arguments)
    case .readNotifications: Self.readNotifications(arguments)
    case .pullRequest: Self.pullRequest(arguments)
    case .registerPush, .turnOffPush: push(arguments)
    case .startClaude: Self.startClaude(arguments)
    }
  }

  private func ofSession(_ session: String) -> DeviceGateRequest? {
    switch self {
    case .watch: .watch(session: session)
    case .named: .named(session: session)
    case .attach: .attach(session: session)
    case .type: .type(session: session)
    case .say: .say(session: session)
    case .answer: .answer(session: session)
    default: nil
    }
  }

  private static let withoutArguments: [Self: DeviceGateRequest] = [
    .snapshot: .snapshot, .files: .files, .forgetDevice: .forgetThisDevice,
  ]

  private func tab(_ arguments: [String]) -> DeviceGateRequest? {
    guard arguments.count == 2, let (worktreeID, tabID) = Self.tab(arguments) else { return nil }
    return self == .startTab
      ? .startTab(worktreeID: worktreeID, tabID: tabID) : .closeTab(worktreeID: worktreeID, tabID: tabID)
  }

  private func push(_ arguments: [String]) -> DeviceGateRequest? {
    if self == .turnOffPush { return arguments.isEmpty ? .push(.turnOff) : nil }
    return DevicePushAddress(arguments).map { .push(.register($0)) }
  }

  private static let sessionPrefix = "supa-"

  private static func session(_ arguments: [String]) -> String? {
    guard arguments.count == 1, let name = arguments.first, name.hasPrefix(sessionPrefix) else { return nil }
    let id = String(name.dropFirst(sessionPrefix.count))
    guard UUID(uuidString: id) != nil, id == id.lowercased() else { return nil }
    return name
  }

  private static func fit(_ arguments: [String]) -> DeviceGateRequest? {
    let sides = arguments.dropFirst().compactMap(side)
    guard arguments.count == 3, sides.count == 2 else { return nil }
    return session([arguments[0]]).map { .fit(session: $0, rows: sides[0], columns: sides[1]) }
  }

  private static func side(_ word: String) -> Int? {
    guard let side = Int(word), String(side) == word, DeviceGateRequest.fittingSides.contains(side) else { return nil }
    return side
  }

  private static func chat(_ arguments: [String]) -> DeviceGateRequest? {
    let reportsStart = [2, 5].contains(arguments.count) && arguments.last == DeviceGateRequest.startWord
    let arguments = reportsStart ? arguments.dropLast() : arguments
    guard let session = session(Array(arguments.prefix(1))) else { return nil }
    switch arguments.count {
    case 1: return .chat(session: session, reportsStart: reportsStart)
    case 4:
      return DeviceChatLastRow(arguments.dropFirst()).map {
        .chat(session: session, lastRow: $0, reportsStart: reportsStart)
      }
    default: return nil
    }
  }

  private static func requests(_ arguments: [String]) -> DeviceGateRequest? {
    guard let session = Self.session(Array(arguments.prefix(1))) else { return nil }
    return switch Array(arguments.dropFirst()) {
    case []: .requests(session: session)
    case [DeviceGateRequest.commandsWord]: .requests(session: session, listsCommands: true)
    case [DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord]:
      .requests(session: session, listsCommands: true, listsChanges: true)
    case [DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord, DeviceGateRequest.reasonsWord]:
      .requests(session: session, listsCommands: true, listsChanges: true, tellsReasons: true)
    case [
      DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord, DeviceGateRequest.reasonsWord,
      DeviceGateRequest.plansWord,
    ]:
      .requests(session: session, listsCommands: true, listsChanges: true, tellsReasons: true, listsPlans: true)
    case [
      DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord, DeviceGateRequest.reasonsWord,
      DeviceGateRequest.plansWord, DeviceGateRequest.approvalsWord,
    ]:
      .requests(
        session: session, listsCommands: true, listsChanges: true, tellsReasons: true, listsPlans: true,
        listsApprovals: true)
    default: nil
    }
  }

  private static func startClaude(_ arguments: [String]) -> DeviceGateRequest? {
    guard arguments.count == 3, let (worktreeID, tabID) = tab(arguments) else { return nil }
    return .startClaude(worktreeID: worktreeID, tabID: tabID, accountID: arguments[2])
  }

  private static func tab(_ arguments: [String]) -> (String, UUID)? {
    guard arguments.count >= 2, let tabID = UUID(uuidString: arguments[1]) else { return nil }
    return (arguments[0], tabID)
  }

  private static func newTab(_ arguments: [String]) -> DeviceGateRequest? {
    guard let (worktreeID, tabID) = tab(arguments) else { return nil }
    switch arguments.dropFirst(2) {
    case []: return .newTab(worktreeID: worktreeID, tabID: tabID, .shell)
    case ["claude"]: return .newTab(worktreeID: worktreeID, tabID: tabID, .claude)
    case let rest where rest.count == 2 && rest.first == "claude":
      return .newTab(worktreeID: worktreeID, tabID: tabID, .claudeAccount(arguments[3]))
    default: return nil
    }
  }

  private static func readNotifications(_ arguments: [String]) -> DeviceGateRequest? {
    switch arguments.count {
    case 1: return .readNotifications(worktreeID: arguments[0], notificationID: nil)
    case 2:
      return UUID(uuidString: arguments[1]).map { .readNotifications(worktreeID: arguments[0], notificationID: $0) }
    default: return nil
    }
  }

  private static func pullRequest(_ arguments: [String]) -> DeviceGateRequest? {
    guard arguments.count == 3, let number = Int(arguments[1]), number > 0, String(number) == arguments[1] else {
      return nil
    }
    return DevicePullRequestAction(rawValue: arguments[2]).map {
      .pullRequest(worktreeID: arguments[0], number: number, $0)
    }
  }
}

nonisolated extension DeviceGateRequest {
  var action: DeviceGateAction {
    switch self {
    case .snapshot: .snapshot
    case .watch: .watch
    case .chat: .chat
    case .named: .named
    case .files: .files
    case .attach: .attach
    case .type: .type
    case .fit: .fit
    case .say: .say
    case .image: .image
    case .startTab: .startTab
    case .closeTab: .closeTab
    case .newTab: .newTab
    case .readNotifications: .readNotifications
    case .pullRequest: .pullRequest
    case .push(.register): .registerPush
    case .push(.turnOff): .turnOffPush
    case .forgetThisDevice: .forgetDevice
    case .requests: .requests
    case .answer: .answer
    case .startClaude: .startClaude
    }
  }

  var target: String? {
    switch self {
    case .snapshot, .files, .image, .push, .forgetThisDevice: nil
    case .watch(let session), .chat(let session, _, _), .named(let session), .attach(let session), .type(let session),
      .fit(let session, _, _), .say(let session), .requests(let session, _, _, _, _, _), .answer(let session):
      session
    case .startTab(let worktreeID, _), .closeTab(let worktreeID, _), .newTab(let worktreeID, _, _),
      .readNotifications(let worktreeID, _), .pullRequest(let worktreeID, _, _), .startClaude(let worktreeID, _, _):
      worktreeID
    }
  }
}
