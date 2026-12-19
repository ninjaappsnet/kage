import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateFitTests {
  private static let macSize = TerminalWindow(rows: 24, columns: 80)
  private static let deviceSize = TerminalWindow(rows: 31, columns: 57)
  private static let fit = "kage1 fit \(DeviceGateHost.session) 31 57"
  private static let tooOld =
    "This session was started by an older Kage, so its size can't be changed from here. "
    + "Close and open the tab again on the Mac."

  @Test(.timeLimit(.minutes(3)))
  func aSessionOpenOnTheMacIsFittedAndTypingThereTakesItsSizeBack() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let mac = try host.openOnTheMac(Self.macSize)
    #expect(await mac.waits(for: "PROGRAM-READY"))
    #expect(try await host.eventually { try await host.terminalSize() == Self.macSize.description })

    let run = try await host.gate(Self.fit, as: device, .typing)
    #expect(run.status == 0, "\(run.error)")
    #expect(run.output.isEmpty)
    #expect(try await host.terminalSize() == Self.deviceSize.description)
    #expect(try await host.received("", in: keys), "fitting typed something")

    try mac.send("m")
    #expect(try await host.received("m", in: keys))
    #expect(try await host.eventually { try await host.terminalSize() == Self.macSize.description })
    let last = try host.logEntries().last
    #expect(last?.event == .action && last?.action == "fit" && last?.target == DeviceGateHost.session)
    mac.stop()
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(3)))
  func aSessionOpenNowhereIsFittedAndTheMacTakesItsSizeWhenItOpensIt() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let typing = try host.openGate("kage1 type \(DeviceGateHost.session)", as: device, .typing)
    #expect(await typing.waits { !typing.bytes.isEmpty })
    for size in [Self.deviceSize, TerminalWindow(rows: 2, columns: 1000)] {
      let run = try await host.gate(
        "kage1 fit \(DeviceGateHost.session) \(size)", as: device, .typing)
      #expect(run.status == 0, "\(run.error)")
      #expect(try await host.terminalSize() == size.description)
      try typing.send(Data("x".utf8))
    }
    #expect(try await host.received("xx", in: keys))
    #expect(try await host.terminalSize() == "2 1000")
    let mac = try host.openOnTheMac(Self.macSize)
    #expect(try await host.eventually { try await host.terminalSize() == Self.macSize.description })
    mac.stop()
    typing.stop()
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionThatNeverGivesTheLeadIsToldNoSize() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let socket = host.root.appending(path: "s").path(percentEncoded: false)
    let older = try RecordingZmxServer(path: socket)
    let refusal = await Task.detached { () -> DeviceGateRefusal? in
      do {
        var fit = try DeviceSessionFit(socketPath: socket, DeviceTerminalSize(rows: 31, columns: 57))
        try fit.run()
        return nil
      } catch {
        return error as? DeviceGateRefusal
      }
    }.value
    #expect(refusal == .sessionTooOld)
    #expect(DeviceGateRefusal.sessionTooOld.message == Self.tooOld)
    let wasReached = older.wasReached.value
    try #require(wasReached)
    #expect(older.waitUntilClientLeaves())
    #expect(older.messages.value == [Self.askForTheLead])
  }

  private nonisolated static let askForTheLead = ZmxMessage(tag: ZmxMessage.Tag.input, payload: Data())
  private nonisolated static let lead = ZmxMessage(tag: ZmxMessage.Tag.resize, payload: Data())
  private nonisolated static let info = ZmxMessage(
    tag: ZmxMessage.Tag.info, payload: Data(count: 8) + Data([0x39, 0x30, 0, 0]))
  private nonisolated static let size = DeviceTerminalSize(rows: 300, columns: 57)
  private nonisolated static let start = ContinuousClock.now

  @Test
  func theSizeIsSentOnlyWithTheLeadAndOnlyOnce() {
    var fitter = DeviceSizeFitter(Self.size, at: Self.start)
    #expect(fitter.start() == [Self.askForTheLead])
    let output = ZmxMessage(tag: ZmxMessage.Tag.output, payload: Data("x".utf8))
    #expect(fitter.receive(output) { _ in Self.size }.isEmpty)
    #expect(fitter.receive(Self.info) { _ in Self.size }.isEmpty)
    #expect(fitter.outcome == nil)
    let resize = ZmxMessage(tag: ZmxMessage.Tag.resize, payload: Data([44, 1, 57, 0, 0, 0, 0, 0]))
    let ask = ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data())
    #expect(fitter.receive(Self.lead) { _ in nil } == [resize, ask])
    #expect(fitter.receive(Self.lead) { _ in nil }.isEmpty)
    #expect(fitter.outcome == nil)
    var asked: [pid_t] = []
    let after = fitter.receive(Self.info) {
      asked.append($0)
      return Self.size
    }
    #expect(after.isEmpty)
    #expect(asked == [12345])
    #expect(fitter.outcome == .fitted)
  }

  @Test(arguments: [nil, DeviceTerminalSize(rows: 24, columns: 80)])
  func aSizeThatIsNotTheOneAskedForIsNoSuccess(_ found: DeviceTerminalSize?) {
    var fitter = DeviceSizeFitter(Self.size, at: Self.start)
    _ = fitter.start()
    _ = fitter.receive(Self.lead) { _ in nil }
    _ = fitter.receive(Self.info) { _ in found }
    #expect(fitter.outcome == .refused(.failed))
  }

  @Test(arguments: [false, true])
  func twoSecondsWithoutAnAnswerAreARefusal(_ hasLead: Bool) {
    var fitter = DeviceSizeFitter(Self.size, at: Self.start)
    _ = fitter.start()
    if hasLead { _ = fitter.receive(Self.lead) { _ in nil } }
    #expect(fitter.deadline == Self.start.advanced(by: .seconds(2)))
    fitter.tick(at: Self.start.advanced(by: .milliseconds(1999)))
    #expect(fitter.outcome == nil)
    fitter.tick(at: Self.start.advanced(by: .seconds(2)))
    #expect(fitter.outcome == .refused(hasLead ? .failed : .sessionTooOld))
  }
}
