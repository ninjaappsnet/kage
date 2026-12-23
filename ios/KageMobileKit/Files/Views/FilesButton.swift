import SwiftUI

extension View {
  func filesButton(
    _ worktree: FilesFeature.Worktree?, onFiles: @escaping (FilesFeature.Worktree) -> Void
  ) -> some View {
    FilesButtonRow(worktree: worktree, onFiles: onFiles) { self }
  }
}

private struct FilesButtonRow<Row: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let worktree: FilesFeature.Worktree?
  let onFiles: (FilesFeature.Worktree) -> Void
  @ViewBuilder let row: Row

  var body: some View {
    let isStacked = textSize.isAccessibilitySize
    let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
    layout {
      row
      if let worktree {
        if !isStacked { Spacer() }
        Button("Files", systemImage: "folder") { onFiles(worktree) }
          .buttonStyle(.borderless)
          .accessibilityLabel("Files of \(worktree.name)")
          .help("Browse the files of \(worktree.name)")
          .hangingIconLabelsAtAccessibilitySizes()
      }
    }
  }
}
