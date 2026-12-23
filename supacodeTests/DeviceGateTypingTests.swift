import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateTypingTests {
  private static let worktree = DeviceGateHost.encodedWorktreeID

  @Test(.timeLimit(.minutes(2)))
  func startsAndClosesATab() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    for (command, action) in [("tab-start", "start"), ("tab-close", "close")] {
      let run = try await host.gate(
        "kage1 \(command) \(Self.worktree) \(DeviceGateHost.secondTabID)", as: device, .typing)
      #expect(run.status == 0, "\(run.error)")
      let query = host.queries.value.last
      #expect(query?["resource"] == "host-tab")
      #expect(query?["action"] == action)
      #expect(query?["tabID"] == DeviceGateHost.secondTabID)
      #expect(query?["worktreeID"]?.removingPercentEncoding == DeviceGateHost.worktreeID)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func opensATab() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let shell = try await host.gate(
      "kage1 tab-new \(Self.worktree) \(DeviceGateHost.newTabID)", as: device, .typing)
    #expect(shell.status == 0, "\(shell.error)")
    let claude = try await host.gate(
      "kage1 tab-new \(Self.worktree) \(DeviceGateHost.newTabID) claude", as: device, .typing)
    #expect(claude.status == 0, "\(claude.error)")
    let account = try await host.gate(
      "kage1 tab-new \(Self.worktree) \(DeviceGateHost.newTabID) claude work", as: device, .typing)
    #expect(account.status == 0, "\(account.error)")
    let urls = host.commands.value.map(\.absoluteString)
    #expect(urls.count == 3)
    #expect(urls.allSatisfy { $0.contains(DeviceGateHost.newTabID) })
    #expect(urls.first?.contains("input=") == false)
    #expect(urls.dropFirst().allSatisfy { $0.contains("input=claude") })
    #expect(host.queries.value.last?["accountID"] == "work")
  }

  @Test(.timeLimit(.minutes(2)))
  func marksNotificationsReadAndActsOnAPullRequest() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let read = try await host.gate(
      "kage1 notifications-read \(Self.worktree) \(DeviceGateHost.notificationID)", as: device, .typing)
    #expect(read.status == 0, "\(read.error)")
    #expect(host.queries.value.last?["resource"] == "host-notifications")
    #expect(host.queries.value.last?["action"] == "read")
    #expect(host.queries.value.last?["notificationID"] == DeviceGateHost.notificationID)
    let all = try await host.gate("kage1 notifications-read \(Self.worktree)", as: device, .typing)
    #expect(all.status == 0, "\(all.error)")
    #expect(host.queries.value.last?["action"] == "read")
    #expect(host.queries.value.last?["notificationID"] == nil)
    for action in DevicePullRequestAction.allCases {
      let run = try await host.gate("kage1 pull-request \(Self.worktree) 1 \(action.rawValue)", as: device, .typing)
      #expect(run.status == 0, "\(run.error)")
      #expect(host.queries.value.last?["resource"] == "host-pull-request")
      #expect(host.queries.value.last?["action"] == action.rawValue)
      #expect(host.queries.value.last?["number"] == "1", "Kage isn't told which pull request is meant")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func hostPrPassesTheNumberOnlyWhenItIsGivenAndRefusesOneThatIsNone() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let older = try await host.kage(["host", "pr", "merge", "-w", Self.worktree])
    #expect(older.status == 0, "\(older.error)")
    #expect(host.queries.value.last?["action"] == "merge")
    #expect(host.queries.value.last?.keys.contains("number") == false)
    let named = try await host.kage(["host", "pr", "merge", "-w", Self.worktree, "--number", "151"])
    #expect(named.status == 0, "\(named.error)")
    #expect(host.queries.value.last?["number"] == "151")
    let asked = host.queries.value.count
    for number in ["0", "-1", "one"] {
      let run = try await host.kage(["host", "pr", "merge", "-w", Self.worktree, "--number=\(number)"])
      #expect(run.status == 64, "\(number): \(run.error)")
    }
    #expect(host.queries.value.count == asked)
  }

  @Test(.timeLimit(.minutes(2)), arguments: DevicePullRequestAction.allCases)
  func anActionNamingAnotherPullRequestThanTheWorktreesIsRefusedAndLogged(_ action: DevicePullRequestAction)
    async throws
  {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 pull-request \(Self.worktree) 2 \(action.rawValue)", as: device, .typing)
    #expect(run.status == 77)
    #expect(
      run.error.contains("That worktree has another pull request now, so nothing was done."), "\(run.error)")
    #expect(host.queries.value.isEmpty)
    #expect(host.commands.value.isEmpty)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "otherPullRequest")
    #expect(last?.action == "pull-request")
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      "tab-start %2Felsewhere \(DeviceGateHost.tabID)",
      "tab-start \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.newTabID)",
      "tab-close \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.newTabID)",
      "tab-new %2Felsewhere \(DeviceGateHost.newTabID)",
      "tab-new \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.newTabID) claude stranger",
      "notifications-read %2Felsewhere",
      "notifications-read \(DeviceGateHost.encodedWorktreeID) \(DeviceGateHost.tabID)",
      "pull-request %2Felsewhere 1 merge", "pull-request \(DeviceGateHost.encodedOtherWorktreeID) 1 merge",
    ])
  func refusesWhatKageDoesNotList(_ command: String) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 " + command, as: device, .typing)
    #expect(run.status == 77)
    #expect(host.queries.value.isEmpty)
    #expect(host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func attachingNeedsAListedSessionAndATerminal() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate("kage1 attach \(DeviceGateHost.session)", as: device, .typing)
    #expect(run.status == 77)
    let request = DeviceGateRequest.attach(session: DeviceGateHost.unlistedSession)
    let snapshot = try DeviceGateSnapshot.decode(
      String(bytes: JSONEncoder().encode(DeviceGateHost.snapshot(project: "/p")), encoding: .utf8) ?? "")
    #expect(
      DeviceGatePolicy.plan(for: request, access: .typing, snapshot: snapshot) == .failure(.unknownTarget))
  }

  @Test(arguments: [
    String(DeviceGateHost.session.dropLast()), "supa-", "s", "", DeviceGateHost.session + "0",
    DeviceGateHost.session + "/", DeviceGateHost.session.uppercased(), "x" + DeviceGateHost.session,
    String(DeviceGateHost.session.dropFirst()),
  ])
  func aNameLikeAListedSessionsCannotBeAttachedTypedIntoOrFitted(_ name: String) {
    let snapshot = DeviceGateSnapshot(repositories: [
      DeviceGateSnapshot.Repository(
        rootPath: "/p",
        worktrees: [
          DeviceGateSnapshot.Worktree(
            id: "/p", path: "/p", tabs: [DeviceGateSnapshot.Tab(id: "1", zmxSession: DeviceGateHost.session)])
        ])
    ])
    func plan(_ request: DeviceGateRequest) -> Result<DeviceGatePlan, DeviceGateRefusal> {
      DeviceGatePolicy.plan(for: request, access: .typing, snapshot: snapshot)
    }
    let listed = DeviceGateHost.session
    let size = DeviceTerminalSize(rows: 31, columns: 57)
    #expect(plan(.attach(session: listed)) == .success(.attach(session: listed)))
    #expect(plan(.type(session: listed)) == .success(.type(session: listed)))
    #expect(plan(.fit(session: listed, rows: 31, columns: 57)) == .success(.fit(session: listed, size)))
    #expect(plan(.attach(session: name)) == .failure(.unknownTarget))
    #expect(plan(.type(session: name)) == .failure(.unknownTarget))
    #expect(plan(.fit(session: name, rows: 31, columns: 57)) == .failure(.unknownTarget))
  }

  @Test(.timeLimit(.minutes(2)))
  func aRunningSessionKageDoesNotListCannotBeAttached() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession(DeviceGateHost.unlistedSession)
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let attach = try DeviceGateStream(
      URL(filePath: "/usr/bin/script"),
      [
        "-q", "/dev/null", cli.path(percentEncoded: false), "host", "gate", "--device", device.id.uuidString,
        "--access", "typing",
      ],
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 attach \(DeviceGateHost.unlistedSession)"]),
      lifetime: 20)
    defer { attach.stop() }
    #expect(await attach.waits(for: DeviceGateRefusal.unknownTarget.message))
    #expect(await attach.exitStatus() == 77)
    #expect(try await host.sessionExists(DeviceGateHost.unlistedSession))
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["type", "fit"])
  func aRunningSessionKageDoesNotListCannotBeTypedIntoOrFitted(_ verb: String) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession(DeviceGateHost.unlistedSession)
    let size = try await host.terminalSize(DeviceGateHost.unlistedSession)
    let command = "kage1 \(verb) \(DeviceGateHost.unlistedSession)" + (verb == "fit" ? " 31 57" : "")
    let run = try await host.gate(command, as: device, .typing, input: Data("INTRUDER\r".utf8))
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message), "\(run.error)")
    #expect(try host.logEntries().last?.action == verb)
    #expect(try await host.terminalSize(DeviceGateHost.unlistedSession) == size)
    #expect(try await !host.screen(DeviceGateHost.unlistedSession).contains("INTRUDER"))
  }

  @Test(.timeLimit(.minutes(2)))
  func typingThroughATerminalIsRefusedBecauseItWouldChangeTheKeys() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let typing = try DeviceGateTerminal(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", "typing"],
      window: TerminalWindow(rows: 31, columns: 57),
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 type \(DeviceGateHost.session)"]))
    #expect(await typing.waits(for: DeviceGateRefusal.malformed.message))
    #expect(await typing.exitStatus() == 77)
    #expect(try await host.received("", in: keys))
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)))
  func typingIsLoggedWithoutWhatWasTyped() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let run = try await host.gate(
      "kage1 type \(DeviceGateHost.session)", as: device, .typing, input: Data("TYPED-SECRET".utf8))
    #expect(run.status == 0, "\(run.error)")
    #expect(try await host.received("TYPED-SECRET", in: keys))
    let last = try host.logEntries().last
    #expect(last?.event == .action && last?.action == "type" && last?.target == DeviceGateHost.session)
    #expect(try !host.logText().contains("SECRET"))
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)))
  func savesAnImagePrivatelyAndNothingElse() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
    let run = try await host.gate("kage1 image png", as: device, .typing, input: png)
    #expect(run.status == 0, "\(run.error)")
    let path = run.output.trimmingCharacters(in: .whitespacesAndNewlines)
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(path.hasPrefix("/tmp/kage-\(NSUserName())/"))
    #expect(FileManager.default.contents(atPath: path) == png)
    let mode = try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(mode == 0o600)

    let script = try await host.gate("kage1 image png", as: device, .typing, input: Data("#!/bin/sh\nid\n".utf8))
    #expect(script.status == 77)
    #expect(script.output.isEmpty)
  }

  @Test(.timeLimit(.minutes(3)))
  func aPhotoThatStopsArrivingEndsItsGateAndSavesNothing() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let mark = Data(UUID().uuidString.utf8)
    let begin = Date.now
    let gate = try host.openGate("kage1 image png", as: device, .typing, lifetime: 120)
    defer { gate.stop() }
    try gate.send(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + mark)
    let sent = ContinuousClock.now
    let status = await gate.exitStatus()
    let silence = sent.duration(to: .now)
    #expect(silence > .seconds(55) && silence < .seconds(105), "the gate ended after \(silence)")
    #expect(status == 77, "the gate waited until the test ended it")
    #expect(gate.bytes.isEmpty)
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == "imageStoppedArriving")
    #expect(last?.action == "image")
    let folder = URL(filePath: "/tmp/kage-\(NSUserName())")
    let files = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
    let savedMeanwhile = (files ?? []).filter {
      let saved = try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      return saved.map { $0 >= begin } ?? false
    }
    #expect(!savedMeanwhile.contains { (try? Data(contentsOf: $0))?.contains(mark) == true })
  }

  @concurrent
  @Test(.timeLimit(.minutes(1)), .offTheMainThread)
  nonisolated func aPhotoOfWhichNothingArrivesIsGivenUpToo() async throws {
    let base = "/tmp/kg-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: base) }
    let photo = Pipe()
    let inbox = DeviceImageInbox(base: base, longestSilence: .seconds(1))
    #expect(throws: DeviceGateRefusal.imageStoppedArriving) {
      try inbox.save(.png, from: photo.fileHandleForReading)
    }
    withExtendedLifetime(photo) {}
    #expect(try FileManager.default.contentsOfDirectory(atPath: base).isEmpty)
  }

  @concurrent
  @Test(.timeLimit(.minutes(2)), .offTheMainThread)
  nonisolated func aPhotoWithPausesIsSavedWholeHoweverLongItTakes() async throws {
    let base = "/tmp/kg-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: base) }
    let photo = Pipe()
    let sender = Process()
    sender.executableURL = URL(filePath: "/bin/sh")
    sender.arguments = [
      "-c",
      #"""
      printf '\211PNG\r\n\032\n'
      for part in 1 2 3 4; do
        sleep 3
        head -c 100000 /dev/zero | tr '\0' "$part"
      done
      """#,
    ]
    sender.standardOutput = photo
    let start = ContinuousClock.now
    try sender.run()
    let inbox = DeviceImageInbox(base: base, longestSilence: .seconds(10))
    let path = try inbox.save(.png, from: photo.fileHandleForReading)
    #expect(start.duration(to: .now) > inbox.longestSilence)
    let whole = "1234".utf8.reduce(into: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      $0.append(Data(repeating: $1, count: 100_000))
    }
    #expect(FileManager.default.contents(atPath: path) == whole)
  }

  @Test func anImageFolderThatIsALinkIsRefused() throws {
    let base = "/tmp/kg-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: base + "/elsewhere", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: base) }
    let inbox = DeviceImageInbox(base: base)
    try FileManager.default.createSymbolicLink(atPath: inbox.folder, withDestinationPath: base + "/elsewhere")
    let image = URL(filePath: base + "/image")
    try Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: image)
    #expect(throws: DeviceImageInbox.Problem.folder) {
      try inbox.save(.jpg, from: FileHandle(forReadingFrom: image))
    }
  }
}
