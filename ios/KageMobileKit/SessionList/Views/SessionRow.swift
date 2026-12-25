import SwiftUI

/// A tab with an agent on the first screen.
struct SessionRow: View {
  let session: ListedSession
  let isOpen: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let needsSomebody = session.mark.needsSomebody
    MarkedRow(mark: session.mark, word: session.mark == .waiting ? nil : session.mark.word, isOpen: isOpen) {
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
          others: [session.tab.agents, needsSomebody ? session.mac : nil].compactMap(\.self))
      }
    }
  }
}

/// Where a session is. The worktree gives way to what stands beside it, which is never cut.
struct SessionPlace: View {
  let worktree: String?
  let others: [String]
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isOpenRow) private var isOpen

  var body: some View {
    Group {
      if others.isEmpty {
        cutWorktree
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 4) {
            if worktree != nil {
              cutWorktree
                .frame(idealWidth: 110)
              Text("·")
                .accessibilityHidden(true)
            }
            Text(others.joined(separator: " · "))
              .lineLimit(1)
              .fixedSize()
          }
          VStack(alignment: .leading, spacing: 2) {
            cutWorktree
            ForEach(others, id: \.self) { Text($0) }
          }
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .font(.caption)
    .foregroundStyle(isOpen ? .primary : .secondary)
  }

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
  @ViewBuilder let words: Words
  @Environment(\.dynamicTypeSize) private var textSize

  private var isShownOpen: Bool { isOpen && UIDevice.current.userInterfaceIdiom == .pad }

  var body: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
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
      }
    } icon: {
      Image(systemName: mark?.symbol ?? symbol)
        .foregroundStyle(isShownOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(mark?.color ?? .secondary))
        .accessibilityLabel(mark?.spoken ?? "")
        .accessibilityHidden(mark == nil)
    }
    .hangingIconLabelsAtAccessibilitySizes()
    .environment(\.isOpenRow, isShownOpen)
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
