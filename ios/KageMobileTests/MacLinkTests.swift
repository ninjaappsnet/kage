import CryptoKit
import Foundation
import LocalAuthentication
import NIOCore
import NIOPosix
import NIOSSH
import Synchronization
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct MacLinkTests {
  private let mac: KageE2E
  private let key = P256.Signing.PrivateKey()
  private static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"
  private static let shortened: TimeAmount = .milliseconds(500)

  init() throws {
    mac = try KageE2E()
  }

  @Test(.timeLimit(.minutes(1)))
  func afterCloseTheMacSeesTheConnectionEndWithinFiveSeconds() async throws {
    let link = try await open(running: "echo hello")
    let hello = KageSSHOutput(exitStatus: 0, output: Data("hello\n".utf8))
    #expect(try await link.run(.snapshot, .whileConnected) == hello)

    await link.close()
    #expect(await macSawTheConnectionEnd())
    await link.closed()
    await link.close()
    await #expect(throws: KageSSHError.closed) { try await link.run(.snapshot, .whileConnected) }
    await #expect(throws: KageSSHError.closed) { try await Self.frames(of: link) }
  }

  @Test(.timeLimit(.minutes(1)))
  func closeReturnsOnlyWhenTheConnectionHasEnded() async throws {
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let link = try await open(running: "echo hello", threads: threads)
    let signature = HeldSignature()
    threads.next().execute { signature.hold() }
    await signature.hasBegun()
    signature.release(after: 1)

    let clock = ContinuousClock()
    let asked = clock.now
    await link.close()
    #expect(clock.now - asked > .milliseconds(900), "close returned while the connection couldn't have ended")
    try await threads.shutdownGracefully()
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatStopsAnsweringIsGivenUpWithinTwentyFiveSecondsThoughNothingIsAskedOfIt() async throws {
    let stopped = marker()
    let link = try await open(
      running: """
        server=$PPID
        (sleep 1; : > \(stopped.path); kill -STOP $server; sleep 40; kill -KILL $server) </dev/null >/dev/null 2>&1 &
        echo stopping
        """)
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("stopping\n".utf8))
    try #require(await exists(stopped, within: 5))

    let clock = ContinuousClock()
    let since = clock.now
    #expect(await Self.happens(within: 25) { await link.closed() }, "the app still holds on to a Mac that is gone")
    #expect(clock.now - since > .seconds(5), "the app gave up a Mac that only paused")
    await #expect(throws: KageSSHError.closed) { try await link.run(.snapshot, .whileConnected) }
  }

  @Test(.timeLimit(.minutes(1)))
  func closeReturnsWithinTwoSecondsThoughTheMacStoppedAnswering() async throws {
    let stopped = marker()
    let link = try await open(
      running: """
        server=$PPID
        (sleep 1; kill -STOP $server; : > \(stopped.path); sleep 20; kill -KILL $server) </dev/null >/dev/null 2>&1 &
        echo stopping
        """)
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("stopping\n".utf8))
    try #require(await exists(stopped, within: 5))

    let clock = ContinuousClock()
    let asked = clock.now
    await link.close()
    #expect(clock.now - asked < .seconds(2), "close waited for a Mac that doesn't answer")
  }

  @Test(.timeLimit(.minutes(1)))
  func aQuietConnectionToAMacThatAnswersIsKept() async throws {
    let link = try await open(running: "sleep 3; echo still here", heartbeat: Self.shortened)
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("still here\n".utf8))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacWhoseAnswersWaitBehindItsOutputIsKept() async throws {
    let busy = try await FakeMac(writing: 20, every: .milliseconds(100))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: busy.port, user: "contract", hostKeys: [busy.hostKey])
    let link = try await MacLink.open(endpoint, key: NIOSSHPrivateKey(p256Key: key), heartbeat: Self.shortened)
    #expect(try await link.run(.snapshot, .whileConnected).output.count == 20)
    #expect(await Self.happens(within: 5) { await link.closed() }, "a Mac that fell silent was kept")
    try await busy.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func anAnswerIsWaitedForAsLongAsAnotherOneKeepsArriving() async throws {
    let output = try file([.output(Data("more".utf8))])
    let link = try await open(
      running: """
        case "$SSH_ORIGINAL_COMMAND" in
        "kage1 snapshot") sleep 8; echo projects ;;
        *) trap '' PIPE; while cat \(output.path) 2>/dev/null; do sleep 0.2; done ;;
        esac
        """, limits: KageSSH.Limits(command: .seconds(3)))
    let (begun, begin) = AsyncStream.makeStream(of: Void.self)
    let watching = Task { for try await _ in link.watch(Self.session) { begin.yield() } }
    await begun.first { true }
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("projects\n".utf8))
    watching.cancel()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anAnswerThatNeverComesIsGivenUpThoughTheMacStillAnswersTheHeartbeat() async throws {
    let link = try await open(
      running: "cat > /dev/null", limits: KageSSH.Limits(command: .seconds(3)), heartbeat: Self.shortened)
    let clock = ContinuousClock()
    let asked = clock.now
    await #expect(throws: KageSSHError.noAnswer) { try await link.run(.snapshot, .whileConnected) }
    #expect(clock.now - asked > .milliseconds(2_900))
    #expect(clock.now - asked < .seconds(10))
    #expect(link.traffic() == 0, "a reply to the heartbeat counts as something the app asked for")
    await link.close()
  }

  @Test
  func aReadTooLargeToBeAReplyToTheHeartbeatCounts() {
    let traffic = LinkTraffic()
    traffic.read(LinkTraffic.largestReply)
    #expect(traffic.count == 0)
    traffic.read(LinkTraffic.largestReply + 1)
    #expect(traffic.count == 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func whatSSHDSaysWhileTheGateHangsIsNeverTakenForAnArrival() async throws {
    try mac.authorize(key.publicKey, command: "cat > /dev/null")
    let connection = try await KageSSH.connect(
      to: try endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: KageSSH.Limits(command: .seconds(5)))
    let reads = ReadSizes()
    try await connection.channel.pipeline.addHandler(reads, position: .first)
    let link = try await MacLink.adopt(connection, heartbeat: .milliseconds(500))
    await #expect(throws: KageSSHError.noAnswer) { try await link.run(.snapshot, .whileConnected) }
    #expect(reads.sizes.count > 5, "\(reads.sizes)")
    #expect(reads.sizes.allSatisfy { $0 <= LinkTraffic.largestReply }, "\(reads.sizes)")
    #expect(link.traffic() == 0)
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func whateverArrivesOnAChannelTheAppOpenedCounts() async throws {
    let link = try await open(
      running: """
        case "$SSH_ORIGINAL_COMMAND" in
        "kage1 snapshot") echo projects ;;
        "kage1 files") read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
          read -r line; echo '{"id":1,"ok":true,"result":{"kind":"file","size":5,"mtime":0}}'; cat > /dev/null ;;
        *) cat \(try file([.output(Data("more".utf8))]).path); cat > /dev/null ;;
        esac
        """)
    #expect(link.traffic() == 0)
    _ = try await link.run(.snapshot, .whileConnected)
    let afterTheSnapshot = link.traffic()
    #expect(afterTheSnapshot > 0)
    var frames = link.watch(Self.session).makeAsyncIterator()
    _ = try await frames.next()
    let afterTheWatch = link.traffic()
    #expect(afterTheWatch > afterTheSnapshot)
    #expect(try await link.files().stat("/a").size == 5)
    #expect(link.traffic() > afterTheWatch)
    await link.close()
  }

  @Test(.timeLimit(.minutes(3)))
  func aDeviceRemovedOnTheMacLosesItsConnectionAndIsThenNotAccepted() async throws {
    let invite = try #require(DevicePairingInvite(text: try await mac.openPairingWindow()))
    let endpoint = MacEndpoint(
      addresses: invite.addresses, port: invite.port, user: invite.user, hostKeys: invite.hostKeys)
    let keys = SoftwareDeviceKeys.make()
    let request = DevicePairingRequest(name: "Link iPhone", view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    #expect(try await KageSSH.run(request.command, on: endpoint, key: pairingKey, permit: SendPermit()).exitStatus == 0)
    let code = DevicePairingCode.code(
      pairingID: invite.id, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    try #require(try await mac.typeCodeAtMac(code) == "added")

    let link = try await MacLink.open(endpoint, key: keys.view.signingKey)
    let snapshot = try await link.run(.snapshot, .whileConnected)
    #expect(try MacSnapshot.decode(snapshot.output).machineName == "Contract Mac")

    try await mac.remove(try #require(try mac.deviceIDs(withViewKey: keys.view.deviceKey).first))
    #expect(await Self.happens(within: 5) { await link.closed() }, "the removed device is still connected")
    await #expect(throws: KageSSHError.notAccepted) {
      _ = try await MacLink.open(endpoint, key: keys.view.signingKey)
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func oneConnectionCarriesASnapshotAndAWatchAtTheSameTime() async throws {
    let asked = marker()
    let finish = marker()
    let screen = SessionFrame.screen(DeviceWatchScreen(rows: 40, columns: 120, content: Data("ready".utf8)))
    let later: [SessionFrame] = [.output(Data("one".utf8)), .output(Data("two".utf8)), .ended]
    let link = try await open(
      running: """
        echo "$SSH_ORIGINAL_COMMAND" >> \(asked.path)
        case "$SSH_ORIGINAL_COMMAND" in
        "kage1 snapshot") echo projects ;;
        *) cat \(try file([screen]).path)
          until [ -e \(finish.path) ]; do sleep 0.1; done
          dd if=\(try file(later).path) bs=1 2>/dev/null ;;
        esac
        """)
    defer { try? Data().write(to: finish) }

    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == screen)
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("projects\n".utf8))
    try Data().write(to: finish)
    var rest: [SessionFrame] = []
    while let frame = try await frames.next() { rest.append(frame) }
    #expect(rest == later)
    #expect(
      try String(contentsOf: asked, encoding: .utf8)
        == "\(DeviceGateRequest.watch(session: Self.session).command)\nkage1 snapshot\n")
    #expect(mac.timesAccepted(key.publicKey) == 1)
    await link.close()
  }

  @Test
  func framesSplitAtAnyByteArriveWholeAndInOrder() throws {
    let frames: [SessionFrame] = [
      .screen(DeviceWatchScreen(rows: 300, columns: 2, content: Data([1, 2, 3, 0, 0, 0]))),
      .output(Data()), .output(Data([2, 0, 0, 0, 1, 2])),
      .screen(DeviceWatchScreen(rows: 0, columns: 0, content: Data())),
      .output(Data(repeating: 7, count: 300)), .ended,
    ]
    let bytes = frames.reduce(Data()) { $0 + $1.encoded }
    let brokenSplits = try (0...bytes.count).filter { split in
      try Self.read([bytes.prefix(split), bytes.dropFirst(split)]) != frames
    }
    #expect(brokenSplits.isEmpty)
    #expect(try Self.read(bytes.map { Data([$0]) }) == frames)
  }

  @Test
  func aFrameThatCannotBeReadIsRefusedAsSoonAsItsHeaderArrives() {
    let largest = DeviceWatchFrame.largestPayload
    #expect(throws: SessionWatchProblem.unreadable) { try Self.read([Data([9, 0, 0, 0, 200])]) }
    #expect(throws: SessionWatchProblem.unreadable) { try Self.read([Data([2]) + Self.length(largest + 1)]) }
    #expect(throws: Never.self) { try Self.read([Data([2]) + Self.length(largest)]) }
    #expect(throws: SessionWatchProblem.unreadable) { try Self.read([Data([1, 0, 0, 0, 3, 0, 40, 0])]) }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [Data([9, 0, 0, 0, 0]), Data([2, 0xFF, 0xFF, 0xFF, 0xFF])])
  func anUnknownOrOversizedFrameFailsTheStreamAndClosesOnlyItsChannel(unreadable: Data) async throws {
    let left = marker()
    let output = SessionFrame.output(Data("fine".utf8))
    let bytes = try file(output.encoded + unreadable)
    let link = try await open(running: "cat \(bytes.path); cat > /dev/null; : > \(left.path)")

    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == output)
    await #expect(throws: SessionWatchProblem.unreadable) { try await frames.next() }
    #expect(await exists(left, within: 5), "the channel stayed open")
    #expect(!KageE2E.connectionEnded(of: key.publicKey, in: mac.sshdLog))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aStreamThatEndsWithoutSayingSoThrows() async throws {
    let output = SessionFrame.output(Data("partial".utf8))
    let cut = try file(output.encoded + output.encoded.dropLast())
    let link = try await open(running: "cat \(cut.path)")
    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == output)
    await #expect(throws: KageSSHError.closed) { try await frames.next() }
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aRefusedWatchSaysWhy() async throws {
    let reason = DeviceGateRefusal.unknownTarget.message
    let link = try await open(running: "echo '\(reason)' >&2; exec >&- 2>&-; sleep 1; exit 77")
    await #expect(throws: SessionWatchProblem.refused(exitStatus: 77, reason: reason)) {
      try await Self.frames(of: link)
    }
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aConnectionThatDropsFailsTheStream() async throws {
    let output = SessionFrame.output(Data("last words".utf8))
    let link = try await open(
      running: "server=$PPID; cat \(try file(output.encoded).path); sleep 1; kill -KILL $server")
    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == output)
    await #expect(throws: KageSSHError.closed) { try await frames.next() }
    await link.closed()
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingIsWrittenAfterTheWatchRequestAndItsInputStaysOpen() async throws {
    let received = marker()
    let inputEnded = marker()
    let first = SessionFrame.output(Data("first".utf8))
    let last = SessionFrame.output(Data("last".utf8))
    let link = try await open(
      running: """
        exec 3<&0
        (cat <&3 > \(received.path); : > \(inputEnded.path)) &
        cat \(try file(first.encoded).path); sleep 2; cat \(try file(last.encoded).path); wait
        """, heartbeat: Self.shortened)

    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == first)
    #expect(try await frames.next() == last)
    #expect(!FileManager.default.fileExists(atPath: inputEnded.path), "the watch closed its input")
    #expect(try Data(contentsOf: received).isEmpty, "the watch wrote to the Mac")
    await link.close()
    #expect(await exists(inputEnded, within: 5))
    #expect(try Data(contentsOf: received).isEmpty)
  }

  enum Leaving: CaseIterable {
    case cancelled
    case dropped
  }

  @Test(.timeLimit(.minutes(1)), arguments: Leaving.allCases)
  func leavingAFastWatchClosesItsChannelButNotTheConnection(how: Leaving) async throws {
    let started = marker()
    let left = marker()
    let bytes = try file(SessionFrame.output(Data(repeating: 1, count: 65_536)).encoded)
    let link = try await open(
      running: """
        case "$SSH_ORIGINAL_COMMAND" in "kage1 snapshot") echo projects; exit ;; esac
        : > \(started.path)
        trap '' PIPE
        while cat \(bytes.path) 2>/dev/null; do :; done
        : > \(left.path)
        """)

    let watching = Task {
      for try await _ in link.watch(Self.session) where how == .dropped { return }
      try Task.checkCancellation()
      throw KageSSHError.noAnswer
    }
    #expect(await exists(started, within: 5))
    if how == .cancelled {
      watching.cancel()
      await #expect(throws: CancellationError.self) { try await watching.value }
    } else {
      try await watching.value
    }
    #expect(await exists(left, within: 5), "the Mac still sends a session nobody watches")
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("projects\n".utf8))
    #expect(mac.timesAccepted(key.publicKey) == 1)
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aWatchCancelledWhileItsChannelIsStillToOpenIsAnsweredAtOnceAndNeverReachesTheMac() async throws {
    let asked = marker()
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    try mac.authorize(key.publicKey, command: "echo $SSH_ORIGINAL_COMMAND >> \(asked.path)")
    let connection = try await KageSSH.connect(
      to: try endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: KageSSH.Limits(), threads: threads)
    let feed = SessionFeed(.watch(session: Self.session), over: HeldConnection(connection))
    let signature = HeldSignature()
    threads.next().execute { signature.hold() }
    await signature.hasBegun()
    signature.release(after: 5)

    let clock = ContinuousClock()
    let began = clock.now
    let watching = Task.immediate { try await feed.next() }
    watching.cancel()
    await #expect(throws: CancellationError.self) { try await watching.value }
    #expect(clock.now - began < .seconds(3), "the answer waited for the connection's thread")
    signature.release()

    #expect(try await connection.run("kage1 snapshot", permit: .whileConnected).exitStatus == 0)
    #expect(try String(contentsOf: asked, encoding: .utf8) == "kage1 snapshot\n")
    await #expect(throws: CancellationError.self) { try await feed.next() }
    connection.close()
    try await threads.shutdownGracefully()
  }

  @Test(.timeLimit(.minutes(2)))
  func aSlowReaderSlowsTheMacAndMissesNothing() async throws {
    let frameCount = 512
    let sentAll = marker()
    let padding = Data(repeating: UInt8(ascii: "x"), count: 65_536 - 4)
    let header = try file(Data([DeviceWatchFrame.output.rawValue]) + Self.length(65_536))
    let link = try await open(
      running: """
        n=1000
        while [ $n -lt \(1_000 + frameCount) ]; do
          cat \(header.path); printf %s $n; cat \(try file(padding).path); n=$((n + 1))
        done
        : > \(sentAll.path)
        cat \(try file(SessionFrame.ended.encoded).path)
        """)

    var frames = link.watch(Self.session).makeAsyncIterator()
    #expect(try await frames.next() == .output(Data("1000".utf8) + padding))
    #expect(!(await exists(sentAll, within: 8)), "the app took 32 MB nobody had asked for")
    for number in 1_001..<(1_000 + frameCount) {
      let frame = try await frames.next()
      guard case .output(let bytes) = frame, bytes.prefix(4) == Data("\(number)".utf8), bytes.count == 65_536 else {
        Issue.record("frame \(number) is missing")
        return
      }
    }
    #expect(try await frames.next() == .ended)
    #expect(try await frames.next() == nil)
    #expect(FileManager.default.fileExists(atPath: sentAll.path))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func openingIsCancelledWhileTheMacIsStillSilentAndLeavesNoConnection() async throws {
    let silent = try LoopbackHost()
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: silent.port, user: "contract",
      hostKeys: [HostKeyPinningTests.otherHostKey])
    let attempt = Task { _ = try await MacLink.open(endpoint, key: NIOSSHPrivateKey(p256Key: key)) }
    await silent.nextArrival()
    attempt.cancel()
    await #expect(throws: CancellationError.self) { try await attempt.value }
    #expect(await Self.happens(within: 5) { _ = await silent.nextConversation() }, "the connection was left open")
  }

  @Test(.timeLimit(.minutes(1)))
  func openingThatIsCancelledReturnsOnlyWhenItsConnectionHasEnded() async throws {
    try mac.authorize(key.publicKey, command: "true")
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let signature = HeldSignature()
    let watched = try WatchedMac(mac)
    var endpoint = try endpoint
    endpoint.port = watched.port
    let attempt = Task { [endpoint] in
      _ = try await MacLink.open(
        endpoint, key: NIOSSHPrivateKey(p256Key: key), threads: threads, willSign: signature.hold)
    }
    await signature.hasBegun()
    signature.release(after: 1)
    let clock = ContinuousClock()
    let asked = clock.now
    attempt.cancel()
    await #expect(throws: CancellationError.self) { try await attempt.value }
    #expect(clock.now - asked > .milliseconds(900), "open threw while its connection was still there")
    try await mac.anotherConnectionEnds()
    let ended = await watched.connectionsEnded(1)
    #expect(ended)
    #expect(mac.timesAccepted(key.publicKey) == 0)
    try await threads.shutdownGracefully()
  }

  @Test(.timeLimit(.minutes(1)))
  func aConnectionThatArrivesAfterTheCancelIsClosed() async throws {
    try mac.authorize(key.publicKey, command: "true")
    let connection = try await KageSSH.connect(to: try endpoint, key: NIOSSHPrivateKey(p256Key: key))
    let attempt = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      let link = try await MacLink.adopt(connection, heartbeat: .seconds(10))
      await link.close()
    }
    await #expect(throws: CancellationError.self) { try await attempt.value }
    #expect(await macSawTheConnectionEnd())
  }

  @Test(.timeLimit(.minutes(1)))
  func aLinkNobodyHoldsIsClosed() async throws {
    do { _ = try await open(running: "true") }
    #expect(await macSawTheConnectionEnd())
  }

  @Test(.timeLimit(.minutes(1)))
  func theAppOpensItsConnectionsThroughTheLiveClient() async throws {
    try mac.authorize(key.publicKey, command: "echo live")
    let link = try await MacLinkClient.liveValue.open(try endpoint, NIOSSHPrivateKey(p256Key: key))
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("live\n".utf8))
    await link.close()
    #expect(await macSawTheConnectionEnd())
  }

  @Test
  func theAuthenticationContextReachesBothKeys() throws {
    let enclave = RecordingEnclave()
    let keychain = MemoryKeychain()
    let store = DeviceKeyStore(factory: enclave.factory, keychain: keychain.client, service: "test")
    let context = LAContext()

    let made = try store.keys(context: context)
    #expect(enclave.contexts.count == 2)
    #expect(enclave.contexts.allSatisfy { $0 == ObjectIdentifier(context) })
    let restored = try store.keys(context: context)
    #expect(enclave.contexts.count == 4)
    #expect(enclave.contexts.allSatisfy { $0 == ObjectIdentifier(context) })
    #expect(enclave.restored.suffix(2) == [made.view.wrappedBlob, made.typing.wrappedBlob])
    #expect(restored.view.publicKey.rawRepresentation == made.view.publicKey.rawRepresentation)

    _ = try store.keys()
    #expect(enclave.contexts.suffix(2).allSatisfy { $0 == nil })
  }

  private var endpoint: MacEndpoint {
    get throws {
      MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    }
  }

  private func open(
    running script: String, limits: KageSSH.Limits = KageSSH.Limits(),
    heartbeat: TimeAmount = LinkHeartbeat.interval,
    threads: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
  ) async throws -> MacLink {
    try mac.authorize(key.publicKey, command: "exec sh \(try file(Data(script.utf8)).path)")
    return try await MacLink.open(
      try endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: limits, heartbeat: heartbeat, threads: threads)
  }

  private func marker() -> URL { mac.folder.appending(path: "link-\(UUID().uuidString)") }

  private func file(_ bytes: Data) throws -> URL {
    let file = marker()
    try bytes.write(to: file)
    return file
  }

  private func file(_ frames: [SessionFrame]) throws -> URL {
    try file(frames.reduce(Data()) { $0 + $1.encoded })
  }

  private func exists(_ file: URL, within seconds: Double) async -> Bool {
    await FileWatch.until(mac.folder, within: seconds) { FileManager.default.fileExists(atPath: file.path) }
  }

  private func macSawTheConnectionEnd() async -> Bool {
    await mac.waitForSSHDLog(within: 5) { [key] in KageE2E.connectionEnded(of: key.publicKey, in: $0) }
  }

  private static func frames(of link: MacLink) async throws -> [SessionFrame] {
    var frames: [SessionFrame] = []
    for try await frame in link.watch(session) { frames.append(frame) }
    return frames
  }

  @discardableResult
  private static func read(_ pieces: [Data]) throws -> [SessionFrame] {
    var reader = SessionFrameReader()
    var frames: [SessionFrame] = []
    for piece in pieces {
      var bytes = ByteBuffer(bytes: piece)
      reader.append(&bytes)
      while let frame = try reader.next() { frames.append(frame) }
    }
    return frames
  }

  private static func length(_ count: Int) -> Data { withUnsafeBytes(of: UInt32(count).bigEndian) { Data($0) } }

  private static func happens(within seconds: Double, _ event: @escaping @Sendable () async -> Void) async -> Bool {
    let (outcomes, outcome) = AsyncStream.makeStream(of: Bool.self)
    let waiting = Task {
      await event()
      outcome.yield(true)
    }
    defer { waiting.cancel() }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { outcome.yield(false) }
    return await outcomes.first { _ in true } ?? false
  }
}

private final class ReadSizes: ChannelInboundHandler, Sendable {
  typealias InboundIn = ByteBuffer

  private let read = Mutex<[Int]>([])

  var sizes: [Int] { read.withLock { $0 } }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let size = unwrapInboundIn(data).readableBytes
    read.withLock { $0.append(size) }
    context.fireChannelRead(data)
  }
}

extension SessionFrame {
  fileprivate var encoded: Data {
    switch self {
    case .screen(let screen): DeviceWatchFrame.screen.encoded(screen.payload)
    case .output(let bytes): DeviceWatchFrame.output.encoded(bytes)
    case .ended: DeviceWatchFrame.ended.encoded(Data())
    }
  }
}
