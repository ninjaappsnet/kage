/// What one page of the browser says around the folder or file it shows.
struct FilePageContent: Equatable {
  struct Notice: Equatable {
    var text: String
    var isWorking = false
    var offersTryAgain = false
  }

  var title: String
  var shown: FilesFeature.Shown?
  var notice: Notice?
  var canHideFiles: Bool
  /// A formatted file that can also be shown as it was written.
  var hasSource: Bool
  var isFormatted: Bool
  var isVideo: Bool

  init(_ page: FilesFeature.Page, in state: FilesFeature.State) {
    title = page.place.name.fileNameOnOneLine
    shown = page.shown
    isVideo = page.isVideo
    canHideFiles = page.isFolder
    if case .file(.text) = page.shown {
      hasSource = FileMarkdown.isNamedLikeOne(page.place.name)
    } else {
      hasSource = false
    }
    isFormatted = hasSource && !state.showsSource
    notice = Self.notice(page, in: state).map { notice in
      var notice = notice
      if page.shown != nil, !page.isVideo { notice.text = "Not live. " + notice.text }
      return notice
    }
  }

  private static func notice(_ page: FilesFeature.Page, in state: FilesFeature.State) -> Notice? {
    guard let generation = state.open?.generation else {
      let status = state.connection.status
      return Notice(text: status?.text ?? "Not connected.", isWorking: status?.isWorking == true)
    }
    if let problem = page.problem { return Notice(text: problem, offersTryAgain: true) }
    guard page.shown == nil || page.shownFrom != generation else { return nil }
    return Notice(text: page.shown == nil ? "Loading…" : "Loading again…", isWorking: true)
  }
}
