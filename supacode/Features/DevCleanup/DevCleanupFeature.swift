import ComposableArchitecture
import Foundation

/// Offers to delete regenerable development leftovers after a merge: git-ignored
/// build output in merged worktrees, Xcode data for merged or deleted projects,
/// and large tool caches, on this Mac and on the online remote Kage hosts.
/// Nothing is ever deleted without the review (`DevCleanupReviewFeature`).
///
/// A merge is noticed two ways: a pull request Kage watched goes from open to
/// merged (`pullRequestsObserved`), or a worktree's branch lands in the
/// default branch directly (`repositoryActivity`, checked at most every
/// `activityInterval` per repository against a baseline taken on first look,
/// so neither a launch nor an old merge ever counts).
@Reducer
struct DevCleanupFeature {
  enum Reason: Equatable, Sendable {
    case merge
    case manual
  }

  /// How often a repository's direct merges are checked.
  static let activityInterval: TimeInterval = 120
  /// After an offer, merges stay quiet this long.
  static let offerInterval: TimeInterval = 30 * 60
  /// A merge offers a cleanup only when at least this much would be freed.
  static let minimumOfferKilobytes: Int64 = 100 * 1024

  @ObservableState
  struct State: Equatable {
    /// Settings → Disk Cleanup, on by default.
    @Shared(.appStorage("devCleanupAfterMergeEnabled")) var isEnabled = true
    /// The last merged-or-not seen per worktree path, from pull requests.
    var pullRequestMerged: [String: Bool] = [:]
    /// Worktrees found merged into the default branch, per repository root.
    var mergedByRepository: [String: Set<String>] = [:]
    var lastActivityCheck: [String: Date] = [:]
    var lastOfferedAt: Date?
    var isScanning = false
    /// The outcome of a scan the user asked for, shown in Settings.
    var lastMessage: String?
    @Presents var review: DevCleanupReviewFeature.State?

    var mergedPullRequestWorktrees: [String] {
      pullRequestMerged.filter(\.value).keys.sorted()
    }
  }

  enum Action {
    /// Merged-or-not per worktree path; nil means the worktree has no pull request now.
    case pullRequestsObserved([String: Bool?])
    case repositoryActivity(root: String)
    case directMergesLoaded(root: String, merged: Set<String>)
    case scanNowTapped
    case scan(Reason, DevCleanupInputs)
    case scanFinished(Reason, [DevCleanupMachineScan])
    case review(PresentationAction<DevCleanupReviewFeature.Action>)
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      /// `AppFeature` answers with `.scan` and the current inputs.
      case requestScan(Reason)
    }
  }

  @Dependency(\.date.now) var now
  @Dependency(\.devCleanupClient) var client

  var body: some Reducer<State, Action> {
    Reduce(core)
      .ifLet(\.$review, action: \.review) {
        DevCleanupReviewFeature()
      }
  }

  private func core(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case .pullRequestsObserved(let observed):
      var newlyMerged = false
      for (path, isMerged) in observed {
        // A worktree that moved to a branch without a pull request must not
        // keep counting as merged. Forgetting (not `false`) means a merged
        // pull request seen next is a first sighting, which never triggers.
        guard let isMerged else {
          state.pullRequestMerged.removeValue(forKey: path)
          continue
        }
        if isMerged, state.pullRequestMerged[path] == false { newlyMerged = true }
        state.pullRequestMerged[path] = isMerged
      }
      return newlyMerged ? .send(.delegate(.requestScan(.merge))) : .none

    case .repositoryActivity(let root):
      if let last = state.lastActivityCheck[root], now.timeIntervalSince(last) < Self.activityInterval {
        return .none
      }
      state.lastActivityCheck[root] = now
      let merged = state.mergedPullRequestWorktrees
      return .run { [client] send in
        guard let found = try? await client.mergedWorktrees(root, merged) else { return }
        await send(.directMergesLoaded(root: root, merged: found))
      }

    case .directMergesLoaded(let root, let merged):
      let previous = state.mergedByRepository[root]
      state.mergedByRepository[root] = merged
      guard let previous, !merged.subtracting(previous).isEmpty else { return .none }
      return .send(.delegate(.requestScan(.merge)))

    case .scanNowTapped:
      state.lastMessage = nil
      return .send(.delegate(.requestScan(.manual)))

    case .scan(let reason, let inputs):
      return startScan(&state, reason: reason, inputs: inputs)

    case .scanFinished(let reason, let scans):
      return finishScan(&state, reason: reason, scans: scans)

    case .review:
      return .none

    case .delegate:
      return .none
    }
  }

  private func startScan(_ state: inout State, reason: Reason, inputs: DevCleanupInputs) -> Effect<Action> {
    guard !state.isScanning, state.review == nil else { return .none }
    if reason == .merge {
      guard state.isEnabled else { return .none }
      if let last = state.lastOfferedAt, now.timeIntervalSince(last) < Self.offerInterval { return .none }
    }
    state.isScanning = true
    let targets = inputs.targets(mergedWorktrees: state.mergedPullRequestWorktrees)
    return .run { [client] send in
      let scans = await withTaskGroup(of: (Int, DevCleanupMachineScan).self) { group in
        for (index, target) in targets.enumerated() {
          group.addTask {
            do {
              return (index, DevCleanupMachineScan(target: target, candidates: try await client.scan(target)))
            } catch {
              return (index, DevCleanupMachineScan(target: target, candidates: [], error: error.localizedDescription))
            }
          }
        }
        var results: [(Int, DevCleanupMachineScan)] = []
        for await result in group { results.append(result) }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
      }
      await send(.scanFinished(reason, scans))
    }

  }

  private func finishScan(_ state: inout State, reason: Reason, scans: [DevCleanupMachineScan]) -> Effect<Action> {
    state.isScanning = false
    let total = scans.reduce(Int64(0)) { $0 + $1.totalKilobytes }
    let offered = scans.filter { !$0.candidates.isEmpty }
    if offered.isEmpty {
      if reason == .manual {
        let errors = scans.compactMap { scan in scan.error.map { "\(scan.target.name): \($0)" } }
        state.lastMessage = errors.isEmpty ? "Nothing to clean up." : errors.joined(separator: "\n")
      }
      return .none
    }
    if reason == .merge, total < Self.minimumOfferKilobytes { return .none }
    state.lastOfferedAt = now
    state.review = DevCleanupReviewFeature.State(machines: scans)
    return .none

  }
}

