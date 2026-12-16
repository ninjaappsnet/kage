import Foundation

/// Every unread notification the paired Macs report, without the ones just marked read.
struct UnreadContent: Equatable {
  struct Mac: Equatable, Identifiable {
    var id: PairedMac.ID
    var name: String
    var status: ConnectionStatus?
    var items: [Item] = []
    var notes: [Note] = []
  }

  struct Item: Equatable, Identifiable {
    var id: MacSnapshot.Notification.ID
    var place: MacWorktree
    var worktree: String
    var tab: MacSnapshot.Tab.ID?
    /// Nil when the notification is for the worktree and no tab of it.
    var tabTitle: String?
    var title: String
    var body: String
    var createdAt: Date
    var problem: String?
  }

  /// What concerns a worktree as a whole.
  struct Note: Equatable, Identifiable {
    var id: MacWorktree
    var worktree: String
    var unlisted: Int
    var problem: String?
  }

  var macs: [Mac]
  var count: Int
  var olderMacs: [String]

  var hasProblem: Bool {
    macs.contains { mac in mac.items.contains { $0.problem != nil } || mac.notes.contains { $0.problem != nil } }
  }

  /// Bold and the like as the Mac's agents write it. Links are only their text: whatever an agent writes, a tap on
  /// it never leaves the app.
  static func styled(_ text: String) -> AttributedString {
    var styled =
      (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(text)
    styled.link = nil
    styled.imageURL = nil
    return styled
  }

  var summary: String { count == 1 ? "1 unread notification" : "\(count) unread notifications" }

  init(_ projects: ProjectsFeature.State) {
    let shown = projects.shownMacs
    macs = shown.map { Mac($0, projects.unread.reads[$0.id] ?? NotificationReads()) }
      .filter { !$0.items.isEmpty || !$0.notes.isEmpty }
    count = macs.reduce(0) { $0 + $1.items.count + $1.notes.reduce(0) { $0 + $1.unlisted } }
    olderMacs = shown.filter { $0.snapshot?.reportsNews == false }.map(\.shownName)
  }
}

extension UnreadContent.Mac {
  fileprivate init(_ mac: MacConnectionFeature.State, _ reads: NotificationReads) {
    self.init(id: mac.id, name: mac.shownName, status: ConnectionStatus(mac))
    for project in mac.snapshot?.repositories ?? [] {
      for worktree in project.worktrees {
        let place = MacWorktree(mac: mac.id, worktree: worktree.id)
        let name = project.name == worktree.name ? project.name : "\(project.name) · \(worktree.name)"
        let (listed, unlisted) = reads.unread(in: worktree)
        items += listed.map { notification in
          let tab = worktree.tabs.first { $0.id == notification.tab }
          return UnreadContent.Item(
            id: notification.id, place: place, worktree: name, tab: tab?.id,
            tabTitle: tab?.title ?? notification.tab.map { _ in "its tab is closed" },
            title: notification.source, body: notification.body, createdAt: notification.createdAt,
            problem: reads.problem(of: notification.id, in: worktree.id))
        }
        let problem = reads.problem(in: worktree.id)
        if unlisted > 0 || problem != nil {
          notes.append(UnreadContent.Note(id: place, worktree: name, unlisted: unlisted, problem: problem))
        }
      }
    }
    items.sort { $0.createdAt > $1.createdAt }
  }
}

extension MacSnapshot.Notification {
  /// An agent's notification carries its kind as the title.
  fileprivate var source: String {
    guard !title.isEmpty else { return "Terminal" }
    let kind = title.lowercased()
    let name = MacSnapshot.Agent(kind: kind, activity: .idle).name
    return name == kind ? title : name
  }
}
