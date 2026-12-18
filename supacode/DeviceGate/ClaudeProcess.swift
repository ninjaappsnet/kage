import Darwin
import Foundation

/// The Claude Code process of one tab, and where it keeps its conversations. Nothing here comes from a device.
nonisolated struct ClaudeProcess: Sendable {
  var identity: ProcessIdentity
  var folder: String

  /// Nil unless the process is this user's, is Claude Code and was started in this session's terminal.
  init?(_ pid: pid_t, session: String, home: URL) {
    guard let identity = ProcessIdentity.of(pid), ProcessIdentity.isOwn(pid), let launch = ProcessLaunch.of(pid),
      launch.claudeArguments != nil,
      let surface = launch.environment["SUPACODE_SURFACE_ID"], "supa-" + surface.lowercased() == session
    else { return nil }
    self.identity = identity
    if let folder = launch.environment["CLAUDE_CONFIG_DIR"], !folder.isEmpty {
      guard folder.hasPrefix("/") else { return nil }
      self.folder = folder
    } else {
      folder = home.appending(path: ".claude").path(percentEncoded: false)
    }
  }

  var sessionID: String? {
    let path = folder + "/sessions/\(identity.pid).json"
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard let file = ClaudeConversationFile(descriptor: descriptor), let size = file.stamp?.size,
      size <= Self.largestSessionFile, let session = ClaudeSessionFile(file.read(0..<size), pid: identity.pid),
      session.startedAt.map(isAfterStart) != false
    else { return nil }
    return session.sessionID
  }

  private static let largestSessionFile: Int64 = 1 << 20

  /// A file an earlier process with the same id left behind is older than this process.
  private func isAfterStart(_ date: Date) -> Bool {
    let start = Date(timeIntervalSince1970: Double(identity.startedAt) / 1_000_000)
    return date > start.addingTimeInterval(-10)
  }
}

nonisolated struct ClaudeConversationFolder: Sendable {
  nonisolated enum Found: Sendable {
    case none
    case refused
    case file(ClaudeConversationFile)
  }

  var projects: String

  /// The session's file in one of the project folders. No link inside the projects folder is followed.
  func conversation(_ sessionID: String) -> Found {
    guard ClaudeSessionFile.isSessionID(sessionID) else { return .refused }
    let name = sessionID + ".jsonl"
    let root = open(projects, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard root >= 0 else { return errno == ENOENT ? .none : .refused }
    guard let listing = fdopendir(root) else {
      close(root)
      return .refused
    }
    defer { closedir(listing) }
    var newest: (modified: timespec, folder: String)?
    while let item = readdir(listing) {
      let folder = withUnsafeBytes(of: item.pointee.d_name) {
        String(bytes: $0.prefix(Int(item.pointee.d_namlen)), encoding: .utf8)
      }
      var info = stat()
      guard let folder, folder != ".", folder != "..",
        let modified = inside(
          root, folder, { fstatat($0, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? info.st_mtimespec : nil })
      else { continue }
      if let known = newest, (known.modified.tv_sec, known.modified.tv_nsec) >= (modified.tv_sec, modified.tv_nsec) {
        continue
      }
      newest = (modified, folder)
    }
    guard let newest else { return .none }
    let file = inside(root, newest.folder) {
      ClaudeConversationFile(descriptor: openat($0, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
    }
    return file.map { .file($0) } ?? .refused
  }

  private func inside<Value>(_ root: Int32, _ folder: String, _ body: (Int32) -> Value?) -> Value? {
    let descriptor = openat(root, folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    return body(descriptor)
  }
}

/// Keeps the place of a process's conversation up to date without looking more often than needed.
nonisolated struct ClaudeConversationLookup {
  static let interval: Duration = .seconds(1)
  static let patience: Duration = .seconds(5)

  var sessionID: () -> String?
  var find: (String) -> ClaudeConversationFolder.Found
  private(set) var place = ClaudeConversationPlace.notKnownYet
  private var started: ContinuousClock.Instant?
  private var looked: ContinuousClock.Instant?

  init(sessionID: @escaping () -> String?, find: @escaping (String) -> ClaudeConversationFolder.Found) {
    self.sessionID = sessionID
    self.find = find
  }

  init(_ claude: ClaudeProcess) {
    let folder = ClaudeConversationFolder(projects: claude.folder + "/projects")
    self.init(sessionID: { claude.sessionID }, find: folder.conversation)
  }

  mutating func look(at now: ContinuousClock.Instant, isLast: Bool = false) {
    if let looked, now - looked < Self.interval, !isLast { return }
    looked = now
    let first = started ?? now
    started = first
    guard let session = sessionID() ?? known else {
      if now - first >= Self.patience { place = .unreadable }
      return
    }
    place =
      switch find(session) {
      case .none: .session(session, nil)
      case .refused: .unreadable
      case .file(let file): .session(session, same(file, in: session))
      }
    known = session
  }

  private var known: String?

  private func same(_ file: ClaudeConversationFile, in session: String) -> ClaudeConversationFile {
    guard case .session(session, let open?) = place, open.identity == file.identity else { return file }
    return open
  }
}
