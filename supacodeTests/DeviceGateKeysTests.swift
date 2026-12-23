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
  private static let opened = Data([DeviceTypingSignal.opened.rawValue])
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

  @Test(.timeLimit(.minutes(3)))
  func anAttachGivesItsSizeToASessionOpenNowhereAndTypesIntoIt() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let paired = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    #expect(try await host.terminalSize() != Self.deviceSize.description)
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let device = try DeviceGateTerminal(
      cli, ["host", "gate", "--device", paired.id.uuidString, "--access", DeviceAccess.typing.rawValue],
      window: Self.deviceSize,
      environment: host.processEnvironment([
        "SSH_ORIGINAL_COMMAND": "kage1 attach \(DeviceGateHost.session)", "TERM": "xterm-256color",
      ]))
    defer { device.stop() }
    #expect(await device.waits(for: "PROGRAM-READY"))
    let hasTheDevicesSize = try await host.eventually {
      try await host.terminalSize() == Self.deviceSize.description
    }
    #expect(hasTheDevicesSize, "the session did not take the device's size")
    var typed = ""
    for key in ["l", "\u{1B}", "\u{1B}[A", "\r"] {
      try device.send(key)
      typed += key
      #expect(try await host.received(typed, in: keys), "\(key.debugDescription) did not reach the program")
    }
    #expect(try await host.terminalSize() == Self.deviceSize.description)
    await host.stopSession()
  }

  @Test(.timeLimit(.minutes(5)))
  func aFloodPrintedWhileADeviceTypesPilesUpNowhereOnTheMac() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let (keys, printed) = try await host.startFlood()
    #expect(host.sessionProcesses.value.count == 2)
    let daemon = try #require(host.sessionProcesses.value.last).pid
    func megabytesPrinted() -> Int {
      FileManager.default.contents(atPath: printed.path(percentEncoded: false))?.count ?? 0
    }
    #expect(try await host.eventually { megabytesPrinted() >= Self.megabytesThatFillTheScrollback })

    let typing = try host.openGate("kage1 type \(DeviceGateHost.session)", as: device, .typing, lifetime: 240)
    defer { typing.stop() }
    #expect(await typing.waits { typing.bytes == Self.opened })
    let before = (daemon: try Self.memory(of: daemon), gate: try Self.memory(of: typing.processID))
    var typed = ""
    for round in 1...8 {
      let start = megabytesPrinted()
      #expect(try await host.eventually { megabytesPrinted() >= start + 8 }, "the session stalled")
      try typing.send(Data("\(round)".utf8))
      typed += "\(round)"
      #expect(try await host.received(typed, in: keys), "input \(round) was held up by the output")
      let daemonGrew = try Self.memory(of: daemon) - before.daemon
      let gateGrew = try Self.memory(of: typing.processID) - before.gate
      #expect(daemonGrew < Self.mostThatMayPileUp, "zmx holds \(daemonGrew >> 20) MB more after round \(round)")
      #expect(gateGrew < Self.mostThatMayPileUp, "the gate holds \(gateGrew >> 20) MB more after round \(round)")
    }
    try typing.closeInput()
    #expect(await typing.exitStatus() == 0)
    #expect(typing.bytes == Self.opened)
    await host.stopSession()
  }

  private static let megabytesThatFillTheScrollback = 8
  private static let mostThatMayPileUp = 16 << 20

  private static func memory(of process: pid_t) throws -> Int {
    var usage = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &usage) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process, RUSAGE_INFO_V4, $0) }
    }
    try #require(status == 0)
    return Int(usage.ri_phys_footprint)
  }

  @Test(.timeLimit(.minutes(3)), arguments: [true, false])
  func typingLeavesTheSizeAndTheLeadWhereTheyAre(_ isOpenOnTheMac: Bool) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let mac = isOpenOnTheMac ? try host.openOnTheMac(Self.macSize) : nil
    if let mac {
      #expect(await mac.waits(for: "PROGRAM-READY"))
      #expect(try await host.eventually { try await host.terminalSize() == Self.macSize.description })
    }
    let size = try await host.terminalSize()

    let typing = try host.openGate("kage1 type \(DeviceGateHost.session)", as: device, .typing)
    #expect(await typing.waits { typing.bytes == Self.opened })
    #expect(try await host.terminalSize() == size)
    var typed = ""
    for input in ["l", "\u{1B}", "\u{03}", "\u{1B}[A", "é", "\u{1B}[200~two\nlines\u{1B}[201~", "\r"] {
      try typing.send(Data(input.utf8))
      typed += input
      #expect(try await host.received(typed, in: keys), "\(input.debugDescription)")
      #expect(try await host.terminalSize() == size, "\(input.debugDescription)")
    }
    if let mac {
      let onlyPassedOnFromTheLeader = "\u{1B}[?62;22c"
      try mac.send(onlyPassedOnFromTheLeader)
      typed += onlyPassedOnFromTheLeader
      #expect(try await host.received(typed, in: keys), "the Mac lost the lead")
    }
    try typing.closeInput()
    #expect(await typing.exitStatus() == 0)
    #expect(typing.bytes == Self.opened)
    #expect(try await host.terminalSize() == size)
    #expect(try await host.received(typed, in: keys))
    mac?.stop()
    await host.stopSession()
    host.shutdown()
  }

  /// zmx drops what goes beyond 256 KB while the program in the session isn't reading.
  private static let roundsZmxHolds = 256 * 1024 / 7000

  @Test(.timeLimit(.minutes(3)))
  func hangingUpRightAfterTypingLosesNothingHoweverOftenItHappens() async throws {
    let host = try DeviceGateHost()
    let keys = try await host.startKeyRecorder()
    let socket = host.root.appending(path: "z/" + DeviceGateHost.session).path(percentEncoded: false)
    var typed = ""
    for round in 0..<60 {
      if round.isMultiple(of: Self.roundsZmxHolds) {
        let hasAll = try await host.received(typed, in: keys)
        try #require(hasAll, "some of what was typed got lost")
      }
      let input = String(repeating: "\(round) ", count: 2300).prefix(7000)
      typed += input
      let (reading, writing) = (Pipe(), Pipe())
      try reading.fileHandleForWriting.write(contentsOf: Data(input.utf8))
      try reading.fileHandleForWriting.close()
      try await Task.detached {
        var typing = try DeviceSessionTyping(
          socketPath: socket, input: reading.fileHandleForReading.fileDescriptor,
          output: writing.fileHandleForWriting.fileDescriptor)
        typing.run()
      }.value
    }
    let hasAll = try await host.received(typed, in: keys)
    #expect(hasAll, "some of what was typed got lost")
    await host.stopSession()
    host.shutdown()
  }

  private static let everyKindOfInput: [Data] = [
    Data(0...0x1F) + Data([0x7F]),
    Data(
      "\u{1B}\u{1B}[A\u{1B}OB\u{1B}[1;5C\u{1B}[3~\u{1B}[97;5u\u{1B}[<0;3;4M\u{1B}]11;?\u{1B}\\\u{1B}P>|x\u{1B}\\".utf8),
    Data("\u{1B}[200~two\r\nlines\tand a \u{1B}[92;5u\n\u{1B}[201~".utf8),
    Data("é £ 日本語 👩‍👩‍👧 e\u{301}".utf8),
    Data(0x80...0xFF),
    Data("a line of its own\n".utf8),
  ]

  @Test(.timeLimit(.minutes(3)), arguments: [true, false])
  func whatIsTypedReachesTheProgramByteForByteWhetherItReadsYetOrNot(_ isReading: Bool) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let start = host.root.appending(path: "start")
    let keys = try await host.startKeyRecorder(readingOnceThereIs: start)
    if isReading { try Data().write(to: start) }
    let paste = Data(("\u{1B}[200~" + (0..<15_000).map { "\($0) ü\n" }.joined() + "\u{1B}[201~").utf8)
    #expect(paste.count > 100_000)
    var typed = Data()
    for input in Self.everyKindOfInput + [paste] + Self.everyKindOfInput {
      let run = try await host.gate("kage1 type \(DeviceGateHost.session)", as: device, .typing, input: input)
      #expect(run.status == 0, "\(run.error)")
      typed += input
      if isReading {
        let hasArrived = try await host.received(typed, in: keys)
        #expect(hasArrived, "\(input.prefix(40) as NSData)")
      }
    }
    if !isReading {
      #expect(!FileManager.default.fileExists(atPath: keys.path(percentEncoded: false)))
      try Data().write(to: start)
    }
    #expect(try await host.received(typed, in: keys))
    _ = try await host.gate("kage1 type \(DeviceGateHost.session)", as: device, .typing, input: Data("END".utf8))
    #expect(try await host.received(typed + Data("END".utf8), in: keys), "something came after what was typed")
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(3)))
  func whatWasTypedRightBeforeHangingUpStillArrives() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let typed = (0..<20_000).map { String($0) + " " }.joined()
    let run = try await host.gate(
      "kage1 type \(DeviceGateHost.session)", as: device, .typing, input: Data(typed.utf8))
    #expect(run.status == 0, "\(run.error)")
    #expect(Data(run.output.utf8) == Self.opened)
    #expect(try await host.received(typed, in: keys))
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(1)))
  func whatOneReadGivesGoesOnAsOneMessageAndNothingElseIsAsked() throws {
    let paste = Data(("\u{1B}[200~" + String(repeating: "pasted é ", count: 4000) + "\u{1B}[201~").utf8)
    let bench = try TypingBench(input: paste)
    defer { bench.stop() }
    bench.hangUp()
    #expect(bench.typing.wait(timeout: .now() + 10) == .success)
    #expect(bench.zmx.waitUntilClientLeaves())
    #expect(bench.zmx.messages.value.filter { $0.tag == ZmxMessage.Tag.send }.map(\.payload) == [paste])
    #expect(Set(bench.zmx.tags.value) == [ZmxMessage.Tag.send, ZmxMessage.Tag.info])
    #expect(bench.shown() == Self.opened)
  }

  @Test(.timeLimit(.minutes(1)))
  func noMessageIsLongerThan64KB() throws {
    let bench = try TypingBench()
    defer { bench.stop() }
    let long = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    bench.sendAndHangUp(long)
    #expect(bench.typing.wait(timeout: .now() + 10) == .success)
    #expect(bench.zmx.waitUntilClientLeaves())
    let sent = bench.zmx.messages.value.filter { $0.tag == ZmxMessage.Tag.send }.map(\.payload)
    #expect(sent.allSatisfy { (1...65_536).contains($0.count) }, "\(sent.map(\.count))")
    #expect(sent.reduce(Data(), +) == long)
  }

  @Test(.timeLimit(.minutes(1)))
  func whatTheSessionPrintsIsTakenAndThrownAway() throws {
    let printed = ZmxMessage(tag: ZmxMessage.Tag.output, payload: Data(repeating: 0x41, count: 99_999)).encoded()
    let bench = try TypingBench(
      input: Data("x".utf8), printing: (0..<40).reduce(Data()) { all, _ in all + printed })
    defer { bench.stop() }
    bench.hangUp()
    #expect(bench.typing.wait(timeout: .now() + 20) == .success)
    #expect(bench.zmx.messages.value.first == ZmxMessage(tag: ZmxMessage.Tag.send, payload: Data("x".utf8)))
    #expect(bench.shown() == Self.opened)
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingIsReadFromADeviceThatCannotBeToldTheSessionIsOpen() throws {
    let bench = try TypingBench(input: Data("x".utf8), isListening: false)
    defer { bench.stop() }
    #expect(bench.typing.wait(timeout: .now() + 10) == .success)
    #expect(bench.zmx.waitUntilClientLeaves())
    #expect(bench.zmx.wasReached.value)
    #expect(bench.zmx.tags.value.isEmpty)
    #expect(bench.unread() == Data("x".utf8))
  }
}

