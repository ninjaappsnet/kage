import ComposableArchitecture
import CryptoKit
import Foundation

/// Names follow the login: Kage looks at which login each folder holds, and asks anew after a change.
extension ClaudeAccountsFeature {
  @CasePathable
  enum LoginsAction {
    case look
    /// The folders whose `.claude.json` is another version than at the last look.
    case seen([FolderLook])
    case askAgain(ClaudeAccountID)
  }

  nonisolated struct FolderLook: Equatable, Sendable {
    var accountID: ClaudeAccountID
    var stamp: ClaudeLoginStamp?
    var login: ClaudeLogin?
  }

  nonisolated static let loginLookInterval: Duration = .seconds(10)
  /// How long after a change its first question waits: a login is written in two places, one after the other.
  nonisolated static let loginSettlingTime: Duration = .seconds(10)
  /// How long after the first question the same is asked once more, in case it came too early.
  nonisolated static let loginSecondQuestionDelay: Duration = .seconds(60)

  func reduceLogins(_ state: inout State, _ action: LoginsAction) -> Effect<Action> {
    switch action {
    case .look:
      guard let look = Self.loginLook(&state) else { return .none }
      return .run { send in
        let seen = await look.changedFolders()
        if !seen.isEmpty { await send(.logins(.seen(seen))) }
      }
      .cancellable(id: CancelID.loginLook, cancelInFlight: true)

    case .seen(let looks):
      return .merge(state.takeLogins(looks).map { settle($0, &state) })

    case .askAgain(let id):
      state.settlingAccountIDs.remove(id)
      guard let account = state.file.account(id: id) else { return .none }
      state.usages[id]?.fetchedAt = .distantPast
      return askStatus(of: account, state)
    }
  }

  func askStatus(of account: ClaudeAccount, _ state: State) -> Effect<Action> {
    @Dependency(ClaudeAccountsClient.self) var client
    let question = LoginQuestion(account: account, state)
    return .run { [client] send in
      let answer = await Result { try await client.authStatus(account) }
      await send(await question.isAboutTheLoginThere() ? .statusLoaded(account.id, answer) : .logins(.look))
    }
    .cancellable(id: CancelID.status(account.id), cancelInFlight: true)
  }

  func askUsage(of account: ClaudeAccount, _ state: State) -> Effect<Action> {
    @Dependency(ClaudeAccountsClient.self) var client
    let question = LoginQuestion(account: account, state)
    return .run { [client] send in
      let answer = await Result { try await client.usage(account) }
      await send(await question.isAboutTheLoginThere() ? .usageLoaded(account.id, answer) : .logins(.look))
    }
    .cancellable(id: CancelID.usage(account.id), cancelInFlight: true)
  }

  func forgetLogin(of id: ClaudeAccountID, _ state: inout State) -> Effect<Action> {
    state.settlingAccountIDs.remove(id)
    state.loginLooks[id] = nil
    state.$loginNames.withLock { $0.folders[id] = nil }
    if state.file.accounts.isEmpty {
      state.loginLooks = [:]
      state.$loginNames.withLock { $0 = ClaudeLoginNames() }
    }
    return .merge(
      .cancel(id: CancelID.settling(id)), .cancel(id: CancelID.status(id)), .cancel(id: CancelID.usage(id)))
  }

  /// Nil with only the main account: then nothing is looked at.
  static func loginLook(_ state: inout State) -> LoginLook? {
    guard !state.file.accounts.isEmpty else { return nil }
    let key = state.loginNames.key ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    if state.loginNames.key == nil { state.$loginNames.withLock { $0.key = key } }
    return LoginLook(accounts: state.file.allAccounts, key: key, last: state.loginLooks)
  }

  private func settle(_ id: ClaudeAccountID, _ state: inout State) -> Effect<Action> {
    @Dependency(\.continuousClock) var clock
    state.settlingAccountIDs.insert(id)
    state.statuses[id] = .loading
    state.usages[id] = nil
    state.usageFailures[id] = nil
    state.accessTokenRenewals[id] = nil
    state.$file.withLock { _ = $0.loggedInAccountIDs.remove(id) }
    return .merge(
      .cancel(id: CancelID.status(id)),
      .cancel(id: CancelID.usage(id)),
      .run { [clock] send in
        try await clock.sleep(for: Self.loginSettlingTime)
        await send(.logins(.askAgain(id)))
        try await clock.sleep(for: Self.loginSecondQuestionDelay)
        await send(.logins(.askAgain(id)))
      }
      .cancellable(id: CancelID.settling(id), cancelInFlight: true)
    )
  }
}

extension ClaudeAccountsFeature {
  nonisolated struct LoginLook: Sendable {
    let accounts: [ClaudeAccount]
    let key: Data
    let last: [ClaudeAccountID: FolderLook]

    @concurrent
    func changedFolders() async -> [FolderLook] {
      @Dependency(ClaudeLoginClient.self) var client
      return accounts.compactMap { account in
        let stamp = client.stamp(account)
        if let last = last[account.id], last.stamp == stamp { return nil }
        return FolderLook(
          accountID: account.id, stamp: stamp, login: stamp == nil ? nil : client.login(account, key))
      }
    }
  }

  /// The login a folder held when something was asked about it.
  nonisolated struct LoginQuestion: Sendable {
    private let account: ClaudeAccount
    private let asked: ClaudeLoginFingerprint?
    private let key: Data?

    @MainActor
    init(account: ClaudeAccount, _ state: State) {
      self.account = account
      asked = state.file.accounts.isEmpty ? nil : state.loginNames.folders[account.id]
      key = state.loginNames.key
    }

    @concurrent
    func isAboutTheLoginThere() async -> Bool {
      @Dependency(ClaudeLoginClient.self) var client
      guard let asked, let key, let login = client.login(account, key) else { return true }
      return login.fingerprint == asked
    }
  }
}

extension ClaudeAccountsFeature.State {
  /// Takes down what a look found and shows its names. Returns the folders that hold another login than before.
  mutating func takeLogins(_ looks: [ClaudeAccountsFeature.FolderLook]) -> [ClaudeAccountID] {
    guard !file.accounts.isEmpty else { return [] }
    var changed: [ClaudeAccountID] = []
    var folders: [ClaudeLoginNames.Folder] = []
    for look in looks {
      guard let account = file.account(id: look.accountID) else { continue }
      let isFirstLook = loginLooks.updateValue(look, forKey: account.id) == nil
      guard let login = look.login?.fingerprint else { continue }
      let before = loginNames.folders[account.id]
      if login != before, before != nil || !isFirstLook { changed.append(account.id) }
      folders.append(ClaudeLoginNames.Folder(accountID: account.id, name: account.name, login: login))
    }
    var names = loginNames
    names.take(folders)
    if names != loginNames { $loginNames.withLock { $0 = names } }
    showLoginNames()
    return changed
  }

  mutating func rename(_ id: ClaudeAccountID, to name: String) {
    guard file.account(id: id).map({ $0.name != name }) == true else { return }
    if $loginNames.withLock({ $0.rename(loginIn: id, to: name) }) {
      showLoginNames()
    } else {
      $file.withLock { $0.rename(id, to: name) }
    }
  }

  private func showLoginNames() {
    let renamed = file.allAccounts.filter { account in
      loginNames.entry(of: account.id).map { $0.name != account.name } == true
    }
    guard !renamed.isEmpty else { return }
    $file.withLock { file in
      for account in renamed {
        if let entry = loginNames.entry(of: account.id) { file.rename(account.id, to: entry.name) }
      }
    }
  }
}
