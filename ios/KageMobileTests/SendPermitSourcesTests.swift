import Foundation
import Testing

@testable import KageMobileKit

/// What the app sends goes out through few places, and each one either looks at a permit or has a reason not to.
struct SendPermitSourcesTests {
  /// Where a channel is opened on a connection, how often, and why nothing cut off can go out there.
  private static let channels: [String: (count: Int, reason: String)] = [
    "KageSSHConnection.swift": (2, "run looks at the permit; the one createChannel stands in openChannel itself"),
    "SessionSaying.swift": (1, "looks at the permit before the command and before the message"),
    "ImageUpload.swift": (1, "looks at the permit before the command and before every piece"),
    "SessionFeed.swift": (1, "a watch, a chat and Claude's requests only read"),
    "MacFilesChannel.swift": (1, "files are only read"),
    "SessionTyping.swift": (1, "its keys are written by the step that made them"),
    "ChatFeature.swift": (1, "a step of the same name, which opens a chat that only reads"),
    "MacFilesLive.swift": (1, "a function of the same name, which opens MacFilesChannel"),
  ]

  /// What goes out for as long as its connection is there.
  private static let whileConnected: [String: (count: Int, reason: String)] = [
    "SendPermit.swift": (1, "the value itself"),
    "MacConnectionFeature.swift": (1, "the snapshot over the view connection only reads"),
    "KageSSH.swift": (1, "pairing sends one request on a connection of its own"),
  ]

  /// Where a permit is made, and which step withdraws it.
  private static let makers: [String: (count: Int, reason: String)] = [
    "TypingLockFeature.swift": (2, "one for every action, withdrawn in cutOff; one for every attach, in leaveAttach")
  ]

  private static let advice = """
    Make a permit in the step that starts it, withdraw it in the step that cuts it off, and look at it right before \
    the bytes go (SendPermit.handOver). Only what may go out for as long as the connection is there gets a row here.
    """

  @Test
  func everyChannelLooksAtAPermitOrHasAReasonNotTo() throws {
    let found = Self.channels(in: try AppSources.all())
    #expect(found == Self.channels.mapValues(\.count), "\(Self.advice)")
  }

  @Test
  func onlyWhatMayLastAsLongAsItsConnectionGoesWithoutAPermitOfItsOwn() throws {
    let found = Self.usesOfTheLastingPermit(in: try AppSources.all())
    #expect(found == Self.whileConnected.mapValues(\.count), "\(Self.advice)")
  }

  @Test
  func everyPermitIsMadeWhereAStepWithdrawsIt() throws {
    let found = Self.makers(in: try AppSources.all())
    #expect(found == Self.makers.mapValues(\.count), "\(Self.advice)")
  }

  @Test
  func aNewPlaceANewUseAndAPlaceThatIsGoneAreNoticed() throws {
    var sources = try AppSources.all()
    let (channels, uses) = (Self.channels(in: sources), Self.usesOfTheLastingPermit(in: sources))
    let makers = Self.makers(in: sources)
    sources["New.swift"] = """
      connection.value.openChannel { channel in }
      link.connection.openChannel(initializer)
      ssh.createChannel(opened) { child, _ in }
      func openChannel(_ initializer: Int) {}
      try await link.run(.snapshot, .whileConnected)
      let permit = SendPermit.whileConnected
      link.run(.snapshot, SendPermit())
      """
    sources["SessionSaying.swift"] = nil
    let changed = Self.channels(in: sources)
    #expect(changed["New.swift"] == 3 && changed["SessionSaying.swift"] == nil && changed.count == channels.count)
    #expect(Self.usesOfTheLastingPermit(in: sources) == uses.merging(["New.swift": 2]) { $1 })
    #expect(Self.makers(in: sources) == makers.merging(["New.swift": 1]) { $1 })
  }

  private static func channels(in sources: [String: String]) -> [String: Int] {
    counts(in: sources) { text in
      text.matches(of: /(createChannel|openChannel)\s*[({]/).count - text.matches(of: /func openChannel\s*\(/).count
    }
  }

  private static func usesOfTheLastingPermit(in sources: [String: String]) -> [String: Int] {
    counts(in: sources) { $0.matches(of: /whileConnected/).count }
  }

  private static func makers(in sources: [String: String]) -> [String: Int] {
    counts(in: sources) { $0.matches(of: /SendPermit\(\)/).count }
  }

  private static func counts(in sources: [String: String], _ count: (String) -> Int) -> [String: Int] {
    sources.mapValues(count).filter { $0.value > 0 }
  }
}
