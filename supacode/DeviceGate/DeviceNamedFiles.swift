import Foundation

nonisolated struct ClaudeOpenConversation: Sendable {
  var session: String
  var file: ClaudeConversationFile?

  func isNamed(_ id: String) -> Bool { false }
}

nonisolated struct DeviceNamedFiles: Sendable {
  var conversation: ClaudeOpenConversation
  var projects: DeviceGateFiles
  var places: DeviceNamedPlaces
  var home: String

  static let otherConversation = RemoteFileError(code: .conflict, message: "This tab has another conversation now.")
  static let notNamed = RemoteFileError(code: .permission, message: "Claude doesn't name that in this message.")
  static let closed = RemoteFileError(code: .permission, message: "Kage keeps this place closed to paired devices.")

  func named(by file: DeviceNamedFile) throws(RemoteFileError) -> ClaudeNamedPath { throw Self.notNamed }

  func answer(_ request: DeviceNamedFilesRequest) -> DeviceGateFiles.Answer {
    DeviceGateFiles.Answer(line: RemoteFileRequestHandler.failure(request.id, Self.notNamed), isAllowed: false)
  }
}
