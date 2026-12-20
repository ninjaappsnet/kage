import Foundation
import Synchronization

@testable import KageMobileKit

/// A video in memory, given out in pieces as the Mac does. It can stop answering after some bytes, like a Mac whose
/// answers are still on the way.
final class ServedVideo: Sendable {
  private struct Served {
    var asks: [Range<Int64>] = []
    var given = 0
    var waiting: [CheckedContinuation<Void, Never>] = []
    var isFree: Bool
    var underway = 0
    var mostUnderway = 0
  }

  static let version = "one"

  let data: Data
  private let holdsAfter: Int
  private let served: Mutex<Served>

  init(_ data: Data, holdsAfter: Int = .max) {
    (self.data, self.holdsAfter) = (data, holdsAfter)
    served = Mutex(Served(isFree: holdsAfter == .max))
  }

  var asks: [Range<Int64>] { served.withLock { $0.asks } }
  var given: Int { served.withLock { $0.given } }
  var mostUnderway: Int { served.withLock { $0.mostUnderway } }
  var isHolding: Bool { served.withLock { !$0.waiting.isEmpty } }

  var pieces: MacFiles.Pieces {
    { _, bytes, _ in
      let mustWait = self.served.withLock { served in
        served.asks.append(bytes)
        served.underway += 1
        served.mostUnderway = max(served.mostUnderway, served.underway)
        return !served.isFree && served.given >= self.holdsAfter
      }
      defer { self.served.withLock { $0.underway -= 1 } }
      if mustWait { await self.waitsToBeFreed() }
      return self.piece(bytes)
    }
  }

  func free() {
    let waiting = served.withLock { served in
      defer { served.waiting = [] }
      served.isFree = true
      return served.waiting
    }
    for waiter in waiting { waiter.resume() }
  }

  func video(_ name: String = "clip.mp4") async -> FileVideo {
    let video = FileVideo(
      name: name, size: Int64(data.count),
      loader: VideoLoader("/tmp/" + name, size: Int64(data.count), version: Self.version))
    await video.loader.connected(VideoLoader.Link(generation: 1, pieces: pieces))
    return video
  }

  func answer(_ ask: ScriptedFiles.Ask) throws -> ScriptedFiles.Reply {
    switch ask {
    case .stat: .info(RemoteFileStatResult(kind: .file, size: Int64(data.count), mtime: 0))
    case .piece(_, let bytes, _): .piece(piece(bytes))
    case .list, .read: throw RemoteFileError(code: .badRequest, message: "A video is read in pieces.")
    }
  }

  private func waitsToBeFreed() async {
    await withCheckedContinuation { waiter in
      let isFree = served.withLock { served in
        if !served.isFree { served.waiting.append(waiter) }
        return served.isFree
      }
      if isFree { waiter.resume() }
    }
  }

  private func piece(_ bytes: Range<Int64>) -> DeviceVideoPiece {
    let range = Int(bytes.lowerBound)..<min(data.count, Int(bytes.upperBound))
    served.withLock { $0.given += range.count }
    return DeviceVideoPiece(
      data: data.subdata(in: range), offset: bytes.lowerBound, size: Int64(data.count), version: Self.version)
  }
}
