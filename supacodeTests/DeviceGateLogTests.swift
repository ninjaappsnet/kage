import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateLogTests {
  @Test(.timeLimit(.minutes(2)))
  func everyConnectionActionAndRefusalIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice(name: "Ada's iPhone")
    let start = Date()
    _ = try await host.gate("kage1 snapshot", as: device, .view)
    _ = try await host.gate("kage1 pull-request \(DeviceGateHost.encodedWorktreeID) 1 merge", as: device, .view)
    _ = try await host.gate("cat /etc/passwd", as: device, .typing)
    _ = try await host.gate(nil, as: device, .typing)
    _ = try await host.gate(
      "kage1 tab-start \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.tabID)", as: device, .typing)
    _ = try await host.gate("kage1 watch \(DeviceGateHost.unlistedSession)", as: device, .view)
    let entries = try host.logEntries()
    #expect(
      entries.map(\.event) == [
        .connected, .action, .connected, .refused, .connected, .refused, .connected, .refused, .connected, .action,
        .connected, .refused,
      ])
    #expect(entries.allSatisfy { $0.device == "Ada's iPhone" && $0.from == "100.64.0.9" })
    #expect(
      entries.map(\.access) == [
        "view", "view", "view", "view", "typing", "typing", "typing", "typing", "typing", "typing", "view", "view",
      ])
    #expect(
      entries.map(\.action) == [
        nil, "snapshot", nil, "pull-request", nil, nil, nil, nil, nil, "tab-start", nil, "watch",
      ])
    #expect(entries.compactMap(\.reason) == ["needsTypingKey", "unknownAction", "noCommand", "unknownTarget"])
    #expect(entries[9].target == DeviceGateHost.worktreeID)
    for entry in entries {
      let time = try Date(entry.time, strategy: .iso8601)
      #expect(abs(time.timeIntervalSince(start)) < 120)
    }
    let mode =
      try FileManager.default.attributesOfItem(
        atPath: host.paths.log.path(percentEncoded: false))[.posixPermissions] as? Int
    #expect(mode == 0o600)
  }

  @Test(.timeLimit(.minutes(2)))
  func aRemovedDeviceIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try DeviceRegistry(paths: host.paths).remove(device.id)
    let run = try await host.gate("kage1 snapshot", as: device, .view)
    #expect(run.status == 77)
    #expect(try host.logEntries().last?.reason == "unknownDevice")
    #expect(try host.logEntries().last?.deviceID == device.id.uuidString.lowercased())
  }

  @Test(.timeLimit(.minutes(2)))
  func theLogNeverHoldsWhatWasTypedShownOrRead() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let project = host.root.appending(path: "project")
    try Data("FILE-SECRET".utf8).write(to: project.appending(path: "a.txt"))
    let path = project.appending(path: "a.txt").path(percentEncoded: false)
    let read = try RemoteFileWire.encodeLine(RemoteFileRequest.read(id: 1, path: path, maxBytes: 100))
    let outside = try RemoteFileWire.encodeLine(RemoteFileRequest.read(id: 2, path: "/etc/passwd", maxBytes: 9999))
    let run = try await host.gate(
      "kage1 files", as: device, .view, input: read + Data("\n".utf8) + outside + Data("\n".utf8))
    #expect(run.output.contains(Data("FILE-SECRET".utf8).base64EncodedString()))
    _ = try await host.gate("echo TYPED-SECRET", as: device, .typing)
    _ = try await host.gate("kage1 TYPED-SECRET", as: device, .typing)
    _ = try await host.gate("kage1 snapshot", as: device, .view)
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data("IMAGE-SECRET".utf8)
    let image = try await host.gate("kage1 image png", as: device, .typing, input: png)
    try? FileManager.default.removeItem(
      atPath: image.output.trimmingCharacters(in: .whitespacesAndNewlines))

    let log = try host.logText()
    #expect(log.contains("files read"))
    #expect(try host.logEntries().contains { $0.action == "files read" && $0.target == path })
    #expect(try host.logEntries().contains { $0.action == "files read" && $0.event == .refused })
    for secret in ["SECRET", Data("FILE-SECRET".utf8).base64EncodedString(), "machineName", "passwd"] {
      #expect(!log.contains(secret), "\(secret)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingRunsWhenTheLogCannotBeWritten() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try FileManager.default.createDirectory(at: host.paths.log, withIntermediateDirectories: true)
    let run = try await host.gate(
      "kage1 pull-request \(DeviceGateHost.encodedWorktreeID) 1 merge", as: device, .typing)
    #expect(run.status == 77)
    #expect(host.queries.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttemptWhileKageIsNotRunningIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let gone = host.root.appending(path: "gone/pid-1").path(percentEncoded: false)
    let run = try await host.gate(
      "kage1 snapshot", as: device, .view, extra: ["SUPACODE_SOCKET_PATH": gone])
    #expect(run.status == 69)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "kageNotRunning")
    #expect(last?.action == "snapshot")
  }

  @Test(.timeLimit(.minutes(2)))
  func watchingASessionLogsNothingItShows() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    _ = try await host.zmx("send", DeviceGateHost.session, "SCREEN-SECRET\r")
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let watch = try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", "view"],
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 watch \(DeviceGateHost.session)"]))
    defer { watch.stop() }
    #expect(await watch.waits(for: "SCREEN-SECRET"))
    try watch.closeInput()
    _ = await watch.exitStatus()
    #expect(try host.logEntries().last?.action == "watch")
    #expect(!(try host.logText()).contains("SCREEN-SECRET"))
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttemptKageCannotAnswerIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    host.answersSnapshot.setValue(false)
    let run = try await host.gate(
      "kage1 pull-request \(DeviceGateHost.encodedWorktreeID) 1 merge", as: device, .typing)
    #expect(run.status == 69)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "kageUnreadable")
    #expect(last?.action == "pull-request")
    #expect(host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func attachingWithoutATerminalIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 attach \(DeviceGateHost.session)", as: device, .typing)
    #expect(run.status == 77)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "needsTerminal")
    #expect(last?.action == "attach")
  }

  @Test(.timeLimit(.minutes(2)))
  func watchingASessionThatIsGoneIsRefusedAndLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 watch \(DeviceGateHost.session)", as: device, .view)
    #expect(run.status == 77)
    let entries = try host.logEntries()
    #expect(!entries.contains { $0.event == .action })
    #expect(entries.last?.event == .refused)
    #expect(entries.last?.reason == "unknownTarget")
    #expect(entries.last?.action == "watch")
  }

  @Test(.timeLimit(.minutes(2)))
  func anImageTheMacRefusesIsLogged() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let header = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let large = try await host.gate(
      "kage1 image png", as: device, .typing, input: header + Data(count: DeviceImageInbox.largestImage))
    #expect(large.status == 77)
    #expect(try host.logEntries().last?.reason == "imageTooLarge")
    let text = try await host.gate("kage1 image png", as: device, .typing, input: Data("text".utf8))
    #expect(text.status == 77)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "notAnImage")
    #expect(last?.action == "image")
  }

  @Test(.timeLimit(.minutes(2)))
  func anActionKageRefusesIsLoggedAsFailed() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    host.acceptsCommands.setValue(false)
    let run = try await host.gate(
      "kage1 tab-new \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.newTabID)", as: device, .typing)
    #expect(run.status != 0)
    let entries = try host.logEntries()
    #expect(entries.dropLast().last?.event == .action)
    #expect(entries.last?.event == .refused)
    #expect(entries.last?.reason == "failed")
    #expect(entries.last?.action == "tab-new")
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttachZmxCannotStartIsLoggedAsFailed() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let installed = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let copy = try await SignedPrograms.shared.copy(of: installed)
    let besideTheCopy = copy.deletingLastPathComponent().deletingLastPathComponent().appending(path: "zmx/zmx")
    try #require(!FileManager.default.fileExists(atPath: besideTheCopy.path(percentEncoded: false)))
    let gate = [
      copy.path(percentEncoded: false), "host", "gate", "--device", device.id.uuidString, "--access", "typing",
    ]
    let run = try await host.run(
      URL(filePath: "/usr/bin/script"), ["-q", "/dev/null"] + gate,
      extra: ["SSH_ORIGINAL_COMMAND": "kage1 attach \(DeviceGateHost.session)"])
    #expect(run.status != 0)
    let entries = try host.logEntries()
    #expect(entries.last?.event == .refused, "\(entries)")
    #expect(entries.last?.reason == "failed")
    #expect(entries.last?.action == "attach")
  }

  @Test(.timeLimit(.minutes(2)))
  func aConnectionThatCannotBeRecordedIsLoggedUnderTheDevicesName() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice(name: "Named Phone")
    let folder = host.paths.connections(device.id)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: folder)
    let run = try await host.gate("kage1 snapshot", as: device, .view)
    #expect(run.status == 77)
    let last = try host.logEntries().last
    #expect(last?.reason == "connectionNotRecorded")
    #expect(last?.device == "Named Phone")
  }
}
