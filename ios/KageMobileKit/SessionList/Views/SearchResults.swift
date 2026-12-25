import SwiftUI

/// What was found, in place of the list.
struct SearchResults: View {
  let words: String
  let hits: [SearchHit]
  let onOpen: (SearchResult) -> Void

  var body: some View {
    if hits.isEmpty {
      VStack(spacing: 8) {
        Text("No Results")
          .font(.headline)
        Text("No session, project, worktree or branch fits “\(words)”.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 12)
    }
    ForEach(SearchHit.Kind.allCases, id: \.self) { kind in
      let found = hits.filter { $0.kind == kind }
      if !found.isEmpty {
        Section {
          ForEach(found) { hit in
            Button {
              onOpen(hit.result)
            } label: {
              SearchHitRow(hit: hit)
            }
            .foregroundStyle(.primary)
            .help("Open \(hit.title)")
          }
        } header: {
          Text(kind.rawValue)
            .foregroundStyle(Color.primary)
        }
      }
    }
  }
}

private struct SearchHitRow: View {
  let hit: SearchHit
  @Environment(\.dynamicTypeSize) private var textSize

  private var symbol: String {
    switch hit.kind {
    case .sessions: "terminal"
    case .projects: "folder"
    case .worktrees: "arrow.triangle.branch"
    }
  }

  var body: some View {
    MarkedRow(mark: hit.mark, symbol: symbol, word: hit.mark?.word, isOpen: false) {
      VStack(alignment: .leading, spacing: 2) {
        Text(hit.title)
          .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
        Group {
          if !hit.places.isEmpty { Text(hit.places.joined(separator: " · ")) }
          if let status = hit.status { Text(status.text) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.leading)
    }
  }
}
