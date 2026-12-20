import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

nonisolated struct DevSandboxHomeTests {
  private static let script = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "scripts/dev-sandbox-app.sh")

  private static let homeProbe = """
    ObjC.import('Foundation');
    function run() {
      const files = $.NSFileManager.defaultManager;
      const directories = [5, 13, 14].map(kind => $.NSSearchPathForDirectoriesInDomains(kind, 1, true).js[0]);
      return [files.homeDirectoryForCurrentUser.path, $.NSHomeDirectory(), $('~/.kage').stringByExpandingTildeInPath]
        .concat(directories).map(ObjC.unwrap).join('\\n');
    }
    """

  private struct Sandbox {
    let base: URL
    var directory: URL { base.appending(path: "sandbox") }
    var realHome: URL { base.appending(path: "real-home") }

    static func make() throws -> Self {
      let base = URL(filePath: "/private/tmp/kage-sandbox-tests-\(UUID().uuidString)")
      let sandbox = Self(base: base)
      let config = sandbox.realHome.appending(path: ".config/kage")
      try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
      for name in ["remote-hosts.json", "repos.json", "routes.json"] {
        try Data("{\"owner\":\"real\"}".utf8).write(to: config.appending(path: name))
      }
      return sandbox
    }

    func remove() {
      try? FileManager.default.removeItem(at: base)
    }
  }

  private static func output(
    of executable: String, _ arguments: [String], environment: [String: String]
  ) async throws -> String {
    let result = try await RemotePasteProcess.run(
      executableURL: URL(filePath: "/usr/bin/env"),
      arguments: ["-i"] + environment.map { "\($0.key)=\($0.value)" } + [executable] + arguments,
      input: Data()
    )
    let output = String(bytes: result.stdout, encoding: .utf8) ?? ""
    try #require(result.status == 0, "\(output)\(String(bytes: result.stderr, encoding: .utf8) ?? "")")
    return output
  }

  private static func scriptEnvironment(for sandbox: Sandbox) -> [String: String] {
    ["PATH": "/usr/bin:/bin", "HOME": sandbox.realHome.path, "KAGE_SANDBOX_DIR": sandbox.directory.path]
  }

  private static func runScript(
    _ command: String, in sandbox: Sandbox, extra: [String: String] = [:]
  ) async throws -> String {
    try await output(
      of: "/bin/bash", [script.path, command], environment: scriptEnvironment(for: sandbox).merging(extra) { $1 })
  }

  private static func launchEnvironment(in sandbox: Sandbox) async throws -> [String: String] {
    let lines = try await runScript("env", in: sandbox).split(separator: "\n")
    return Dictionary(
      uniqueKeysWithValues: lines.compactMap { line in
        line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) }
      })
  }

  @Test func everyHomeLookupOfASandboxResolvesInsideIt() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let environment = try await Self.launchEnvironment(in: sandbox)
    let home = URL(filePath: try #require(environment["HOME"])).resolvingSymlinksInPath().path
    #expect(home.hasPrefix(sandbox.directory.resolvingSymlinksInPath().path))

    let found = try await Self.output(
      of: "/usr/bin/osascript", ["-l", "JavaScript", "-e", Self.homeProbe],
      environment: environment.merging(["PATH": "/usr/bin:/bin"]) { $1 }
    ).split(separator: "\n").map(String.init)

    #expect(found.count == 6)
    for path in found {
      #expect(URL(filePath: path).resolvingSymlinksInPath().path.hasPrefix(home), "resolved to \(path)")
    }
  }

  @Test func everyPathTheSandboxIsLaunchedWithIsItsOwn() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let environment = try await Self.launchEnvironment(in: sandbox)
    #expect(environment.count >= 4)
    for (key, value) in environment {
      #expect(value.hasPrefix(sandbox.directory.path), "\(key) is \(value)")
    }
  }

  @Test func aSandboxInheritsNothingFromTheShellThatLaunchesIt() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let tools = sandbox.base.appending(path: "tools")
    let launched = sandbox.base.appending(path: "launched.txt")
    try Self.writeTool("open", "/usr/bin/env > '\(launched.path)'", in: tools)
    let binaries = sandbox.directory.appending(path: "Kage Sandbox.app/Contents/MacOS")
    try Self.writeTool("ps", "if [ -f '\(launched.path)' ]; then echo '1 \(binaries.path)/Kage'; fi", in: tools)
    try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
    try Data().write(to: binaries.appending(path: "Kage.debug.dylib"))

    _ = try await Self.runScript(
      "launch", in: sandbox,
      extra: [
        "PATH": "\(tools.path):/usr/bin:/bin", "USER": "someone", "ZMX_SESSION": "supa-real",
        "SUPACODE_SOCKET_PATH": "/tmp/real-kage", "CLAUDE_CONFIG_DIR": "/Users/someone/.kage/claude-accounts/work",
      ])

    let inherited = try String(contentsOf: launched, encoding: .utf8)
      .split(separator: "\n").compactMap { $0.split(separator: "=").first.map(String.init) }
    #expect(inherited.contains("USER"))
    #expect(
      Set(inherited).isSubset(of: [
        "PATH", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "PWD", "SHLVL", "_", "__CF_USER_TEXT_ENCODING",
      ]), "inherited \(inherited)")
  }

  /// What `launch` hands to `open`.
  private static func launchArguments(in sandbox: Sandbox) async throws -> [String] {
    let tools = sandbox.base.appending(path: "tools")
    let launched = sandbox.base.appending(path: "launched.txt")
    try Self.writeTool("open", "printf '%s\\n' \"$@\" > '\(launched.path)'", in: tools)
    let binaries = sandbox.directory.appending(path: "Kage Sandbox.app/Contents/MacOS")
    try Self.writeTool("ps", "if [ -f '\(launched.path)' ]; then echo '1 \(binaries.path)/Kage'; fi", in: tools)
    try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
    try Data().write(to: binaries.appending(path: "Kage.debug.dylib"))

    _ = try await Self.runScript("launch", in: sandbox, extra: ["PATH": "\(tools.path):/usr/bin:/bin"])

    return try String(contentsOf: launched, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  @Test func aSandboxIsLaunchedWithSparklesChecksOff() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let arguments = try await Self.launchArguments(in: sandbox)
    #expect(arguments.suffix(3) == ["--args", "-SUEnableAutomaticChecks", "NO"], "launched with \(arguments)")
  }

  @Test func aSandboxIsLaunchedWithItsOwnHome() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let arguments = try await Self.launchArguments(in: sandbox)
    let passed = Set(zip(arguments, arguments.dropFirst()).filter { $0.0 == "--env" }.map(\.1))

    let environment = try await Self.launchEnvironment(in: sandbox)
    for key in ["HOME", "CFFIXED_USER_HOME", "KAGE_SANDBOX_HOME", "XDG_CONFIG_HOME", "ZMX_DIR"] {
      let value = try #require(environment[key])
      #expect(passed.contains("\(key)=\(value)"), "\(key) is not handed to the app")
    }
    #expect(passed == Set(environment.map { "\($0.key)=\($0.value)" }))
  }

  /// The guard exits its process, so what can be checked is where the app calls it.
  @Test func theAppChecksItsHomeBeforeItDoesAnythingElse() throws {
    let app = Self.script.deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "supacode/App/supacodeApp.swift")
    let source = try String(contentsOf: app, encoding: .utf8)
    let start = try #require(source.firstRange(of: "@MainActor init() {"))
    let firstStatement = source[start.upperBound...].split(separator: "\n").first
    #expect(firstStatement?.trimmingCharacters(in: .whitespaces) == "DevSandboxHome.exitUnlessIsolated()")
  }

  @Test func aSandboxsSettingsNeverAskForUpdates() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let config = sandbox.directory.appending(path: "home/.config/kage/config.json")
    func settings() throws -> GlobalSettings {
      try JSONDecoder().decode(GlobalSettings.self, from: Data(contentsOf: config))
    }
    _ = try await Self.runScript("seed", in: sandbox)
    let isSeeded = FileManager.default.fileExists(atPath: config.path)
    try #require(isSeeded, "a new sandbox has no settings, so it checks by default")
    #expect(try !settings().updatesAutomaticallyCheckForUpdates)
    #expect(try settings().appearanceMode == GlobalSettings.default.appearanceMode)

    var changed = GlobalSettings.default
    changed.updatesAutomaticallyCheckForUpdates = true
    changed.moveNotifiedWorktreeToTop.toggle()
    try JSONEncoder().encode(changed).write(to: config)
    _ = try await Self.runScript("seed", in: sandbox)
    changed.updatesAutomaticallyCheckForUpdates = false
    #expect(try settings() == changed)
  }

  @Test func aSandboxTerminalKeepsItsHomeAfterLoginResetsIt() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    _ = try await Self.runScript("seed", in: sandbox)
    var environment = try await Self.launchEnvironment(in: sandbox)
    let home = try #require(environment["HOME"])
    environment["HOME"] = sandbox.realHome.path

    let shellHome = try await Self.output(
      of: "/bin/bash", ["--noprofile", "--norc", "-c", "exec -l /bin/sh -c 'echo $HOME'"], environment: environment)

    #expect(shellHome.trimmingCharacters(in: .whitespacesAndNewlines) == home)
    #expect(FileManager.default.fileExists(atPath: "\(home)/.zshrc"))
  }

  private static func waiting(for path: String) -> String {
    "for _ in $(seq 1 300); do [ -f \"\(path)\" ] && exit 0; sleep 0.1; done; echo \"no \(path)\" >&2; exit 1"
  }

  private static func writeTool(_ name: String, _ body: String, in directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let tool = directory.appending(path: name)
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: tool)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
  }

  @Test func aNewSandboxTakesNothingFromTheRealHome() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    _ = try await Self.runScript("seed", in: sandbox)

    let config = sandbox.directory.appending(path: "home/.config/kage")
    #expect(FileManager.default.fileExists(atPath: config.appending(path: ".relocated").path))
    for name in ["remote-hosts.json", "repos.json", "routes.json"] {
      #expect(!FileManager.default.fileExists(atPath: config.appending(path: name).path), "\(name) was copied")
    }
  }

  @Test func hostsAndRepositoriesAreCopiedOnlyFromAFolderNamedByTheCaller() async throws {
    let sandbox = try Sandbox.make()
    defer { sandbox.remove() }
    let source = sandbox.realHome.appending(path: ".config/kage")
    _ = try await Self.runScript("seed", in: sandbox, extra: ["KAGE_SANDBOX_SEED": source.path])

    let hosts = sandbox.directory.appending(path: "home/.config/kage/remote-hosts.json")
    #expect(try String(contentsOf: hosts, encoding: .utf8) == "{\"owner\":\"real\"}")
  }

  @Test func aSandboxWhoseHomeIsNotItsOwnRefusesToRun() {
    let own = URL(filePath: "/private/tmp/kage-box/home")
    let real = URL(filePath: "/Users/someone")
    let environment = [DevSandboxHome.homeEnvironmentKey: own.path]
    let sandboxID = DevSandboxHome.bundleIdentifier

    #expect(DevSandboxHome.problem(environment: environment, bundleIdentifier: sandboxID, home: own) == nil)
    #expect(DevSandboxHome.problem(environment: environment, bundleIdentifier: sandboxID, home: real) != nil)
    #expect(DevSandboxHome.problem(environment: [:], bundleIdentifier: sandboxID, home: real) != nil)
    #expect(DevSandboxHome.problem(environment: environment, bundleIdentifier: "other", home: real) != nil)
  }

  @Test func anInstalledKageIsNotHeldBack() {
    #expect(
      DevSandboxHome.problem(
        environment: [:], bundleIdentifier: "net.ninjaapps.kage", home: URL(filePath: "/Users/someone")) == nil)
  }
}

