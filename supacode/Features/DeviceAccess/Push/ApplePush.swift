import CryptoKit
import Dependencies
import Foundation

/// The key Apple made for sending notifications, with the two ids Apple wants beside it.
nonisolated struct ApplePushKey: Codable, Equatable, Sendable {
  nonisolated enum Problem: LocalizedError, Equatable, Sendable {
    case notAKey
    case keyID
    case teamID

    var errorDescription: String? {
      switch self {
      case .notAKey: "This file holds no key from Apple. Choose the one named like AuthKey_ABC123DEFG.p8."
      case .keyID: "A key ID is ten capital letters and digits."
      case .teamID: "A team ID is ten capital letters and digits."
      }
    }
  }

  static let largestFile = 10_000

  let pem: String
  let keyID: String
  let teamID: String

  init(file: Data, keyID: String, teamID: String) throws {
    pem = try Self.pem(in: file)
    guard Self.isID(keyID) else { throw Problem.keyID }
    guard Self.isID(teamID) else { throw Problem.teamID }
    self.keyID = keyID
    self.teamID = teamID
  }

  static func pem(in file: Data) throws -> String {
    guard file.count <= largestFile, let text = String(data: file, encoding: .utf8),
      (try? P256.Signing.PrivateKey(pemRepresentation: text)) != nil
    else { throw Problem.notAKey }
    return text
  }

  static func isID(_ text: String) -> Bool {
    text.utf8.count == 10
      && text.utf8.allSatisfy {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
      }
  }

  static func keyID(inFileName name: String) -> String? {
    let id = name.replacing("AuthKey_", with: "").replacing(".p8", with: "")
    return name == "AuthKey_\(id).p8" && isID(id) ? id : nil
  }
}

/// What Apple wants with every request: who sends, signed with the key (a JSON Web Token, ES256).
nonisolated struct ApplePushToken: Equatable, Sendable {
  /// Apple: no sooner than 20 minutes after the one before, no later than 60.
  static let lifetime: TimeInterval = 50 * 60

  let text: String
  let madeAt: Date

  init(key: ApplePushKey, now: Date) throws {
    let header = ["alg": "ES256", "kid": key.keyID]
    let claims = Claims(iss: key.teamID, iat: Int(now.timeIntervalSince1970))
    let signed = try [Self.part(header), Self.part(claims)].joined(separator: ".")
    let signature = try P256.Signing.PrivateKey(pemRepresentation: key.pem).signature(for: Data(signed.utf8))
    text = signed + "." + Self.base64URL(signature.rawRepresentation)
    madeAt = now
  }

  func isGood(at now: Date) -> Bool {
    (0..<Self.lifetime).contains(now.timeIntervalSince(madeAt))
  }

  private struct Claims: Encodable {
    var iss: String
    var iat: Int
  }

  private static func part(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return base64URL(try encoder.encode(value))
  }

  private static func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }
}

nonisolated struct ApplePushReply: Equatable, Sendable {
  var status: Int
  var reason: String?
  var retryAfter: String?
}

nonisolated enum ApplePushKeyVerdict: Equatable, Sendable {
  case accepted
  case refused(reason: String)
  case tokenIsOld
  case unknown
}

