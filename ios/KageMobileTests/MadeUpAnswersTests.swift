import ConcurrencyExtras
import Foundation
import Testing

@testable import KageMobileKit

@Suite(.serialized)
@MainActor
struct MadeUpAnswersTests {
  nonisolated enum Asked: CaseIterable {
    case snapshot
    case attach
    case request
    case photo
    case faceID
  }

  @Test(.timeLimit(.minutes(1)), arguments: Asked.allCases)
  func whatIsAskedByATaskThatWasCancelledBeforeEnds(_ asked: Asked) async throws {
    let ask = try await Self.ask(asked)
    let outcome = LockIsolated<String?>(nil)
    let asking = Task {
      while !Task.isCancelled { await Task.yield() }
      do {
        try await ask()
        outcome.setValue("answered")
      } catch { outcome.setValue(error is CancellationError ? "cancelled" : "\(error)") }
    }
    asking.cancel()
    #expect(await Self.becomes { outcome.value != nil }, "it waits for an answer nobody can give")
    #expect(outcome.value == "cancelled")
  }

  private static func ask(_ asked: Asked) async throws -> @Sendable () async throws -> Void {
    let session = MacSnapshot.session(MacSnapshot.firstTab)
    switch asked {
    case .snapshot:
      let mac = ScriptedMac()
      let link = try await opened(mac.client, ScriptedMac.deviceKeys.view, { mac.stage == .opening }, mac.accept)
      return { _ = try await link.run(.snapshot, .whileConnected) }
    case .attach:
      let link = try await typing()
      return { _ = try await link.type(session) }
    case .request:
      let link = try await typing()
      return { _ = try await link.run(.snapshot, .whileConnected) }
    case .photo:
      let link = try await typing()
      return { _ = try await link.upload(.png, Data(), .whileConnected) }
    case .faceID:
      let biometrics = ScriptedBiometrics()
      return { _ = try await biometrics.client.unlock("a test") }
    }
  }

  private static func typing() async throws -> MacLink {
    let typing = ScriptedTyping(ScriptedMac.deviceKeys)
    let client = MacLinkClient(open: { endpoint, key in try await typing.open(endpoint, key) })
    return try await opened(
      client, ScriptedMac.deviceKeys.typing, { typing.connection?.stage == .opening }, typing.accept)
  }

  private static func opened(
    _ client: MacLinkClient, _ key: EnclaveKey, _ isOpening: () -> Bool, _ accept: () -> Void
  ) async throws -> MacLink {
    let opening = Task { try await client.open(PairedMac.studio().endpoint, key.signingKey) }
    try #require(await becomes(isOpening), "no connection is asked for")
    accept()
    return try await opening.value
  }

  private static func becomes(_ isTrue: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(3)
    while !isTrue() {
      if ContinuousClock.now > end { return false }
      await Task.yield()
    }
    return true
  }
}
