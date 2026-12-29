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

  private static func read(since start: Date?, holding words: String?) throws -> [String] {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let isWanted = words.map { NSPredicate(format: "composedMessage CONTAINS %@", $0) }
    return try store.getEntries(at: start.map(store.position(date:)), matching: isWanted).map(\.composedMessage)
  }
}
