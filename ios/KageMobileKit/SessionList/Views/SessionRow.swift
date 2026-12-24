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

/// Where a session is. The worktree gives way to what stands beside it, which is never cut.
struct SessionPlace: View {
  let worktree: String?
  let others: [String]
  var subagents: SubagentLine?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isOpenRow) private var isOpen

  var body: some View {
    Group {
      if let subagents, textSize.isAccessibilitySize || !isSaid {
        VStack(alignment: .leading, spacing: 2) {
          if isSaid { place(nil) }
          SubagentsCount(line: subagents)
        }
      } else {
        place(subagents)
      }
    }
    .font(.caption)
    .foregroundStyle(isOpen ? .primary : .secondary)
  }

  private var isSaid: Bool { worktree != nil || !others.isEmpty }

  /// With a count the lines stay those of the place alone, and its words give way.
  @ViewBuilder private func place(_ count: SubagentLine?) -> some View {
    if others.isEmpty {
      cutWorktree.followed(by: count) { cutWorktree }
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
        .followed(by: count) {
          if worktree != nil {
            cutWorktree
            dot
          }
          Text(others.joined(separator: " · "))
            .lineLimit(1)
            .layoutPriority(1)
        }
        VStack(alignment: .leading, spacing: 2) {
          cutWorktree
          ForEach(others.dropLast(), id: \.self) { Text($0) }
          if let last = others.last { Text(last).followed(by: count) { Text(last).lineLimit(1) } }
        }
      }
    }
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
  let word: String?
  let isOpen: Bool
  let row: SubagentsRow
  let subagents: SubagentLine?
  @ViewBuilder let words: Words
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.tabCommands) private var commands

  private var isShownOpen: Bool { isOpen && UIDevice.current.userInterfaceIdiom == .pad }

  var body: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    Label {
      VStack(alignment: .leading, spacing: 0) {
        layout {
          words
          if textSize.isAccessibilitySize { names } else { Spacer(minLength: 0) }
          if let word {
            Text(word)
              .font(.subheadline)
              .foregroundStyle(isShownOpen ? .primary : .secondary)
              .fixedSize()
              .accessibilityHidden(true)
          }
        }
        if !textSize.isAccessibilitySize { names }
      }
    } icon: {
      Image(systemName: mark?.symbol ?? "terminal")
        .foregroundStyle(isShownOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(mark?.color ?? .secondary))
        .accessibilityLabel(mark?.spoken ?? "")
        .accessibilityHidden(mark == nil)
    }
    .hangingIconLabelsAtAccessibilitySizes()
    .modifier(SubagentsTap(row: row, line: subagents))
    .environment(\.isOpenRow, isShownOpen)
  }

  @ViewBuilder private var names: some View {
    if let subagents, !subagents.names.isEmpty, commands?.showsSubagents(row) == true {
      SubagentNames(line: subagents)
        .padding(.top, SubagentsTap.gapAboveNames)
    }
  }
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
