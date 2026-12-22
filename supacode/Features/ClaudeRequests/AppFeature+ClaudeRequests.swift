import Foundation

extension AppFeature.State {
  func ownsSurface(_ surfaceID: UUID) -> Bool {
    terminals.layouts.contains { $0.layout.tab(containingContent: ContentID(rawValue: surfaceID)) != nil }
  }
}
