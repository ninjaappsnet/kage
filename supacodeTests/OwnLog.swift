import Foundation
import OSLog

/// What this process logged. A read can take seconds, so it waits on a thread of its own: a living `TestStore` sends
/// even a `@concurrent` function to the main thread, in the way of all other tests.
nonisolated enum OwnLog {
  static func messages(
    since start: Date? = nil, holding words: String? = nil,
    reading: @escaping @Sendable (Date?, String?) throws -> [String] = { try read(since: $0, holding: $1) }
  ) async throws -> [String] {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global().async { continuation.resume(with: Result { try reading(start, words) }) }
    }
  }

  /// A line can reach the log's store later than its writer goes on, on a busy Mac by seconds.
  static func arrived(
    since start: Date, holding words: String,
    reading: @escaping @Sendable (Date?, String?) throws -> [String] = { try read(since: $0, holding: $1) }
  ) async throws -> [String] {
    while true {
      try Task.checkCancellation()
      let found = try await messages(since: start, holding: words, reading: reading)
      if !found.isEmpty { return found }
    }
  }

  private static func read(since start: Date?, holding words: String?) throws -> [String] {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let isWanted = words.map { NSPredicate(format: "composedMessage CONTAINS %@", $0) }
    return try store.getEntries(at: start.map(store.position(date:)), matching: isWanted).map(\.composedMessage)
  }
}
