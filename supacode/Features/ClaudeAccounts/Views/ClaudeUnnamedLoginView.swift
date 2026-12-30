import SwiftUI

/// A login without a name, as this Mac's windows show it.
nonisolated struct ClaudeUnnamedLogin: Equatable, Sendable {
  var email: String?
  var organisation: String?
  var offered: [String] = []

  var question: String {
    let person = [email, organisation].compactMap { $0 }.joined(separator: " · ")
    return person.isEmpty ? "Click the name to give this login one." : "\(person): click the name to give it one."
  }
}

extension ClaudeAccountsFeature.State {
  func unnamedLogin(in accountID: ClaudeAccountID) -> ClaudeUnnamedLogin? {
    guard let entry = loginNames.entry(of: accountID), !entry.isNamed else { return nil }
    let login = loginLooks[accountID]?.login
    return ClaudeUnnamedLogin(email: login?.email, organisation: login?.organisation, offered: entry.offered)
  }

  /// For tooltips on this Mac: a login without a name is told by its email.
  func nameOnThisMac(of account: ClaudeAccount) -> String {
    guard let email = unnamedLogin(in: account.id)?.email else { return account.name }
    return "\(account.name) (\(email))"
  }
}

struct ClaudeUnnamedLoginView: View {
  let login: ClaudeUnnamedLogin
  let onName: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(login.question)
        .font(.caption)
        .foregroundStyle(.secondary)
      if !login.offered.isEmpty {
        HStack(spacing: 8) {
          ForEach(login.offered, id: \.self) { name in
            Button("Use “\(name)”") { onName(name) }
              .buttonStyle(.link)
              .font(.caption)
              .help("Name this login \(name)")
          }
        }
      }
    }
  }
}
