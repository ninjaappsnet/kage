import Foundation

extension TypingLockFeature.Surroundings {
  init(_ projects: ProjectsFeature.State) {
    isOpen = projects.isOnScreen && projects.isAllowed
    macs = Dictionary(
      uniqueKeysWithValues: projects.macs.lazy.filter(\.mayBeTypedInto).map {
        ($0.id, TypingLockFeature.Mac(name: $0.mac.macName, endpoint: $0.mac.endpoint))
      })
    guard let tab = projects.openTab, macs[tab.mac] != nil, let mac = projects.macs[id: tab.mac],
      let session = mac.snapshot?.tab(tab.tab)?.runningSession
    else { return }
    shown = TypingLockFeature.Target(mac: tab.mac, session: session)
    isLive = mac.viewed == .tab(tab.tab) && mac.watchedSession == session && SessionContent(mac).isLive
  }
}

extension MacConnectionFeature.State {
  fileprivate var mayBeTypedInto: Bool {
    if case .stopped = phase { return false }
    return !isForgotten && !isHeldBack
  }
}
