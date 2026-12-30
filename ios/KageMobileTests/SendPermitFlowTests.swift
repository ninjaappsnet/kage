import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// What is cut off while its channel opens, the whole way: the app's steps, the real connection and a made-up Mac.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SendPermitFlowTests {
  @Test(.timeLimit(.minutes(1)))
  func aPhotoWhoseSessionWasLeftWhileItsChannelOpensNeverReachesTheMac() async throws {
    let mac = try await HoldingMac()
    let phone = try TypingPhone(typingOver: { try await mac.connect() })
    await phone.arrive()
    await phone.show(.first)
    let isReady = await phone.becomes { phone.typingState.isReady }
    try #require(isReady)
    mac.hold(.channel)
    let photo = ChosenImage { SendPermitTests.photo(of: 100_000) }
    phone.store.send(.projects(.typing(.photosChosen([photo], for: phone.target(.first)))))
    await mac.isReached(.channel)
    phone.store.send(.projects(.tabOpened(phone.tab(.second))))
    await phone.settle()
    mac.letGo(.channel)
    #expect(await phone.becomes { phone.typingState.attach?.open != nil })
    #expect(phone.typingState.attach?.target == phone.target(.second))
    #expect(
      mac.heard.map(\.command)
        == [TypingPhone.Shown.first, .second].map { DeviceGateRequest.type(session: phone.session($0)).command })
    phone.store.send(.projects(.typing(.lockTapped)))
    #expect(await phone.becomes { phone.typingState.linkAlive == nil })
  }

  @Test(.timeLimit(.minutes(1)))
  func anAllowanceLockedAwayWhileItsChannelOpensNeverReachesTheMac() async throws {
    let mac = try await HoldingMac()
    let link = try await mac.connect()
    let phone = try TypingPhone(typingOver: {
      var slowToClose = link
      slowToClose.close = {}
      return slowToClose
    })
    await phone.arrive()
    mac.hold(.channel)
    let action = TypingCutOffTests.Sent.allowance.action(on: phone.studio)
    phone.store.send(.projects(.typing(.run(action))))
    await mac.isReached(.channel)
    phone.store.send(.projects(.typing(.lockTapped)))
    await phone.settle()
    mac.letGo(.channel)
    _ = try await link.run(.snapshot, .whileConnected)
    #expect(mac.heard.map(\.command) == [DeviceGateRequest.snapshot.command])
    #expect(phone.answered.map(\.action) == [action.id])
    await link.close()
    #expect(await phone.becomes { phone.typingState.linkAlive == nil })
  }
}

extension TypingPhone {
  /// Waits for what a real connection does on threads of its own.
  fileprivate func becomes(_ isTrue: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(20)
    while !isTrue(), clock.now < end { await Task.yield() }
    return isTrue()
  }
}