/// The review: every candidate grouped by machine and kind, the safe groups
/// ticked; deletes only what stays ticked, and says what was freed.
@Reducer
struct DevCleanupReviewFeature {
  @ObservableState
  struct State: Equatable {
    enum Phase: Equatable {
      case reviewing
      case deleting
      case finished(freedKilobytes: Int64, problems: [String])
    }

    var machines: [DevCleanupMachineScan]
    var selected: Set<DevCleanupItemID>
    var phase: Phase = .reviewing

    init(machines: [DevCleanupMachineScan]) {
      self.machines = machines
      selected = Set(
        machines.flatMap { machine in
          machine.candidates
            .filter(\.category.isSelectedByDefault)
            .map { DevCleanupItemID(machine: machine.id, path: $0.path) }
        }
      )
    }

    var selectedKilobytes: Int64 {
      machines.reduce(0) { total, machine in
        total
          + machine.candidates
          .filter { selected.contains(DevCleanupItemID(machine: machine.id, path: $0.path)) }
          .reduce(0) { $0 + $1.kilobytes }
      }
    }

    func ids(machine: String, category: DevCleanupCategory) -> [DevCleanupItemID] {
      machines.first { $0.id == machine }?.candidates
        .filter { $0.category == category }
        .map { DevCleanupItemID(machine: machine, path: $0.path) } ?? []
    }
  }

  enum Action {
    case toggleItem(DevCleanupItemID)
    case toggleGroup(machine: String, category: DevCleanupCategory)
    case deleteTapped
    case deleteFinished(freedKilobytes: Int64, problems: [String])
    case cancelTapped
    case doneTapped
  }

  /// One machine's share of a delete.
  struct Deletion: Sendable {
    var target: DevCleanupTarget
    var paths: [String]
    var sizes: [String: Int64]
  }

  @Dependency(\.devCleanupClient) var client
  @Dependency(\.dismiss) var dismiss

  var body: some Reducer<State, Action> {
    Reduce(core)
  }

  private func core(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case .toggleItem(let id):
      guard state.phase == .reviewing else { return .none }
      if state.selected.contains(id) { state.selected.remove(id) } else { state.selected.insert(id) }
      return .none

    case .toggleGroup(let machine, let category):
      guard state.phase == .reviewing else { return .none }
      let ids = state.ids(machine: machine, category: category)
      if ids.allSatisfy(state.selected.contains) {
        state.selected.subtract(ids)
      } else {
        state.selected.formUnion(ids)
      }
      return .none

    case .deleteTapped:
      guard state.phase == .reviewing, !state.selected.isEmpty else { return .none }
      state.phase = .deleting
      let work: [Deletion] = state.machines.compactMap { machine in
        let chosen = machine.candidates.filter {
          state.selected.contains(DevCleanupItemID(machine: machine.id, path: $0.path))
        }
        guard !chosen.isEmpty else { return nil }
        let sizes = Dictionary(chosen.map { ($0.path, $0.kilobytes) }, uniquingKeysWith: { first, _ in first })
        return Deletion(target: machine.target, paths: chosen.map(\.path).sorted(), sizes: sizes)
      }
      return .run { [client] send in
        var freed: Int64 = 0
        var problems: [String] = []
        for deletion in work {
          let (target, paths, sizes) = (deletion.target, deletion.paths, deletion.sizes)
          do {
            let result = try await client.delete(target, paths)
            freed += result.deleted.reduce(0) { $0 + (sizes[$1] ?? 0) }
            problems += result.skipped.map { "\($0) was not deleted: it no longer looks safe to delete." }
            problems += result.failed.map { "\($0) couldn’t be deleted." }
          } catch {
            problems.append("\(target.name): \(error.localizedDescription)")
          }
        }
        await send(.deleteFinished(freedKilobytes: freed, problems: problems))
      }

    case .deleteFinished(let freed, let problems):
      state.phase = .finished(freedKilobytes: freed, problems: problems)
      return .none

    case .cancelTapped, .doneTapped:
      guard state.phase != .deleting else { return .none }
      return .run { [dismiss] _ in await dismiss() }
    }
  }
}
