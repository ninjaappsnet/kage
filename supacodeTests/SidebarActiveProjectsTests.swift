import ComposableArchitecture
import Foundation
import IdentifiedCollections
import OrderedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
enum ActiveProjectsFixture {
  static func repository(_ name: String, branches: [String] = []) -> Repository {
    let root = URL(fileURLWithPath: "/tmp/\(name)")
    let main = Worktree(
      id: WorktreeID(root.path(percentEncoded: false)),
      name: "main",
      detail: "",
      workingDirectory: root,
      repositoryRootURL: root
    )
    let others = branches.map { branch in
      Worktree(
        id: WorktreeID("/tmp/\(name)/\(branch)"),
        name: branch,
        detail: "",
        workingDirectory: URL(fileURLWithPath: "/tmp/\(name)/\(branch)"),
        repositoryRootURL: root
      )
    }
    return Repository(
      id: RepositoryID(root.path(percentEncoded: false)),
      rootURL: root,
      name: name,
      worktrees: IdentifiedArray(uniqueElements: [main] + others)
    )
  }

  static func folder(_ name: String) -> Repository {
    let url = URL(fileURLWithPath: "/tmp/\(name)")
    return Repository(
      id: RepositoryID(url.path(percentEncoded: false)),
      rootURL: url,
      name: name,
      worktrees: IdentifiedArray(
        uniqueElements: [
          Worktree(
            id: Repository.folderWorktreeID(for: url),
            name: name,
            detail: "",
            workingDirectory: url,
            repositoryRootURL: url
          )
        ]
      ),
      isGitRepository: false
    )
  }

  static func state(_ repositories: [Repository]) -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State(reconciledRepositories: repositories)
    state.isInitialLoadComplete = true
    state.$sidebar.withLock { sidebar in
      var ordered: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
      for repository in repositories {
        ordered[repository.id] = sidebar.sections[repository.id] ?? .init()
      }
      sidebar.sections = ordered
    }
    return state
  }

  static func sectionIDs(_ structure: SidebarStructure) -> [Repository.ID] {
    structure.sections.compactMap { section in
      switch section {
      case .repository(let id, _), .folder(let id, _),
        .failedRepository(let id, _, _, _, _),
        .environmentBlockedRepository(let id, _, _, _):
        return id
      case .highlight, .placeholder:
        return nil
      }
    }
  }

  static func rowIDs(of repositoryID: Repository.ID, in structure: SidebarStructure) -> [Worktree.ID] {
    for section in structure.sections {
      if case .repository(let id, let groups) = section, id == repositoryID { return groups.flatMap(\.rowIDs) }
      if case .folder(let id, let rowID) = section, id == repositoryID { return [rowID] }
    }
    return []
  }

  static func highlightKinds(_ structure: SidebarStructure) -> [SidebarStructure.HighlightKind] {
    structure.sections.compactMap { section in
      if case .highlight(let kind, _) = section { return kind }
      return nil
    }
  }

  static func archive(
    _ worktreeID: Worktree.ID, in repositoryID: Repository.ID, state: inout RepositoriesFeature.State
  ) {
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repositoryID] ?? .init()
      var archived = section.buckets[.archived] ?? .init()
      archived.items[worktreeID] = .init(archivedAt: Date(timeIntervalSince1970: 0))
      section.buckets[.archived] = archived
      sidebar.sections[repositoryID] = section
    }
  }

  static func pin(_ worktreeID: Worktree.ID, in repositoryID: Repository.ID, state: inout RepositoriesFeature.State) {
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repositoryID] ?? .init()
      var pinned = section.buckets[.pinned] ?? .init()
      pinned.items[worktreeID] = section.buckets[.unpinned]?.items[worktreeID] ?? .init()
      section.buckets[.pinned] = pinned
      section.buckets[.unpinned]?.items.removeValue(forKey: worktreeID)
      sidebar.sections[repositoryID] = section
    }
  }
}

@MainActor
struct SidebarActiveProjectsFirstTests {
  private typealias Fixture = ActiveProjectsFixture

