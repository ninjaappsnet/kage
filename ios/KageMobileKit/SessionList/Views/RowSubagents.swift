import SwiftUI

/// The words after a session's place: how many subagents work, with a mark that says whether their names are shown.
struct SubagentsCount: View {
  let line: SubagentLine
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.subagentsRow) private var row
  @Environment(\.tabCommands) private var commands

  var body: some View {
    HStack(spacing: 3) {
      if let row, !line.names.isEmpty {
        Text(line.words)
          .accessibilityAddTraits(.isButton)
          .accessibilityAction { commands?.toggleSubagents(row) }
        Image(systemName: "chevron.down")
          .imageScale(.small)
          .rotationEffect(.degrees(commands?.showsSubagents(row) == true ? 180 : 0))
          .accessibilityHidden(true)
      } else {
        Text(line.words)
      }
    }
    .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
    .anchorPreference(key: SubagentsCountBounds.self, value: .bounds) { line.names.isEmpty ? nil : $0 }
  }
}

/// What the subagents do, in the words their session gave them. A name can be cut, here or before it came.
struct SubagentNames: View {
  let line: SubagentLine
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isOpenRow) private var isOpen

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(line.names.indices, id: \.self) { index in
        Text(line.names[index])
          .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
      }
      if let more = line.more { Text(more) }
    }
    .font(.caption)
    .foregroundStyle(isOpen ? .primary : .secondary)
  }
}

/// Lets a tap on the count, and nowhere else in the row, show or hide the names.
struct SubagentsTap: ViewModifier {
  static let gapAboveNames = 12.0
  private static let gapAboveCount = 2.0
  /// Makes the target 28 points high, where a row's lower margin is smaller than on an iPhone.
  private static let roomBelowOnPad = 0.5
  private static let toTheCellsEdge = 40.0

  let row: SubagentsRow
  let line: SubagentLine?
  @Environment(\.tabCommands) private var commands
  @Environment(\.dynamicTypeSize) private var textSize

  private var opens: Bool { line?.names.isEmpty == false }
  private var areShown: Bool { line != nil && commands?.showsSubagents(row) == true }
  private var action: String { areShown ? "Hide Subagents" : "Show Subagents" }

  func body(content: Content) -> some View {
    content
      .padding(.bottom, opens && UIDevice.current.userInterfaceIdiom == .pad ? Self.roomBelowOnPad : 0)
      .environment(\.subagentsRow, row)
      .overlayPreferenceValue(SubagentsCountBounds.self) { bounds in
        if let bounds { GeometryReader { target(over: $0[bounds], in: $0.size) } }
      }
      .accessibilityActions {
        if opens { Button(action) { commands?.toggleSubagents(row) } }
      }
  }

  /// iOS hands over taps from some 15 points around the target, where the state's word and the names are.
  private func target(over count: CGRect, in size: CGSize) -> some View {
    let top = count.minY - Self.gapAboveCount
    let bottom =
      if textSize.isAccessibilitySize { count.maxY } else if areShown {
        count.maxY + Self.gapAboveNames
      } else { size.height + Self.toTheCellsEdge }
    let target = CGRect(x: 0, y: 0, width: size.width - count.minX + Self.toTheCellsEdge, height: bottom - top)
    return Color.clear
      .frame(width: target.width, height: target.height)
      .contentShape(.rect)
      .onTapGesture { place in
        if target.contains(place) { commands?.toggleSubagents(row) } else { commands?.open(row.tab) }
      }
      .help(action)
      .accessibilityHidden(true)
      .offset(x: count.minX, y: top)
  }
}

private struct SubagentsCountBounds: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }

  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension View {
  /// The line itself, or as high a line in which its words make room for the count.
  @ViewBuilder func followed(by count: SubagentLine?, @ViewBuilder words: () -> some View) -> some View {
    if let count {
      frame(maxWidth: .infinity, alignment: .leading)
        .hidden()
        .overlay(alignment: .topLeading) {
          HStack(spacing: 4) {
            words()
            Text("·")
              .accessibilityHidden(true)
            SubagentsCount(line: count)
          }
        }
    } else {
      self
    }
  }
}

extension EnvironmentValues {
  @Entry var subagentsRow: SubagentsRow?
}
