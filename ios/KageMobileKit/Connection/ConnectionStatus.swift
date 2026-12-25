struct ConnectionStatus: Equatable {
  var text: String
  var isWorking = false
  var isStopped = false

  init?(_ mac: MacConnectionFeature.State) {
    switch mac.phase {
    case .idle where mac.isHeldBack: self.init(text: "Connecting…", isWorking: true)
    case .idle: self.init(text: "Not connected.")
    case .connecting: self.init(text: "Connecting…", isWorking: true)
    case .connected:
      if let problem = mac.snapshotProblem {
        self.init(text: problem)
      } else if mac.snapshot == nil {
        self.init(text: "Loading projects…", isWorking: true)
      } else {
        return nil
      }
    case .waiting: self.init(text: [mac.problem, "Trying again…"].compactMap(\.self).joined(separator: " "))
    case .stopped(let reason): self.init(text: reason.message, isStopped: true)
    }
  }

  init(text: String, isWorking: Bool = false, isStopped: Bool = false) {
    self.text = text
    self.isWorking = isWorking
    self.isStopped = isStopped
  }
}

extension MacConnectionFeature.StopReason {
  var message: String {
    switch self {
    case .hostIdentityChanged:
      "This Mac's identity changed, so Kage stopped connecting. If you replaced or reset it, forget it and pair again."
    case .notAccepted:
      "This Mac no longer accepts this device. If it was removed there, forget this Mac and pair again."
    case .keyUnusable: KageSSHError.keyUnusable.localizedDescription
    }
  }
}
