import CryptoKit
import Foundation
import Testing

@testable import KageMobileKit

extension TypingRefusedTests {
  enum Refusal: CaseIterable {
    case mayOnlyView
    case keyNotAccepted
  }

  @Test(.timeLimit(.minutes(3)), arguments: Refusal.allCases) @MainActor
  func theAppSaysThatTypingIsOffGoesOnWatchingAndTriesAgainOnlyOnATap(refusal: Refusal) async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired().withOwnTypingKey()
    let mac = try KageE2E()
    if refusal == .mayOnlyView { try paired.allowTypingKey(to: .view) }
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))

    phone.send(.unlockTapped)
    let off =
      "Typing is off for this device on \(paired.mac.macName). To allow it, open Kage on that Mac and choose "
      + "Settings → iPhone & iPad."
    #expect(await phone.becomes { phone.typing == TypingContent(lock: .locked, isReady: false, reason: off) })
    #expect(!phone.type("1"))
    let attempts = mac.timesOffered(paired.keys.typing.publicKey)
    #expect(try await phone.shows(await session.write(Data(" still watched".utf8))))
    phone.open(nil)
    phone.open(session.tab)
    #expect(await phone.becomes { phone.session?.isLive == true })
    #expect(mac.timesOffered(paired.keys.typing.publicKey) == attempts, "typing was tried again without a tap")

    if refusal == .mayOnlyView { try mac.revoke(paired.keys.typing.publicKey) }
    try paired.allowTypingKey(to: .typing)
    try #require(await phone.unlocksTyping())
    #expect(phone.type("2"))
    #expect(await session.hasReceived(Data("2".utf8)))
    await phone.leave()
    #expect(try await session.end().input == Data("2".utf8))
  }
}

extension TypingRefusedTests {
  @Test(.timeLimit(.minutes(1))) @MainActor
  func theSessionScreenShowsWhyTypingIsOffAndOffersToTryAgain() async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.type(.unlockTapped)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.refuseAttach(Self.viewOnly) }
    let off =
      "Typing is off for this device on Studio. To allow it, open Kage on that Mac and choose Settings → iPhone & iPad."
    #expect(phone.content.reason == off)
    let reader = AccessibilityClient(typing.window)
    #expect(await reader.finds(off) != nil, "\(reader.labels)")
    #expect(reader.element("View only. Unlock to type.") == nil)
    #expect(reader.element("Unlock Typing") != nil)
  }
}

extension KageE2E {
  fileprivate func timesOffered(_ key: P256.Signing.PublicKey) -> Int {
    let fingerprint = Self.fingerprint(key)
    return sshdLog.split(whereSeparator: \.isNewline).count { $0.contains(fingerprint) }
  }
}
