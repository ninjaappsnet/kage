import ComposableArchitecture
import SwiftUI

struct FilesView: View {
  @Bindable var store: StoreOf<FilesFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack(path: $store.path.sending(\.pathChanged)) {
      page(store.root)
        .navigationDestination(for: FilesFeature.Place.self) { page($0) }
    }
    .presentationSizing(.page)
    .presentationBackground(.background)
  }

  private func page(_ place: FilesFeature.Place) -> some View {
    FilePageView(store: store, place: place) { dismiss() }
  }
}

private struct FilePageView: View {
  @Bindable var store: StoreOf<FilesFeature>
  let place: FilesFeature.Place
  let onDone: () -> Void
  @State private var leaving: FilePageContent?

  var body: some View {
    let current = store.state.page(place).map { FilePageContent($0, in: store.state) }
    Group {
      if let content = current ?? leaving {
        FilePage(
          content: content, showsHidden: store.showsHidden, isOpen: current != nil, onTryAgain: refresh,
          onBroken: { store.send(.videoStopped(VideoStop(video: $0, reason: .unplayable))) }
        )
        .tellsWhereItsTitleEnds()
      }
    }
    .refreshable { await store.send(.refreshed).finish() }
    .navigationTitle(place.name.fileNameOnOneLine)
    .navigationBarTitleDisplayMode(.inline)
    .toolbarColorScheme(current?.isVideo == true ? .dark : nil, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("Options", systemImage: "ellipsis") {
          Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
            .keyboardShortcut("r")
          if current?.canHideFiles == true {
            Toggle("Show Hidden Files", systemImage: "eye", isOn: $store.showsHidden.sending(\.showsHiddenChanged))
          }
          if current?.hasSource == true {
            Toggle(
              "Show Source", systemImage: "chevron.left.forwardslash.chevron.right",
              isOn: $store.showsSource.sending(\.showsSourceChanged))
          }
        }
        .help("Refresh (⌘R), show hidden files or a Markdown file's source")
      }
      ToolbarSpacer(.fixed, placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) {
        Button("Done", action: onDone)
          .help(store.tab == nil ? "Go back to the projects" : "Go back to the chat")
      }
    }
    .onChange(of: current, initial: true) { _, content in
      if let content { leaving = content }
    }
  }

  private func refresh() { store.send(.refreshed) }
}

struct FilePage: View {
  let content: FilePageContent
  let showsHidden: Bool
  var isOpen = true
  let onTryAgain: () -> Void
  var onBroken: (FileVideo) -> Void = { _ in }
  @Environment(\.isResting) private var isResting

  var body: some View {
    Group {
      switch content.shown {
      case .folder(let rows) where rows.isEmpty:
        ContentUnavailableView(
          "Empty Folder", systemImage: "folder", description: showsHidden ? nil : Text("Hidden files aren't shown."))
      case .folder(let rows): FolderList(rows: rows)
      case .file(.text(let text)) where text.rows.isEmpty:
        ContentUnavailableView("Empty File", systemImage: "doc")
      case .file(.text(let text)) where content.isFormatted: FileMarkdownView(text: text)
      case .file(.text(let text)): FileTextView(text: text)
      case .file(.image(let image)):
        ZoomableImage(image: image, label: "\(content.title), \(image.width) by \(image.height) pixels")
          .allowsHitTesting(!isResting)
          .ignoresSafeArea(edges: .bottom)
      case .file(.video(let video)):
        FileVideoView(video: video, isOpen: isOpen) { onBroken(video) }
          .id(ObjectIdentifier(video.loader))
          .allowsHitTesting(!isResting)
          .ignoresSafeArea(edges: .bottom)
      case .file(.notShown(let size, let reason)):
        ContentUnavailableView(
          FileContent.Reason.title(size: size), systemImage: "doc.questionmark", description: Text(reason.message))
      case nil:
        if let notice = content.notice { PageNotice { FilesNotice(notice: notice, onTryAgain: onTryAgain) } }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .safeAreaInset(edge: .top, spacing: 0) {
      if content.shown != nil, let notice = content.notice {
        PageNotice(margin: 8) { FilesNotice(notice: notice, onTryAgain: onTryAgain) }
          .background(.bar)
      }
    }
  }
}

/// What a page says itself, in place of its contents or above them. Where a message box and its keyboard leave the page
/// less room than it needs, it scrolls, and nothing of it leaves the page.
struct PageNotice<Words: View>: View {
  var margin: CGFloat = 0
  @ViewBuilder let words: Words

  var body: some View {
    MarkedScroll(margin: margin) { words.padding(.horizontal, margin).frame(maxWidth: .infinity) }
      .clipped()
  }
}

private struct FilesNotice: View {
  let notice: FilePageContent.Notice
  let onTryAgain: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        if notice.isWorking { ProgressView() }
        Text(notice.text)
          .font(.callout)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      if notice.offersTryAgain {
        Button("Try Again", action: onTryAgain)
          .buttonStyle(.bordered)
          .restsWithTheBox()
          .help("Ask the Mac again")
      }
    }
    .padding(.horizontal)
  }
}

private struct FolderList: View {
  let rows: [FileRow]

  var body: some View {
    List(rows) { row in
      if let place = row.place {
        NavigationLink(value: place) { FileRowLabel(row: row) }
          .restsWithTheBox()
      } else {
        FileRowLabel(row: row)
          .foregroundStyle(.secondary)
      }
    }
    .listStyle(.plain)
  }
}

private struct FileRowLabel: View {
  let row: FileRow
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          name
          size
        }
      } icon: {
        icon
      }
      .labelStyle(HangingIconLabelStyle())
    } else {
      Label {
        HStack(alignment: .firstTextBaseline) {
          name
          Spacer()
          size
        }
      } icon: {
        icon
      }
    }
  }

  private var icon: some View {
    Image(systemName: row.isFolder ? "folder.fill" : row.place == nil ? "questionmark.folder" : "doc")
      .foregroundStyle(row.isFolder ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
      .accessibilityLabel(row.isFolder ? "Folder" : "File")
  }

  private var name: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(row.name.fileNameOnOneLine)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
        .truncationMode(.middle)
      if let note {
        Text(note)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }

  @ViewBuilder private var size: some View {
    if let size = row.size {
      Text(size.formatted(.byteCount(style: .file)))
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
  }

  private var note: String? {
    guard row.isLink else { return nil }
    return row.place == nil ? "Link to something missing or not shown to this device" : "Link"
  }
}
