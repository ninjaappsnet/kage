import ComposableArchitecture
import CustomDump
import DependenciesTestSupport
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// On the Mac the descriptions are in Kage's memory only.
@MainActor
@Suite(.serialized)
struct SubagentsLeaveNoTraceTests {
  private let secret = "kagesubagent\(UUID().uuidString.prefix(8))"
  private let message = "kagemessage\(UUID().uuidString.prefix(8))"

  private var reports: [ProgramStatusReport] {
    [
      .claude(.idle), .claude(.working, nil, message), .subagent("a", secret),
      ProgramStatusReport(state: .working, id: "b", app: "claude-code", title: secret, message: message),
    ]
  }

  private func isFree(_ text: String) -> Bool { !text.contains(secret) && !text.contains(message) }

  @Test(.dependencies, .timeLimit(.minutes(2)), arguments: SubagentMac.Way.allCases)
  func nothingIsWrittenOutOrLogged(_ way: SubagentMac.Way) async throws {
    let start = Date()
    let written = try await StandardOutput.written {
      let mac = await SubagentMac()
      for report in reports {
        mac.say(report, on: way)
        await mac.hear(1)
      }
      let told = try await mac.snapshot(DeviceSubagents.question)
      let filesWithThem = try Self.temporaryFiles(since: start).filter { !isFree($0) }.count
      #expect(told.contains(secret))
      #expect(filesWithThem == 0)
      SupaLogger("NoTrace").info("the end")
    }
    #expect(written.contains("the end"))
    #expect(isFree(written))
    let logged = try await CommandLeavesNoTraceTests.logged(since: start)
    #expect(logged.allSatisfy(isFree))
  }

  /// The texts written since then into the folder Kage uses for temporary files.
  private static func temporaryFiles(since start: Date) throws -> [String] {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
    return try FileManager.default.contentsOfDirectory(
      at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: Array(keys)
    ).compactMap { file in
      guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
        let changed = values.contentModificationDate, changed >= start
      else { return nil }
      return try? String(contentsOf: file, encoding: .utf8)
    }
  }

  @Test(.dependencies, .timeLimit(.minutes(2))) func aFullEventBufferLogsNoWordOfAReport() async throws {
    let written = try await StandardOutput.written {
      let mac = await SubagentMac(eventBufferCap: 2)
      for report in reports + reports { mac.say(report) }
    }
    #expect(written.contains("Terminal event buffer full (cap 2)"))
    #expect(written.contains("programStatusReceived"))
    #expect(isFree(written))
  }

  @Test(.dependencies, .timeLimit(.minutes(2))) func nothingIsKeptOverARestart() async throws {
    let mac = await SubagentMac()
    for report in reports { await mac.sayAndHear(report) }
    let kept = mac.store.withState { $0.agentPresence.agentsBySurface() }
    #expect(kept[mac.surface]?.count == 1)
    let json = try #require(String(bytes: JSONEncoder().encode(kept), encoding: .utf8))
    #expect(isFree(json))
    await mac.clock.advance(by: .seconds(2))
    await Task.megaYield()
    var settings = ""
    for (_, value) in mac.settings.dictionaryRepresentation() {
      settings += (value as? Data).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\(value)"
    }
    #expect(settings.contains(mac.surface.uuidString), "the layout was saved")
    #expect(isFree(settings))
  }

  @Test func printingKagesStateShowsOnlyHowManyThereAre() {
    var kage = SubagentKage()
    let before = kage.state
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", secret))
    #expect(kage.list == [secret])
    var dumped = ""
    dump(kage.state, to: &dumped)
    for text in [dumped, "\(kage.state)", String(reflecting: kage.state), diff(before, kage.state) ?? ""] {
      #expect(text.contains("count: 1"), "\(text)")
      #expect(isFree(text))
    }
  }

  @Test(.dependencies, .timeLimit(.minutes(2))) func theAnalyticsClientIsHandedNothing() async {
    let mac = await SubagentMac()
    mac.captured.setValue([])
    for report in reports + [.subagentCleared("a"), .claude(.done)] { await mac.sayAndHear(report) }
    #expect(mac.captured.value == [])
  }

  @Test func noCrashReporterIsStarted() throws {
    let setup = try Self.source("supacode/App/AppCrashReporting.swift")
    #expect(setup.contains("static func setup(settings: GlobalSettings, infoDictionary: [String: Any]) {}"))
    let reporters = /(?i)(sentry|crashlytics|bugsnag|crashreporter|datadog|kscrash)/
    let linked = try Self.source("Project.swift").matches(of: /\.external\(name: "(\w+)"/).map { String($0.1) }
    #expect(linked.contains("PostHog"))
    #expect(linked.allSatisfy { $0.firstMatch(of: reporters) == nil }, "\(linked)")
    let handlers = /import (Sentry|FirebaseCrashlytics|MetricKit|CrashReporter)|NSSetUncaughtExceptionHandler/
    for folder in ["supacode", "supacode-cli", "SupacodeSettingsShared", "SupacodeSettingsFeature"] {
      let files =
        FileManager.default.enumerator(
          at: KageSources.root.appending(path: folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
        ?? []
      let sources = files.filter { $0.pathExtension == "swift" }
      #expect(!sources.isEmpty, "\(folder)")
      for source in sources {
        #expect(try String(contentsOf: source, encoding: .utf8).firstMatch(of: handlers) == nil, "\(source.path)")
      }
    }
  }

  @Test func whatKeepsThemNeitherLogsNorWrites() throws {
    for file in [
      "supacode/ClaudeSession/ClaudeSubagents.swift", "supacode/ClaudeSession/DeviceSubagents.swift",
      "supacode/Features/AgentPresence/Reducer/AgentPresenceFeature+Subagents.swift",
    ] {
      let text = try Self.source(file)
      for token in [
        "Logger", "print(", "NSLog", "os_log", "UserDefaults", "@Shared", "write(", "FileManager", "Pasteboard",
        "static var", "Notification", "fatalError", "precondition", "assert", "capture(",
      ] {
        #expect(!text.contains(token), "\(file) has \(token)")
      }
    }
  }

  private static func source(_ path: String) throws -> String {
    try String(contentsOf: KageSources.root.appending(path: path), encoding: .utf8)
  }
}
