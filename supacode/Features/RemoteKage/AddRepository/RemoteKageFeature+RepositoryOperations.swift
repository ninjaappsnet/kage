import ComposableArchitecture
import Foundation
import Sharing

/// Adding a folder, cloning or opening Home on a remote host
/// (`kage host repo`). Each request keeps one operation id across retries;
/// the host journals it (`HostRepositoryJournal`) and its snapshots report
/// the outcome. Modelled in `formal/remote-add-repository/AddRepository.tla`.
extension RemoteKageFeature {
  @CasePathable
  enum RepositoryOperationAction: Equatable {
    case submit(RemoteKageHost.ID, HostRepositoryRequest)
    case answered(UUID, Result<HostRepositoryAnswer, RemoteKageError>)
    case retry(UUID)
    case dismiss(UUID)
    /// At launch: send again whatever was not settled.
    case resume
    case headingCommand(RemoteKageHost.ID, SidebarMachineHeadingCommand)
    case draftChanged(RemoteKageAddRepositoryDraft?)
    case draftSubmitted
  }

  nonisolated enum RepositoryOperationCancelID: Hashable, Sendable {
    case send(UUID)
    case retry(UUID)
  }

  func repositoryOperation(_ action: RepositoryOperationAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .submit(let hostID, let request):
      return submitRepositoryOperation(hostID, request, &state)
    case .answered(let id, let result):
      return repositoryOperationAnswered(id, result, &state)
    case .retry(let id):
      guard let operation = state.repositoryOperations[id], operation.phase == .unknown else { return .none }
      state.$repositoryOperations.withLock {
        $0.update(id) { operation in
          operation.phase = .sending
          operation.retryCount += 1
        }
      }
      guard let sending = state.repositoryOperations[id] else { return .none }
      return sendRepositoryOperation(sending, state)
    case .dismiss(let id):
      state.$repositoryOperations.withLock { $0.remove(id) }
      return .merge(
        .cancel(id: RepositoryOperationCancelID.send(id)), .cancel(id: RepositoryOperationCancelID.retry(id)))
    case .headingCommand(let hostID, let command):
      return repositoryHeadingCommand(hostID, command, &state)
    case .draftChanged(let draft):
      state.addRepositoryDraft = draft
      return .none
    case .draftSubmitted:
      return repositoryDraftSubmitted(&state)
    case .resume:
      state.$repositoryOperations.withLock { $0.restartedAfterLaunch() }
      let unanswered = state.repositoryOperations.operations.filter { $0.phase == .unknown }.map(\.id)
      return .merge(unanswered.map { .send(.repositoryOperations(.retry($0))) })
    }
  }

  private func submitRepositoryOperation(
    _ hostID: RemoteKageHost.ID, _ request: HostRepositoryRequest, _ state: inout State
  ) -> Effect<Action> {
    guard state.host(hostID) != nil else { return .none }
    switch request.validated() {
    case .failure(let problem):
      let operation = RemoteKageRepositoryOperation(hostID: hostID, request: request, phase: .failed(problem.message))
      state.$repositoryOperations.withLock { $0.insert(operation) }
      return .none
    case .success(let checked):
      let operation = RemoteKageRepositoryOperation(hostID: hostID, request: checked, phase: .sending)
      state.$repositoryOperations.withLock { $0.insert(operation) }
      return sendRepositoryOperation(operation, state)
    }
  }

  private func repositoryOperationAnswered(
    _ id: UUID, _ result: Result<HostRepositoryAnswer, RemoteKageError>, _ state: inout State
  ) -> Effect<Action> {
    guard let operation = state.repositoryOperations[id] else { return .none }
    let generation = state.fetchGenerations[operation.hostID] ?? 0
    state.$repositoryOperations.withLock { $0.answered(id, result, generation: generation) }
    guard let updated = state.repositoryOperations[id], updated.phase != operation.phase else { return .none }
    switch updated.phase {
    case .unknown:
      @Dependency(\.continuousClock) var clock
      let delay = updated.retryDelay
      return .run { send in
        try await clock.sleep(for: .seconds(delay))
        await send(.repositoryOperations(.retry(id)))
      }
      .cancellable(id: RepositoryOperationCancelID.retry(id), cancelInFlight: true)
    case .waiting, .resolving:
      return refreshSnapshot(operation.hostID, &state)
    case .added:
      return repositoryOperationAdded(id, &state, refreshIfMissing: true)
    case .sending, .failed, .needsUpdate:
      return .none
    }
  }

  private func repositoryHeadingCommand(
    _ hostID: RemoteKageHost.ID, _ command: SidebarMachineHeadingCommand, _ state: inout State
  ) -> Effect<Action> {
    let parent = RemoteKageAddRepositoryDefaults.parentFolder(in: state.snapshot(for: hostID))
    switch command {
    case .addFolder:
      var draft = RemoteKageAddRepositoryDraft(hostID: hostID, mode: .add)
      draft.path = parent.hasSuffix("/") ? parent : parent + "/"
      state.addRepositoryDraft = draft
      return .none
    case .cloneRepository:
      var draft = RemoteKageAddRepositoryDraft(hostID: hostID, mode: .clone)
      draft.parent = parent
      state.addRepositoryDraft = draft
      return .none
    case .homeTerminal:
      @Dependency(\.uuid) var uuid
      @Dependency(\.date.now) var now
      let request = HostRepositoryRequest(operationID: uuid(), createdAt: now, kind: .home)
      return .send(.repositoryOperations(.submit(hostID, request)))
    }
  }

  private func repositoryDraftSubmitted(_ state: inout State) -> Effect<Action> {
    guard var draft = state.addRepositoryDraft else { return .none }
    @Dependency(\.uuid) var uuid
    @Dependency(\.date.now) var now
    let request = draft.request(id: uuid(), createdAt: now)
    if case .failure(let problem) = request.validated() {
      draft.problem = problem.message
      state.addRepositoryDraft = draft
      return .none
    }
    state.addRepositoryDraft = nil
    return .send(.repositoryOperations(.submit(draft.hostID, request)))
  }

  /// Called with each snapshot the reducer accepts.
  func repositoryOperationsSnapshotApplied(
    _ hostID: RemoteKageHost.ID, _ snapshot: HostSnapshot, generation: Int, _ state: inout State
  ) -> Effect<Action> {
    let waiting = state.repositoryOperations.operations(on: hostID).filter {
      $0.phase.isPending || ($0.phase == .added && !$0.revealed)
    }
    guard !waiting.isEmpty else { return .none }
    state.$repositoryOperations.withLock { _ = $0.applySnapshot(snapshot, hostID: hostID, generation: generation) }
    let toReveal = state.repositoryOperations.operations(on: hostID).filter { $0.phase == .added && !$0.revealed }
    return .merge(toReveal.map { repositoryOperationAdded($0.id, &state, refreshIfMissing: false) })
  }

  private func sendRepositoryOperation(_ operation: RemoteKageRepositoryOperation, _ state: State) -> Effect<Action> {
    guard let host = state.host(operation.hostID) else { return .none }
    @Dependency(\.remoteKageClient) var client
    let reportedCLIPath = state.snapshot(for: host.id)?.cliPath ?? ""
    let cliPath = reportedCLIPath.isEmpty ? RemoteKageCommand.defaultCLIPath : reportedCLIPath
    let request = operation.request
    let id = operation.id
    return .run { send in
      do {
        let answer = try await client.repositoryCommand(host, cliPath, request)
        await send(.repositoryOperations(.answered(id, .success(answer))))
      } catch is CancellationError {
        return
      } catch {
        await send(.repositoryOperations(.answered(id, .failure(.wrapping(error)))))
      }
    }
    .cancellable(id: RepositoryOperationCancelID.send(id), cancelInFlight: true)
  }

  /// Reveals the new project once a snapshot shows it; Home is also selected,
  /// with a tab opened when it has none. Until then the next snapshot tries again.
  private func repositoryOperationAdded(_ id: UUID, _ state: inout State, refreshIfMissing: Bool) -> Effect<Action> {
    guard let operation = state.repositoryOperations[id], !operation.revealed else { return .none }
    guard let snapshot = state.snapshot(for: operation.hostID),
      let target = operation.targetPath ?? (operation.request.kind == .home ? snapshot.homePath : nil),
      let repository = snapshot.repositories.first(where: { $0.rootPath == target }),
      let worktree = repository.worktrees.first(where: \.isMain) ?? repository.worktrees.first
    else { return refreshIfMissing ? refreshSnapshot(operation.hostID, &state) : .none }
    state.$repositoryOperations.withLock { $0.update(id) { $0.revealed = true } }
    let selection = RemoteKageSelection(hostID: operation.hostID, worktreeID: worktree.id)
    let model = RemoteKageSidebarModel.make(hosts: state.hosts, hostStates: state.hostStates)
    if let revealTarget = model.revealTarget(for: selection) {
      @Shared(.remoteKageSidebarExpansion) var expansion
      @Shared(.remoteKageWorkspaceFilter) var workspaceFilter
      let expanded = expansion.revealing(revealTarget)
      if expanded != expansion { $expansion.withLock { $0 = expanded } }
      let filtered = workspaceFilter.revealing(host: revealTarget.hostID, group: revealTarget.groupID)
      if filtered != workspaceFilter { $workspaceFilter.withLock { $0 = filtered } }
    }
    guard operation.request.kind == .home else { return .none }
    let select: Effect<Action> = .send(.delegate(.selectRemote(selection)))
    guard worktree.tabs.isEmpty else { return select }
    return .concatenate(select, .send(.newTab(selection, command: nil)))
  }
}
