import CryptoKit
import Foundation
import NIOCore
import NIOSSH
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct SlowConnectionTests {
  private static let bytesPerSecond = 100_000
  private static let shorterThanTheQueue: TimeAmount = .seconds(3)

  @Test(.timeLimit(.minutes(4)))
  func aTwoMegabyteFileAppearsOverTheSameConnectionAndIsReadOnce() async throws {
    let paired = try await PairedPhone.paired().overASlowNetwork()
    let folder = try ProjectFolder(paired.bench)
    let text = String(repeating: "0123456789abcde\n", count: 2 << 16)
    let path = try folder.file("text", Data(text.utf8))
    let phone = BrowsingPhone(paired)
    try await phone.becomes(within: 60) { $0.macs.first?.snapshot != nil }
    try await phone.browse(folder)
    guard case .folder(let rows) = phone.files?.pages.last?.shown, let file = rows.first?.place else {
      Issue.record("the folder isn't shown")
      return
    }

    phone.store.send(.files(.presented(.pathChanged([file]))))
    try await phone.becomes(within: 90) { $0.files?.pages.last?.shown != nil }
    #expect(phone.files?.pages.last?.shown == .file(.text(FileText(text))))
    #expect(phone.state.macs.first?.generation == 1, "the connection was dropped")
    #expect(try paired.gateActions(on: path).count { $0 == "files read" } == 1)
    phone.store.send(.onScreenChanged(false))
    try await phone.becomes { $0.macs.first?.isLinkOpen == false }
  }

  @Test(.timeLimit(.minutes(5)))
  func aSessionThatPrintsFasterThanTheConnectionCarriesStaysLiveForAMinute() async throws {
    let session = try await LiveSession(writing: [Data("before\r\n".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await .paired().overASlowNetwork())
    phone.open(session.tab)
    #expect(await phone.becomes(within: 60) { phone.session?.isLive == true })

    let pieces = Self.output(pieces: 360)
    #expect(pieces[0].count > Self.bytesPerSecond / 4)
    let printing = Task { try await session.report(writing: pieces, pause: 0.2) }
    var shown = phone.lines
    for half in ["first", "second"] {
      let isLost = await phone.becomes(within: 30) {
        phone.connection?.generation != 1 || phone.connection?.phase != .connected || phone.session?.isLive != true
      }
      #expect(!isLost, "lost in the \(half) half minute: \(phone.connection?.problem ?? "no problem")")
      #expect(phone.lines != shown, "the screen stood still in the \(half) half minute")
      shown = phone.lines
    }
    await phone.leave()
    _ = try await printing.value
    try await session.end()
  }

  @Test(.timeLimit(.minutes(4)))
  func aFolderAndAFileOpenWhileATabPrintsFasterThanTheConnectionCarries() async throws {
    let paired = try await PairedPhone.paired().overASlowNetwork()
    let folder = try ProjectFolder(paired.bench)
    let path = try folder.file("small", Data("small".utf8))
    let phone = BrowsingPhone(
      paired,
      link: MacLinkClient(open: {
        try await MacLink.open($0, key: $1, fileLimits: MacFilesChannel.Limits(silence: Self.shorterThanTheQueue))
      }))
    let session = try await Self.busyTab(openOn: phone)
    defer { session.removeTab() }

    async let printing = session.report(writing: Self.output(pieces: 40), pause: 0.2)
    try await phone.browse(folder, within: 90)
    #expect(phone.files?.pages.last?.shown?.names == ["small"], "\(phone.content?.notice?.text ?? "no notice")")
    if phone.files?.pages.last?.shown != nil { try await phone.open("small", within: 90) }
    #expect(phone.files?.pages.last?.shown == .file(.text(FileText("small"))))
    #expect(phone.state.macs.first?.generation == 1, "the connection was dropped")
    #expect(try paired.gateActions(on: path) == ["files stat", "files read"])
    phone.store.send(.onScreenChanged(false))
    _ = try await printing
    try await session.end()
  }

  @Test(.timeLimit(.minutes(4)))
  func theConnectionIsKeptWhileTheOutputOfATabTheUserLeftIsStillOnTheWay() async throws {
    let paired = try await PairedPhone.paired().overASlowNetwork()
    let phone = BrowsingPhone(
      paired,
      link: MacLinkClient(open: {
        try await MacLink.open($0, key: $1, limits: KageSSH.Limits(command: Self.shorterThanTheQueue))
      }))
    let session = try await Self.busyTab(openOn: phone)
    defer { session.removeTab() }

    phone.store.send(.tabOpened(nil))
    let asked = phone.state.macs.first?.snapshotsAsked ?? 0
    try await phone.becomes(within: 90) { state in
      state.macs.first.map { $0.snapshotsAsked > asked + 1 || $0.problem != nil } ?? true
    }
    #expect(phone.state.macs.first?.problem == nil)
    #expect(phone.state.macs.first?.generation == 1, "the connection was dropped")
    phone.store.send(.onScreenChanged(false))
    try await session.end()
  }

  @Test(.timeLimit(.minutes(1)))
  func aGateThatAnswersNothingOnAQuietConnectionIsGivenUpAfterTenSeconds() async throws {
    let paired = try await PairedPhone.paired()
    let key = P256.Signing.PrivateKey()
    try paired.bench.authorize(key.publicKey, command: "cat > /dev/null")
    let viewKey = EnclaveKey(
      wrappedBlob: Data(), signingKey: NIOSSHPrivateKey(p256Key: key), publicKey: key.publicKey)
    let phone = try LivePhone(paired, viewKey: viewKey)
    #expect(await phone.becomes { phone.connection?.phase == .connected })

    let clock = ContinuousClock()
    let asked = clock.now
    #expect(await phone.becomes(within: 25) { phone.connection?.phase == .waiting })
    #expect(clock.now - asked > .seconds(9))
    #expect(clock.now - asked < .seconds(13))
    #expect(phone.connection?.problem == KageSSHError.noAnswer.errorDescription)
    await phone.leave()
  }

  private static func busyTab(openOn phone: BrowsingPhone) async throws -> LiveSession {
    let session = try await LiveSession(writing: [Data("before\r\n".utf8)])
    try await phone.becomes(within: 60) { $0.macs.first?.snapshot?.tab(session.tab) != nil }
    phone.store.send(.tabOpened(ProjectsFeature.OpenTab(mac: phone.paired.mac.id, tab: session.tab)))
    try await phone.becomes(within: 60) { $0.macs.first.map(SessionContent.init)?.isLive == true }
    _ = try await session.report(writing: output(pieces: 40), pause: 0.05)
    return session
  }

  private static func output(pieces: Int) -> [Data] {
    let line = String(repeating: "0123456789abcdef", count: 4)
    return (0..<pieces).map { piece in Data((0..<500).map { "\(line) \(piece) \($0)\r\n" }.joined().utf8) }
  }
}

extension PairedPhone {
  fileprivate func overASlowNetwork() throws -> PairedPhone {
    var mac = mac
    mac.endpoint.port = try #require(
      Int(try String(contentsOf: bench.folder.appending(path: "slow-port"), encoding: .utf8)),
      "run through run-ios-tests.sh")
    return PairedPhone(bench: bench, mac: mac, keys: keys, deviceID: deviceID, gateCommand: gateCommand)
  }
}
