import CryptoKit
import Foundation

nonisolated enum DeviceGateWord {
  static func isPlain(_ word: some StringProtocol) -> Bool {
    !word.isEmpty && word.utf8.allSatisfy { isUnreserved($0) || $0 == UInt8(ascii: "%") }
  }

  static func isControl(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .lineSeparator
  }

  static func encode(_ value: String) -> String {
    var encoded = ""
    for byte in value.utf8 {
      if isUnreserved(byte) {
        encoded.unicodeScalars.append(Unicode.Scalar(byte))
      } else {
        encoded += "%" + String(byte, radix: 16, uppercase: true).leftPadded(to: 2)
      }
    }
    return encoded
  }

  static func decode(_ word: some StringProtocol) -> String? {
    guard let decoded = String(word).removingPercentEncoding, !decoded.unicodeScalars.contains(where: isControl)
    else { return nil }
    return decoded
  }

  private static func isUnreserved(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"),
      UInt8(ascii: "-"):
      true
    default: false
    }
  }
}

nonisolated extension String {
  fileprivate func leftPadded(to length: Int) -> String {
    String(repeating: "0", count: max(0, length - count)) + self
  }
}

nonisolated extension DeviceGateRequest {
  var command: String {
    ([DeviceGateRequest.protocolWord, action.rawValue] + arguments.map(DeviceGateWord.encode))
      .joined(separator: " ")
  }

  private var arguments: [String] {
    switch self {
    case .snapshot, .files: []
    case .watch(let session), .named(let session), .attach(let session), .type(let session), .say(let session),
      .answer(let session):
      [session]
    case .requests(let session, _, _, _, listsPlans: true, let listsApprovals):
      [
        session, DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord, DeviceGateRequest.reasonsWord,
        DeviceGateRequest.plansWord,
      ] + (listsApprovals ? [DeviceGateRequest.approvalsWord] : [])
    case .requests(let session, _, _, tellsReasons: true, _, _):
      [session, DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord, DeviceGateRequest.reasonsWord]
    case .requests(let session, _, listsChanges: true, _, _, _):
      [session, DeviceGateRequest.commandsWord, DeviceGateRequest.changesWord]
    case .requests(let session, let listsCommands, _, _, _, _):
      [session] + (listsCommands ? [DeviceGateRequest.commandsWord] : [])
    case .chat(let session, let lastRow, let reportsStart):
      [session] + (lastRow?.arguments ?? []) + (reportsStart ? [DeviceGateRequest.startWord] : [])
    case .fit(let session, let rows, let columns): [session, String(rows), String(columns)]
    case .image(let format): [format.rawValue]
    case .startTab(let worktreeID, let tabID), .closeTab(let worktreeID, let tabID): [worktreeID, tabID.uuidString]
    case .newTab(let worktreeID, let tabID, let kind):
      switch kind {
      case .shell: [worktreeID, tabID.uuidString]
      case .claude: [worktreeID, tabID.uuidString, "claude"]
      case .claudeAccount(let account): [worktreeID, tabID.uuidString, "claude", account]
      }
    case .readNotifications(let worktreeID, let notificationID):
      [worktreeID] + (notificationID.map { [$0.uuidString] } ?? [])
    case .pullRequest(let worktreeID, let number, let action): [worktreeID, String(number), action.rawValue]
    case .startClaude(let worktreeID, let tabID, let accountID): [worktreeID, tabID.uuidString, accountID]
    case .push(.register(let address)): address.arguments
    case .push(.turnOff), .forgetThisDevice: []
    }
  }
}

/// What the Mac writes back to `kage1 type`: one byte, once. Nothing follows it.
nonisolated enum DeviceTypingSignal: UInt8, Sendable {
  /// The session takes input from now on; no input has been read before.
  case opened = 1
}

/// What the app types into a session at once. The gate doesn't look at it.
nonisolated enum DeviceTypingLimit {
  /// The most bytes of one text. zmx drops what it can't hold for a program that isn't reading, without a word; two
  /// texts of this size fit, with what is typed around them.
  static let longestText = 100_000
}

nonisolated extension DeviceChatLastRow {
  fileprivate var arguments: [String] { [conversation, String(upTo), mark] }

  init?(_ arguments: some Collection<String>) {
    let arguments = Array(arguments)
    guard arguments.count == 3, let upTo = Int64(arguments[1]), upTo > 0, String(upTo) == arguments[1],
      arguments[2].utf8.count == 64, arguments[2].utf8.allSatisfy(Self.isLowercaseHexDigit)
    else { return nil }
    self.init(conversation: arguments[0], upTo: upTo, mark: arguments[2])
  }

  private static func isLowercaseHexDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
  }
}

nonisolated extension DeviceKey {
  private static let curve = "nistp256"

  init(publicKey: P256.Signing.PublicKey) {
    let blob = [Data(Self.type.utf8), Data(Self.curve.utf8), publicKey.x963Representation]
      .reduce(Data()) { $0 + withUnsafeBytes(of: UInt32($1.count).bigEndian) { Data($0) } + $1 }
    self = DeviceKey(Self.type + " " + blob.base64EncodedString())!
  }

  var publicKey: P256.Signing.PublicKey? {
    Data(base64Encoded: blob).flatMap { try? P256.Signing.PublicKey(x963Representation: $0.suffix(65)) }
  }
}
