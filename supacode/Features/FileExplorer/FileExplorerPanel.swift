import AppKit
import Sharing
import SupacodeSettingsShared
import SwiftUI
import UniformTypeIdentifiers

/// Left-docked file/folder explorer for the selected worktree, modeled on Warp's
/// project panel. Lists the active terminal's working directory as an expandable
/// tree, opens files / reveals in Finder, and stays live via FSEvents. The root
/// follows the terminal's pwd, so `cd`-ing in the terminal re-roots the tree.
/// Width persists across launches; the panel owns its `FileExplorerModel`, so the
/// parent gives it `.id(worktree.id)` to rebuild the tree when the selection
/// changes, while `rootURL` changes within a worktree re-root in place.
///
/// Files come from `source` (this Mac's disk unless the caller passes another,
/// e.g. a remote Kage host), so the panel never assumes `rootURL` is reachable
/// here.
struct FileExplorerPanel: View {
  private let rootURL: URL
  /// What the viewer currently has open; `nil` once it closes. The highlighted row
  /// mirrors this, so closing the viewer clears the highlight.
  private let openFileURL: URL?
  private let onClose: () -> Void
  @State private var browser: FileExplorerBrowser
  /// Copies dropped or pasted files in (`FileExplorerImporter`); nil when the
  /// caller offers no way to copy onto this disk.
  @State private var importModel: FileExplorerImportModel?
  @State private var isRootDropTargeted = false
  @FocusState private var isTreeFocused: Bool
  @State private var width: CGFloat = 260
  @Shared(.appStorage("fileExplorerWidth")) private var storedWidth = 260.0
  @Shared(.settingsFile) private var settingsFile

  private var model: FileExplorerModel { browser.model }

  private static let minWidth: CGFloat = 180
  private static let maxWidth: CGFloat = 520

  init(
    rootURL: URL,
    source: any FileSystemSource = LocalFileSystemSource(),
    openFileURL: URL? = nil,
    preview: FilePreview,
    importer: FileExplorerImporter? = .local,
    onClose: @escaping () -> Void
  ) {
    self.rootURL = rootURL
    self.openFileURL = openFileURL
    self.onClose = onClose
    let model = FileExplorerModel(rootURL: rootURL, source: source)
    _browser = State(initialValue: FileExplorerBrowser(model: model, preview: preview))
    _importModel = State(initialValue: importer.map(FileExplorerImportModel.init(importer:)))
  }

  var body: some View {
    HStack(spacing: 0) {
      panelBody
        // Ideal-not-rigid width, for the same reason as the file viewer: a rigid
        // width on a safe-area inset becomes part of the window's minimum width.
        .frame(minWidth: 0, idealWidth: width, maxWidth: width)
      resizeHandle
    }
    .onAppear { width = Self.clamp(CGFloat(storedWidth)) }
    .takesDebugClicksWhileInactive()
    .onChange(of: openFileURL, initial: true) { _, openFile in
      model.syncSelection(toOpenFile: openFile ?? browser.preview.fileURL)
    }
    .onDisappear { browser.preview.stopResting() }
    .onChange(of: rootURL) { _, newRoot in
      model.updateRoot(newRoot)
    }
    // Lists the root and follows changes; restarts on a re-root and stops (with
    // the watch) when the panel goes away.
    .task(id: model.rootURL) {
      await model.run()
    }
  }

