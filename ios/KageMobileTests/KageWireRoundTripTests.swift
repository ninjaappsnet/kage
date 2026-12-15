import CryptoKit
import Foundation
import Testing

@testable import KageMobileKit

struct KageWireRoundTripTests {
  private static let view = DeviceKey(
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB"
      + "AEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE="
  )!
  private static let typing = DeviceKey(
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB"
      + "AICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="
  )!
  private static let tab = UUID(uuidString: "0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11")!

  @Test
  func theCommandsTheMacParsesAreTheOnesTheAppWrites() {
    #expect(DeviceGateRequest.snapshot.command == "kage1 snapshot")
    #expect(
      DeviceGateRequest.newTab(worktreeID: "/Users/a b/app/", tabID: Self.tab, .claudeAccount("Work+1")).command
        == "kage1 tab-new %2FUsers%2Fa%20b%2Fapp%2F 0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11 claude Work%2B1"
    )
    #expect(
      DeviceGateRequest.parse("kage1 pull-request folder%3A%2Ftmp%2Fx 150 merge")
        == .success(.pullRequest(worktreeID: "folder:/tmp/x", number: 150, .merge))
    )
  }

  @Test
  func aPairingRequestFromThePhoneParsesOnTheMac() {
    let request = DevicePairingRequest(name: "Ada's iPhone ✨", view: Self.view, typing: Self.typing)
    #expect(request.command.hasPrefix("kage1 pair Ada%27s%20iPhone%20%E2%9C%A8 AAAAE2Vj"))
    #expect(DevicePairingRequest.parse(request.command) == .success(request))
    #expect(DeviceGateRequest.parse(request.command) == .failure(.unknownAction))
  }

  @Test
  func thePhoneShowsTheCodeTheMacExpects() {
    let first = UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D1E2F")!
    let leadingZero = UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D0015")!
    #expect(DevicePairingCode.code(pairingID: first, view: Self.view, typing: Self.typing) == "802228")
    #expect(DevicePairingCode.code(pairingID: leadingZero, view: Self.view, typing: Self.typing) == "026975")
  }

  @Test
  func anInviteWrittenElsewhereIsRead() throws {
    let written = """
      kage-pair:eyJ2IjogMSwgImlkIjogIjZBMkQxQzRFLTBGM0ItNEE1RC05RTIxLTdDOEI5QTBEMUUyRiIsICJrIjogIkJ3Y0hCd2\
      NIQndjSEJ3Y0hCd2NIQndjSEJ3Y0hCd2NIQndjSEJ3Y0hCd2M9IiwgIm0iOiAiU3R1ZGlvIFx1MjcyOCIsICJ1IjogInNvbWVvbm\
      UiLCAicCI6IDIyMjIsICJhIjogWyIxMjcuMC4wLjEiLCAic3R1ZGlvLmxvY2FsIl0sICJoIjogWyJzc2gtZWQyNTUxOSBBQUFBQz\
      NOemFDMWxaREkxTlRFNUFBQUFJT01xcW5rVnpybTBTZEc2VU9vcUtMc2FiZ0g1Qzlva1dpMGRoMmw5R0tKbCJdLCAiZSI6IDE4MD\
      AwMDAwMDB9
      """
    let invite = try #require(DevicePairingInvite(text: written))
    #expect(invite.id == UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D1E2F"))
    #expect(invite.key == Data(repeating: 7, count: 32))
    #expect(invite.macName == "Studio ✨")
    #expect(invite.port == 2222)
    #expect(invite.addresses == ["127.0.0.1", "studio.local"])
    #expect(invite.expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
    #expect(DevicePairingInvite(text: invite.text) == invite)
  }

  @Test
  func aKeyMadeOnThePhoneIsTheLineTheMacAccepts() {
    let key = P256.Signing.PrivateKey().publicKey
    let device = DeviceKey(publicKey: key)
    #expect(device.text.hasPrefix("ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABB"))
    #expect(device.publicKey?.x963Representation == key.x963Representation)
  }

  @Test
  func framesTheMacWritesAreReadInOrder() throws {
    var buffer = Data([1, 0, 0, 0, 6, 0, 24, 0, 80, 104, 105, 2, 0, 0, 0, 2, 104, 105, 3, 0, 0, 0, 0])
    var seen: [DeviceWatchFrame] = []
    var screens: [DeviceWatchScreen?] = []
    while let (frame, payload) = try DeviceWatchFrame.next(&buffer) {
      seen.append(frame)
      if frame == .screen { screens.append(DeviceWatchScreen(payload: payload)) }
    }
    #expect(seen == [.screen, .output, .ended])
    #expect(screens == [DeviceWatchScreen(rows: 24, columns: 80, content: Data("hi".utf8))])
    #expect(buffer.isEmpty)
  }
}
