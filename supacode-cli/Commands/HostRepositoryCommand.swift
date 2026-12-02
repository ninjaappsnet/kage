import ArgumentParser
import Foundation

extension HostCommand {
  /// A viewing Kage asks this Kage to add a folder, clone a repository or add
  /// the home folder. The app answers the `host-repository` query
  /// (`HostRepositoryRequest`); keep the parameter names in step. The reply is
  /// one line of JSON: the operation's journal entry.
  struct Repository: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "repo",
      abstract: "Add a folder, clone a repository or add the home folder to this Kage's projects.",
      subcommands: [Add.self, Clone.self, Home.self]
    )

    static let resource = "host-repository"

    struct Operation: ParsableArguments {
      @Option(name: .customLong("op"), help: "Operation UUID; a repeated id is never run twice.")
      var operationID: String = UUID().uuidString

      @Option(name: .customLong("created-at"), help: "When the request was made, in seconds since 1970.")
      var createdAt: Int = Int(Date().timeIntervalSince1970)

      func validate() throws {
        guard UUID(uuidString: operationID) != nil else { throw ValidationError("--op must be a UUID.") }
      }

      var params: [String: String] {
        ["op": operationID, "createdAt": String(createdAt)]
      }
    }

    static func send(kind: String, params: [String: String], operation: Operation, timeout: Int) throws {
      // Like `snapshot`, never launch Kage for this: exit 69 says it isn't running.
      let hasEnvironmentSocket = SocketDiscovery.fromEnvironment().map(SocketDiscovery.isAlive) ?? false
      if !hasEnvironmentSocket, try SocketDiscovery.listAll().isEmpty {
        FileHandle.standardError.write(Data("Error: Kage isn't running.\n".utf8))
        throw ExitCode(69)
      }
      let merged = operation.params.merging(params.merging(["kind": kind]) { $1 }) { $1 }
      let rows = try QueryDispatcher.query(resource: resource, params: merged, timeoutSeconds: timeout)
      guard let json = rows.first?["json"] else { throw ValidationError("Kage returned no answer.") }
      print(json)
    }

    struct Add: ParsableCommand {
      static let configuration = CommandConfiguration(abstract: "Add an existing folder or repository.")

      @OptionGroup var operation: Operation
      @OptionGroup var timeoutOption: TimeoutOption

      @Argument(help: "The folder, absolute or under ~.")
      var path: String

      func run() throws {
        try Repository.send(kind: "add", params: ["path": path], operation: operation, timeout: timeoutOption.timeout)
      }
    }

    struct Clone: ParsableCommand {
      static let configuration = CommandConfiguration(abstract: "Clone a repository and add it.")

      @OptionGroup var operation: Operation
      @OptionGroup var timeoutOption: TimeoutOption

      @Option(help: "The folder the clone goes into, absolute or under ~.")
      var parent: String

      @Option(help: "The clone's folder name; the URL's name when omitted.")
      var name: String?

      @Option(help: "The branch to check out.")
      var branch: String?

      @Argument(help: "The repository URL.")
      var url: String

      func run() throws {
        var params = ["url": url, "parent": parent]
        params["name"] = name
        params["branch"] = branch
        try Repository.send(kind: "clone", params: params, operation: operation, timeout: timeoutOption.timeout)
      }
    }

    struct Home: ParsableCommand {
      static let configuration = CommandConfiguration(abstract: "Add the home folder as \"Home\".")

      @OptionGroup var operation: Operation
      @OptionGroup var timeoutOption: TimeoutOption

      func run() throws {
        try Repository.send(kind: "home", params: [:], operation: operation, timeout: timeoutOption.timeout)
      }
    }
  }
}
