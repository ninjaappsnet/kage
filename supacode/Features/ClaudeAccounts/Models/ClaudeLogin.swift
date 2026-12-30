import CryptoKit
import Foundation

/// One person's login, told apart by a value only this Mac can make.
typealias ClaudeLoginFingerprint = String

/// The login a config folder holds or remembers. The ids Claude Code writes down never leave `read`; the email and
/// the organisation are shown on this Mac only and never saved, logged or sent.
nonisolated struct ClaudeLogin: Equatable, Sendable {
  var fingerprint: ClaudeLoginFingerprint
  var email: String?
  var organisation: String?

  /// Nil for a file that is missing, can't be read or names no login.
  static func read(globalStateURL: URL, key: Data) -> Self? {
    guard let data = try? Data(contentsOf: globalStateURL),
      let account = (try? JSONDecoder().decode(GlobalState.self, from: data))?.oauthAccount
    else { return nil }
    let ids = "\(account.accountUuid)\n\(account.organizationUuid ?? "")"
    let code = HMAC<SHA256>.authenticationCode(for: Data(ids.utf8), using: SymmetricKey(data: key))
    return Self(
      fingerprint: code.map { String(format: "%02x", $0) }.joined(),
      email: account.emailAddress,
      organisation: account.organizationName)
  }

  private struct GlobalState: Decodable {
    struct Account: Decodable {
      var accountUuid: String
      var organizationUuid: String?
      var emailAddress: String?
      var organizationName: String?
    }

    var oauthAccount: Account?
  }
}

nonisolated extension ClaudeLogin: CustomStringConvertible, CustomDebugStringConvertible {
  var description: String { "a Claude login" }
  var debugDescription: String { description }
}

/// Which version of a file is there: another one after every save.
nonisolated struct ClaudeLoginStamp: Equatable, Sendable {
  var inode: UInt64
  var size: Int64
  var seconds: Int
  var nanoseconds: Int

  /// Nil when there is no file.
  static func read(_ url: URL) -> Self? {
    var info = stat()
    guard stat(url.path(percentEncoded: false), &info) == 0 else { return nil }
    return Self(
      inode: info.st_ino, size: info.st_size,
      seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
  }
}
