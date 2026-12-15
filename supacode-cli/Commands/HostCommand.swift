import ArgumentParser
import Foundation

struct HostCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "host",
    abstract: "Describe this Kage to another Kage.",
    subcommands: [
      Snapshot.self, Serve.self, ClaudeTab.self, Notifications.self, PullRequest.self, Repository.self, Tab.self,
      Device.self, Gate.self,
    ]
  )
}

extension HostCommand {
  struct Snapshot: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Print this Kage's host snapshot (repositories, worktrees, tabs, agents) as one line of JSON."
    )

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      // A viewer polls this command; unlike other commands it must never launch Kage.
      // Exit 69 (EX_UNAVAILABLE) tells the viewer that Kage is not running.
      let hasEnvironmentSocket = SocketDiscovery.fromEnvironment().map(SocketDiscovery.isAlive) ?? false
      if !hasEnvironmentSocket, try SocketDiscovery.listAll().isEmpty {
        FileHandle.standardError.write(Data("Error: Kage isn't running.\n".utf8))
        throw ExitCode(69)
      }
      let rows = try QueryDispatcher.query(resource: "host-snapshot", timeoutSeconds: timeoutOption.timeout)
      guard let json = rows.first?["json"] else {
        throw ValidationError("Kage returned no host snapshot.")
      }
      print(json)
    }
  }
}

extension HostCommand {
  /// A viewing Kage opens or restarts this Kage's tabs under one of its Claude
  /// accounts (ids from `host snapshot`). The app answers the `host-claude-tab`
  /// query (`HostClaudeTabRequest`); keep the parameter names in step.
  struct ClaudeTab: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "claude-tab",
      abstract: "Open or restart a tab whose Claude Code runs as one of this Kage's Claude accounts.",
      subcommands: [New.self, Restart.self]
    )

    static let resource = "host-claude-tab"
  }
}

extension HostCommand.ClaudeTab {
  struct New: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Create a tab in the background whose Claude Code runs as an account. Prints the tab id."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: [.short, .customLong("id")], help: "UUID for the new tab.")
    var newID: String?

    @Option(name: .long, help: "Claude account id, as `host snapshot` reports it.")
    var account: String

    @Option(name: [.short, .long], help: "Command to run in the new tab.")
    var input: String?

    @OptionGroup var timeoutOption: TimeoutOption

    func validate() throws {
      try IDResolvers.validateNewID(newID)
    }

    func run() throws {
      let tabID = newID ?? UUID().uuidString
      // The assignment lands first, so the tab's surface starts under it.
      _ = try QueryDispatcher.query(
        resource: HostCommand.ClaudeTab.resource,
        params: ["action": "assign", "tabID": tabID, "accountID": account],
        timeoutSeconds: timeoutOption.timeout
      )
      var arguments = ["-w", worktree, "--id", tabID, "--background", "--timeout", String(timeoutOption.timeout)]
      if let input { arguments.append("--input=\(input)") }
      try TabCommand.New.parse(arguments).run()
    }
  }

  struct Restart: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Restart a tab under an account. Claude Code running in it comes back as it was started."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: [.short, .long], help: "Tab UUID.")
    var tab: String

    @Option(name: .long, help: "Claude account id, as `host snapshot` reports it.")
    var account: String

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      _ = try QueryDispatcher.query(
        resource: HostCommand.ClaudeTab.resource,
        params: ["action": "restart", "worktreeID": worktree, "tabID": tab, "accountID": account],
        timeoutSeconds: timeoutOption.timeout
      )
    }
  }
}

extension HostCommand {
  /// A viewing Kage marks read or dismisses this Kage's notifications (ids from
  /// `host snapshot`). The app answers the `host-notifications` query
  /// (`HostNotificationsRequest`); keep the parameter names in step.
  struct Notifications: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "notifications",
      abstract: "Mark this Kage's notifications read or dismiss them.",
      subcommands: [Read.self, Dismiss.self]
    )

    static let resource = "host-notifications"

    /// Sends one action; a refusal surfaces as the error text and a non-zero exit.
    static func send(action: String, worktree: String, id: String?, timeout: Int) throws {
      // Like `snapshot`, never launch Kage for this: exit 69 says it isn't running.
      let hasEnvironmentSocket = SocketDiscovery.fromEnvironment().map(SocketDiscovery.isAlive) ?? false
      if !hasEnvironmentSocket, try SocketDiscovery.listAll().isEmpty {
        FileHandle.standardError.write(Data("Error: Kage isn't running.\n".utf8))
        throw ExitCode(69)
      }
      var params = ["action": action, "worktreeID": worktree]
      if let id { params["notificationID"] = id }
      _ = try QueryDispatcher.query(resource: resource, params: params, timeoutSeconds: timeout)
    }
  }
}

