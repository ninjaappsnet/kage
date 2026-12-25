import ConcurrencyExtras
import Foundation
import SupacodeSettingsShared

@testable import supacode

/// Plays `claude mcp` over made-up account folders. No program is started, and main's servers are in the made-up
/// home too.
nonisolated final class StandInClaudeShell: Sendable {
  enum Answer: Sendable {
    case takes
    /// The account refuses that command, or all of them for nil, although a trial takes it.
    case accountRefuses(String?)
    /// Ends as it does when it is killed, without a word.
    case breaks
  }

  let words: String
  let refusals = LockIsolated(0)
  let work: ClaudeAccount
  private let home: URL
  private let answer = LockIsolated(Answer.takes)

  init(words: String) throws {
    self.words = words
    home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folder = home.appending(path: "work", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    work = ClaudeAccount(
      id: "work", name: "Work", configDirectoryPath: home.path(percentEncoded: false) + "work")
  }

  func cleanUp() { try? FileManager.default.removeItem(at: home) }
  func answer(_ next: Answer) { answer.setValue(next) }

  func servers(_ account: ClaudeAccount) throws -> [String: JSONValue]? {
    try ClaudeMCPServerSync.readServers(globalStateURL: account.globalStateURL(homeDirectory: home))
  }

  func write(_ servers: [String: JSONValue], to account: ClaudeAccount) throws {
    try write(servers, at: account.globalStateURL(homeDirectory: home))
  }

  var client: ClaudeAccountsClient {
    var client = ClaudeAccountsClient.liveValue
    client.readMCPServers = { [self] in try servers($0) }
    return client
  }

  var shell: ShellClient {
    ShellClient(
      run: { _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) },
      runLoginImpl: { [self] executable, arguments, _, _ in
        if executable.lastPathComponent == "which" {
          return ShellOutput(stdout: "/usr/bin/true", stderr: "", exitCode: 0)
        }
        try run(arguments)
        return ShellOutput(stdout: words, stderr: "", exitCode: 0)
      })
  }

  private func run(_ arguments: [String]) throws {
    let variable = "\(ClaudeAccount.configDirectoryVariable)="
    let folder = arguments.first { $0.hasPrefix(variable) }.map { String($0.dropFirst(variable.count)) }
    let url = ClaudeAccount(id: "", name: "", configDirectoryPath: folder).globalStateURL(homeDirectory: home)
    guard let command = arguments.firstIndex(of: "mcp").map({ Array(arguments[$0...]) }) else { return }
    var servers = try ClaudeMCPServerSync.readServers(globalStateURL: url) ?? [:]
    let name = command[4]
    if command[1] == "remove" {
      guard servers[name] != nil else { throw refusal(of: command) }
      servers[name] = nil
    } else {
      let settings = try JSONDecoder().decode(JSONValue.self, from: Data(command[5].utf8))
      if folder == work.configDirectoryPath {
        switch answer.value {
        case .takes: break
        case .breaks:
          throw ShellClientError(command: command.joined(separator: " "), stdout: "", stderr: "", exitCode: 9)
        case .accountRefuses(let refused):
          if refused == nil || settings.objectValue?["command"]?.stringValue == refused { throw refusal(of: command) }
        }
      }
      guard servers[name] == nil, let saved = ClaudeStandIn.saved(settings) else { throw refusal(of: command) }
      servers[name] = saved
    }
    try write(servers, at: url)
  }

  private func write(_ servers: [String: JSONValue], at url: URL) throws {
    try JSONEncoder().encode(["mcpServers": JSONValue.object(servers)]).write(to: url)
  }

  private func refusal(of command: [String]) -> ShellClientError {
    refusals.withValue { $0 += 1 }
    let line = "\(words): \(command.joined(separator: " "))"
    return ShellClientError(command: line, stdout: line, stderr: line, exitCode: 1)
  }
}