extension DevSandboxHomeTests {
  private static let ownDomain = "net.ninjaapps.kage.devsandbox"

  private struct Mac {
    let sandbox: Sandbox
    var tools: URL { sandbox.base.appending(path: "tools") }
    var processes: URL { sandbox.base.appending(path: "processes") }
    var defaultsCalls: URL { sandbox.base.appending(path: "defaults-calls") }
    var library: URL { sandbox.realHome.appending(path: "Library") }
    var ownPreferences: URL { library.appending(path: "Preferences/\(ownDomain).plist") }
    var ownExecutable: String { executable(in: sandbox.directory) }

    static func make() throws -> Self {
      let mac = Self(sandbox: try Sandbox.make())
      try Data().write(to: mac.processes)
      try Data().write(to: mac.defaultsCalls)
      try writeTool("defaults", "echo \"$@\" >> '\(mac.defaultsCalls.path)'", in: mac.tools)
      try writeTool(
        "ps",
        """
        while read -r id path; do
          if kill -0 "$id" 2>/dev/null; then echo "$id $path"; fi
        done < '\(mac.processes.path)'
        """, in: mac.tools)
      for name in Self.neighbours + [ownDomain] {
        try mac.put("Preferences/\(name).plist")
      }
      return mac
    }

    static let neighbours = [
      "net.ninjaapps.kage", "net.ninjaapps.kage.debug", "net.ninjaapps.kage.devsandbox2",
      "net.ninjaapps.kage.devsandbox.other", "com.example.app",
    ]

