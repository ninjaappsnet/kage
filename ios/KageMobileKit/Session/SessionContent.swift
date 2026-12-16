struct SessionContent: Equatable {
  struct Notice: Equatable {
    var text: String
    var isWorking = false
  }

  var title: String
  var isLive: Bool
  var hasScreen: Bool
  var notice: Notice?

  init(_ mac: MacConnectionFeature.State) {
    title = mac.viewedTab?.title ?? "Session"
    hasScreen = mac.screenFrom != nil
    isLive = mac.watch != nil && mac.screenFrom == mac.watch
    notice = isLive ? nil : Self.notice(mac)
  }

  private static func notice(_ mac: MacConnectionFeature.State) -> Notice {
    if mac.watchOver?.reason == .sessionEnded { return Notice(text: "This session has ended.") }
    guard mac.phase == .connected else {
      let status = ConnectionStatus(mac)
      return Notice(
        text: ["Not live.", status?.text].compactMap(\.self).joined(separator: " "),
        isWorking: status?.isWorking == true)
    }
    if mac.watch != nil || mac.snapshot == nil { return Notice(text: "Loading the screen…", isWorking: true) }
    guard mac.viewedTab?.runningSession != nil else {
      return Notice(text: "This tab has no running session on the Mac.")
    }
    return Notice(text: "Not live. The Mac couldn't show this session. Trying again…")
  }
}