  @Test func projectWithAnAgentMovesUpWholeAndNoActiveSectionShows() {
    let alpha = Fixture.repository("alpha", branches: ["one"])
    let bravo = Fixture.repository("bravo", branches: ["feat", "fix"])
    let charlie = Fixture.repository("charlie")
    var state = Fixture.state([alpha, bravo, charlie])
    let feat = WorktreeID("/tmp/bravo/feat")
    state.sidebarItems[id: feat]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]

    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [bravo.id, alpha.id, charlie.id])
    #expect(Set(Fixture.rowIDs(of: bravo.id, in: structure)) == Set(bravo.worktrees.ids))
    #expect(!Fixture.highlightKinds(structure).contains(.active))
    #expect(!structure.hoistedRowIDs.contains(feat))
  }

  @Test func everyKindOfActivityLiftsItsProject() {
    let quiet = Fixture.repository("aquiet")
    let codex = Fixture.repository("bcodex", branches: ["x"])
    let waiting = Fixture.repository("cwaiting", branches: ["x"])
    let errored = Fixture.repository("derrored", branches: ["x"])
    let unread = Fixture.repository("eunread", branches: ["x"])
    let script = Fixture.folder("fscript")
    var state = Fixture.state([quiet, codex, waiting, errored, unread, script])
    state.sidebarItems[id: WorktreeID("/tmp/bcodex/x")]?.agentSnapshot.agents = [.init(agent: .codex, activity: .busy)]
    state.sidebarItems[id: WorktreeID("/tmp/cwaiting/x")]?.agentSnapshot.agents = [
      .init(agent: .claude, activity: .awaitingInput)
    ]
    state.sidebarItems[id: WorktreeID("/tmp/derrored/x")]?.agentSnapshot.hasError = true
    state.sidebarItems[id: WorktreeID("/tmp/eunread/x")]?.hasUnseenNotifications = true
    state.sidebarItems[id: script.worktrees.ids[0]]?.runningScripts.append(.init(id: UUID(), tint: .blue))

    let structure = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [codex.id, waiting.id, errored.id, unread.id, script.id, quiet.id])
  }

  @Test func archivedTerminatingAndMissingRowsDoNotLiftTheirProject() {
    let alpha = Fixture.repository("alpha")
    let archivedRepo = Fixture.repository("barchived", branches: ["old"])
    let closing = Fixture.repository("cclosing", branches: ["going"])
    var state = Fixture.state([alpha, archivedRepo, closing])
    let old = WorktreeID("/tmp/barchived/old")
    let going = WorktreeID("/tmp/cclosing/going")
    state.sidebarItems[id: old]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]
    Fixture.archive(old, in: archivedRepo.id, state: &state)
    state.sidebarItems[id: going]?.runningScripts.append(.init(id: UUID(), tint: .blue))
    state.sidebarItems[id: going]?.lifecycle = .archiving

    let structure = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [alpha.id, archivedRepo.id, closing.id])
  }

  @Test func aMissingRowDoesNotLiftItsProject() {
    let alpha = Fixture.repository("alpha")
    let root = URL(fileURLWithPath: "/tmp/bmissing")
    let main = Worktree(
      id: WorktreeID(root.path(percentEncoded: false)), name: "main", detail: "", workingDirectory: root,
      repositoryRootURL: root)
    let gone = Worktree(
      id: WorktreeID("/tmp/bmissing/gone"), name: "gone", detail: "",
      workingDirectory: URL(fileURLWithPath: "/tmp/bmissing/gone"), repositoryRootURL: root, isMissing: true)
    let missingRepo = Repository(
      id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: "bmissing",
      worktrees: IdentifiedArray(uniqueElements: [main, gone]))
    var state = Fixture.state([alpha, missingRepo])
    #expect(state.sidebarItems[id: gone.id]?.isMissing == true)
    state.sidebarItems[id: gone.id]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]

    let structure = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [alpha.id, missingRepo.id])
  }

  @Test func theLiveRebuildLiftsUnderTheDefaultSetting() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let alpha = Fixture.repository("alpha")
      let bravo = Fixture.repository("bravo", branches: ["feat"])
      var state = Fixture.state([alpha, bravo])
      state.sidebarItems[id: WorktreeID("/tmp/bravo/feat")]?.agentSnapshot.agents = [
        .init(agent: .claude, activity: .busy)
      ]

      state.recomputeSidebarStructureIfChanged()

      #expect(Fixture.sectionIDs(state.sidebarStructure) == [bravo.id, alpha.id])
      #expect(!Fixture.highlightKinds(state.sidebarStructure).contains(.active))
      #expect(state.sidebarStructure.allowsRepositoryReordering == false)
    }
  }

  @Test func aPinnedActiveRowStillLiftsItsProject() {
    let alpha = Fixture.repository("alpha")
    let bravo = Fixture.repository("bravo", branches: ["feat"])
    var state = Fixture.state([alpha, bravo])
    let feat = WorktreeID("/tmp/bravo/feat")
    Fixture.pin(feat, in: bravo.id, state: &state)
    state.sidebarItems[id: feat]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]

    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [bravo.id, alpha.id])
    #expect(Fixture.highlightKinds(structure) == [.pinned])
  }

  @Test func turnedOffTheSidebarIsAsToday() {
    let alpha = Fixture.repository("alpha")
    let bravo = Fixture.repository("bravo", branches: ["feat"])
    var state = Fixture.state([alpha, bravo])
    let feat = WorktreeID("/tmp/bravo/feat")
    state.sidebarItems[id: feat]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]

    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: false)

    #expect(Fixture.sectionIDs(structure) == [alpha.id, bravo.id])
    #expect(Fixture.highlightKinds(structure) == [.active])
    #expect(structure.hoistedRowIDs.contains(feat))
  }

  @Test func theSettingIsOnByDefault() {
    @Shared(.sidebarActiveProjectsFirst) var activeFirst
    #expect(activeFirst)
  }
}