  private var panelBody: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if let message = model.connectionErrorMessage {
        connectionBanner(message)
        Divider()
      }
      if let importModel, let status = importModel.status {
        FileExplorerImportStatusView(status: status, onDismiss: importModel.dismissStatus)
        Divider()
      }
      tree
        .modifier(FileExplorerKeyboard(browser: browser, isFocused: $isTreeFocused))
        .modifier(
          FileExplorerImportTargetModifier(
            isEnabled: importModel != nil,
            isTargeted: $isRootDropTargeted,
            onImport: { urls in importFiles(urls, onto: nil) },
            onCopySelection: copySelectionCommand
          )
        )
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(.bar)
  }

  private var header: some View {
    HStack(spacing: 6) {
      Image(systemName: "folder.fill")
        .foregroundStyle(.tint)
        .imageScale(.small)
        .accessibilityHidden(true)
      Text(model.rootURL.lastPathComponent)
        .font(.headline)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 4)
      Button {
        Task { await model.setShowsHiddenFiles(!model.showsHiddenFiles) }
      } label: {
        Image(systemName: model.showsHiddenFiles ? "eye" : "eye.slash")
          .accessibilityLabel(model.showsHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files")
      }
      .buttonStyle(.borderless)
      .help(model.showsHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files")
      Button {
        Task { await model.reload() }
      } label: {
        Image(systemName: "arrow.clockwise")
          .accessibilityLabel("Refresh File Explorer")
      }
      .buttonStyle(.borderless)
      .help("Refresh File Explorer")
      Button(action: onClose) {
        Image(systemName: "xmark")
          .accessibilityLabel("Close File Explorer")
      }
      .buttonStyle(.borderless)
      .help(
        AppShortcut.helpText(
          "Close File Explorer",
          shortcut: AppShortcuts.toggleFileExplorer.effective(from: settingsFile.global.shortcutOverrides)
        )
      )
    }
    .imageScale(.medium)
    .padding(.horizontal, 10)
    .frame(height: 38)
  }

  @ViewBuilder
  private var tree: some View {
    if !model.hasLoaded, model.connectionErrorMessage == nil {
      // The first listing is in flight; an "Empty Folder" here would be a lie.
      Color.clear
    } else if model.rows.isEmpty, model.connectionErrorMessage == nil {
      ContentUnavailableView("Empty Folder", systemImage: "folder")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollViewReader { scroller in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows) { row in
              FileExplorerRowView(
                row: row,
                isSelected: model.selectedURL == row.node.url,
                model: model,
                onImport: importModel == nil ? nil : { urls in importFiles(urls, onto: row.node) },
                onClick: { clickCount in
                  isTreeFocused = true
                  browser.click(row.node, clickCount: clickCount)
                },
              )
            }
          }
          .padding(.vertical, 4)
        }
        .onChange(of: browser.scrollTarget) { _, target in
          guard let target else { return }
          scroller.scrollTo(target.url)
        }
      }
    }
  }

  /// The link to the files is down. The tree below keeps its last listing, so
  /// this says why it stopped updating rather than replacing it.
  private func connectionBanner(_ message: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
        .accessibilityHidden(true)
      Text(message)
        .font(.callout)
        .lineLimit(2)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(.orange.opacity(0.12))
  }

  private var resizeHandle: some View {
    ZStack {
      Divider()
      Color.clear
        .frame(width: 10)
        .contentShape(Rectangle())
        .onHover { hovering in
          if hovering {
            NSCursor.resizeLeftRight.push()
          } else {
            NSCursor.pop()
          }
        }
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { value in
              width = Self.clamp(width + value.translation.width)
            }
            .onEnded { _ in
              $storedWidth.withLock { $0 = Double(width) }
            }
        )
    }
    .frame(width: 10)
  }

  private static func clamp(_ value: CGFloat) -> CGFloat {
    min(max(value, minWidth), maxWidth)
  }

  /// Copies `urls` into the folder `node` stands for (the root for empty space).
  private func importFiles(_ urls: [URL], onto node: FileExplorerNode?) {
    guard let importModel else { return }
    let directory = FileExplorerImportTarget.directory(onto: node, root: model.rootURL)
    Task { await importModel.importItems(urls, into: directory) { await model.reload() } }
  }

  /// Cmd+C on a selected file on this Mac puts the file itself on the pasteboard.
  private var copySelectionCommand: (() -> [NSItemProvider])? {
    guard model.isLocal, let selected = model.selectedURL else { return nil }
    return { [NSItemProvider(object: selected as NSURL)] }
  }
}

