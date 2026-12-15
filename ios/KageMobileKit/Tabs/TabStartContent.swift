import Foundation

/// What the session view of a tab without a running session offers.
struct TabStartContent: Equatable {
  enum Phase: Equatable {
    case offered
    case starting
    case failed(String)
  }

  var macName: String
  var phase: Phase

  init(macName: String, phase: Phase) {
    self.macName = macName
    self.phase = phase
  }

  init?(_ mac: MacConnectionFeature.State, _ tabs: TabsState, tab id: MacSnapshot.Tab.ID) {
    guard mac.phase == .connected, let tab = mac.snapshot?.location(ofTab: id)?.tab, tab.isSessionRunning == false
    else { return nil }
    macName = mac.shownName
    switch tabs.starts[ProjectsFeature.OpenTab(mac: mac.id, tab: id)]?.phase {
    case nil: phase = .offered
    case .sending, .answered: phase = .starting
    case .failed(let reason): phase = .failed(reason)
    }
  }
}
