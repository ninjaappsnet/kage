import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// Who the Claude account of a terminal tab is logged in as, shown after the tab
/// title once more than one account exists. Reads the account each surface
/// actually started with, so it stays right after the default or a repository
/// override changes, and follows renames and another login live. Renders nothing
/// for content that isn't a terminal session.
struct ClaudeAccountTabTag: View {
  let contentID: UUID

  @SharedReader(.claudeAccountsFile) private var file
  @Environment(\.claudeAccountsStore) private var store

  var body: some View {
    if let label = Self.label(
      contentID: contentID, file: file, accountIDs: ClaudeSurfaceAccountRegistry.shared.accountIDs)
    {
      Text(label)
        .appFont(.caption2)
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(.quaternary, in: .capsule)
        .fixedSize()
        .layoutPriority(1)
        .help(Self.help(name: nameOnThisMac ?? label))
        .accessibilityLabel("Claude account \(label)")
    }
  }

  private var nameOnThisMac: String? {
    guard let store, let account = file.account(id: ClaudeSurfaceAccountRegistry.shared.accountIDs[contentID]) else {
      return nil
    }
    return store.state.nameOnThisMac(of: account)
  }

  static func help(name: String) -> String { "This tab's Claude account is logged in as \(name)" }

  /// The account name to show, or nil with a single account (nothing to tell
  /// apart) or for a surface whose account is unknown or was removed.
  static func label(
    contentID: UUID,
    file: ClaudeAccountsFile,
    accountIDs: [UUID: ClaudeAccountID]
  ) -> String? {
    guard file.allAccounts.count > 1, let account = file.account(id: accountIDs[contentID]) else { return nil }
    return account.name
  }
}