/// A single tree row: indentation, disclosure chevron for directories, a
/// type-based icon, and the name. A click previews a file (or toggles a
/// directory), a double-click opens the file in a tab (`FileExplorerBrowser`).
private struct FileExplorerRowView: View {
  let row: FileExplorerRow
  let isSelected: Bool
  let model: FileExplorerModel
  /// Copies files dropped or pasted on this row into its folder; nil when copying in is off.
  let onImport: (([URL]) -> Void)?
  let onClick: (_ clickCount: Int) -> Void
  @State private var isDropTargeted = false

  private var node: FileExplorerNode { row.node }

  var body: some View {
    HStack(spacing: 4) {
      disclosure
      Image(systemName: FileExplorerIcon.systemName(for: node))
        .foregroundStyle(node.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .frame(width: 16)
        .imageScale(.small)
        .accessibilityHidden(true)
      Text(node.name)
        .lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(node.isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
      Spacer(minLength: 0)
    }
    .padding(.vertical, 3)
    .padding(.trailing, 8)
    .padding(.leading, CGFloat(row.depth) * 14 + 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 5)
        .fill(Color.accentColor.opacity(isSelected ? 0.18 : 0))
        .padding(.horizontal, 4)
    )
    .overlay {
      if isDropTargeted {
        RoundedRectangle(cornerRadius: 5)
          .strokeBorder(.tint, lineWidth: 2)
          .padding(.horizontal, 4)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard let onImport, !FileExplorerImportTarget.importable(urls).isEmpty else { return false }
      onImport(urls)
      return true
    } isTargeted: { targeted in
      isDropTargeted = onImport != nil && targeted
    }
    // Single tap only. A competing `.onTapGesture(count: 2)` made SwiftUI hold
    // every single click for the double-click interval — a measured 350ms of
    // dead time before the preview even started opening.
    .onTapGesture { onClick(FileExplorerBrowser.clickCount(of: NSApp.currentEvent)) }
    .contextMenu {
      // Finder and the default apps only reach files on this Mac.
      if model.isLocal {
        if !node.isDirectory {
          Button("Open") { model.openWithDefaultApp(node) }
        }
        Button("Reveal in Finder") { model.revealInFinder(node) }
        Divider()
      }
      if model.isLocal {
        Button("Copy") { FileExplorerImportPasteboard.copy(node.url) }
      }
      Button("Copy Path") { model.copyAbsolutePath(node) }
      Button("Copy Relative Path") { model.copyRelativePath(node) }
      if let onImport {
        Divider()
        Button(node.isDirectory ? "Paste into “\(node.name)”" : "Paste") {
          onImport(FileExplorerImportPasteboard.fileURLs())
        }
        .disabled(!FileExplorerImportPasteboard.hasFiles)
      }
    }
    .font(.callout)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }

  @ViewBuilder
  private var disclosure: some View {
    if node.isDirectory {
      Image(systemName: "chevron.right")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
        .frame(width: 12)
        .accessibilityHidden(true)
    } else {
      Color.clear.frame(width: 12)
    }
  }
}

/// Maps a node to an SF Symbol. Directories get a folder; files map by extension
/// to a recognizable glyph, defaulting to a plain document.
private enum FileExplorerIcon {
  static func systemName(for node: FileExplorerNode) -> String {
    guard !node.isDirectory else { return "folder" }
    switch node.url.pathExtension.lowercased() {
    case "swift":
      return "swift"
    case "md", "markdown", "txt", "rtf":
      return "doc.text"
    case "json", "yml", "yaml", "toml", "plist", "xml", "lock":
      return "curlybraces"
    case "png", "jpg", "jpeg", "gif", "svg", "heic", "webp", "icns", "tiff":
      return "photo"
    case "sh", "zsh", "bash", "fish", "zig":
      return "apple.terminal"
    case "js", "jsx", "ts", "tsx", "py", "rb", "go", "rs", "c", "h", "cpp", "hpp", "m", "mm", "java", "kt":
      return "chevron.left.forwardslash.chevron.right"
    case "pdf":
      return "doc.richtext"
    case "zip", "gz", "tar", "xcframework":
      return "shippingbox"
    default:
      return node.isHidden ? "gearshape" : "doc"
    }
  }
}