extension HostCommand.Notifications {
  struct Read: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Mark a notification read, or all of a worktree's when --id is omitted."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: .long, help: "Notification UUID, as `host snapshot` reports it. Omit for all.")
    var id: String?

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      try HostCommand.Notifications.send(
        action: "read", worktree: worktree, id: id, timeout: timeoutOption.timeout)
    }
  }

  struct Dismiss: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Dismiss a notification, or all of a worktree's when --id is omitted."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: .long, help: "Notification UUID, as `host snapshot` reports it. Omit for all.")
    var id: String?

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      try HostCommand.Notifications.send(
        action: "dismiss", worktree: worktree, id: id, timeout: timeoutOption.timeout)
    }
  }
}

extension HostCommand {
  /// A viewing Kage merges, closes or otherwise acts on the pull request of one of
  /// this Kage's worktrees. The app answers the `host-pull-request` query
  /// (`HostPullRequestRequest`); keep the parameter names and actions in step.
  struct PullRequest: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "pr",
      abstract: "Run a pull request action on one of this Kage's worktrees."
    )

    static let resource = "host-pull-request"
    static let actions = ["merge", "close", "mark-ready", "rerun-failed-jobs"]

    @Argument(help: "One of: merge, close, mark-ready, rerun-failed-jobs.")
    var action: String

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(help: "The pull request meant. Refused when the worktree has another one now.")
    var number: Int?

    @OptionGroup var timeoutOption: TimeoutOption

    func validate() throws {
      guard Self.actions.contains(action) else {
        throw ValidationError("Unknown action \"\(action)\". Use one of: \(Self.actions.joined(separator: ", ")).")
      }
      if let number, number < 1 { throw ValidationError("A pull request's number is 1 or more.") }
    }

    func run() throws {
      // Like `snapshot`, never launch Kage for this: exit 69 says it isn't running.
      let hasEnvironmentSocket = SocketDiscovery.fromEnvironment().map(SocketDiscovery.isAlive) ?? false
      if !hasEnvironmentSocket, try SocketDiscovery.listAll().isEmpty {
        FileHandle.standardError.write(Data("Error: Kage isn't running.\n".utf8))
        throw ExitCode(69)
      }
      var params = ["action": action, "worktreeID": worktree]
      params["number"] = number.map(String.init)
      _ = try QueryDispatcher.query(
        resource: Self.resource,
        params: params,
        timeoutSeconds: timeoutOption.timeout
      )
    }
  }
}

extension HostCommand {
  /// A viewing Kage starts or closes this Kage's tabs (ids from `host snapshot`).
  /// The app answers the `host-tab` query (`HostTabRequest`); keep the
  /// parameter names in step.
  struct Tab: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "tab",
      abstract: "Start or close a tab in the background, leaving this Mac's selection and focus alone.",
      subcommands: [Start.self, Close.self]
    )

    static let resource = "host-tab"
  }
}

extension HostCommand.Tab {
  struct Start: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Start a tab's session if it isn't running, as opening the tab would."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: [.short, .long], help: "Tab UUID.")
    var tab: String

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      _ = try QueryDispatcher.query(
        resource: HostCommand.Tab.resource,
        params: ["action": "start", "worktreeID": worktree, "tabID": tab],
        timeoutSeconds: timeoutOption.timeout
      )
    }
  }

  struct Close: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Close a tab, ending its session, without asking on this Mac."
    )

    @Option(name: [.short, .long], help: "Worktree ID, as `worktree list` prints it.")
    var worktree: String

    @Option(name: [.short, .long], help: "Tab UUID.")
    var tab: String

    @OptionGroup var timeoutOption: TimeoutOption

    func run() throws {
      _ = try QueryDispatcher.query(
        resource: HostCommand.Tab.resource,
        params: ["action": "close", "worktreeID": worktree, "tabID": tab],
        timeoutSeconds: timeoutOption.timeout
      )
    }
  }
}
