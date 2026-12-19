import Foundation

nonisolated struct DeviceNamedPlaces: Equatable, Sendable {
  var homes: [String]
  var closed: [String] = []
  var worktreeFolders: [String] = []
  var temporaryFolders: [String] = []

  func isOpen(_ place: String) -> Bool { true }
}

nonisolated extension DeviceNamedPlaces {
  static func onThisMac(
    homes: [String], accountFolders: [String], temporaryFolders: [String], user: uid_t = getuid()
  ) -> DeviceNamedPlaces { DeviceNamedPlaces(homes: homes) }
}

nonisolated enum ClaudeFolders {
  static func accounts(home: String, environment: [String: String], running: [ProcessLaunch]) -> [String] { [] }
  static func temporary(of running: [ProcessLaunch], user: uid_t = getuid()) -> [String] { [] }
}
