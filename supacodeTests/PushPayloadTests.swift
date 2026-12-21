import CryptoKit
import Foundation
import Testing

@testable import supacode

struct PushPayloadTests {
  private let phone = PushPhone()
  private let tab = UUID()

  private func message(_ title: String, _ text: String, _ kind: DevicePushKind = .question) -> DevicePushMessage {
    DevicePushMessage(kind: kind, tab: tab, title: title, text: text)
  }

  private func request(_ body: Data, _ environment: DevicePushEnvironment = .production) -> PushRequest {
    let event = UUID()
    return PushRequest(
      id: UUID(), delivery: PushDelivery(event: event, device: phone.id), registrationID: UUID(), token: phone.token,
      environment: environment, collapseID: event, expiresAt: PushBench.start.addingTimeInterval(3600), body: body)
  }

  // MARK: - What Apple can read.

  @Test func appleSeesAFixedTextAndSealedData() throws {
    let message = message("colours · paint", "Which colour?")
    let body = try DevicePushBody.sealed(message, for: phone.publicKey)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(Set(json.keys) == ["aps", "kage"])
    let aps = try #require(json["aps"] as? [String: Any])
    #expect(Set(aps.keys) == ["alert", "sound", "mutable-content"])
    #expect(aps["alert"] as? [String: String] == ["body": "News from Claude"])
    #expect(aps["sound"] as? String == "default")
    #expect(aps["mutable-content"] as? Int == 1)
    let base64 = try #require(json["kage"] as? String)
    let sealed = try #require(Data(base64Encoded: base64))
    for word in ["colours", "paint", "colour", "question", tab.uuidString] {
      #expect(
        try #require(String(bytes: body, encoding: .utf8)).lowercased().contains(word.lowercased()) == false, "\(word)")
      #expect(sealed.range(of: Data(word.utf8)) == nil, "\(word)")
    }
    #expect(try phone.open(body) == message)
  }

  @Test func onlyTheDeviceCanOpenIt() throws {
    let message = message("a", "b")
    let first = try DevicePushBody.sealed(message, for: phone.publicKey)
    let second = try DevicePushBody.sealed(message, for: phone.publicKey)
    #expect(first != second)
    #expect(throws: (any Error).self) { try PushPhone().open(first) }
  }

  @Test func everyRequestKeepsToApplesLimit() throws {
    let family = "👨‍👩‍👧‍👦"
    let giant = "e" + String(repeating: "\u{301}", count: 5_000)
    let texts = [
      "", "a", String(repeating: "a", count: 5_000), String(repeating: "\"\\\n", count: 500),
      String(repeating: "\u{1}", count: 300), String(repeating: family, count: 300), giant,
      "Yes" + giant, String(repeating: "漢", count: 300),
    ]
    for title in texts {
      for text in texts {
        let body = try DevicePushBody.sealed(message(title, text), for: phone.publicKey)
        #expect(body.count <= 4096)
        let opened = try phone.open(body)
        #expect(title.hasPrefix(opened.title) && opened.title.count <= 100)
        #expect(text.hasPrefix(opened.text) || opened.text == "Has a question")
        #expect(opened.text.count <= 300 && !opened.text.isEmpty)
      }
    }
  }

  @Test func whatFitsIsNotCut() throws {
    let long = message(String(repeating: "t", count: 100), String(repeating: "漢", count: 300))
    #expect(try phone.open(DevicePushBody.sealed(long, for: phone.publicKey)) == long)
    let longer = message(String(repeating: "t", count: 101), String(repeating: "x", count: 301))
    let opened = try phone.open(DevicePushBody.sealed(longer, for: phone.publicKey))
    #expect(opened.title.count == 100 && opened.text.count == 300)
  }

  // MARK: - The request.

