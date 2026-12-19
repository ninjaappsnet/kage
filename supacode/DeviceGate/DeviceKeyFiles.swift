import Foundation

nonisolated enum DeviceKeyFiles {
  static let headLength = 4096

  static func isNamedLikeOne(_ place: String) -> Bool { false }

  static func startsLikeOne(_ head: Data) -> Bool { false }
}
