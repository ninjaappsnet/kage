import Darwin
import Foundation

nonisolated struct HostGateClaudeRequests {
  typealias Kage = (ClaudeRequestQuery, [String: String]) -> [String: String]?

  var session: String
  var kage: Kage
  var claude: ClaudeStateWatch
  var listsCommands = false
  var listsChanges = false
  var tellsReasons = false
  var listsPlans = false
  var listsApprovals = false
  var input: Int32 = STDIN_FILENO
  var output: Int32 = STDOUT_FILENO
  var look: Int32 = 400
  var answerWithin: Int32 = 10_000
  var now: () -> ContinuousClock.Instant = { .now }
  var silence = DeviceConnectionSilence.never

  func serveList() throws {
    var params = ["surfaceID": try tab()]
    if listsCommands { params[ClaudeRequestQuery.withCommands] = "1" }
    if listsChanges { params[ClaudeRequestQuery.withChanges] = "1" }
    if tellsReasons { params[ClaudeRequestQuery.withReasons] = "1" }
    if listsPlans { params[ClaudeRequestQuery.withPlans] = "1" }
    if listsApprovals { params[ClaudeRequestQuery.withApprovals] = "1" }
    var lists = DeviceClaudeRequests()
    var claude = claude
    var silence = silence
    while true {
      guard let json = kage(.list, params)?["json"],
        let list = try? DeviceClaudeRequestsWire.list(Data(json.utf8))
      else { throw DeviceGateRefusal.kageNotRunning }
      let now = now()
      if let next = lists.next(list, stateSays: claude.stateSays(at: now), at: now) {
        try write(DeviceClaudeRequestsWire.line(next))
      }
      switch waitForInput(look, &silence) {
      case .nothing: continue
      case .closed: return
      case .bytes: throw DeviceGateRefusal.malformed
      }
    }
  }

  func takeAnswer() throws -> ClaudeAnswerReply {
    let tab = try tab()
    guard let line = readLine(), let answer = try? DeviceClaudeRequestsWire.answer(line),
      let json = String(data: try JSONEncoder().encode(answer), encoding: .utf8)
    else { throw DeviceGateRefusal.malformed }
    guard
      let reply = kage(.answer, ["surfaceID": tab, "answer": json])?["reply"]
        .flatMap(ClaudeAnswerReply.init(rawValue:))
    else { throw DeviceGateRefusal.failed }
    try write(DeviceClaudeRequestsWire.line(DeviceClaudeRequestsWire.Reply(reply: reply)))
    return reply
  }

  private func tab() throws -> String {
    guard session.hasPrefix(Self.tabSession),
      let tab = UUID(uuidString: String(session.dropFirst(Self.tabSession.count)))
    else { throw DeviceGateRefusal.malformed }
    return tab.uuidString
  }

  private static let tabSession = "supa-"

  private func write(_ data: Data) throws {
    try FileHandle(fileDescriptor: output, closeOnDealloc: false).write(contentsOf: data)
  }

  private enum Input { case nothing, closed, bytes }

  private func waitForInput(_ milliseconds: Int32, _ silence: inout DeviceConnectionSilence) -> Input {
    var look = [pollfd(fd: input, events: Int16(POLLIN), revents: 0)]
    guard let ready = silence.poll(&look, device: 0, upTo: milliseconds) else { return .closed }
    guard ready > 0 else { return .nothing }
    var byte: UInt8 = 0
    return read(input, &byte, 1) > 0 ? .bytes : .closed
  }

  private func readLine() -> Data? {
    var line = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while line.count <= DeviceClaudeRequestsWire.longestLine {
      var look = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
      guard poll(&look, 1, answerWithin) > 0 else { return nil }
      let count = read(input, &buffer, buffer.count)
      guard count > 0 else { return nil }
      line.append(contentsOf: buffer.prefix(count))
      if let end = line.firstIndex(of: UInt8(ascii: "\n")) {
        return end == line.count - 1 && end <= DeviceClaudeRequestsWire.longestLine ? line.prefix(end) : nil
      }
    }
    return nil
  }
}
