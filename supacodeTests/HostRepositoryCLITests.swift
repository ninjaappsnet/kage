import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// `kage host repo add|clone|home` against a stub socket server: the CLI passes
/// the request to the running Kage as the `host-repository` query and prints
/// its answer.
@MainActor
@Suite(.serialized)
struct HostRepositoryCLITests {
  private let operationID = "00000000-0000-0000-0000-00000000AD01"

  @Test(.timeLimit(.minutes(3)))
  func addPassesThePathAndOperationAndPrintsTheAnswer() async throws {
    let answer = "{\"op\":\"\(operationID)\",\"phase\":\"registering\"}"
    let (output, query) = try await run(
      ["host", "repo", "add", "--op", operationID, "--created-at", "1800000000", "/Users/host/It's mine"],
      answer: answer)
    #expect(output.exitCode == 0, "CLI failed: \(output.standardError)")
    #expect(query.value?.resource == HostRepositoryRequest.resource)
    let params = try #require(query.value?.params)
    #expect(
      HostRepositoryRequest.parse(params)
        == .success(
          HostRepositoryRequest(
            operationID: UUID(uuidString: operationID)!, createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .add, path: "/Users/host/It's mine")))
    #expect(output.standardOutput == answer + "\n")
  }

  @Test(.timeLimit(.minutes(3)))
  func clonePassesEveryField() async throws {
    let (output, query) = try await run(
      [
        "host", "repo", "clone", "--op", operationID, "--created-at", "1800000000", "--parent", "~/Developer",
        "--name", "App", "--branch", "dev", "git@github.com:o/app.git",
      ],
      answer: "{}")
    #expect(output.exitCode == 0, "CLI failed: \(output.standardError)")
    let request = try HostRepositoryRequest.parse(#require(query.value?.params)).get()
    #expect(request.kind == .clone)
    #expect(request.url == "git@github.com:o/app.git")
    #expect(request.parent == "~/Developer")
    #expect(request.name == "App")
    #expect(request.branch == "dev")
  }

  @Test(.timeLimit(.minutes(3)))
  func theViewersCommandLineCarriesTheWholeRequest() async throws {
    let request = HostRepositoryRequest(
      operationID: UUID(uuidString: operationID)!, createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      kind: .clone, url: "git@github.com:o/app.git", parent: "~/My Projects", name: "App", branch: "dev")
    let (output, query) = try await run(RemoteKageRepositoryCommand.arguments(for: request), answer: "{}")
    #expect(output.exitCode == 0, "CLI failed: \(output.standardError)")
    #expect(try HostRepositoryRequest.parse(#require(query.value?.params)).get() == request)
  }

  @Test(.timeLimit(.minutes(3)))
  func aRefusalExitsNonZeroWithTheHostsReason() async throws {
    let directory = "/tmp/supacode-cli-\(UUID().uuidString)"
    let socketPath = "\(directory)/pid-1"
    let server = AgentHookSocketServer(socketPathOverride: socketPath)
    defer {
      server.shutdown()
      try? FileManager.default.removeItem(atPath: directory)
    }
    server.onQuery = { _, _, clientFD in
      AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: "Unsupported URL.")
    }
    let output = try await Self.runCLI(
      arguments: ["host", "repo", "home", "--op", operationID, "--created-at", "1800000000", "--timeout", "30"],
      environment: ["SUPACODE_SOCKET_PATH": socketPath])
    #expect(output.exitCode != 0)
    #expect(output.standardError.contains("Unsupported URL."))
  }

  private struct Query: Sendable {
    var resource: String
    var params: [String: String]
  }

  private func run(_ arguments: [String], answer: String) async throws -> (Run, LockIsolated<Query?>) {
    let directory = "/tmp/supacode-cli-\(UUID().uuidString)"
    let socketPath = "\(directory)/pid-1"
    let server = AgentHookSocketServer(socketPathOverride: socketPath)
    defer {
      server.shutdown()
      try? FileManager.default.removeItem(atPath: directory)
    }
    let query = LockIsolated<Query?>(nil)
    server.onQuery = { name, params, clientFD in
      query.setValue(Query(resource: name, params: params))
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["json": answer]])
    }
    var withTimeout = arguments
    withTimeout.insert(contentsOf: ["--timeout", "30"], at: arguments.firstIndex(of: "--") ?? arguments.endIndex)
    let output = try await Self.runCLI(arguments: withTimeout, environment: ["SUPACODE_SOCKET_PATH": socketPath])
    return (output, query)
  }

  // MARK: - Helpers.

  private struct Run {
    let standardOutput: String
    let standardError: String
    let exitCode: Int32
  }

  /// Runs the bundled CLI through a symlink named `invokedAs` so argv[0] carries that name.
  private static func runCLI(
    arguments: [String],
    environment: [String: String],
    invokedAs name: String = "supacode"
  ) async throws -> Run {
    let bundled = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    try #require(FileManager.default.fileExists(atPath: bundled.path(percentEncoded: false)))
    let linkDirectory = URL(filePath: "/tmp/supacode-cli-link-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: linkDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: linkDirectory) }
    let link = linkDirectory.appending(path: name)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bundled)

    let process = Process()
    let output = Pipe()
    let error = Pipe()
    process.executableURL = link
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(
      environment,
      uniquingKeysWith: { _, fixture in fixture }
    )
    process.standardOutput = output
    process.standardError = error

    try await process.runToExit()

    return Run(
      standardOutput: String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
      standardError: String(bytes: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
      exitCode: process.terminationStatus
    )
  }
}
