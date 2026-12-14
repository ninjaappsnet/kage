import Foundation
import PhotosUI
import SwiftUI

/// A photo the user chose. Its data is read when it is sent, in the encoding the library keeps it in.
struct ChosenImage: Equatable, Identifiable, Sendable {
  struct Unreadable: Error {}

  let id: UUID
  let data: @Sendable () async throws -> Data

  init(id: UUID = UUID(), data: @escaping @Sendable () async throws -> Data) {
    self.id = id
    self.data = data
  }

  init(_ item: PhotosPickerItem) {
    self.init {
      guard let data = try await item.loadTransferable(type: Data.self) else { throw Unreadable() }
      return data
    }
  }

  static func == (first: ChosenImage, second: ChosenImage) -> Bool { first.id == second.id }
}
