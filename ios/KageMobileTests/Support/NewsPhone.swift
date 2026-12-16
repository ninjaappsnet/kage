import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// A notification or pull request as a Mac writes it in its snapshot.
struct MacNews {
  var unreadCount: Int?
  var notifications: [[String: Any]]?
  var pullRequest: [String: Any]?
  var refuses: String?

  var fields: [String: Any] {
    var fields: [String: Any] = [:]
    fields["unreadNotificationCount"] = unreadCount
    fields["notifications"] = notifications
    fields["pullRequest"] = pullRequest
    fields["refuses"] = refuses
    return fields
  }

  static var nothing: MacNews { MacNews(unreadCount: 0, notifications: []) }

  static func unread(_ notifications: [[String: Any]], count: Int? = nil) -> MacNews {
    MacNews(unreadCount: count ?? notifications.count, notifications: notifications)
  }

  static func pullRequest(_ changes: [String: Any?] = [:]) -> MacNews {
    var pullRequest: [String: Any] = [
      "number": 12, "numberSigil": "#", "title": "Greet people by name", "state": "OPEN", "isDraft": false,
      "url": "https://example.com/pull/12", "mergeable": "MERGEABLE", "headRefName": "greeting", "baseRefName": "main",
      "authorLogin": "octocat",
    ]
    for (name, value) in changes { pullRequest[name] = value }
    return MacNews(unreadCount: 0, notifications: [], pullRequest: pullRequest)
  }

  static func notification(
    _ id: UUID, tab: String? = MacSnapshot.firstTab, title: String = "claude", body: String = "Done",
    at time: Double = 1,
    isRead: Bool = false
  ) -> [String: Any] {
    var fields: [String: Any] = [
      "id": id.uuidString, "title": title, "body": body, "createdAt": time, "isRead": isRead,
    ]
    fields["tabID"] = tab
    return fields
  }
}

extension MacSnapshot {
  /// The Mac's answer with news by worktree id. A worktree without news is an older Mac's.
  func answer(_ news: [Worktree.ID: MacNews]) -> KageSSHOutput {
    guard var whole = try? JSONSerialization.jsonObject(with: answer.output) as? [String: Any],
      var repositories = whole["repositories"] as? [[String: Any]]
    else { preconditionFailure("A snapshot couldn't be written.") }
    for index in repositories.indices {
      repositories[index]["worktrees"] = (repositories[index]["worktrees"] as? [[String: Any]])?.map { worktree in
        let added = (worktree["id"] as? String).flatMap { news[$0] }?.fields ?? [:]
        return worktree.merging(added) { $1 }
      }
    }
    whole["repositories"] = repositories
    return KageSSHOutput(exitStatus: 0, output: (try? JSONSerialization.data(withJSONObject: whole)) ?? Data())
  }
}

/// A phone on Studio, whose worktree "/app" has news, and on mini, which has none.
@MainActor
struct NewsPhone {
  nonisolated static let place = "/app"
  static let done = KageSSHOutput(exitStatus: 0, output: Data())

  let phone: TypingPhone
  var snapshot = MacSnapshot.studio()
  var studio: MacWorktree { MacWorktree(mac: phone.studio.id, worktree: Self.place) }

  init(isHosted: Bool = false) throws { phone = try TypingPhone(isHosted: isHosted) }

  var typing: ScriptedTyping { phone.typing }
  var projects: ProjectsFeature.State { phone.state.projects }
  var unread: UnreadContent { UnreadContent(projects) }
  var ids: [UUID] { unread.macs.flatMap(\.items).map(\.id) }
  var pullRequest: PullRequestContent? { PullRequestContent(projects) }

  static func refused(_ reason: String, _ status: Int = 77) -> KageSSHOutput {
    KageSSHOutput(exitStatus: status, output: Data(), errors: Data((reason + "\n").utf8))
  }

  func arrive(_ news: MacNews) async {
    await phone.send(.scenePhaseChanged(.active))
    await comesBack(news)
  }

