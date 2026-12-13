import SwiftUI

extension View {
  func filesButton(
    _ worktree: FilesFeature.Worktree?, onFiles: @escaping (FilesFeature.Worktree) -> Void
  ) -> some View {
    HStack {
      self
      if let worktree {
        Spacer()
        Button("Files", systemImage: "folder") { onFiles(worktree) }
          .buttonStyle(.borderless)
          .accessibilityLabel("Files of \(worktree.name)")
          .help("Browse the files of \(worktree.name)")
      }
    }
  }
}
