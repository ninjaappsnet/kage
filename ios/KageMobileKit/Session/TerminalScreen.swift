import Foundation
import Synchronization

/// One session's screen as this device sees it. It only shows: nothing here sends anything to the session.
final class TerminalScreen: Sendable {
  static let longestHold = Duration.seconds(1)
  static let unknownSize = (rows: 24, columns: 80)

  private static let logger = SupaLogger("TerminalScreen")

  private struct Hold: Equatable {
    var terminal: Int
    var number: Int
  }

  private struct Contents {
    var engine: TerminalEngine?
    var terminals = 0
    var hold: Hold?
    var holdExpiry: Task<Void, Never>?
    var watchers: [UUID: AsyncStream<Void>.Continuation] = [:]
  }

  private let contents = Mutex(Contents())
  private let clock: any Clock<Duration>

  init(clock: any Clock<Duration> = ContinuousClock()) { self.clock = clock }

  deinit {
    contents.withLock { contents in
      contents.holdExpiry?.cancel()
      for watcher in contents.watchers.values { watcher.finish() }
    }
  }

  func apply(_ frame: SessionFrame) {
    contents.withLock { contents in
      switch frame {
      case .screen(let screen):
        contents.terminals += 1
        contents.engine = Self.engine(number: contents.terminals, showing: screen)
      case .output(let output):
        contents.engine?.feed(output)
      case .ended:
        contents.engine?.endHold()
      }
      watchHold(&contents)
      Self.announce(contents)
    }
  }

  func clear() {
    contents.withLock { contents in
      contents.engine = nil
      watchHold(&contents)
      Self.announce(contents)
    }
  }

  func picture(_ window: TerminalWindow = .sessionRows) -> TerminalPicture {
    contents.withLock { $0.engine?.picture(window) ?? .empty }
  }

  /// Says that the picture may have changed. Changes that come before the last one was taken up are announced once,
  /// so a view that takes a picture per display frame draws at most once per frame, and never while nothing happens.
  func changes() -> AsyncStream<Void> {
    let (stream, watcher) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let id = UUID()
    watcher.onTermination = { [weak self] _ in
      self?.contents.withLock { _ = $0.watchers.removeValue(forKey: id) }
    }
    contents.withLock { $0.watchers[id] = watcher }
    watcher.yield()
    return stream
  }

  private static func engine(number: Int, showing screen: DeviceWatchScreen) -> TerminalEngine? {
    let isKnown = screen.rows > 0 && screen.columns > 0
    let size = isKnown ? (rows: screen.rows, columns: screen.columns) : unknownSize
    guard let engine = TerminalEngine(number: number, columns: size.columns, rows: size.rows) else {
      logger.error("No memory for a \(size.columns)x\(size.rows) terminal")
      return nil
    }
    engine.feed(screen.content)
    engine.capture()
    return engine
  }

  private static func announce(_ contents: Contents) {
    for watcher in contents.watchers.values { watcher.yield() }
  }

  private func watchHold(_ contents: inout Contents) {
    let hold = contents.engine.flatMap { $0.isHeld ? Hold(terminal: contents.terminals, number: $0.holdsBegun) : nil }
    guard hold != contents.hold else { return }
    contents.hold = hold
    contents.holdExpiry?.cancel()
    contents.holdExpiry = hold.map { hold in
      Task { [weak self, clock] in
        guard (try? await clock.sleep(for: Self.longestHold)) != nil else { return }
        self?.giveUp(hold)
      }
    }
  }

  private func giveUp(_ hold: Hold) {
    contents.withLock { contents in
      guard contents.hold == hold else { return }
      contents.hold = nil
      contents.engine?.endHold()
      Self.announce(contents)
    }
  }

  func withEngine<Value: Sendable>(_ body: @Sendable (TerminalEngine) -> Value) -> Value? {
    contents.withLock { contents in contents.engine.map(body) }
  }
}
