import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateViewTests {
  private static let worktree = DeviceGateHost.encodedWorktreeID

  nonisolated static let changes = [
    "attach \(DeviceGateHost.session)", "image png",
    "tab-start \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.tabID)",
    "tab-close \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.tabID)",
    "tab-new \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.newTabID) claude",
    "notifications-read \(DeviceGateHost.encodedWorktreeID)",
    "pull-request \(DeviceGateHost.encodedWorktreeID) merge",
  ]

  @Test(.timeLimit(.minutes(2)), arguments: changes)
  func theViewKeyCannotChangeAnything(_ command: String) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 " + command, as: device, .view)
    #expect(run.status == 77)
    #expect(run.error.contains("This key can only view."))
    #expect(host.queries.value.isEmpty)
    #expect(host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func theViewKeyListsProjects() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 snapshot", as: device, .view)
    #expect(run.status == 0, "\(run.error)")
    #expect(run.output.contains(DeviceGateHost.session))
  }

  @Test(.timeLimit(.minutes(2)))
  func aSessionKageDoesNotListCannotBeWatched() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 watch \(DeviceGateHost.unlistedSession)", as: device, .view)
    #expect(run.status == 77)
  }

  nonisolated static let hostileInputs: [Data] = {
    let typed = Data("INTRUDER\r".utf8)
    let size = Data([20, 0, 30, 0, 0, 0, 0, 0])
    return [
      typed, ZmxMessage(tag: 0, payload: typed).encoded(), ZmxMessage(tag: 2, payload: size).encoded(),
      ZmxMessage(tag: 7, payload: size).encoded(), ZmxMessage(tag: 18, payload: typed).encoded(),
      ZmxMessage(tag: 5, payload: Data()).encoded(),
    ]
  }()

  @Test(.timeLimit(.minutes(2)), arguments: hostileInputs)
  func watchingShowsTheSessionLiveAndIgnoresWhateverIsSent(_ hostile: Data) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let sizeBefore = try await host.terminalSize()

    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let watch = try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", "view"],
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 watch \(DeviceGateHost.session)"]))
    defer { watch.stop() }
    let isShown = await watch.waits(for: "ZMX_TASK_COMPLETED")
    #expect(isShown)
    let size = sizeBefore.split(separator: " ").compactMap { UInt16($0) }.reduce(Data()) { data, value in
      data + withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
    #expect(watch.bytes.range(of: Data([1, 0, 0, 0, 4]) + size) != nil)

    try watch.send(hostile)
    _ = try await host.zmx("send", DeviceGateHost.session, "from-the-mac\r")
    let isLive = await watch.waits(for: "from-the-mac")
    #expect(isLive)
    let screen = try await host.screen()
    #expect(screen.contains("from-the-mac"))
    #expect(!screen.contains("INTRUDER"))
    #expect(try await host.terminalSize() == sizeBefore)

    try watch.closeInput()
    #expect(await watch.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(2)))
  func theViewKeyCannotWriteAFile() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let path = host.root.appending(path: "project/new.txt").path(percentEncoded: false)
    let request = try RemoteFileWire.encodeLine(
      RemoteFileRequest.write(id: 1, path: path, data: Data("x".utf8), expectedMtime: nil))
    let run = try await host.gate("kage1 files", as: device, .view, input: request + Data("\n".utf8))
    #expect(run.output.contains("permission"))
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test(.timeLimit(.minutes(1)))
  func theWatchOnlyAsksZmxForTheScreen() throws {
    let folder = "/tmp/kgw-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let zmx = try RecordingZmxServer(path: folder + "/s")
    var input: [Int32] = [0, 0]
    var output: [Int32] = [0, 0]
    try #require(pipe(&input) == 0 && pipe(&output) == 0)
    let (watchInput, watchOutput, socketPath) = (input[0], output[1], folder + "/s")
    let watched = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      var watch = try? DeviceSessionWatch(socketPath: socketPath, input: watchInput, output: watchOutput)
      watch?.run()
      close(watchOutput)
      watched.signal()
    }
    let hostile =
      Data("INTRUDER\r".utf8) + ZmxMessage(tag: 0, payload: Data("echo typed\r".utf8)).encoded()
      + ZmxMessage(tag: 5, payload: Data()).encoded()
    _ = hostile.withUnsafeBytes { Darwin.write(input[1], $0.baseAddress, $0.count) }
    var shown = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while String(bytes: shown, encoding: .utf8)?.contains("SCREEN") != true {
      let count = chunk.withUnsafeMutableBytes { Darwin.read(output[0], $0.baseAddress, $0.count) }
      guard count > 0 else { break }
      shown.append(contentsOf: chunk.prefix(count))
    }
    close(input[1])
    #expect(watched.wait(timeout: .now() + 10) == .success)
    #expect(zmx.waitUntilClientLeaves())
    close(input[0])
    close(output[0])
    #expect(String(bytes: shown, encoding: .utf8)?.contains("SCREEN") == true)
    #expect(zmx.tags.value.contains(ZmxMessage.Tag.capture))
    #expect(
      Set(zmx.tags.value).isSubset(of: [ZmxMessage.Tag.info, ZmxMessage.Tag.capture, ZmxMessage.Tag.history]),
      "\(zmx.tags.value)")
  }
}
