import Foundation

extension TypingLockFeature.Surroundings {
  init(_ projects: ProjectsFeature.State) {
    pass = projects.isOnScreen && projects.isAllowed ? projects.pass : nil
    macs = Dictionary(
      uniqueKeysWithValues: projects.macs.lazy.filter(\.mayBeTypedInto).map {
        ($0.id, TypingLockFeature.Mac(name: $0.mac.macName, endpoint: $0.mac.endpoint))
      })
    objections = projects.pullRequestObjections.merging(projects.sayObjections) { first, _ in first }
      .merging(projects.startObjections) { first, _ in first }
      .merging(projects.overFileObjections) { first, _ in first }
    guard let tab = projects.openTab, macs[tab.mac] != nil, let mac = projects.macs[id: tab.mac],
      mac.face(of: tab.tab) == .terminal, let session = mac.snapshot?.tab(tab.tab)?.runningSession
    else { return }
    shown = TypingLockFeature.Target(mac: tab.mac, session: session)
    isLive = mac.viewed == .tab(tab.tab) && mac.watchedSession == session && SessionContent(mac).isLive
  }
}

extension ProjectsFeature.State {
  fileprivate var pullRequestObjections: [TypingAction.ID: String] {
    let asked = pullRequests.requests.values.filter { $0.outcome == .asked }
    let objections = asked.compactMap { request in objection(to: request.ask).map { (request.id, $0) } }
    return Dictionary(uniqueKeysWithValues: objections)
  }
}

extension MacConnectionFeature.State {
  fileprivate var mayBeTypedInto: Bool {
    if case .stopped = phase { return false }
    return !isForgotten && !isHeldBack
  }
}
