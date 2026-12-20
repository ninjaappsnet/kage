import Foundation

extension AppFeature.State {
  /// Whether a tab of this Kage shows the surface.
  func ownsSurface(_ surfaceID: UUID) -> Bool {
    terminals.layouts.contains { $0.layout.tab(containingContent: ContentID(rawValue: surfaceID)) != nil }
  }
}
