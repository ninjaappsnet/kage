import Foundation

public struct PairedMac: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var macName: String
  public var endpoint: MacEndpoint
  public var pairedAt: Date
  /// What this device told the Mac about its notifications; nil while they were never turned on.
  public var push: PairedMacPush?

  public init(id: UUID, macName: String, endpoint: MacEndpoint, pairedAt: Date, push: PairedMacPush? = nil) {
    self.id = id
    self.macName = macName
    self.endpoint = endpoint
    self.pairedAt = pairedAt
    self.push = push
  }

  func isSameMac(as other: PairedMac) -> Bool { endpoint.hostKeys == other.endpoint.hostKeys }
}
