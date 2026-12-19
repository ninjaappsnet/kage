import ComposableArchitecture
import SwiftUI

/// Puts the typing controls under the screen of an open tab, and tells what size its session would need to fill the
/// room left above them.
struct TypingPlace<Screen: View>: View {
  let store: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  /// The size that would fill the room the session's screen has.
  @Binding var room: TerminalSize?
  @ViewBuilder let screen: () -> Screen

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.displayScale) private var displayScale
  @State private var area: CGSize?

  var body: some View {
    let typing = store.scope(state: \.typing, action: \.typing)
    TypingSessionView(
      content: TypingContent(typing.state), draft: draft, actions: typing.typingActions(for: typing.surroundings.shown)
    ) {
      screen()
        .onGeometryChange(for: CGSize.self, of: \.size) { area = $0 }
    }
    .onChange(of: size) { _, size in
      if let size { room = size }
    }
  }

  private var size: TerminalSize? {
    let traits = UITraitCollection {
      $0.preferredContentSizeCategory = UIContentSizeCategory(textSize)
      $0.displayScale = displayScale
    }
    guard let area, area.width > 0, area.height > 0 else { return nil }
    return TerminalSize(filling: area, traits)
  }

  private var draft: Binding<String> {
    Binding(get: { store.drafts[tab] ?? "" }, set: { store.send(.draftChanged(tab, $0)) })
  }
}
