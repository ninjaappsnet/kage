/// One `kage1 chat` channel: the frames the Mac sends about a tab's conversation, and the questions about it.
struct MacChat: Sendable {
  var frames: AsyncThrowingStream<DeviceChatFrame, any Error>
  var ask: @Sendable (DeviceChatAsk) -> Void
}
