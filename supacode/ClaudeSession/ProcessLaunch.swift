import Darwin
import Foundation

/// A process's arguments (argv[0] first) and the environment it was started with.
nonisolated struct ProcessLaunch: Equatable, Sendable {
  var arguments: [String]
  var environment: [String: String]
  var executable = ""

  /// Nil when the process is gone or belongs to another user.
  static func of(_ pid: pid_t) -> ProcessLaunch? {
    guard pid > 0 else { return nil }
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
    return parse(procargs: Array(buffer.prefix(size)))
  }

  /// Layout: argc (Int32), the executable path, NUL padding, argc argument
  /// strings, NUL padding, the environment strings, an empty string, then the
  /// kernel's own `apple[]` strings (not part of the environment).
  static func parse(procargs buffer: [UInt8]) -> ProcessLaunch? {
    guard buffer.count > MemoryLayout<Int32>.size else { return nil }
    let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    guard argc > 0 else { return nil }
    var index = MemoryLayout<Int32>.size
    func skipPadding() {
      while index < buffer.count, buffer[index] == 0 { index += 1 }
    }
    func nextString() -> String? {
      guard index < buffer.count else { return nil }
      let start = index
      while index < buffer.count, buffer[index] != 0 { index += 1 }
      defer { index += 1 }
      // Never "": an empty string ends the environment.
      return String(bytes: buffer[start..<index], encoding: .utf8) ?? "\u{FFFD}"
    }
    guard let executable = nextString() else { return nil }
    skipPadding()
    var arguments: [String] = []
    while arguments.count < argc, let argument = nextString() { arguments.append(argument) }
    guard arguments.count == argc else { return nil }
    skipPadding()
    var entries: [String] = []
    while let entry = nextString(), !entry.isEmpty { entries.append(entry) }
    var environment: [String: String] = [:]
    for entry in entries {
      guard let separator = entry.firstIndex(of: "="), separator != entry.startIndex else { continue }
      environment[String(entry[..<separator])] = String(entry[entry.index(after: separator)...])
    }
    return ProcessLaunch(arguments: arguments, environment: environment, executable: executable)
  }

  /// The arguments after the program when this runs Claude Code (the native
  /// `claude` binary, or `node …/@anthropic-ai/claude-code/cli.js`); nil for any other process.
  var claudeArguments: [String]? {
    guard let program = arguments.first else { return nil }
    if Self.basename(program) == "claude" { return Array(arguments.dropFirst()) }
    return runsClaudePackage ? Array(arguments.dropFirst(2)) : nil
  }

  /// A program chooses argv[0] itself, so this asks what the kernel started too. Claude Code under Node.js names
  /// itself claude there, which empties the arguments behind it.
  var isClaudeCode: Bool {
    switch Self.basename(executable) {
    case "claude": claudeArguments != nil
    case "node", "bun":
      runsClaudePackage || (claudeArguments != nil && arguments.dropFirst().allSatisfy(\.isEmpty))
    default: false
    }
  }

  private var runsClaudePackage: Bool {
    guard let program = arguments.first, arguments.count > 1 else { return false }
    return ["node", "bun"].contains(Self.basename(program)) && arguments[1].contains("/@anthropic-ai/claude-code/")
  }

  private static func basename(_ path: String) -> String {
    path.split(separator: "/").last.map(String.init) ?? path
  }
}
