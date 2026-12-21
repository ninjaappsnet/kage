import CryptoKit
import Foundation
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct PushDecryptionTests {
  private let studio = UUID()
  private let mini = UUID()
  private let tab = UUID()
  private let fixed = PushNotificationText.Shown(title: "", body: "News from Claude", mac: nil, tab: nil)

  private struct Made {
    let keys: PushKeys
    let studio: PushKey
    let mini: PushKey
  }

  private func made() throws -> Made {
    let keys = PushKeys(keychain: MemoryPushKeychain().client, service: "test", group: "shared")
    return Made(keys: keys, studio: try keys.make(for: studio), mini: try keys.make(for: mini))
  }

  private func message(_ kind: DevicePushKind = .question) -> DevicePushMessage {
    DevicePushMessage(kind: kind, tab: tab, title: "app · fix the login", text: "Which branch should I use?")
  }

  /// What Apple hands the device, as the Mac sends it.
  private func userInfo(_ message: DevicePushMessage, for key: PushKey) throws -> [AnyHashable: Any] {
    let body = try DevicePushBody.sealed(message, for: key.publicKey)
    return try #require(JSONSerialization.jsonObject(with: body) as? [AnyHashable: Any])
  }

  @Test
  func aMessageIsOpenedWithTheKeyOfTheMacItWasSealedForAndNamesThatMacAndTab() throws {
    let all = try made()
    let (keys, mini) = (all.keys, all.mini)
    let shown = PushNotificationText.shown(try userInfo(message(), for: mini)) { try keys.all() }

    #expect(shown == .init(title: "app · fix the login", body: "Which branch should I use?", mac: self.mini, tab: tab))
  }

  @Test
  func aTapFindsTheMacAndTabTheNotificationPartWroteDown() throws {
    let all = try made()
    let (keys, studio) = (all.keys, all.studio)
    let shown = PushNotificationText.shown(try userInfo(message(.finished), for: studio)) { try keys.all() }
    var delivered = try userInfo(message(.finished), for: studio)
    delivered.merge(shown.userInfo) { $1 }

    #expect(PushNotificationText.tap(delivered) == PushNotificationText.Tap(mac: self.studio, tab: tab))
    #expect(PushNotificationText.tap(try userInfo(message(), for: studio)) == nil, "not opened, nothing to open")
  }

  @Test
  func aMessageForAKeyThisDeviceDoesntHaveShowsOnlyTheFixedText() throws {
    let keys = try made().keys
    let elsewhere = PushKey(
      mac: UUID(), privateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation)

    #expect(PushNotificationText.shown(try userInfo(message(), for: elsewhere)) { try keys.all() } == fixed)
  }

  @Test
  func withNoKeysOrAKeychainThatCantBeReadOnlyTheFixedTextShows() throws {
    let studio = try made().studio
    let sealed = try userInfo(message(), for: studio)
    struct Locked: Error {}

    #expect(PushNotificationText.shown(sealed) { [] } == fixed)
    #expect(PushNotificationText.shown(sealed) { throw Locked() } == fixed)
  }

  @Test
  func aChangedOrBrokenMessageShowsOnlyTheFixedText() throws {
    let all = try made()
    let (keys, studio) = (all.keys, all.studio)
    var sealed = try userInfo(message(), for: studio)
    let text = try #require(sealed["kage"] as? String)
    var bytes = try #require(Data(base64Encoded: text))
    bytes[bytes.count - 1] ^= 1
    sealed["kage"] = bytes.base64EncodedString()
    #expect(PushNotificationText.shown(sealed) { try keys.all() } == fixed)

    for broken: Any in ["not base64 at all", "", 42, Data(repeating: 1, count: 80).base64EncodedString()] {
      sealed["kage"] = broken
      #expect(PushNotificationText.shown(sealed) { try keys.all() } == fixed)
    }
    sealed["kage"] = nil
    #expect(PushNotificationText.shown(sealed) { try keys.all() } == fixed)
  }

  @Test
  func aMessageSealedRightButNotAMessageShowsOnlyTheFixedText() throws {
    let all = try made()
    let (keys, studio) = (all.keys, all.studio)
    let sealed = try DevicePushSeal.seal(Data("{\"title\":\"no kind, no tab\"}".utf8), for: studio.publicKey)

    #expect(PushNotificationText.shown(["kage": sealed.base64EncodedString()]) { try keys.all() } == fixed)
  }

  @Test
  func theNotificationPartReadsTheKeysAndNothingElseAndLogsNothing() throws {
    let sources = try AppSources.sources(in: "KageNotifications").merging(AppSources.sources(in: "KagePush")) { $1 }
    #expect(sources.keys.contains("NotificationService.swift"))
    let forbidden = [
      "print(", "SupaLogger", "Logger(", "os_log", "NSLog", "UserDefaults", "FileManager", ".write(to",
      "Data(contentsOf",
      "URLSession",
    ]
    for (name, text) in sources {
      for word in forbidden { #expect(!text.contains(word), "\(name) uses \(word)") }
    }
    let service = try #require(sources["NotificationService.swift"])
    for word in ["SecItemAdd", "SecItemUpdate", "SecItemDelete", ".save(", ".make(for", ".remove("] {
      #expect(!service.contains(word), "the notification part changes the Keychain: \(word)")
    }
  }
}
