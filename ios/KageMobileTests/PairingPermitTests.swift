import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

/// Pairing's requests over connections of their own, against a made-up Mac that speaks SSH.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct PairingPermitTests {
  private static let longEnoughToArrive: Duration = .seconds(1)
  private static let key = NIOSSHPrivateKey(p256Key: .init())

  @Test(.timeLimit(.minutes(1)))
  func aRequestCutOffWhileItsChannelOpensNeverReachesTheMacAndItsConnectionEnds() async throws {
    let mac = try await HoldingMac()
    mac.hold(.channel)
    let permit = SendPermit()
    let asking = Task { try await KageSSH.run("kage1 pair", on: mac.endpoint, key: Self.key, permit: permit) }
    await mac.isReached(.channel)
    await HeldAnswers.during {
      permit.withdraw()
      mac.letGo(.channel)
      _ = await mac.becomes(within: Self.longEnoughToArrive) { !$0.heard.isEmpty }
    }
    await #expect(throws: CancellationError.self) { try await asking.value }
    #expect(await mac.becomes { $0.connectionsEnded == 1 }, "the connection stays open")
    #expect(mac.heard == [])
  }

  enum Call: CaseIterable {
    case run
    case authenticate

    fileprivate func ask(_ mac: HoldingMac, _ permit: SendPermit) async throws {
      let key = NIOSSHPrivateKey(p256Key: .init())
      switch self {
      case .run: _ = try await KageSSH.run("kage1 pair", on: mac.endpoint, key: key, permit: permit)
      case .authenticate: try await KageSSH.authenticate(on: mac.endpoint, key: key, permit: permit)
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: Call.allCases)
  func whatWasCutOffBeforeItDialsMakesNoConnection(_ call: Call) async throws {
    let mac = try await HoldingMac()
    let permit = SendPermit()
    permit.withdraw()
    await #expect(throws: CancellationError.self) { try await call.ask(mac, permit) }
    try await call.ask(mac, SendPermit())
    #expect(await mac.becomes { $0.connectionsEnded == $0.connections })
    #expect(mac.connections == 1, "what was cut off was dialled")
  }

  @Test(.timeLimit(.minutes(1)))
  func theAppLeftWhileTheRequestsChannelOpensNeverSendsItsNameAndKeys() async throws {
    let mac = try await HoldingMac()
    let phone = try CutOffPhone(hasMac: false, over: .liveValue)
    let invite = DevicePairingInvite(
      id: UUID(), key: P256.Signing.PrivateKey().rawRepresentation, macName: "laptop", user: mac.endpoint.user,
      port: mac.endpoint.port, addresses: mac.endpoint.addresses, hostKeys: mac.endpoint.hostKeys,
      expiresAt: CutOffPhone.windowEnds)
    await phone.opens()
    mac.hold(.channel)
    await phone.scans(invite)
    await mac.isReached(.channel)
    await HeldAnswers.during {
      phone.cut(.appLeft)
      await phone.settle()
      mac.letGo(.channel)
      _ = await mac.becomes(within: Self.longEnoughToArrive) { !$0.heard.isEmpty }
    }
    #expect(await mac.becomes { $0.connectionsEnded == 1 }, "the connection stays open")
    #expect(mac.heard == [], "the Mac got this device's name and keys behind the lock")
    #expect(phone.traces.keysMade == phone.atTheCut?.keysMade)
    #expect(phone.state.pairing?.step == .sendingRequest && phone.failures == [])
  }
}
