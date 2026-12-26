import SwiftUI

/// A row or heading that opens a page.
struct PageLink: View {
  let title: String
  var note: String?
  var isHeading = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          name
          count
        }
        Spacer(minLength: 8)
      } else {
        name
        Spacer(minLength: 8)
        count
      }
      Image(systemName: "chevron.right")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(isHeading ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
        .accessibilityHidden(true)
    }
    .contentShape(.rect)
  }

  private var name: some View {
    Text(title)
      .font(isHeading ? .headline : .body)
      .foregroundStyle(Color.primary)
      .multilineTextAlignment(.leading)
  }

  @ViewBuilder private var count: some View {
    if let note {
      Text(note)
        .font(.subheadline)
        .foregroundStyle(isHeading ? Color.accentColor : Color.secondary)
        .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
    }
  }
}
