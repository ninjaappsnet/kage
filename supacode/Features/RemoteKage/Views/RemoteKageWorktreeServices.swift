import Foundation

/// What a remote worktree's view reaches besides its store: the host's files,
/// the previews and file tabs shown on this Mac, and the command that attaches.
@MainActor
final class RemoteKageWorktreeServices {
  typealias AttachConfiguration =
    @MainActor (
      _ host: RemoteKageHost, _ zmxPath: String, _ session: String
    ) -> Result<RemoteKageAttachedSurface.Configuration, RemoteKageAttachCommand.Problem>

  static let shared = RemoteKageWorktreeServices()

  let sessions: RemoteKageFileSessions
  let previews: FilePreviews
  let contents: RemoteKageFileContents
  let attachConfiguration: AttachConfiguration

  nonisolated deinit {}

  init(
    sessions: RemoteKageFileSessions = .shared,
    previews: FilePreviews = .shared,
    contents: RemoteKageFileContents = .liveValue,
    attachConfiguration: @escaping AttachConfiguration = { host, zmxPath, session in
      RemoteKageAttachedSurface.Configuration.make(host: host, zmxPath: zmxPath, session: session)
    }
  ) {
    self.sessions = sessions
    self.previews = previews
    self.contents = contents
    self.attachConfiguration = attachConfiguration
  }
}
