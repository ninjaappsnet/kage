import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct SendPermitTests {
  enum Request: CaseIterable {
    case run
    case answer
    case say
    case upload

    static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"
    static let allowance = ClaudeRequestAnswer(request: UUID(), tap: UUID(), decision: .allow)
    static let message = DeviceSayMessage(id: UUID(), conversation: "made-up", text: "hello")
    static let photo = SendPermitTests.photo(of: 100_000)

    var command: String {
      switch self {
      case .run: DeviceGateRequest.snapshot.command
      case .answer: DeviceGateRequest.answer(session: Self.session).command
      case .say: DeviceGateRequest.say(session: Self.session).command
      case .upload: DeviceGateRequest.image(.png).command
      }
    }

    func isWhole(_ heard: HoldingMac.Heard?) -> Bool {
      guard let heard, heard.command == command else { return false }
      return switch self {
      case .run: heard.input.isEmpty
      case .answer: (try? DeviceClaudeRequestsWire.answer(heard.input)) == Self.allowance
      case .say: (try? DeviceSayWire.message(heard.input)) == Self.message
      case .upload: heard.input == Self.photo
      }
    }

    func send(over link: MacLink, _ permit: SendPermit = SendPermit()) async throws {
      switch self {
      case .run: _ = try await link.run(.snapshot, permit)
      case .answer: _ = try await link.answer(Self.session, Self.allowance, permit)
      case .say: _ = try await link.say(Self.session, Self.message, permit)
      case .upload: _ = try await link.upload(.png, Self.photo, permit)
      }
    }
  }

  static func photo(of size: Int) -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: size - 8)
  }

  @Test(.timeLimit(.minutes(1)), arguments: Request.allCases)
  func whatIsWithdrawnWhileItsChannelOpensNeverReachesTheMac(_ request: Request) async throws {
    let mac = try await HoldingMac()
    let link = try await mac.connect()
    mac.hold(.channel)
    let permit = SendPermit()
    let sending = Task { try await request.send(over: link, permit) }
    await mac.isReached(.channel)
    permit.withdraw()
    mac.letGo(.channel)
    await #expect(throws: CancellationError.self) { try await sending.value }
    try await request.send(over: link)
    #expect(mac.heard.count == 1, "what was withdrawn reached the Mac")
    #expect(request.isWhole(mac.heard.last), "the next request didn't arrive whole")
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageWithdrawnAfterItsCommandNeverReachesTheMac() async throws {
    let mac = try await HoldingMac()
    let link = try await mac.connect()
    mac.hold(.message)
    let permit = SendPermit()
    let sending = Task { try await Request.say.send(over: link, permit) }
    await mac.isReached(.message)
    permit.withdraw()
    mac.letGo(.message)
    await #expect(throws: CancellationError.self) { try await sending.value }
    try await Request.say.send(over: link)
    #expect(mac.heard.count == 2 && mac.heard[0].input.isEmpty, "the message reached the Mac")
    #expect(Request.say.isWhole(mac.heard.last), "the next message didn't arrive whole")
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aPhotoWithdrawnInTheMiddleIsNotSentToTheEnd() async throws {
    let mac = try await HoldingMac()
    let link = try await mac.connect()
    let photo = Self.photo(of: 24 << 20)
    mac.hold(.input)
    let permit = SendPermit()
    let sending = Task { try await link.upload(.png, photo, permit) }
    await mac.isReached(.input)
    permit.withdraw()
    mac.letGo(.input)
    await #expect(throws: CancellationError.self) { try await sending.value }
    try await Request.upload.send(over: link)
    #expect(mac.heard.count == 2 && mac.heard[0].input.count < photo.count, "\(mac.heard.map(\.input.count))")
    #expect(Request.upload.isWhole(mac.heard.last), "the next photo didn't arrive whole")
    await link.close()
  }
}
