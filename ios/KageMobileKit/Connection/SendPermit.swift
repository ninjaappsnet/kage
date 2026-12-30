import Synchronization

/// Whether something may still be handed to its connection. Made in the step that starts it and withdrawn, for good, in
/// the step that cuts it off, because a cancel can come before what it is meant for has begun, or while its channel is
/// still opening.
public struct SendPermit: Hashable, Sendable {
  private final class Standing: Sendable { let isWithdrawn = Mutex(false) }

  private let standing: Standing?

  /// For what ends with its connection and with nothing else.
  static let whileConnected = SendPermit(standing: nil)

  init() { self.init(standing: Standing()) }

  private init(standing: Standing?) { self.standing = standing }

  public static func == (first: SendPermit, second: SendPermit) -> Bool { first.standing === second.standing }

  public func hash(into hasher: inout Hasher) { hasher.combine(standing.map(ObjectIdentifier.init)) }

  func withdraw() { standing?.isWithdrawn.withLock { $0 = true } }

  /// Throws once it was withdrawn, for work before a hand-over. Only ``handOver(_:)`` leaves no moment after its look.
  func check() throws { try handOver {} }

  /// Looks and hands over in one step, or throws and hands over nothing.
  func handOver(_ write: () -> Void) throws {
    guard let standing else { return write() }
    try standing.isWithdrawn.withLock { isWithdrawn in
      guard !isWithdrawn else { throw CancellationError() }
      write()
    }
  }
}
