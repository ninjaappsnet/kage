import Darwin
import Foundation

nonisolated extension DeviceGate {
  /// Asks Kage itself, not through its CLI: only so can a refusal be told from an answer that got lost.
  func startClaude(
    _ worktreeID: String, _ tabID: UUID, _ accountID: String, _ kage: RunningKage, _ log: DeviceGateLog
  ) throws -> Int32 {
    let action = DeviceGateAction.startClaude.rawValue
    let request = try JSONSerialization.data(withJSONObject: [
      "query": "host-claude-tab", "action": "open", "worktreeID": DeviceGatePolicy.encoded(worktreeID),
      "tabID": tabID.uuidString, "accountID": accountID,
    ])
    guard SocketDiscovery.isAlive(kage.socket) else { return try unavailable(.kageNotRunning, log, action) }
    let response: Data
    do {
      response = try SocketClient.sendAndReceiveData(
        to: kage.socket, data: request, readTimeoutSeconds: CommandTimeout.readTimeoutSeconds(20))
    } catch SocketClient.Error.connectionFailed {
      return try unavailable(.kageNotRunning, log, action)
    }
    let reply = try JSONSerialization.jsonObject(with: response) as? [String: Any]
    if reply?["ok"] as? Bool == false, let reason = reply?["error"] as? String {
      try log.refused(DeviceGateRefusal.failed.rawValue, action: action)
      return fail(reason, Exit.refused)
    }
    guard let word = (reply?["data"] as? [[String: String]])?.first?["tab"],
      let phase = DeviceClaudeTab.Phase(rawValue: word)
    else { return fail(DeviceGateRefusal.kageUnreadable.message, Exit.failed) }
    try FileHandle.standardOutput.write(contentsOf: DeviceClaudeTab(tab: phase).line())
    return 0
  }

  func chatOfAStart(
    _ session: String, _ processID: pid_t?, _ lastRow: DeviceChatLastRow?, _ kage: RunningKage, _ log: DeviceGateLog
  ) throws -> Int32 {
    var shell = SessionShell(socketPath: sessionPath(session))
    let tab = session.dropFirst("supa-".count).uppercased()
    var search = DeviceClaudeSearch(
      find: { claude(in: session, reported: processID) },
      waiting: {
        ClaudeRequestSocket.ask(.list, at: kage.socket, ["surfaceID": tab], timeoutSeconds: 2)?["json"]
          .flatMap { try? DeviceClaudeRequestsWire.list(Data($0.utf8)) }?.waiting
      },
      shell: { shell.look() })
    var chat = DeviceChat(
      isRunning: { true }, lookup: ClaudeConversationLookup(sessionID: { nil }, find: { _ in .none }), home: homePath,
      lastRow: lastRow, input: STDIN_FILENO, output: STDOUT_FILENO,
      refused: {
        try log.refused(DeviceGateRefusal.unknownTarget.rawValue, action: DeviceGateAction.chat.rawValue)
      })
    chat.silence = silence
    switch try chat.wait(for: &search) ?? chat.run() {
    case .left, .ended: return 0
    case .malformed: throw DeviceGateRefusal.malformed
    }
  }
}
