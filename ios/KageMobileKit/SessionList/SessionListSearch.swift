import Foundation

/// What a search on the first screen opens.
public enum SearchResult: Hashable, Sendable {
  case session(ProjectsFeature.OpenTab)
  /// A project, or one of its worktrees.
  case project(ProjectPlace, MacWorktree?)
}

/// One row of what was found.
struct SearchHit: Equatable, Identifiable {
  enum Kind: String, CaseIterable {
    case sessions = "Sessions"
    case projects = "Projects"
    case worktrees = "Worktrees"
  }

  var result: SearchResult
  var title: String
  /// Where it is: the worktree or branch, the project, the Mac and the workspace, as far as they tell something.
  var places: [String]
  var mark: SessionMark?
  /// What the Mac says of itself while it is away.
  var status: ConnectionStatus?

  var id: SearchResult { result }

  var kind: Kind {
    switch result {
    case .session: .sessions
    case .project(_, nil): .projects
    case .project: .worktrees
    }
  }
}

/// The words of a search, compared without case and accents, and the same in every language of the device.
struct SearchWords {
  private let words: [String]

  /// Nil without a word.
  init?(_ text: String) {
    words = Self.folded(text).split(whereSeparator: \.isWhitespace).map(String.init)
    if words.isEmpty { return nil }
  }

  /// Each word is in one of the names or their surroundings, and at least one is in the names themselves.
  func fit(_ names: [String], in surroundings: [String] = []) -> Bool {
    let (names, all) = (names.map(Self.folded), (names + surroundings).map(Self.folded))
    return words.allSatisfy { word in all.contains { $0.contains(word) } }
      && words.contains { word in names.contains { $0.contains(word) } }
  }

  private static func folded(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .replacing("ı", with: "i")
  }
}

extension ProjectsFeature.State {
  /// Nil while nobody searches for anything.
  var searchHits: [SearchHit]? {
    guard let words = sessionList.search.flatMap(SearchWords.init) else { return nil }
    let (macs, unread) = (shownMacs, unreadTabs)
    let hits = macs.flatMap { mac in
      let status = MacSessions(mac, among: macs.count, self).status
      return (mac.snapshot?.repositories ?? []).flatMap { project -> [SearchHit] in
        let far = [macs.count > 1 ? mac.shownName : nil, otherWorkspace(of: project, on: mac)].compactMap(\.self)
        return hits(in: project, on: mac, words, unread).map { hit in
          var hit = hit
          hit.places += far
          hit.status = status
          return hit
        }
      }
    }
    return SearchHit.Kind.allCases.flatMap { kind in hits.filter { $0.kind == kind } }
  }

  private func otherWorkspace(of project: MacSnapshot.Project, on mac: MacConnectionFeature.State) -> String? {
    guard let chosen = sessionList.workspace, let own = mac.snapshot?.workspace(of: project) else { return nil }
    return own == chosen ? nil : own
  }

  private func hits(
    in project: MacSnapshot.Project, on mac: MacConnectionFeature.State, _ words: SearchWords,
    _ unread: Set<ProjectsFeature.OpenTab>
  ) -> [SearchHit] {
    let place = ProjectPlace(mac: mac.id, project: project.id)
    var hits: [SearchHit] = []
    let isFound = words.fit([project.name])
    if isFound { hits.append(SearchHit(result: .project(place, nil), title: project.name, places: [])) }
    for worktree in project.worktrees {
      let content = WorktreeContent(worktree, mac: mac.id, unread: unread)
      let names = [content.name] + [content.branch].compactMap(\.self)
      let isNamedLikeTheProject = content.name == project.name
      let projectName = isNamedLikeTheProject ? [] : [project.name]
      if !(isFound && isNamedLikeTheProject), words.fit(names, in: [project.name]) {
        hits.append(
          SearchHit(
            result: .project(place, content.place), title: content.name, places: names.dropFirst() + projectName))
      }
      guard mac.showsSessions else { continue }
      let worktreeName = project.worktrees.count > 1 && !isNamedLikeTheProject ? [content.name] : []
      hits += content.tabs.filter { words.fit([$0.title], in: names + [project.name]) }.map { tab in
        SearchHit(result: .session(tab.id), title: tab.title, places: worktreeName + [project.name], mark: tab.mark)
      }
    }
    return hits
  }
}
