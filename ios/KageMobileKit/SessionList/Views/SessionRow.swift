import SwiftUI

/// A tab with an agent on the first screen.
struct SessionRow: View {
  let session: ListedSession
  let isOpen: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let needsSomebody = session.mark.needsSomebody
    MarkedRow(
      mark: session.mark, word: session.mark == .waiting ? nil : session.mark.word, isOpen: isOpen,
      row: SubagentsRow(tab: session.id), subagents: session.tab.subagents
    ) {
      VStack(alignment: .leading, spacing: 2) {
        if needsSomebody {
          Text(session.project)
            .fontWeight(.semibold)
        }
        Text(session.tab.title)
          .font(needsSomebody ? .subheadline : .body)
          .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
        SessionPlace(
          worktree: session.worktree,
          others: [session.tab.agents, needsSomebody ? session.mac : nil].compactMap(\.self),
          subagents: session.tab.subagents)
      }
    }
  }
}

/// Where a session is. The worktree gives way to what stands beside it, which is never cut. At accessibility sizes the
/// count isn't here but at the row's end.
struct SessionPlace: View {
  let worktree: String?
  let others: [String]
  var subagents: SubagentLine?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isOpenRow) private var isOpen

  var body: some View {
    Group {
      if let subagents, !textSize.isAccessibilitySize {
        if isSaid { place(subagents) } else { SubagentsCount(line: subagents) }
      } else {
        place(nil)
      }
    }
    .font(.caption)
    .foregroundStyle(isOpen ? .primary : .secondary)
  }

  private var isSaid: Bool { worktree != nil || !others.isEmpty }

  /// With a count the lines stay those of the place alone, and its words give way.
  @ViewBuilder private func place(_ count: SubagentLine?) -> some View {
    if others.isEmpty {
      cutWorktree.followed(by: count) { line(before: $0) }
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 4) {
          if worktree != nil {
            cutWorktree
              .frame(idealWidth: 110)
            dot
          }
          Text(others.joined(separator: " · "))
            .lineLimit(1)
            .fixedSize()
        }
        .followed(by: count) { line(before: $0) }
        VStack(alignment: .leading, spacing: 2) {
          cutWorktree
          ForEach(others.dropLast(), id: \.self) { Text($0) }
          if let last = others.last { Text(last).followed(by: count) { words(last, before: $0) } }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func line(before count: SubagentsCount) -> some View {
    let others = others.isEmpty ? nil : others.joined(separator: " · ")
    return ViewThatFits(in: .horizontal) {
      if let worktree {
        HStack(spacing: 4) {
          ZStack(alignment: .leading) {
            Text(Self.cut(worktree, to: 4))
              .lineLimit(1)
              .hidden()
            cutWorktree
              .frame(idealWidth: 0)
          }
          dot
          words(others, before: count)
            .layoutPriority(1)
        }
        HStack(spacing: 4) {
          Text(Self.cut(worktree, to: 3))
            .lineLimit(1)
            .accessibilityLabel(worktree)
          dot
          words(others, before: count)
        }
      }
      words(others, before: count)
    }
  }

  private func words(_ words: String?, before count: SubagentsCount) -> some View {
    HStack(spacing: 4) {
      if let words {
        Text(words)
          .lineLimit(1)
        dot
      }
      count
    }
  }

  /// A worktree cut to fewer than three characters on each side says nothing, so the line leaves it out. The system
  /// cuts a text to less than its room, which is why the shortest cut is made here.
  private static func cut(_ worktree: String, to characters: Int) -> String {
    worktree.count > 2 * characters + 1 ? "\(worktree.prefix(characters))…\(worktree.suffix(characters))" : worktree
  }

  private var dot: some View { Text("·").accessibilityHidden(true) }

  @ViewBuilder private var cutWorktree: some View {
    if let worktree {
      Text(worktree)
        .lineLimit(1)
        .truncationMode(.middle)
    }
  }
}

/// A tab's mark before its words, and the mark's own word behind or below them.
struct MarkedRow<Words: View>: View {
  let mark: SessionMark?
  /// Stands where there is no mark.
  var symbol = "terminal"
  let word: String?
  let isOpen: Bool
  /// Nil where a row never shows subagents, as in what a search finds.
  var row: SubagentsRow?
  var subagents: SubagentLine?
  @ViewBuilder let words: Words
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.tabCommands) private var commands

  private var isShownOpen: Bool { isOpen && UIDevice.current.userInterfaceIdiom == .pad }

  var body: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    let marked = NamesBelow {
      Label {
        layout {
          words
          if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
          if let word {
            Text(word)
              .font(.subheadline)
              .foregroundStyle(isShownOpen ? .primary : .secondary)
              .fixedSize()
              .accessibilityHidden(true)
          }
          if textSize.isAccessibilitySize, let subagents {
            SubagentsCount(line: subagents)
              .font(.caption)
              .foregroundStyle(isShownOpen ? .primary : .secondary)
          }
        }
        .alignmentGuide(.rowWords) { $0[.leading] }
      } icon: {
        Image(systemName: mark?.symbol ?? symbol)
          .foregroundStyle(isShownOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(mark?.color ?? .secondary))
          .accessibilityLabel(mark?.spoken ?? "")
          .accessibilityHidden(mark == nil)
      }
      .hangingIconLabelsAtAccessibilitySizes()
      names
    }
    Group {
      if let row { marked.modifier(SubagentsTap(row: row, line: subagents)) } else { marked }
    }
    .environment(\.isOpenRow, isShownOpen)
  }

  @ViewBuilder private var names: some View {
    if let subagents, !subagents.names.isEmpty, let row, commands?.showsSubagents(row) == true {
      SubagentNames(line: subagents)
        .padding(.top, SubagentsTap.gapAboveNames)
    }
  }
}

/// A row, and below its words the names of its subagents. A list centres a mark on its label, so a label that held the
/// names would move the mark away from the title.
private struct NamesBelow: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let row = subviews[0].sizeThatFits(proposal)
    let names = names(subviews, below: subviews[0].dimensions(in: proposal))
    return CGSize(width: row.width, height: row.height + names.size.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let own = ProposedViewSize(width: bounds.width, height: nil)
    let row = subviews[0].dimensions(in: own)
    subviews[0].place(at: bounds.origin, proposal: own)
    let names = names(subviews, below: row)
    subviews.dropFirst().first?.place(
      at: CGPoint(x: bounds.minX + row[.rowWords], y: bounds.minY + row.height), proposal: names.proposal)
  }

  private func names(_ subviews: Subviews, below row: ViewDimensions) -> (size: CGSize, proposal: ProposedViewSize) {
    let proposal = ProposedViewSize(width: row.width - row[.rowWords], height: nil)
    return (subviews.dropFirst().first?.sizeThatFits(proposal) ?? .zero, proposal)
  }
}

extension HorizontalAlignment {
  private enum RowWords: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.leading] }
  }

  /// Where a row's words begin, behind its mark.
  fileprivate static let rowWords = HorizontalAlignment(RowWords.self)
}

extension EnvironmentValues {
  /// The row of the open session beside that session, where the system draws a fill behind it.
  @Entry var isOpenRow = false
}

extension SessionMark {
  fileprivate var symbol: String {
    switch self {
    case .waiting: "exclamationmark.bubble.fill"
    case .stopped: "exclamationmark.triangle.fill"
    case .working: "ellipsis.bubble"
    case .unread: "circlebadge.fill"
    case .idle: "bubble.left"
    }
  }

  fileprivate var color: Color {
    switch self {
    case .waiting: .orange
    case .stopped: .red
    case .unread: .blue
    case .working, .idle: .secondary
    }
  }
}
