import Dispatch

final class HeldSignature: Sendable {
  private let released = DispatchSemaphore(value: 0)
  private let begun: AsyncStream<Void>
  private let begins: AsyncStream<Void>.Continuation

  init() { (begun, begins) = AsyncStream.makeStream() }

  func hold() {
    begins.yield()
    released.wait()
  }

  func hasBegun() async { _ = await begun.first { _ in true } }

  func release() { released.signal() }

  func release(after seconds: Double) {
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [released] in released.signal() }
  }
}
