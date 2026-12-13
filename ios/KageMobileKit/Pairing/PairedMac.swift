import ComposableArchitecture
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
}

extension SharedKey where Self == FileStorageKey<[PairedMac]>.Default {
  public static var pairedMacs: Self {
    Self[.fileStorage(.applicationSupportDirectory.appending(path: "paired-macs.json")), default: []]
  }
}
