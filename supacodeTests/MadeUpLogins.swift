import ComposableArchitecture
import Foundation

@testable import supacode

/// Config folders with made-up logins. Every `put` is a new version of the folder's file.
nonisolated final class MadeUpLogins: Sendable {
  private struct Folder {
    var person: String?
    var version: UInt64 = 0
  }

  private let folders = LockIsolated<[ClaudeAccountID: Folder]>([:])
  private let readCount = LockIsolated(0)

  init(_ people: [ClaudeAccountID: String] = [:]) {
    for (id, person) in people { put(person, in: id) }
  }

  var reads: Int { readCount.value }

  func person(in id: ClaudeAccountID) -> String? { folders.value[id]?.person }

  /// Nil: a file that can't be read or names nobody.
  func put(_ person: String?, in id: ClaudeAccountID) {
    folders.withValue {
      $0[id, default: Folder()].person = person
      $0[id]?.version += 1
    }
  }

  var client: ClaudeLoginClient {
    ClaudeLoginClient(
      stamp: { [folders] account in
        folders.value[account.id].map {
          ClaudeLoginStamp(inode: $0.version, size: 1, seconds: 0, nanoseconds: 0)
        }
      },
      login: { [folders, readCount] account, _ in
        readCount.withValue { $0 += 1 }
        return folders.value[account.id]?.person.map {
          ClaudeLogin(fingerprint: $0, email: "\($0)@example.com", organisation: "Example")
        }
      }
    )
  }
}
