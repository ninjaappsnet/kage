#if os(iOS)
  import SwiftUI

  extension View {
    func hangingIconLabelsAtAccessibilitySizes() -> some View {
      modifier(HangingIconLabels())
    }
  }

  private struct HangingIconLabels: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
      if dynamicTypeSize.isAccessibilitySize {
        content.labelStyle(HangingIconLabelStyle())
      } else {
        content
      }
    }
  }

  /// Keeps every line of a title beside the icon, and the titles of rows with different icons at one edge. A list's own
  /// label style runs the lines after the first under the icon at accessibility text sizes.
  struct HangingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
      Row(configuration: configuration)
    }

    private struct Row: View {
      let configuration: Configuration
      @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 20

      var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          configuration.icon
            .frame(width: iconWidth)
          configuration.title
        }
      }
    }
  }
#endif