    func executable(in folder: URL) -> String {
      folder.appending(path: "Kage Sandbox.app/Contents/MacOS/Kage").path
    }

    func put(_ path: String) throws {
      let file = library.appending(path: path)
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("kept".utf8).write(to: file)
    }

    func files() throws -> Set<String> {
      Set(try FileManager.default.subpathsOfDirectory(atPath: library.path))
    }

    func installApp() throws {
      try writeTool("zmx", "exit 0", in: sandbox.directory.appending(path: "Kage Sandbox.app/Contents/Resources/zmx"))
    }

    func run(_ command: String, extra: [String: String] = [:]) async throws -> String {
      try await runScript(
        command, in: sandbox, extra: ["PATH": "\(tools.path):/usr/bin:/bin"].merging(extra) { $1 })
    }

    func failure(of command: String) async throws -> String {
      let environment = scriptEnvironment(for: sandbox).merging(["PATH": "\(tools.path):/usr/bin:/bin"]) { $1 }
      let result = try await RemotePasteProcess.run(
        executableURL: URL(filePath: "/usr/bin/env"),
        arguments: ["-i"] + environment.map { "\($0.key)=\($0.value)" } + ["/bin/bash", script.path, command],
        input: Data()
      )
      #expect(result.status == 1)
      return String(bytes: result.stderr, encoding: .utf8) ?? ""
    }

