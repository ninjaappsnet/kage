import ArgumentParser
import Foundation

nonisolated extension KageSocketChoice {
  /// The socket this command talks to, chosen from its environment. Kage not running is written as
  /// `Error: Kage isn't running.` and exits 69.
  static func commandSocket(
    isAlive: (String) -> Bool,
    discover: () throws -> [String],
    launch: () throws -> String
  ) throws -> String {
    do {
      return try socket(
        environment: ProcessInfo.processInfo.environment, isAlive: isAlive, discover: discover, launch: launch)
    } catch Failure.notRunning {
      FileHandle.standardError.write(Data("Error: \(Failure.notRunning.message)\n".utf8))
      throw ExitCode(Failure.notRunning.exitStatus)
    } catch let failure as Failure {
      throw SocketClient.Error.responseError(failure.message)
    }
  }

  /// Exits 69 with `Error: Kage isn't running.` unless this command has a Kage to talk to; never launches one.
  static func requireRunningKage() throws {
    _ = try commandSocket(
      isAlive: SocketDiscovery.isAlive, discover: SocketDiscovery.listAll, launch: { throw Failure.notRunning })
  }
}
