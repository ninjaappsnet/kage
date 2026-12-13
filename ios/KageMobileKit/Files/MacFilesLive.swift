import Foundation
import NIOCore
import Synchronization

/// Hands out one file session per connection, for as long as anybody uses it.
final class MacFilesSessions: Sendable {
  private struct Current {
    weak var session: MacFilesSession?
  }

  private let connection: HeldConnection
  private let limits: MacFilesChannel.Limits
  private let current = Mutex(Current())

  init(_ connection: HeldConnection, limits: MacFilesChannel.Limits = MacFilesChannel.Limits()) {
    self.connection = connection
    self.limits = limits
  }

  func files() -> MacFiles {
    let session = current.withLock { current in
      if let session = current.session { return session }
      let session = MacFilesSession(connection, limits: limits)
      current.session = session
      return session
    }
    return MacFiles(
      list: { folder, showsHidden in
        try await session.answer(.list(folder: folder, showsHidden: showsHidden), as: RemoteFileListResult.self).entries
      },
      stat: { try await session.answer(.stat(path: $0), as: RemoteFileStatResult.self) },
      read: { try await session.answer(.read(file: $0, largest: $1), as: RemoteFileReadResult.self) })
  }
}

/// Asks over one channel at a time, and opens another when the last one is over.
final class MacFilesSession: Sendable {
  private let connection: HeldConnection
  private let limits: MacFilesChannel.Limits
  private let channel = Mutex<MacFilesChannel?>(nil)

  init(_ connection: HeldConnection, limits: MacFilesChannel.Limits) {
    self.connection = connection
    self.limits = limits
  }

  @concurrent
  func answer<Answer: Codable & Sendable>(_ request: MacFilesRequest, as type: Answer.Type) async throws -> Answer {
    let line = try await openChannel().ask(request)
    guard let response = try? RemoteFileWire.decode(RemoteFileResponse<Answer>.self, from: line) else {
      throw MacFilesProblem.unreadable
    }
    guard response.isSuccess, let result = response.result else { throw response.error ?? MacFilesProblem.unreadable }
    return result
  }

  private func openChannel() -> MacFilesChannel {
    let (open, isNew) = channel.withLock { channel in
      if let channel, !channel.isOver { return (channel, false) }
      let next = MacFilesChannel(limits: limits, arrivals: connection.value.arrivals)
      channel = next
      return (next, true)
    }
    if isNew { open.start(over: connection.value) }
    return open
  }
}