/// A typing session between two pipes and a zmx that only records.
nonisolated private final class TypingBench {
  let zmx: RecordingZmxServer
  let typing = DispatchSemaphore(value: 0)
  private let folder: String
  private var input: [Int32] = [0, 0]
  private var output: [Int32] = [0, 0]

  init(input typed: Data = Data(), printing printed: Data = Data(), isListening: Bool = true) throws {
    folder = "/tmp/kgt-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    zmx = try RecordingZmxServer(path: folder + "/s", printing: printed)
    try #require(pipe(&input) == 0 && pipe(&output) == 0)
    _ = fcntl(output[1], F_SETNOSIGPIPE, 1)
    _ = fcntl(input[1], F_SETNOSIGPIPE, 1)
    if !isListening {
      close(output[0])
      output[0] = -1
    }
    Self.write(typed, to: input[1])
    let (socketPath, reading, writing, typing) = (folder + "/s", input[0], output[1], typing)
    Thread.detachNewThread {
      var session = try? DeviceSessionTyping(socketPath: socketPath, input: reading, output: writing)
      session?.run()
      close(writing)
      typing.signal()
    }
  }

  func sendAndHangUp(_ data: Data) {
    let keyboard = input[1]
    input[1] = -1
    Thread.detachNewThread {
      Self.write(data, to: keyboard)
      close(keyboard)
    }
  }

  func hangUp() {
    close(input[1])
    input[1] = -1
  }

  func shown() -> Data { everything(in: output[0]) }

  func unread() -> Data {
    hangUp()
    return everything(in: input[0])
  }

  func stop() {
    for descriptor in [input[0], input[1], output[0]] where descriptor >= 0 { close(descriptor) }
    try? FileManager.default.removeItem(atPath: folder)
  }

  private static func write(_ data: Data, to descriptor: Int32) {
    var rest = data[...]
    while !rest.isEmpty {
      let count = rest.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
      guard count > 0 else { return }
      rest = rest.dropFirst(count)
    }
  }

  private func everything(in descriptor: Int32) -> Data {
    var all = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
      guard count > 0 else { return all }
      all.append(contentsOf: chunk.prefix(count))
    }
  }
}
