import CryptoKit
import Foundation
import Testing

@testable import supacode

nonisolated struct KageWireRoundTripTests {
  private static let view = fakeKey(1)
  private static let typing = fakeKey(2)

  private static func fakeKey(_ fill: UInt8) -> DeviceKey {
    let fields = [
      Data("ecdsa-sha2-nistp256".utf8), Data("nistp256".utf8), Data([4] + Array(repeating: fill, count: 64)),
    ]
    let blob = fields.reduce(Data()) { $0 + withUnsafeBytes(of: UInt32($1.count).bigEndian) { Data($0) } + $1 }
    return DeviceKey("ecdsa-sha2-nistp256 " + blob.base64EncodedString())!
  }
  private static let tab = UUID(uuidString: "0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11")!
  private static let notification = UUID(uuidString: "9E3C1A2B-4D5E-4F60-8172-93A4B5C6D7E8")!
  private static let worktrees = [
    "/Users/someone/My Projects/app/", "folder:/tmp/ü x+y=z%20&;|$(id)", "-leading/dash", "repo.with.dots_~-",
  ]

  static let requests: [DeviceGateRequest] =
    [
      .snapshot, .files, .watch(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
      .chat(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
      .chat(
        session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11",
        lastRow: DeviceChatLastRow(
          conversation: "0b6c3f0e:12:34:9E3C1A2B", upTo: .max, mark: String(repeating: "0a", count: 32))),
      .chat(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11", reportsStart: true),
      .chat(
        session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11",
        lastRow: DeviceChatLastRow(conversation: "starting", upTo: 1, mark: String(repeating: "0a", count: 32)),
        reportsStart: true),
      .named(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
      .attach(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
      .type(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
      .fit(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11", rows: 46, columns: 57),
      .say(session: "supa-0b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a11"),
    ]
    + DeviceImageFormat.allCases.map { .image($0) }
    + worktrees.flatMap { worktree in
      [
        .startTab(worktreeID: worktree, tabID: tab), .closeTab(worktreeID: worktree, tabID: tab),
        .newTab(worktreeID: worktree, tabID: tab, .shell), .newTab(worktreeID: worktree, tabID: tab, .claude),
        .newTab(worktreeID: worktree, tabID: tab, .claudeAccount("Work Account+1/ü")),
        .startClaude(worktreeID: worktree, tabID: tab, accountID: "Work Account+1/ü"),
        .readNotifications(worktreeID: worktree, notificationID: nil),
        .readNotifications(worktreeID: worktree, notificationID: notification),
      ] + DevicePullRequestAction.allCases.map { .pullRequest(worktreeID: worktree, number: 150, $0) }
    }

  @Test(arguments: requests)
  func everyRequestTheAppSendsParsesBackUnchanged(_ request: DeviceGateRequest) {
    #expect(DeviceGateRequest.parse(request.command) == .success(request))
  }

  @Test
  func aWordIsEncodedWithOnlyThePlainCharacters() {
    let awkward = String((1...255).map { Character(Unicode.Scalar(UInt8($0))) }) + " ü ✨ %41 a+b/c="
    let encoded = DeviceGateWord.encode(awkward)
    let plain = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._~-%")
    #expect(encoded.allSatisfy { plain.contains($0) })
    #expect(encoded.removingPercentEncoding == awkward)
    #expect(DeviceGateWord.encode("abc-1.2_~Z") == "abc-1.2_~Z")
  }

  @Test(arguments: ["Ada's iPhone", "iPad ✨ 13\"", "a", String(repeating: "n", count: 64), "-n x"])
  func aPairingRequestParsesBackUnchanged(_ name: String) {
    let request = DevicePairingRequest(name: name, view: Self.view, typing: Self.typing)
    #expect(DevicePairingRequest.parse(request.command) == .success(request))
  }

  @Test
  func aPairingRequestIsRefusedUnlessItIsExactlyANameAndTwoDifferentKeys() throws {
    let good = DevicePairingRequest(name: "Phone", view: Self.view, typing: Self.typing).command
    #expect(DevicePairingRequest.parse(nil) == .failure(.noCommand))
    #expect(DevicePairingRequest.parse("kage1 snapshot") == .failure(.unknownAction))
    #expect(DevicePairingRequest.parse("kage2 pair a b c") == .failure(.unknownAction))
    #expect(DevicePairingRequest.parse(good + " extra") == .failure(.malformed))
    let words = good.split(separator: " ").map(String.init)
    try #require(words.count == 5)
    #expect(DevicePairingRequest.parse(words.dropLast().joined(separator: " ")) == .failure(.malformed))
    #expect(
      DevicePairingRequest.parse([words[0], words[1], words[2], words[3], words[3]].joined(separator: " "))
        == .failure(.malformed))
    #expect(
      DevicePairingRequest.parse([words[0], words[1], words[2], "AAAA", words[4]].joined(separator: " "))
        == .failure(.malformed))
    for name in [String(repeating: "n", count: 65), "line\nbreak", "tab\there", ""] {
      let words = [words[0], words[1], DeviceGateWord.encode(name), words[3], words[4]]
      #expect(DevicePairingRequest.parse(words.joined(separator: " ")) == .failure(.malformed), "\(name)")
    }
  }

  @Test
  func theNormalGateNeverAcceptsAPairingRequest() {
    let request = DevicePairingRequest(name: "Phone", view: Self.view, typing: Self.typing)
    #expect(DeviceGateRequest.parse(request.command) == .failure(.unknownAction))
  }

  @Test
  func thePairingCodeIsSixDigitsFromTheIDAndBothKeys() {
    let first = UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D1E2F")!
    let leadingZero = UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D0015")!
    #expect(DevicePairingCode.code(pairingID: first, view: Self.view, typing: Self.typing) == "802228")
    #expect(DevicePairingCode.code(pairingID: leadingZero, view: Self.view, typing: Self.typing) == "026975")
    #expect(DevicePairingCode.code(pairingID: first, view: Self.typing, typing: Self.view) != "802228")
  }

  static let invite = DevicePairingInvite(
    id: UUID(uuidString: "6A2D1C4E-0F3B-4A5D-9E21-7C8B9A0D1E2F")!, key: Data(repeating: 7, count: 32),
    macName: "Studio ✨", user: "someone", port: 22, addresses: ["192.168.1.20", "studio.tail1234.ts.net"],
    hostKeys: ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"],
    expiresAt: Date(timeIntervalSince1970: 1_800_000_000)
  )

  @Test
  func anInviteParsesBackUnchanged() {
    let text = Self.invite.text
    #expect(text.hasPrefix(DevicePairingInvite.prefix))
    let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_:")
    #expect(!text.isEmpty && text.allSatisfy { safe.contains($0) })
    #expect(DevicePairingInvite(text: text) == Self.invite)
  }

  @Test
  func anInviteThatIsNotExactlyRightIsRefused() throws {
    var variants: [DevicePairingInvite] = []
    var invite = Self.invite
    invite.version = 2
    variants.append(invite)
    invite = Self.invite
    invite.key = Data(repeating: 7, count: 31)
    variants.append(invite)
    invite = Self.invite
    invite.port = 0
    variants.append(invite)
    invite = Self.invite
    invite.hostKeys = []
    variants.append(invite)
    invite = Self.invite
    invite.hostKeys = ["ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQ"]
    variants.append(invite)
    invite = Self.invite
    invite.addresses = []
    variants.append(invite)
    invite = Self.invite
    invite.user = ""
    variants.append(invite)
    for variant in variants {
      #expect(DevicePairingInvite(text: variant.text) == nil, "\(variant)")
    }
    let body = try #require(Self.invite.text.split(separator: ":", maxSplits: 1).last)
    #expect(DevicePairingInvite(text: "kage-pair2:" + body) == nil)
    #expect(DevicePairingInvite(text: "kage-pair:not base64!") == nil)
    #expect(DevicePairingInvite(text: "") == nil)
  }

  @Test
  func aP256PublicKeyBecomesTheDeviceKeySSHExpects() throws {
    let key = P256.Signing.PrivateKey().publicKey
    let device = DeviceKey(publicKey: key)
    #expect(DeviceKey(device.text) == device)
    #expect(device.publicKey?.x963Representation == key.x963Representation)
  }

  @Test
  func watchFramesParseBackInOrderWhateverTheChunking() throws {
    let screen = DeviceWatchScreen(rows: 24, columns: 80, content: Data("hello\u{1B}[0m".utf8))
    let frames: [(DeviceWatchFrame, Data)] = [
      (.screen, screen.payload), (.output, Data("hello\u{1B}[0m".utf8)), (.output, Data()), (.ended, Data()),
    ]
    let stream = frames.reduce(Data()) { $0 + $1.0.encoded($1.1) }
    for chunk in [1, 3, 7, stream.count] {
      var buffer = Data()
      var seen: [DeviceWatchFrame] = []
      var payloads: [Data] = []
      var offset = 0
      while offset < stream.count {
        buffer += stream[offset..<min(offset + chunk, stream.count)]
        offset += chunk
        while let (frame, payload) = try DeviceWatchFrame.next(&buffer) {
          seen.append(frame)
          payloads.append(payload)
        }
      }
      #expect(seen == frames.map(\.0), "chunk \(chunk)")
      #expect(payloads == frames.map(\.1), "chunk \(chunk)")
      #expect(buffer.isEmpty)
    }
  }

  @Test(arguments: [
    DeviceWatchScreen(rows: 24, columns: 80, content: Data("a\u{1B}[0m".utf8)),
    DeviceWatchScreen(rows: 600, columns: 1, content: Data()),
    DeviceWatchScreen(rows: 0, columns: 0, content: Data([7])),
  ])
  func aScreenParsesBackWithItsSize(_ screen: DeviceWatchScreen) {
    #expect(DeviceWatchScreen(payload: screen.payload) == screen)
  }

  @Test
  func aScreenTooShortForItsSizeIsRefused() {
    #expect(DeviceWatchScreen(payload: Data([0, 24, 0])) == nil)
  }

  @Test
  func aFrameTheMacNeverSendsIsRefused() {
    var unknown = Data([9, 0, 0, 0, 0])
    #expect(throws: DeviceWatchFrameProblem.unknownFrame(9)) { try DeviceWatchFrame.next(&unknown) }
    var huge = Data([2]) + withUnsafeBytes(of: UInt32(DeviceWatchFrame.largestPayload + 1).bigEndian) { Data($0) }
    #expect(throws: DeviceWatchFrameProblem.tooLarge(DeviceWatchFrame.largestPayload + 1)) {
      try DeviceWatchFrame.next(&huge)
    }
  }

  private static let chatPage = DeviceChatPage(
    conversation: "0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11:12:34", from: 1024, upTo: 9_007_199_254_740_993,
    entries: [
      DeviceChatEntry(id: "1024.0", kind: .user(text: "two\nlines \u{2028} ü ✨", images: 2), isCut: false),
      DeviceChatEntry(
        id: "1030.0", kind: .assistant(text: "**bold** \"quoted\""), isCut: true,
        names: [ClaudeNamedPath(text: "~/a b/ü.md", path: "/Users/ada/a b/u\u{308}.md")]),
      DeviceChatEntry(id: "1040.1", kind: .step(toolUseID: "t1", name: "Bash", summary: "List"), isCut: false),
      DeviceChatEntry(id: "1050.0", kind: .result(toolUseID: "t1", isError: true, isHidden: false), isCut: false),
      DeviceChatEntry(id: "1060.0", kind: .compacted, isCut: false),
      DeviceChatEntry(id: "1070.0", kind: .problem(text: "Overloaded"), isCut: false),
      DeviceChatEntry(id: "1080.0", kind: .notShown, isCut: false),
    ], mark: String(repeating: "0a", count: 32))

  static let chatFrames: [DeviceChatFrame] = [
    .opened(chatPage), .added(chatPage), .older(DeviceChatPage(conversation: "c", from: 0, upTo: 0, entries: [])),
    .details(
      DeviceChatDetails(
        conversation: "c", toolUseID: "t1", path: "/a b/ü.swift", input: "{\n}",
        diff: [.same("a"), .removed("\tb\r"), .added("")], output: "done\n", isCut: true)),
    .details(
      DeviceChatDetails(
        conversation: "c", toolUseID: "t1", path: nil, input: "", diff: nil, output: nil, isCut: false)),
    .unreadable, .ended, .starting(DeviceClaudeStart()),
    .starting(DeviceClaudeStart(because: .asks, words: "trust \"this\"\nfolder ü")),
    .starting(DeviceClaudeStart(because: .shellBusy)),
  ]

  @Test(arguments: chatFrames)
  func aChatFrameParsesBackUnchangedFromOneLine(_ frame: DeviceChatFrame) throws {
    let line = try DeviceChatWire.line(frame)
    #expect(line.last == UInt8(ascii: "\n"))
    #expect(line.count { $0 == UInt8(ascii: "\n") } == 1)
    try #require(!line.isEmpty)
    #expect(try DeviceChatWire.frame(line.dropLast()) == frame)
  }

  @Test
  func aReasonThisVersionDoesNotKnowIsNone() throws {
    let line = Data(#"{"starting":{"_0":{"because":"moonPhase","words":"w"}}}"#.utf8)
    #expect(try DeviceChatWire.frame(line) == .starting(DeviceClaudeStart(words: "w")))
  }

  @Test(arguments: StartedClaudeTabs.Phase.allCases)
  func theGateReadsWhatKageSaysOfATab(_ phase: StartedClaudeTabs.Phase) throws {
    #expect(DeviceClaudeTab.Phase(rawValue: phase.rawValue).map { "\($0)" } == "\(phase)")
  }

  @Test(arguments: [DeviceClaudeTab.Phase.open, .closed])
  func whatBecameOfATabParsesBackFromOneLine(_ phase: DeviceClaudeTab.Phase) throws {
    let line = try DeviceClaudeTab(tab: phase).line()
    #expect(line == Data("{\"tab\":\"\(phase.rawValue)\"}\n".utf8))
    #expect(try DeviceClaudeTab.decode(line).tab == phase)
  }

  @Test
  func anEntryOfAnOlderMacNamesNothing() throws {
    let line = Data(#"{"id":"0.0","kind":{"assistant":{"text":"/tmp/a/b.md"}},"isCut":false}"#.utf8)
    let entry = DeviceChatEntry(id: "0.0", kind: .assistant(text: "/tmp/a/b.md"), isCut: false)
    #expect(try JSONDecoder().decode(DeviceChatEntry.self, from: line) == entry)
  }

  @Test(arguments: [
    DeviceChatAsk.older(conversation: "c:1:2", before: 4096),
    .details(conversation: "c:1:2", toolUseID: "t\n1", stepAt: "10.0", resultAt: "20.0"),
    .details(conversation: "c:1:2", toolUseID: "t1", stepAt: "10.0", resultAt: nil),
  ])
  func aChatRequestParsesBackUnchangedFromOneLine(_ ask: DeviceChatAsk) throws {
    let line = try DeviceChatWire.line(ask)
    #expect(line.count { $0 == UInt8(ascii: "\n") } == 1)
    try #require(!line.isEmpty)
    #expect(try DeviceChatWire.ask(line.dropLast()) == ask)
  }
}