extension SidebarActiveProjectsFirstTests {
  @Test func activeAndQuietBlocksKeepTheDragOrder() {
    let delta = Fixture.repository("delta", branches: ["x"])
    let alpha = Fixture.repository("alpha")
    let charlie = Fixture.repository("charlie", branches: ["x"])
    let bravo = Fixture.repository("bravo")
    var state = Fixture.state([delta, alpha, charlie, bravo])
    state.sidebarItems[id: WorktreeID("/tmp/charlie/x")]?.agentSnapshot.agents = [
      .init(agent: .claude, activity: .idle)
    ]
    state.sidebarItems[id: WorktreeID("/tmp/delta/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]

    let structure = state.computeSidebarStructure(
      groupPinned: false, groupActive: false, sectionSort: .manual, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [delta.id, charlie.id, alpha.id, bravo.id])
    #expect(structure.reorderableRepositoryIDs == [delta.id, alpha.id, charlie.id, bravo.id])
  }

  @Test func byNameSortsEachBlockAToZ() {
    let delta = Fixture.repository("delta", branches: ["x"])
    let alpha = Fixture.repository("alpha")
    let charlie = Fixture.repository("charlie", branches: ["x"])
    let bravo = Fixture.repository("bravo", branches: ["x"])
    var state = Fixture.state([delta, alpha, charlie, bravo])
    state.sidebarItems[id: WorktreeID("/tmp/delta/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]
    state.sidebarItems[id: WorktreeID("/tmp/bravo/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]

    let structure = state.computeSidebarStructure(
      groupPinned: false, groupActive: false, sectionSort: .alphabetical, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [bravo.id, delta.id, alpha.id, charlie.id])
  }

  @Test func aProjectThatGoesQuietReturnsToItsPlace() {
    let alpha = Fixture.repository("alpha")
    let bravo = Fixture.repository("bravo")
    let charlie = Fixture.repository("charlie", branches: ["x"])
    var state = Fixture.state([alpha, bravo, charlie])
    let row = WorktreeID("/tmp/charlie/x")
    state.sidebarItems[id: row]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
    let lifted = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)
    #expect(Fixture.sectionIDs(lifted) == [charlie.id, alpha.id, bravo.id])

    state.sidebarItems[id: row]?.agentSnapshot.agents = []
    let quiet = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(quiet) == [alpha.id, bravo.id, charlie.id])
  }
}

@MainActor
struct SidebarActiveProjectsReorderTests {
  private typealias Fixture = ActiveProjectsFixture

  @Test func dragIsOffWhileAnActiveProjectIsLiftedOutOfItsPlace() {
    let alpha = Fixture.repository("alpha")
    let bravo = Fixture.repository("bravo", branches: ["x"])
    var state = Fixture.state([alpha, bravo])
    state.sidebarItems[id: WorktreeID("/tmp/bravo/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]

    let structure = state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)

    #expect(!structure.allowsRepositoryReordering)
  }

  @Test func dragStaysOnWhileTheShownOrderIsTheSavedOrder() {
    let alpha = Fixture.repository("alpha", branches: ["x"])
    let bravo = Fixture.repository("bravo")
    var state = Fixture.state([alpha, bravo])
    #expect(
      state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)
        .allowsRepositoryReordering)

    state.sidebarItems[id: WorktreeID("/tmp/alpha/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]
    #expect(
      state.computeSidebarStructure(groupPinned: false, groupActive: false, activeProjectsFirst: true)
        .allowsRepositoryReordering)
  }

  @Test func dragStaysOnWhenOnlyAHiddenProjectIsPassedOver() {
    let folder = Fixture.folder("folder")
    let alpha = Fixture.repository("alpha", branches: ["x"])
    let bravo = Fixture.repository("bravo")
    var state = Fixture.state([folder, alpha, bravo])
    Fixture.pin(Repository.folderWorktreeID(for: folder.rootURL), in: folder.id, state: &state)
    state.sidebarItems[id: WorktreeID("/tmp/alpha/x")]?.agentSnapshot.agents = [.init(agent: .claude, activity: .idle)]

    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: false, activeProjectsFirst: true)

    #expect(Fixture.sectionIDs(structure) == [alpha.id, bravo.id])
    #expect(structure.allowsRepositoryReordering)
  }

  @Test func dragIsOffUnderByName() {
    let state = Fixture.state([Fixture.repository("alpha"), Fixture.repository("bravo")])
    #expect(
      !state.computeSidebarStructure(
        groupPinned: false, groupActive: false, sectionSort: .alphabetical, activeProjectsFirst: true
      ).allowsRepositoryReordering)
  }
}
