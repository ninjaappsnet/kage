import Foundation
import Synchronization

@testable import KageMobileKit

final class ScriptedFiles: Sendable {
  enum Ask: Equatable {
    case list(String, showsHidden: Bool)
    case stat(String)
    case read(String, largest: Int64)
    case piece(String, Range<Int64>, version: String?)
  }

  enum Reply {
    case entries([RemoteFileListResult.Entry])
    case info(RemoteFileStatResult)
    case contents(Data)
    case piece(DeviceVideoPiece)
  }

  private struct Script {
    var asks: [Ask] = []
    var waiting: [Int: CheckedContinuation<Reply, any Error>] = [:]
    var numbers: [UUID: Int] = [:]
    var answered = 0
    var abandoned: Set<Int> = []
    var video: ServedVideo?
  }

  static let none = MacFiles(
    list: { _, _ in throw KageSSHError.closed }, stat: { _ in throw KageSSHError.closed },
    read: { _, _ in throw KageSSHError.closed })

  private let script = Mutex(Script())

  var asks: [Ask] { script.withLock { $0.asks } }
  var answered: Int { script.withLock { $0.answered } }
  var abandoned: Set<Int> { script.withLock { $0.abandoned } }

  var client: MacFiles {
    MacFiles(
      list: { folder, showsHidden in
        guard case .entries(let entries) = try await self.ask(.list(folder, showsHidden: showsHidden)) else {
          throw MacFilesProblem.unreadable
        }
        return entries
      },
      stat: { path in
        guard case .info(let info) = try await self.ask(.stat(path)) else { throw MacFilesProblem.unreadable }
        return info
      },
      read: { file, largest in
        guard case .contents(let data) = try await self.ask(.read(file, largest: largest)) else {
          throw MacFilesProblem.unreadable
        }
        return RemoteFileReadResult(data: data, size: Int64(data.count), mtime: 0)
      })
  }

  /// What Claude names: those files can also be videos.
  var named: MacFiles {
    var files = client
    files.pieces = { video, bytes, version in
      guard case .piece(let piece) = try await self.ask(.piece(video, bytes, version: version)) else {
        throw MacFilesProblem.unreadable
      }
      return piece
    }
    return files
  }

  /// From now on the Mac answers by itself with this video, or waits again to be answered for.
  func serve(_ video: ServedVideo?) { script.withLock { $0.video = video } }

  func answer(_ number: Int, _ reply: Result<Reply, any Error>) {
    let waiting = script.withLock { script in
      script.answered += 1
      return script.waiting.removeValue(forKey: number)
    }
    waiting?.resume(with: reply)
  }

  func list(_ number: Int, _ names: String...) {
    answer(number, .success(.entries(names.map { .file($0) })))
  }

  private func ask(_ ask: Ask) async throws -> Reply {
    let video = script.withLock { script in
      if script.video != nil { script.asks.append(ask) }
      return script.video
    }
    if let video { return try video.answer(ask) }
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { waiting in
        script.withLock { script in
          let number = script.asks.count
          script.asks.append(ask)
          (script.waiting[number], script.numbers[call]) = (waiting, number)
          if Task.isCancelled { script.abandoned.insert(number) }
        }
      }
    } onCancel: {
      script.withLock { script in
        if let number = script.numbers[call] { script.abandoned.insert(number) }
      }
    }
  }
}

extension RemoteFileListResult.Entry {
  static func file(_ name: String, size: Int64 = 1) -> Self { Self(name: name, kind: .file, size: size, mtime: 0) }
  static func folder(_ name: String) -> Self { Self(name: name, kind: .dir, size: 0, mtime: 0) }
  static func link(_ name: String, to target: RemoteFileKind?) -> Self {
    Self(name: name, kind: .symlink, size: 0, mtime: 0, targetKind: target)
  }
}

extension FilesFeature.Shown {
  var names: [String]? {
    guard case .folder(let rows) = self else { return nil }
    return rows.map(\.name)
  }
}
