import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateKeysTests {
  private static let macSize = TerminalWindow(rows: 24, columns: 80)
  private static let deviceSize = TerminalWindow(rows: 31, columns: 57)
  private static let queries = [#"\033[c"#, #"\033[6n"#, #"\033]11;?\033\\"#, #"\033[>q"#, #"\033[?u"#, #"\033END"#]
  private static let replies = [
    "\u{1B}[?62;22;52c", "\u{1B}[12;40R", "\u{1B}]11;rgb:1c1c/1c1c/1c1c\u{1B}\\", "\u{1B}P>|ghostty 1.3.2\u{1B}\\",
    "\u{1B}[?5u", "\u{1B}[I", "\u{1B}[O", "\u{1B}[<0;3;4M", "\u{1B}[MC\u{98}+",
  ]

  private struct Session {
    let host: DeviceGateHost
    let mac: DeviceGateTerminal
    let device: DeviceGateTerminal
    let keys: URL

    func stop() async {
      mac.stop()
      device.stop()
      await host.stopSession()
      host.shutdown()
    }

    @MainActor
    func program(received expected: String) async throws -> Bool {
      try await host.eventually {
        (FileManager.default.contents(atPath: keys.path(percentEncoded: false)) ?? Data()) == Data(expected.utf8)
      }
    }

    @MainActor
    func takes(_ window: TerminalWindow) async throws -> Bool {
      try await host.eventually { try await host.terminalSize() == window.description }
    }
  }

  private func openOnTheMacAndTheDevice() async throws -> Session {
    let host = try DeviceGateHost()
    let paired = try host.addDevice()
    let program = host.root.appending(path: "program.sh")
    let keys = host.root.appending(path: "keys")
    let script = """
      stty raw -echo
      printf 'PROGRAM-%s' READY
      dd bs=1 count=1 2>/dev/null >/dev/null
      printf '\(Self.queries.joined())'
      cat >'\(keys.path(percentEncoded: false))'
      """
    try Data((script + "\n").utf8).write(to: program)
    try await host.startSession(running: "sh", program.path(percentEncoded: false))
    let zmx = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let mac = try DeviceGateTerminal(
      zmx, ["attach", DeviceGateHost.session], window: Self.macSize, environment: host.processEnvironment())
    #expect(await mac.waits(for: "PROGRAM-READY"))
    let device = try DeviceGateTerminal(
      cli, ["host", "gate", "--device", paired.id.uuidString, "--access", DeviceAccess.typing.rawValue],
      window: Self.deviceSize,
      environment: host.processEnvironment([
        "SSH_ORIGINAL_COMMAND": "kage1 attach \(DeviceGateHost.session)", "TERM": "xterm-256color",
      ]))
    #expect(await device.waits(for: "PROGRAM-READY"))
    try mac.send("g")
    #expect(await mac.waits(for: "\u{1B}END"))
    #expect(await device.waits(for: "\u{1B}END"))
    let session = Session(host: host, mac: mac, device: device, keys: keys)
    #expect(try await session.takes(Self.macSize))
    #expect(try await session.program(received: ""))
    return session
  }

  @Test(
    .timeLimit(.minutes(3)),
    arguments: ["\u{1B}", "\u{03}", "\u{1B}[A", "\u{1B}OB", "\u{7F}", "\u{1B}[H"])
  func theFirstKeyFromADeviceReachesASessionOpenOnTheMac(_ key: String) async throws {
    let session = try await openOnTheMacAndTheDevice()
    try session.device.send(key)
    #expect(try await session.program(received: key), "the program did not get the key")
    #expect(try await session.takes(Self.deviceSize), "the session did not take the device's size")
    await session.stop()
  }

  @Test(.timeLimit(.minutes(3)), arguments: ["\u{1C}", "\u{1B}[92;5u", "pasted \u{1B}[92;5u text"])
  func zmxsDetachKeyReachesTheProgramAndLeavesTheDeviceAttached(_ key: String) async throws {
    let session = try await openOnTheMacAndTheDevice()
    try session.device.send(key)
    #expect(try await session.program(received: key), "the program did not get the key")
    #expect(try await session.takes(Self.deviceSize))
    #expect(throws: Never.self, "the key detached the device") { try session.device.send("x") }
    #expect(try await session.program(received: key + "x"))
    await session.stop()
  }

  @Test(
    .timeLimit(.minutes(3)),
    arguments: ["Pjj\r", "[[h\r", "]]h", "_x\u{03}", "XX\u{03}", "]hello\r", "Ohi"])
  func escThenAKeyThatBeginsATerminalsAnswerAllReachTheProgram(_ keys: String) async throws {
    let session = try await openOnTheMacAndTheDevice()
    try session.device.send("\u{1B}")
    #expect(try await session.program(received: "\u{1B}"))
    for key in keys { try session.device.send(String(key)) }
    #expect(try await session.program(received: "\u{1B}" + keys), "the program did not get every key")
    #expect(try await session.takes(Self.deviceSize))
    await session.stop()
  }

  @Test(.timeLimit(.minutes(3)))
  func anAnswerRightAfterEscNeverTakesTheSessionBack() async throws {
    let session = try await openOnTheMacAndTheDevice()
    try session.device.send("\u{1B}")
    #expect(try await session.program(received: "\u{1B}"))
    try session.mac.send("m")
    #expect(try await session.program(received: "\u{1B}m"))
    for reply in Self.replies { try session.device.send(reply) }
    try session.mac.send("n")
    #expect(try await session.program(received: "\u{1B}mn"), "an answer reached the program")
    #expect(try await session.takes(Self.macSize))
    await session.stop()
  }

  @Test(.timeLimit(.minutes(3)))
  func whatATerminalAnswersByItselfNeverTakesTheSession() async throws {
    let session = try await openOnTheMacAndTheDevice()
    for reply in Self.replies { try session.device.send(reply) }
    try session.mac.send("m")
    #expect(try await session.program(received: "m"))
    #expect(try await session.takes(Self.macSize))
    try session.device.send("d")
    #expect(try await session.program(received: "md"), "an answer reached the program")
    #expect(try await session.takes(Self.deviceSize))
    await session.stop()
  }
}