  /// Answers the app's Face ID and everything the view connections ask.
  func comesBack(_ news: MacNews) async {
    await phone.after { phone.biometrics.succeed() }
    for mac in [phone.studio, phone.mini] where phone.view(mac).stage == .opening {
      await phone.after { phone.view(mac).accept() }
    }
    await answer(news)
  }

  func ask() async { await phone.waitForConnections(.seconds(5)) }

  func answer(_ news: MacNews) async {
    await phone.after { phone.view(phone.studio).answer(.success(snapshot.answer([Self.place: news]))) }
    await phone.after { phone.view(phone.mini).answer(.success(MacSnapshot.mini().answer(["/site": .nothing]))) }
  }

  /// The Macs are asked again and answer with this.
  func reports(_ news: MacNews) async {
    await ask()
    await answer(news)
  }

  func send(_ action: UnreadAction) async { await phone.send(.projects(.unread(action))) }
  func send(_ action: PullRequestsAction) async { await phone.send(.projects(.pullRequests(action))) }

  func markRead(_ notification: UUID?) async { await send(.markReadTapped(studio, notification)) }

  func tap(_ action: DevicePullRequestAction, number: Int = 12) async {
    await send(.tapped(ask(action, number: number)))
  }

  /// Answers the question once it is on screen.
  func confirm(_ action: DevicePullRequestAction, number: Int = 12) async {
    if projects.alert == nil { await phone.waitForAlerts() }
    await phone.send(.projects(.alert(.presented(.pullRequestConfirmed(ask(action, number: number))))))
  }

  func ask(_ action: DevicePullRequestAction, number: Int = 12) -> PullRequestsAction.Ask {
    let sigil = projects.reported(studio)?.news.pullRequest?.numberSigil ?? "#"
    return PullRequestsAction.Ask(place: studio, number: number, sigil: sigil, action: action)
  }

  func unlock() async {
    await phone.show(.first)
    await phone.unlock()
    await phone.show(.list)
  }

  func giveFaceID() async { await phone.after { phone.biometrics.succeed() } }
  func accept() async { await phone.after { typing.accept() } }

  func macAnswers(_ output: KageSSHOutput = done, at index: Int = 0) async {
    await phone.after { typing.answerRun(.success(output), at: index) }
  }
}

/// A worktree only one test uses, reported by the bench's fake Kage for as long as it is there.
struct BenchWorktree {
  let name: String
  private let bench: KageE2E

  var id: String { bench.folder.appending(path: "projects/app").path(percentEncoded: false) + "/" + name }

  init(_ bench: KageE2E, _ news: MacNews, tabs: [[String: Any]] = []) throws {
    self.bench = bench
    name = "news-\(UUID().uuidString.prefix(8))"
    try report(news, tabs: tabs)
  }

  func report(_ news: MacNews, tabs: [[String: Any]] = []) throws {
    let fields: [String: Any] = [
      "id": id, "name": name, "path": id, "isMain": false, "isPinned": false, "branch": name, "tabs": tabs,
    ]
    let json = try JSONSerialization.data(withJSONObject: fields.merging(news.fields) { $1 })
    try json.write(to: file, options: .atomic)
  }

  func remove() { try? FileManager.default.removeItem(at: file) }

  /// What the Mac's Kage was asked about this worktree, as "<query> <action> <notification>".
  func asked() throws -> [String] {
    let log = try String(contentsOf: bench.folder.appending(path: "kage-queries.ndjson"), encoding: .utf8)
    return try log.split(separator: "\n").compactMap { line in
      let query = try JSONDecoder().decode([String: String].self, from: Data(line.utf8))
      guard query["worktreeID"]?.removingPercentEncoding == id else { return nil }
      return [query["query"], query["action"], query["notificationID"]].compactMap(\.self).joined(separator: " ")
    }
  }

  private var file: URL { bench.folder.appending(path: "worktrees/\(name).json") }
}
