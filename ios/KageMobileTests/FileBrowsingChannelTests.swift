import ComposableArchitecture
import CryptoKit
import Foundation
import NIOCore
import NIOSSH
import Testing

@testable import KageMobileKit

extension FileBrowsingTests {
  @Test(.timeLimit(.minutes(1)))
  func requestsShareOneChannelThatClosesWhenNobodyUsesItAndOpensAgainWhenAskedFor() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      running: """
        echo started >> \(gate.channels.path)
        while read -r line; do
          case $line in
          *hello*) echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}' ;;
          *) id=$(echo "$line" | sed 's/.*"id":\\([0-9]*\\).*/\\1/')
            echo '{"id":'$id',"ok":true,"result":{"kind":"file","size":'$id',"mtime":0}}' ;;
          esac
        done
        : > \(gate.left.path)
        """)
    do {
      let first = link.files()
      let second = link.files()
      async let one = first.stat("/a")
      async let two = second.stat("/b")
      #expect(Set([try await one.size, try await two.size]) == [1, 2])
      #expect(try await first.stat("/c").size == 3)
    }
    #expect(await gate.exists(gate.left, within: 5), "the channel stayed open")
    #expect(try gate.channelsOpened == 1)
    #expect(try await link.files().stat("/d").size == 1)
    #expect(try gate.channelsOpened == 2)
    await link.close()
    await #expect(throws: KageSSHError.closed) { try await link.files().stat("/e") }
  }

  @Test(.timeLimit(.minutes(1)))
  func answersAreMatchedByIdWhateverTheirOrderAndUnknownOnesAreIgnored() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      running: """
        read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
        read -r a; read -r b
        echo '{"id":99,"ok":true,"result":{"kind":"file","size":99,"mtime":0}}'
        for line in "$b" "$a"; do
          id=$(echo "$line" | sed 's/.*"id":\\([0-9]*\\).*/\\1/')
          size=$(echo "$line" | sed 's/.*"path":"\\/\\([0-9]*\\)".*/\\1/')
          echo '{"id":'$id',"ok":true,"result":{"kind":"file","size":'$size',"mtime":0}}'
        done
        cat > /dev/null
        """)
    let files = link.files()
    async let one = files.stat("/11")
    async let two = files.stat("/22")
    #expect(try await one.size == 11)
    #expect(try await two.size == 22)
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingIsAskedBeforeTheMacAnsweredTheGreeting() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      running: """
        read -r hello; echo "$hello" > \(gate.channels.path)
        (sleep 1; cp \(gate.received.path) \(gate.left.path)
          echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}') &
        : > \(gate.received.path)
        read -r line; echo "$line" >> \(gate.received.path)
        echo '{"id":1,"ok":true,"result":{"kind":"file","size":7,"mtime":0}}'
        cat > /dev/null
        """)
    #expect(try await link.files().stat("/a").size == 7)
    #expect(try Data(contentsOf: gate.left).isEmpty, "a request went out before the greeting was answered")
    let greeting = try Data(contentsOf: gate.channels).dropLast()
    #expect(try RemoteFileWire.decode(RemoteFileRequest.self, from: greeting) == .hello(id: 0))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatFallsSilentIsGivenUpAndTheNextRequestUsesANewChannel() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      silence: .seconds(2),
      running: """
        echo started >> \(gate.channels.path)
        read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
        read -r line
        if [ $(grep -c started \(gate.channels.path)) = 1 ]; then cat > /dev/null; exit; fi
        for part in '{"id":1,' '"ok":true,' '"result":{"kind":"file",' '"size":5,"mtime":0}}'; do
          sleep 1; printf %s "$part"
        done
        echo; cat > /dev/null
        """)
    let files = link.files()
    await #expect(throws: KageSSHError.noAnswer) { try await files.stat("/a") }
    #expect(try await files.stat("/b").size == 5, "a slow answer that keeps coming was given up")
    #expect(try gate.channelsOpened == 2)
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aFileGateThatHangsIsGivenUpThoughSnapshotsAreAnswered() async throws {
    #expect(MacFilesChannel.Limits().ownSilence == .minutes(3))
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      ownSilence: .seconds(2),
      running: """
        if [ "$SSH_ORIGINAL_COMMAND" = "kage1 snapshot" ]; then echo projects; exit; fi
        read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
        cat > /dev/null
        """)
    let files = link.files()
    let asking = Task { try await files.stat("/a") }
    let began = ContinuousClock.now
    while ContinuousClock.now - began < .seconds(8) { _ = try await link.run(.snapshot, .whileConnected) }
    asking.cancel()
    await #expect(throws: KageSSHError.noAnswer) { try await asking.value }
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aFileThatArrivesInPiecesForLongerThanTheLimitStillOpens() async throws {
    let gate = try ScriptedGate()
    let contents = Data(repeating: 0x61, count: 3_000)
    let answer = RemoteFileResponse.success(
      id: 1, RemoteFileReadResult(data: contents, size: 3_000, mtime: 0))
    try RemoteFileWire.encodeLine(answer).write(to: gate.received)
    let link = try await gate.openLink(
      ownSilence: .seconds(2),
      running: """
        read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
        read -r line
        for piece in 0 1 2 3 4; do
          sleep 1; tail -c +$((piece * 1000 + 1)) \(gate.received.path) | head -c 1000
        done
        echo
        cat > /dev/null
        """)
    let began = ContinuousClock.now
    #expect(try await link.files().read("/large", 20 << 20).data == contents)
    #expect(ContinuousClock.now - began > .seconds(4))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func leavingALargeFileStopsItAndTheNextRequestDoesNotWaitForIt() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      running: """
        trap '' PIPE
        read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}'
        read -r line
        case $line in
        *read*) : > \(gate.channels.path)
          while dd if=/dev/zero bs=65536 count=1 2>/dev/null | tr '\\0' A; do sleep 0.01; done 2>/dev/null
          : > \(gate.left.path) ;;
        *) echo '{"id":1,"ok":true,"result":{"kind":"file","size":5,"mtime":0}}'; cat > /dev/null ;;
        esac
        """)
    let files = link.files()
    let reading = Task { _ = try await files.read("/large", 20 << 20) }
    #expect(await gate.exists(gate.channels, within: 5))
    reading.cancel()
    await #expect(throws: CancellationError.self) { try await reading.value }
    #expect(try await files.stat("/b").size == 5)
    #expect(await gate.exists(gate.left, within: 5), "the Mac still sends a file nobody waits for")
    await link.close()
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      (
        #"echo "Kage isn't running on this Mac." >&2; exit 69"#,
        MacFilesProblem.refused(exitStatus: 69, reason: "Kage isn't running on this Mac.")
      ),
      (#"read -r hello; echo '{"id":0,"ok":true,"result":{"protocolVersion":2}}'; cat > /dev/null"#, .anotherProtocol),
      ("read -r hello; echo nonsense; cat > /dev/null", .unreadable),
      ("read -r hello; head -c 70000 /dev/zero | tr '\\0' A; cat > /dev/null", .unreadable),
    ])
  func aChannelThatCannotBeUsedSaysWhy(script: String, problem: MacFilesProblem) async throws {
    let link = try await ScriptedGate().openLink(longestLine: 65_536, running: script)
    await #expect(throws: problem) { try await link.files().stat("/a") }
    await link.close()
  }
}

struct ScriptedGate {
  private let mac: KageE2E
  private let key = P256.Signing.PrivateKey()
  let channels: URL
  let left: URL
  let received: URL

  init() throws {
    mac = try KageE2E()
    let name = "files-\(UUID().uuidString)"
    channels = mac.folder.appending(path: name + "-channels")
    left = mac.folder.appending(path: name + "-left")
    received = mac.folder.appending(path: name + "-received")
  }

  var channelsOpened: Int {
    get throws { try String(contentsOf: channels, encoding: .utf8).split(separator: "\n").count }
  }

  func openLink(
    silence: TimeAmount = .seconds(30), ownSilence: TimeAmount = .minutes(3), longestLine: Int = 32 << 20,
    running script: String
  ) async throws -> MacLink {
    let file = mac.folder.appending(path: "files-\(UUID().uuidString).sh")
    try Data(script.utf8).write(to: file)
    try mac.authorize(key.publicKey, command: "exec sh \(file.path)")
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    return try await MacLink.open(
      endpoint, key: NIOSSHPrivateKey(p256Key: key),
      fileLimits: MacFilesChannel.Limits(silence: silence, ownSilence: ownSilence, longestLine: longestLine))
  }

  func exists(_ file: URL, within seconds: Double) async -> Bool {
    await FileWatch.until(mac.folder, within: seconds) { FileManager.default.fileExists(atPath: file.path) }
  }
}
