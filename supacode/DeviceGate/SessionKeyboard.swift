import Darwin
import Foundation

nonisolated struct SessionKeyboard {
  let server: Int32
  private var printed = Data()

  init(socketPath: String) throws(DeviceGateRefusal) {
    guard let server = DeviceSessionWatch.connect(socketPath) else { throw .unknownTarget }
    self.server = server
  }

  func close() { Darwin.close(server) }

  func type(_ keys: Data) -> Bool { send(ZmxMessage(tag: ZmxMessage.Tag.send, payload: keys)) }

  /// zmx answers in the order it was asked, after what the session printed before. It drops what it has not read
  /// yet when a connection closes.
  func askForAnAnswer() -> Bool { send(ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data())) }

  /// Answered in the same order, with what the visible screen shows.
  func askForTheScreen(styled: Bool) -> Bool {
    send(ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data([styled ? 1 : 0]) + Data(count: 7)))
  }

  mutating func read() -> [ZmxMessage]? {
    guard let data = DeviceSessionWatch.read(server), !data.isEmpty else { return nil }
    printed.append(data)
    var messages: [ZmxMessage] = []
    while let message = ZmxMessage.next(&printed) { messages.append(message) }
    return messages
  }

  private func send(_ message: ZmxMessage) -> Bool { DeviceSessionWatch.write(message.encoded(), to: server) }
}
