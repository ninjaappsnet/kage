import Foundation
import ImageIO
import NIOCore
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import KageMobileKit

@Suite(.serialized)
struct ImageSendTests {
  private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
  private static let largest = 25 * 1_024 * 1_024

  @Test(.timeLimit(.minutes(2)), arguments: DeviceImageFormat.allCases)
  func anImageIsSavedPrivatelyOnTheMacAndItsPathComesBack(format: DeviceImageFormat) async throws {
    let image = try Self.picture(format)
    #expect(DeviceImageFormat(content: image) == format)
    let link = try await PairedPhone.paired().typingLink()
    let path = try await link.upload(format, image, .whileConnected)
    try #require(path.hasPrefix("/tmp/kage-\(try KageE2E().user)/device-"))
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(path.hasSuffix(".\(format.rawValue)"))
    #expect(FileManager.default.contents(atPath: path) == image)
    #expect(Self.mode(path) == 0o600)
    #expect(Self.mode((path as NSString).deletingLastPathComponent) == 0o700)
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageOfExactly25MBArrivesWhole() async throws {
    let image = Self.image(of: Self.largest)
    let link = try await PairedPhone.paired().typingLink()
    let path = try await link.upload(.png, image, .whileConnected)
    try #require(path.hasPrefix("/tmp/kage-"))
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(FileManager.default.contents(atPath: path) == image)
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageTooLargeOrOfAnotherKindIsRefusedWithTheReasonAndNothingIsAskedOfTheMac() async throws {
    let gate = try ScriptedTypingGate()
    let link = try await gate.open("cat >/dev/null; echo /tmp/sent", options: "restrict")
    await #expect(throws: ImageSendProblem.tooLarge) {
      try await link.upload(.png, Self.image(of: Self.largest + 1), .whileConnected)
    }
    let others = [
      Data(), Data("#!/bin/sh\nid\n".utf8), Data("photo.png".utf8), Data("%PDF-1.7".utf8), Data("II*\0".utf8),
      Self.png.dropLast(), Data("RIFF    WAVE".utf8), Data("    ftypisom".utf8),
    ]
    for other in others {
      #expect(DeviceImageFormat(content: other) == nil)
      for format in DeviceImageFormat.allCases {
        await #expect(throws: ImageSendProblem.notAnImage) { try await link.upload(format, other, .whileConnected) }
      }
    }
    await #expect(throws: ImageSendProblem.notAnImage) { try await link.upload(.jpg, Self.png, .whileConnected) }
    #expect(gate.requests().isEmpty, "the Mac was asked to take an image the app should have refused")
    #expect(ImageSendProblem.tooLarge.localizedDescription == "This image is over 25 MB, the most Kage can send.")
    #expect(
      ImageSendProblem.notAnImage.localizedDescription
        == "Kage can only send PNG, JPEG, HEIC, GIF and WebP images.")
    #expect(try await link.upload(.png, Self.png, .whileConnected) == "/tmp/sent")
    #expect(gate.requests() == ["kage1 image png"])
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func whatTheMacSaysWhenItRefusesAnImageIsPassedOn() async throws {
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    let refusal = SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.needsTypingKey.message)
    await #expect(throws: refusal) { try await link.upload(.png, Self.image(of: 4 << 20), .whileConnected) }
    #expect(try await link.run(.snapshot, .whileConnected).exitStatus == 0)
    await link.close()
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: ["", "Saved it", "relative/path.png", "/tmp/a.png\\n/tmp/b.png", "/tmp/a\\033[201~.png"])
  func anAnswerThatIsNotOnePathIsNotUsed(answer: String) async throws {
    let link = try await ScriptedTypingGate().open("cat >/dev/null; printf '\(answer)\\n'", options: "restrict")
    await #expect(throws: SessionWatchProblem.unreadable) { try await link.upload(.png, Self.png, .whileConnected) }
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageGivenUpHasNoPathAndIsNotSentToTheEnd() async throws {
    let gate = try ScriptedTypingGate()
    let started = gate.marker()
    let reads = gate.marker()
    let received = gate.marker()
    let ended = gate.marker()
    let link = try await gate.open(
      """
      head -c 1000 >/dev/null; : >\(started.path); until [ -e \(reads.path) ]; do sleep 0.1; done
      cat >\(received.path); : >\(ended.path)
      """, options: "restrict")
    let sending = Task { try await link.upload(.png, Self.image(of: Self.largest), .whileConnected) }
    #expect(await gate.exists(started))
    sending.cancel()
    await #expect(throws: CancellationError.self) { try await sending.value }
    try Data().write(to: reads)
    #expect(await gate.exists(ended), "the Mac still waits for an image the app gave up")
    let size = try FileManager.default.attributesOfItem(atPath: received.path)[.size] as? Int
    #expect(try #require(size) < Self.largest / 2, "an image given up was sent on")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageWhoseConnectionDropsHasNoPath() async throws {
    let gate = try ScriptedTypingGate()
    let link = try await gate.open("sleep 60", options: "restrict")
    let sending = Task { try await link.upload(.png, Self.image(of: Self.largest), .whileConnected) }
    #expect(await FileWatch.until(gate.mac.folder, within: 20) { gate.requests().count == 1 })
    await link.close()
    await #expect(throws: KageSSHError.closed) { try await sending.value }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [8, 4 << 20])
  func anImageTheMacStopsReadingOrNeverAnswersIsGivenUp(size: Int) async throws {
    let gate = try ScriptedTypingGate()
    let isOver = gate.marker()
    let ended = gate.marker()
    let link = try await gate.open(
      """
      [ "$SSH_ORIGINAL_COMMAND" = "kage1 image png" ] || exit 0
      until [ -e \(isOver.path) ]; do sleep 0.1; done
      cat >/dev/null; : >\(ended.path)
      """, options: "restrict", limits: Self.shortLimits)
    let image = Self.image(of: size)
    let sending = Self.boundedTask { try await link.upload(.png, image, .whileConnected) }
    await #expect(throws: KageSSHError.noAnswer) { try await sending.value }
    try Data().write(to: isOver)
    #expect(await gate.exists(ended), "the Mac still waits for an image the app gave up")
    #expect(try await link.run(.snapshot, .whileConnected).exitStatus == 0, "giving up the image cost the connection")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageTheNetworkStopsTakingIsGivenUp() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      "cat >/dev/null; echo /tmp/sent", options: "restrict", limits: Self.shortLimits, through: relay)
    relay.stall(after: 100_000)
    let sending = Self.boundedTask { try await link.upload(.png, Self.image(of: 4 << 20), .whileConnected) }
    #expect(await relay.waitUntilStalled())
    await #expect(throws: KageSSHError.noAnswer) { try await sending.value }
    relay.resume()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)), arguments: [16_384, 1 << 20] as [Int32])
  func aSlowImageThatKeepsMovingIsNeverCut(sendBuffer: Int32) async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      "cat >/dev/null; echo /tmp/sent", options: "restrict", limits: Self.shortLimits, through: relay,
      sendBuffer: sendBuffer)
    relay.slowDown()
    let started = ContinuousClock.now
    #expect(try await link.upload(.png, Self.image(of: 1_000_000), .whileConnected) == "/tmp/sent")
    #expect(ContinuousClock.now - started > .seconds(5), "the connection was not slow enough to tell")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func keysTypedWhileAPhotoFillsASlowConnectionDoNotWaitBehindIt() async throws {
    let gate = try ScriptedTypingGate()
    let received = gate.marker()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *type*) printf '\\001'; exec cat >\(received.path) ;;
      esac
      cat >/dev/null; echo /tmp/sent
      """, through: relay)
    let attachment = try await link.type("supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33")
    relay.stall(after: 100_000)
    let sending = Task { try await link.upload(.png, Self.image(of: Self.largest), .whileConnected) }
    #expect(await relay.waitUntilStalled())
    let keys = Data("abcdefghijklmnopqrst".utf8)
    for key in keys { #expect(attachment.write(Data([key])), "a key was refused because of the photo") }
    relay.stall(after: 500_000)
    relay.resume()
    let hasTyped = await FileWatch.until(received, within: 10) {
      FileManager.default.contents(atPath: received.path) == keys
    }
    #expect(hasTyped, "the keys wait behind the photo")
    relay.resume()
    #expect(try await sending.value == "/tmp/sent")
    await link.close()
  }

  @Test(.timeLimit(.minutes(3)))
  func everythingTypedWhileALargePhotoIsSentArrives() async throws {
    let session = try await LiveSession()
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.type(session.name)
    #expect(attachment.write(Data("<".utf8)))
    #expect(await session.hasReceived(Data("<".utf8)))

    let sending = Task { try await link.upload(.png, Self.image(of: Self.largest), .whileConnected) }
    var typed = Data("<".utf8)
    var dropped = 0
    for _ in 0..<40 {
      for key in "abcde".utf8 {
        if attachment.write(Data([key])) { typed.append(key) } else { dropped += 1 }
      }
      #expect(await session.hasReceived(typed, within: 10), "typing waited for the photo")
    }
    let path = try await sending.value
    try #require(path.hasPrefix("/tmp/kage-"))
    try? FileManager.default.removeItem(atPath: path)
    #expect(dropped == 0, "\(dropped) keys were dropped because a photo was being sent")
    await link.close()
    #expect(try await session.end().input == typed)
  }

  private static let shortLimits = KageSSH.Limits(command: .seconds(2))

  static func boundedTask<Answer: Sendable>(
    _ work: @escaping @Sendable () async throws -> Answer
  ) -> Task<Answer, any Error> {
    let task = Task { try await work() }
    KageSSH.answeringLoop.scheduleTask(in: .seconds(20)) { task.cancel() }
    return task
  }

  static func image(of size: Int) -> Data {
    var image = png
    image.append(Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }))
    while image.count < size { image.append(image.prefix(size - image.count)) }
    return image.prefix(size)
  }

  private static func mode(_ path: String) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int
  }

  private static func picture(_ format: DeviceImageFormat) throws -> Data {
    let drawn = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }
    switch format {
    case .png: return try #require(drawn.pngData())
    case .jpg: return try #require(drawn.jpegData(compressionQuality: 0.8))
    case .heic: return try #require(drawn.heicData())
    case .gif:
      let data = NSMutableData()
      let gif = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil))
      CGImageDestinationAddImage(gif, try #require(drawn.cgImage), nil)
      #expect(CGImageDestinationFinalize(gif))
      return data as Data
    case .webp: return Data("RIFF\u{1A}\0\0\0WEBPVP8L\r\0\0\0/\0\0\0\u{10}\u{7}\u{10}\u{11}\u{11}".utf8)
    }
  }
}
