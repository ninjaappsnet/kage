import Darwin
import Foundation

/// A device removing itself through the gate: the same removal as Settings → Remove…, except that the gate that runs
/// it keeps its own process and its own connection until its answer is out.
nonisolated struct DeviceSelfRemoval: Sendable {
  static let answer = "removed"

  var registry: DeviceRegistry
  var id: UUID
  var process: pid_t = getpid()

  /// The record goes first, then the answer is written, then the device's other connections end.
  func run(answer: () throws -> Void) throws {
    try registry.perform(.forget, id, process: process)
    let answered = Result { try answer() }
    let own = [ProcessIdentity.of(process), ProcessIdentity.sshServer(of: process)].compactMap(\.self)
    registry.endConnections(id, sparing: Set(own))
    try answered.get()
  }
}