/// Apple's answers, after its page as of 2026-12-19.
nonisolated struct ApplePushVerdict: Equatable, Sendable {
  private static let beyondRepair: [Int: Set<String>] = [
    400: [
      "BadCollapseId", "BadExpirationDate", "BadMessageId", "BadPriority", "BadTopic", "DuplicateHeaders",
      "InvalidPushType", "MissingDeviceToken", "MissingTopic", "PayloadEmpty", "TopicDisallowed",
    ],
    403: ["Forbidden"], 404: ["BadPath"], 405: ["MethodNotAllowed"], 413: ["PayloadTooLarge"],
  ]
  private static let refusesTheToken: Set = ["BadDeviceToken", "DeviceTokenNotForTopic"]

  var answer: PushAnswer
  var key = ApplePushKeyVerdict.unknown
  /// Why this notification never reaches the device.
  var refusal: String?

  init(_ reply: ApplePushReply?, now: Date) {
    guard let reply else {
      answer = .later(nil)
      return
    }
    let reason = reply.reason ?? "\(reply.status)"
    if Self.beyondRepair[reply.status]?.contains(reason) == true {
      (answer, refusal) = (.over, reason)
      return
    }
    if reply.status == 410 || (reply.status == 400 && Self.refusesTheToken.contains(reason)) {
      (answer, key) = (.gone(reason: reason), .accepted)
      return
    }
    switch (reply.status, reason) {
    case (200, _): (answer, key) = (.over, .accepted)
    case (403, "ExpiredProviderToken"): (answer, key) = (.later(nil), .tokenIsOld)
    case (403, _): (answer, key) = (.later(nil), .refused(reason: reason))
    default: answer = .later(reply.retryAfter.flatMap { Self.timeAhead($0, now: now) })
    }
  }

  private static func timeAhead(_ retryAfter: String, now: Date) -> Date? {
    guard let named = seconds(retryAfter).map(now.addingTimeInterval) ?? httpDate(retryAfter) else { return nil }
    return named > now ? named : nil
  }

  private static func seconds(_ text: String) -> TimeInterval? {
    TimeInterval(text).flatMap { $0.isFinite ? $0 : nil }
  }

  private static func httpDate(_ text: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .gmt
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    return formatter.date(from: text)
  }
}

/// Sends one request to Apple and waits for the answer. Nil: there was none. On the main actor, so that requests start
/// in the order they were handed over.
nonisolated struct ApplePushClient: Sendable {
  var send: @MainActor @Sendable (PushRequest, ApplePushToken) async -> ApplePushReply?
}

nonisolated extension ApplePushClient: TestDependencyKey {
  static let testValue = ApplePushClient(send: unimplemented("ApplePushClient.send", placeholder: nil))
}

nonisolated extension DependencyValues {
  var applePushClient: ApplePushClient {
    get { self[ApplePushClient.self] }
    set { self[ApplePushClient.self] = newValue }
  }
}

/// HTTP/2 comes from `URLSession`, which agrees on it with the server.
nonisolated struct ApplePushSession: Sendable {
  static let longestAnswer = 64 << 10

  static func server(of environment: DevicePushEnvironment) -> URL {
    switch environment {
    case .production: URL(string: "https://api.push.apple.com")!
    case .development: URL(string: "https://api.sandbox.push.apple.com")!
    }
  }

  private let session: URLSession
  private let server: @Sendable (DevicePushEnvironment) -> URL

  init(server: @escaping @Sendable (DevicePushEnvironment) -> URL = Self.server) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = PushEntry.lifetime
    configuration.timeoutIntervalForResource = PushEntry.lifetime
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.waitsForConnectivity = false
    session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    self.server = server
  }

  @MainActor
  func send(_ push: PushRequest, _ token: ApplePushToken) async -> ApplePushReply? {
    let request = request(push, token)
    return await withCheckedContinuation { continuation in
      let task = session.dataTask(with: request) { data, response, _ in
        continuation.resume(returning: Self.reply(data ?? Data(), response))
      }
      task.resume()
    }
  }

  private static func reply(_ data: Data, _ response: URLResponse?) -> ApplePushReply? {
    guard let answer = response as? HTTPURLResponse else { return nil }
    let reason = data.count <= longestAnswer ? try? JSONDecoder().decode(Refusal.self, from: data).reason : nil
    return ApplePushReply(
      status: answer.statusCode, reason: reason, retryAfter: answer.value(forHTTPHeaderField: "Retry-After"))
  }

  /// Names neither the Mac nor its languages, which `URLSession` adds by itself.
  func request(_ push: PushRequest, _ token: ApplePushToken) -> URLRequest {
    let path = "3/device/" + DevicePushAddress.hex(push.token)
    var request = URLRequest(url: server(push.environment).appending(path: path))
    request.httpMethod = "POST"
    request.httpBody = push.body
    let headers = [
      "authorization": "bearer " + token.text,
      "apns-topic": DevicePushBody.app,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(Int(push.expiresAt.timeIntervalSince1970)),
      "apns-collapse-id": push.collapseID.uuidString.lowercased(),
      "content-type": "application/json",
      "user-agent": "Kage",
      "accept-language": "*",
    ]
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    return request
  }

  private struct Refusal: Decodable {
    var reason: String
  }
}

/// A redirected request would hand the device's token to another server.
private nonisolated final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
