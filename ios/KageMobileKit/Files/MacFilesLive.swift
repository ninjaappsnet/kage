import Foundation
import NIOCore
import Synchronization

/// Hands out one file session per connection and kind of channel, for as long as anybody uses it.
final class MacFilesSessions: Sendable {
  private struct Current {
    weak var session: MacFilesSession?
  }

  private let connection: HeldConnection
  private let limits: MacFilesChannel.Limits
  private let current = Mutex<[String: Current]>([:])

  init(_ connection: HeldConnection, limits: MacFilesChannel.Limits = MacFilesChannel.Limits()) {
    self.connection = connection
    self.limits = limits
  }

  func files(of source: MacFilesSource) -> MacFiles {
    let session = session(over: source.channel)
    let pieces: MacFiles.Pieces = { video, bytes, version in
      do {
        let request = MacFilesRequest.piece(file: video, bytes: bytes, version: version)
        return try await session.answer(request, of: source, as: DeviceVideoPiece.self)
      } catch MacFilesProblem.unreadable {
        throw MacFilesProblem.olderKage
      }
    }
    return MacFiles(
      list: { folder, showsHidden in
        let request = MacFilesRequest.list(folder: folder, showsHidden: showsHidden)
        return try await session.answer(request, of: source, as: RemoteFileListResult.self).entries
      },
      stat: { try await session.answer(.stat(path: $0), of: source, as: RemoteFileStatResult.self) },
      read: { try await session.answer(.read(file: $0, largest: $1), of: source, as: RemoteFileReadResult.self) },
      pieces: source == .projects ? nil : pieces)
  }

  private func session(over channel: DeviceGateRequest) -> MacFilesSession {
    current.withLock { current in
      if let session = current[channel.command]?.session { return session }
      let session = MacFilesSession(channel, over: connection, limits: limits)
      current = current.filter { $0.value.session != nil }
      current[channel.command] = Current(session: session)
      return session
    }
  }
}

/// Asks over one channel at a time, and opens another when the last one is over.
final class MacFilesSession: Sendable {
  private let request: DeviceGateRequest
  private let connection: HeldConnection
  private let limits: MacFilesChannel.Limits
  private let channel = Mutex<MacFilesChannel?>(nil)

  init(_ request: DeviceGateRequest, over connection: HeldConnection, limits: MacFilesChannel.Limits) {
    self.request = request
    self.connection = connection
    self.limits = limits
  }

  @concurrent
  func answer<Answer: Codable & Sendable>(
    _ request: MacFilesRequest, of source: MacFilesSource, as type: Answer.Type
  ) async throws -> Answer {
    let line = try await openChannel().ask(request, of: source)
    guard let response = try? RemoteFileWire.decode(RemoteFileResponse<Answer>.self, from: line) else {
      throw MacFilesProblem.unreadable
    }
    guard response.isSuccess, let result = response.result else { throw response.error ?? MacFilesProblem.unreadable }
    return result
  }

  private func openChannel() -> MacFilesChannel {
    let (open, isNew) = channel.withLock { channel in
      if let channel, !channel.isOver { return (channel, false) }
      let next = MacFilesChannel(request, limits: limits, traffic: connection.value.traffic)
      channel = next
      return (next, true)
    }
    if isNew { open.start(over: connection.value) }
    return open
  }
}
