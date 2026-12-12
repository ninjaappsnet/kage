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
  case unknownDevice
  case needsTerminal
  case notAnImage
  case kageNotRunning
  case connectionNotRecorded
  case kageUnreadable
  case imageTooLarge
  case failed

  var message: String {
    switch self {
    case .noCommand: "This key can't open a shell."
    case .malformed: "The request isn't valid."
    case .unknownAction: "This key can only be used by Kage."
    case .needsTypingKey: "This key can only view."
    case .unknownTarget: "Kage has no such session, tab or pull request."
    case .unknownDevice: "This device isn't paired with this Mac."
    case .needsTerminal: "Attaching needs a terminal."
    case .notAnImage: "Only images can be sent."
    case .kageNotRunning: "Kage isn't running on this Mac."
    case .connectionNotRecorded: "This Mac couldn't record the connection, so it was refused."
    case .kageUnreadable: "Kage on this Mac couldn't answer the request."
    case .imageTooLarge: "The image is over 25 MB."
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
  case files
  case attach(session: String)
  case image(DeviceImageFormat)
  case startTab(worktreeID: String, tabID: UUID)
  case closeTab(worktreeID: String, tabID: UUID)
  case newTab(worktreeID: String, tabID: UUID, DeviceNewTab)
  case readNotifications(worktreeID: String, notificationID: UUID?)
  case pullRequest(worktreeID: String, DevicePullRequestAction)

  static let protocolWord = "kage1"
  static let longestCommand = 4096

  static func parse(_ command: String?) -> Result<DeviceGateRequest, DeviceGateRefusal> {
    guard let command, !command.isEmpty else { return .failure(.noCommand) }
    let words = command.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    guard words.first == protocolWord else { return .failure(.unknownAction) }
    guard command.utf8.count <= longestCommand, words.count > 1, words.allSatisfy(isPlain) else {
      return .failure(.malformed)
    }
    var arguments: [String] = []
    for word in words.dropFirst(2) {
      guard let decoded = word.removingPercentEncoding, !decoded.unicodeScalars.contains(where: isControl) else {
        return .failure(.malformed)
      }
      arguments.append(decoded)
    }
    guard let action = DeviceGateAction(rawValue: words[1]) else { return .failure(.unknownAction) }
    guard let request = action.request(arguments) else { return .failure(.malformed) }
    return .success(request)
  }

  private static func isPlain(_ word: String) -> Bool {
    !word.isEmpty
      && word.utf8.allSatisfy { byte in
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
          UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"),
          UInt8(ascii: "%"), UInt8(ascii: "-"):
          true
        default: false
        }
      }
  }

  private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .lineSeparator
  }
}

nonisolated enum DeviceGateAction: String, Sendable, CaseIterable {
  case snapshot
  case watch
  case files
  case attach
  case image
  case startTab = "tab-start"
  case closeTab = "tab-close"
  case newTab = "tab-new"
  case readNotifications = "notifications-read"
  case pullRequest = "pull-request"

  var neededAccess: DeviceAccess {
    switch self {
    case .snapshot, .watch, .files: .view
    case .attach, .image, .startTab, .closeTab, .newTab, .readNotifications, .pullRequest: .typing
    }
  }

  func request(_ arguments: [String]) -> DeviceGateRequest? {
    switch self {
    case .snapshot: arguments.isEmpty ? .snapshot : nil
    case .files: arguments.isEmpty ? .files : nil
    case .watch: Self.session(arguments).map { .watch(session: $0) }
    case .attach: Self.session(arguments).map { .attach(session: $0) }
    case .image: arguments.count == 1 ? DeviceImageFormat(rawValue: arguments[0]).map { .image($0) } : nil
    case .startTab: arguments.count == 2 ? Self.tab(arguments).map { .startTab(worktreeID: $0, tabID: $1) } : nil
    case .closeTab: arguments.count == 2 ? Self.tab(arguments).map { .closeTab(worktreeID: $0, tabID: $1) } : nil
    case .newTab: Self.newTab(arguments)
    case .readNotifications: Self.readNotifications(arguments)
    case .pullRequest: Self.pullRequest(arguments)
    }
  }

  private static let sessionPrefix = "supa-"

  private static func session(_ arguments: [String]) -> String? {
    guard arguments.count == 1, let name = arguments.first, name.hasPrefix(sessionPrefix) else { return nil }
    let id = String(name.dropFirst(sessionPrefix.count))
    guard UUID(uuidString: id) != nil, id == id.lowercased() else { return nil }
    return name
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
    guard arguments.count == 2 else { return nil }
    return DevicePullRequestAction(rawValue: arguments[1]).map { .pullRequest(worktreeID: arguments[0], $0) }
  }
}

nonisolated extension DeviceGateRequest {
  var action: DeviceGateAction {
    switch self {
    case .snapshot: .snapshot
    case .watch: .watch
    case .files: .files
    case .attach: .attach
    case .image: .image
    case .startTab: .startTab
    case .closeTab: .closeTab
    case .newTab: .newTab
    case .readNotifications: .readNotifications
    case .pullRequest: .pullRequest
    }
  }

  var target: String? {
    switch self {
    case .snapshot, .files, .image: nil
    case .watch(let session), .attach(let session): session
    case .startTab(let worktreeID, _), .closeTab(let worktreeID, _), .newTab(let worktreeID, _, _),
      .readNotifications(let worktreeID, _), .pullRequest(let worktreeID, _):
      worktreeID
    }
  }
}
