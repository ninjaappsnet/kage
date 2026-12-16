import Foundation

public struct PairedMac: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var macName: String
  public var endpoint: MacEndpoint
  public var pairedAt: Date

  public init(id: UUID, macName: String, endpoint: MacEndpoint, pairedAt: Date) {
    self.id = id
    self.macName = macName
    self.endpoint = endpoint
    self.pairedAt = pairedAt
  }

  func isSameMac(as other: PairedMac) -> Bool { endpoint.hostKeys == other.endpoint.hostKeys }
}