    func calls() throws -> Set<String> {
      Set(try String(contentsOf: defaultsCalls, encoding: .utf8).split(separator: "\n").map(String.init))
    }

    func start(_ executable: String, whenAskedToQuit answer: String) async throws {
      let ready = tools.appending(path: "ready").path
      let loop = "trap '\(answer)' TERM; : > '\(ready)'-$$; while [ -d '\(sandbox.base.path)' ]; do sleep 0.1; done"
      try writeTool("stand-in", loop.replacing("'\(answer)'", with: "\"\(answer)\""), in: tools)
      _ = try await output(
        of: "/bin/sh",
        [
          "-c",
          "'\(tools.path)/stand-in' >/dev/null 2>&1 </dev/null & echo \"$! $1\" >> '\(processes.path)'; "
            + waiting(for: "\(ready)-$!"),
          "sh", executable,
        ], environment: ["PATH": "/usr/bin:/bin"])
    }

    func running() async throws -> [String] {
      try await output(of: tools.appending(path: "ps").path, [], environment: ["PATH": "/usr/bin:/bin"])
        .split(separator: "\n").map { String($0.drop { $0 != " " }.dropFirst()) }
    }
  }

  private static let installedKage = "/Applications/Kage.app/Contents/MacOS/Kage"

  @Test func quittingDeletesThePreferencesMacOSWritesAfterTheSandboxIsGone() async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    try mac.installApp()
    let preferences = mac.ownPreferences.path
    let lastWrite = mac.sandbox.base.appending(path: "last-write").path
    try await mac.start(Self.installedKage, whenAskedToQuit: "exit 0")
    try await mac.start(
      mac.ownExecutable,
      whenAskedToQuit: """
        sleep 0.5; echo late > '\(preferences)'
        (sleep 1; echo later > '\(preferences)'; echo done > '\(lastWrite)') & exit 0
        """)
    #expect(try await mac.running() == [Self.installedKage, mac.ownExecutable])

