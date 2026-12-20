extension ProjectsFeature.State {
  /// The file a line of the chat on screen names, for the Mac to look up.
  func file(_ path: String, namedBy line: ChatLine.ID) -> FilesFeature.NamedFile? {
    guard let tab = openTab, let mac = macs[id: tab.mac], let rows = mac.chat.rows,
      let session = mac.snapshot?.tab(tab.tab)?.runningSession
    else { return nil }
    let file = DeviceNamedFile(conversation: rows.conversation, entry: line, path: path)
    return FilesFeature.NamedFile(tab: tab, session: session, file: file)
  }
}