  @Test(arguments: DevicePushEnvironment.allCases)
  func theRequestSaysNothingElse(_ environment: DevicePushEnvironment) throws {
    let body = try DevicePushBody.sealed(message("colours", "red"), for: phone.publicKey)
    let push = request(body, environment)
    let token = try ApplePushToken(key: MadeUpAppleKey.make(), now: PushBench.start)
    let request = ApplePushSession().request(push, token)
    let server = environment == .production ? "api.push.apple.com" : "api.sandbox.push.apple.com"
    #expect(request.url?.absoluteString == "https://\(server)/3/device/\(DevicePushAddress.hex(phone.token))")
    #expect(request.httpMethod == "POST")
    #expect(request.httpBody == body)
    #expect(
      request.allHTTPHeaderFields?.reduce(into: [:]) { $0[$1.key.lowercased()] = $1.value } == [
        "authorization": "bearer \(token.text)", "apns-topic": "net.ninjaapps.kage.mobile",
        "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": "1800003600",
        "apns-collapse-id": push.collapseID.uuidString.lowercased(), "content-type": "application/json",
        "user-agent": "Kage", "accept-language": "*",
      ])
  }

  @Test(.timeLimit(.minutes(1)))
  func everyByteThatLeavesIsAccountedFor() async throws {
    let apple = try await AppleStandIn.start()
    defer { apple.stop() }
    let signing = P256.Signing.PrivateKey()
    let token = try ApplePushToken(key: MadeUpAppleKey.make(signing), now: PushBench.start)
    let body = try DevicePushBody.sealed(message("colours · paint", "Which colour?"), for: phone.publicKey)
    let push = request(body)
    let reply = await ApplePushSession(server: { _ in apple.url }).send(push, token)
    #expect(reply == ApplePushReply(status: 200))
    let call = try #require(apple.calls.first)
    #expect(apple.calls.count == 1)
    #expect(call.path == "/3/device/\(DevicePushAddress.hex(phone.token))")
    #expect(call.body == body)
    let usual: Set = ["host", "connection", "content-length", "accept", "accept-encoding"]
    #expect(
      Set(call.headers.keys).subtracting(usual) == [
        "authorization", "apns-topic", "apns-push-type", "apns-priority", "apns-expiration", "apns-collapse-id",
        "content-type", "user-agent", "accept-language",
      ])
    #expect(call.headers["accept"] == "*/*" && call.headers["user-agent"] == "Kage")
    let text = try #require(String(bytes: apple.everything, encoding: .utf8)).lowercased()
    let person = [NSUserName(), NSFullUserName(), Host.current().localizedName, ProcessInfo.processInfo.hostName]
    for word in person.compactMap({ $0 }) + ["colours", "paint", "which", "BEGIN PRIVATE KEY", tab.uuidString]
    where word.count > 2 {
      #expect(!text.contains(word.lowercased()), "A word that shouldn't be there")
    }
    try verify(token.text, signing.publicKey)
  }

  private func verify(_ token: String, _ key: P256.Signing.PublicKey) throws {
    let parts = token.split(separator: ".").map(String.init)
    try #require(parts.count == 3)
    func data(_ part: String) throws -> Data {
      let text = part.replacing("-", with: "+").replacing("_", with: "/")
      return try #require(Data(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4)))
    }
    let signature = try P256.Signing.ECDSASignature(rawRepresentation: data(parts[2]))
    #expect(key.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
    let header = try #require(try JSONSerialization.jsonObject(with: data(parts[0])) as? [String: String])
    #expect(header == ["alg": "ES256", "kid": MadeUpAppleKey.keyID])
    let claims = try #require(try JSONSerialization.jsonObject(with: data(parts[1])) as? [String: Any])
    #expect(Set(claims.keys) == ["iss", "iat"])
    #expect(claims["iss"] as? String == MadeUpAppleKey.teamID)
    #expect(claims["iat"] as? Int == 1_800_000_000)
  }

  @Test(.timeLimit(.minutes(1)))
  func applesAnswerComesBackWithItsReason() async throws {
    let apple = try await AppleStandIn.start()
    defer { apple.stop() }
    let session = ApplePushSession(server: { _ in apple.url })
    let token = try ApplePushToken(key: MadeUpAppleKey.make(), now: PushBench.start)
    apple.answers(429, ["Retry-After": "40"], body: #"{"reason":"TooManyRequests"}"#)
    #expect(
      await session.send(request(Data("x".utf8)), token)
        == ApplePushReply(status: 429, reason: "TooManyRequests", retryAfter: "40"))
    apple.answers(503, body: "<html>")
    #expect(await session.send(request(Data("x".utf8)), token) == ApplePushReply(status: 503))
    apple.answers(307, ["Location": apple.url.absoluteString + "/elsewhere"])
    #expect(await session.send(request(Data("x".utf8)), token)?.status == 307)
    #expect(apple.calls.count == 3)
    apple.stop()
    #expect(await session.send(request(Data("x".utf8)), token) == nil)
  }

  // MARK: - Apple's answers.

  private enum Meaning {
    case ends, endsRegistration, sentAgain, sentAgainWithANewToken, sentAgainKeyRefused
  }

  private static let applesTable: [Int: [String: Meaning]] = [
    400: [
      "BadCollapseId": .ends,
      "BadDeviceToken": .endsRegistration,
      "BadExpirationDate": .ends,
      "BadMessageId": .ends,
      "BadPriority": .ends,
      "BadTopic": .ends,
      "DeviceTokenNotForTopic": .endsRegistration,
      "DuplicateHeaders": .ends,
      "IdleTimeout": .sentAgain,
      "InvalidPushType": .ends,
      "MissingDeviceToken": .ends,
      "MissingTopic": .ends,
      "PayloadEmpty": .ends,
      "TopicDisallowed": .ends,
    ],
    403: [
      "BadCertificate": .sentAgainKeyRefused,
      "BadCertificateEnvironment": .sentAgainKeyRefused,
      "ExpiredProviderToken": .sentAgainWithANewToken,
      "Forbidden": .ends,
      "InvalidProviderToken": .sentAgainKeyRefused,
      "MissingProviderToken": .sentAgainKeyRefused,
      "UnrelatedKeyIdInToken": .sentAgainKeyRefused,
      "BadEnvironmentKeyIdInToken": .sentAgainKeyRefused,
    ],
    404: [
      "BadPath": .ends
    ],
    405: [
      "MethodNotAllowed": .ends
    ],
    410: [
      "ExpiredToken": .endsRegistration,
      "Unregistered": .endsRegistration,
    ],
    413: [
      "PayloadTooLarge": .ends
    ],
    429: [
      "TooManyProviderTokenUpdates": .sentAgain,
      "TooManyRequests": .sentAgain,
    ],
    500: [
      "InternalServerError": .sentAgain
    ],
    503: [
      "ServiceUnavailable": .sentAgain,
      "Shutdown": .sentAgain,
    ],
  ]

  @Test func everyAnswerOfApplesPageHasItsMeaning() {
    let now = PushBench.start
    func verdict(_ status: Int, _ reason: String? = nil, _ wait: String? = nil) -> ApplePushVerdict {
      ApplePushVerdict(ApplePushReply(status: status, reason: reason, retryAfter: wait), now: now)
    }
    #expect(verdict(200).answer == .over && verdict(200).key == .accepted && verdict(200).refusal == nil)
    let rows = Self.applesTable.flatMap { status, reasons in reasons.map { (status, $0) } }
    #expect(rows.count == 32)
    for (status, (reason, meaning)) in rows {
      let (answer, key): (PushAnswer, ApplePushKeyVerdict) =
        switch meaning {
        case .ends: (.over, .unknown)
        case .endsRegistration: (.gone(reason: reason), .accepted)
        case .sentAgain: (.later(nil), .unknown)
        case .sentAgainWithANewToken: (.later(nil), .tokenIsOld)
        case .sentAgainKeyRefused: (.later(nil), .refused(reason: reason))
        }
      #expect(verdict(status, reason).answer == answer, "\(status) \(reason)")
      #expect(verdict(status, reason).key == key, "\(status) \(reason)")
      #expect(verdict(status, reason).refusal == (meaning == .ends ? reason : nil), "\(status) \(reason)")
      #expect(verdict(418, reason).answer == .later(nil), "\(reason)")
    }
    for reason in [nil, "SomethingNew", "badtopic", "<html>"] {
      #expect(verdict(410, reason).answer == .gone(reason: reason ?? "410"), "410 \(reason ?? "-")")
      #expect(verdict(410, reason).key == .accepted, "410 \(reason ?? "-")")
      for status in [400, 403, 404, 405, 413, 418, 429, 500, 503] {
        #expect(verdict(status, reason).answer == .later(nil), "\(status) \(reason ?? "-")")
        #expect(verdict(status, reason).refusal == nil, "\(status) \(reason ?? "-")")
      }
    }
    #expect(verdict(400, "IdleTimeout", "40").answer == .later(now.addingTimeInterval(40)))
    for status in [429, 500, 503] {
      #expect(verdict(status, "x").answer == .later(nil) && verdict(status, "x").key == .unknown)
      #expect(verdict(status, "x", "40").answer == .later(now.addingTimeInterval(40)))
    }
    #expect(
      verdict(503, nil, "Fri, 15 Jan 2027 08:01:00 GMT").answer == .later(Date(timeIntervalSince1970: 1_800_000_060)))
    #expect(verdict(503, nil, "soon").answer == .later(nil))
    #expect(ApplePushVerdict(nil, now: now).answer == .later(nil))
  }

  @Test func aTimeAlreadyReachedIsNoTime() {
    let now = PushBench.start
    func wait(_ retryAfter: String) -> PushAnswer {
      ApplePushVerdict(ApplePushReply(status: 429, reason: "TooManyRequests", retryAfter: retryAfter), now: now).answer
    }
    for reached in [
      "0", "-0", "0.0", "-5", "inf", "nan", "Fri, 15 Jan 2027 08:00:00 GMT", "Fri, 15 Jan 2027 07:59:00 GMT",
    ] {
      #expect(wait(reached) == .later(nil), "\(reached)")
    }
    #expect(wait("1") == .later(now.addingTimeInterval(1)))
    #expect(wait("Fri, 15 Jan 2027 08:00:01 GMT") == .later(now.addingTimeInterval(1)))
  }

  @Test func aProviderTokenIsUsedFor50Minutes() throws {
    let token = try ApplePushToken(key: MadeUpAppleKey.make(), now: PushBench.start)
    #expect(token.isGood(at: PushBench.start))
    #expect(token.isGood(at: PushBench.start.addingTimeInterval(50 * 60 - 1)))
    #expect(!token.isGood(at: PushBench.start.addingTimeInterval(50 * 60)))
    #expect(!token.isGood(at: PushBench.start.addingTimeInterval(-61)))
  }
}