    _ = try await mac.run("quit")
    _ = try await Self.output(
      of: "/bin/sh", ["-c", Self.waiting(for: lastWrite)], environment: ["PATH": "/usr/bin:/bin"])

    #expect(try await mac.running() == [Self.installedKage])
    #expect(!FileManager.default.fileExists(atPath: preferences))
    #expect(try mac.calls() == ["delete \(Self.ownDomain)"])
  }

  @Test func quittingCleansUpAfterASandboxThatIsAlreadyGone() async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    try mac.installApp()

    _ = try await mac.run("quit")

    #expect(!FileManager.default.fileExists(atPath: mac.ownPreferences.path))
    #expect(try mac.calls() == ["delete \(Self.ownDomain)"])
  }

  @Test(arguments: ["quit", "reset"])
  func onlyTheSandboxsOwnPreferencesCanBeDeleted(command: String) async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    try mac.installApp()
    let before = try mac.files()

    _ = try await mac.run(
      command,
      extra: [
        "BUNDLE_ID": "net.ninjaapps.kage", "PREFERENCES": "\(mac.library.path)/Preferences/net.ninjaapps.kage.plist",
      ])

    #expect(before.subtracting(try mac.files()) == ["Preferences/\(Self.ownDomain).plist"])
    #expect(try mac.calls() == ["delete \(Self.ownDomain)"])
  }

  @Test(arguments: ["quit", "reset"])
  func thePreferencesStayWhileAnotherWorktreesSandboxRuns(command: String) async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    try mac.installApp()
    try mac.put("Caches/\(Self.ownDomain)/Cache.db")
    let other = mac.executable(in: mac.sandbox.base.appending(path: "other worktree"))
    try await mac.start(other, whenAskedToQuit: "exit 0")
    let before = try mac.files()

    let said = try await mac.run(command)

    #expect(try mac.files() == before)
    #expect(try mac.calls().isEmpty)
    #expect(try await mac.running() == [other])
    #expect(said.contains(other) && said.contains(mac.ownPreferences.path), "said \(said)")
  }

  @Test func aSandboxThatDoesNotQuitKeepsItsFiles() async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    try mac.installApp()
    try await mac.start(mac.ownExecutable, whenAskedToQuit: ":")
    let before = try mac.files()

    let said = try await mac.failure(of: "reset")

    #expect(said.contains("still running"), "said \(said)")

    #expect(try mac.files() == before)
    #expect(try mac.calls().isEmpty)
    #expect(FileManager.default.fileExists(atPath: mac.sandbox.directory.path))
  }

  @Test func resettingRemovesWhatOlderSandboxesLeftAndNothingElse() async throws {
    let mac = try Mac.make()
    defer { mac.sandbox.remove() }
    let leftovers = [
      "Caches/\(Self.ownDomain)/Cache.db", "HTTPStorages/\(Self.ownDomain)/httpstorages.sqlite",
      "HTTPStorages/\(Self.ownDomain).binarycookies",
    ]
    for name in Mac.neighbours {
      for path in ["Caches/\(name)/Cache.db", "HTTPStorages/\(name)/a.sqlite", "HTTPStorages/\(name).binarycookies"] {
        try mac.put(path)
      }
    }
    let kept = try mac.files().subtracting(["Preferences/\(Self.ownDomain).plist"])
    for path in leftovers { try mac.put(path) }

    _ = try await mac.run("reset")

    #expect(try mac.files() == kept)
  }
}
