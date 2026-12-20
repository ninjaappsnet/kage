import Darwin
import Foundation

/// The way back to one waiting hook.
struct ClaudeHookConnection {
  var isThere: () -> Bool
  var answer: (ClaudeRequestAnswer) -> Void
  var close: () -> Void
}

extension ClaudeHookConnection {
  init(clientFD: Int32) {
    isThere = {
      var look = pollfd(fd: clientFD, events: Int16(POLLOUT), revents: 0)
      guard poll(&look, 1, 0) >= 0 else { return false }
      return look.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0
    }
    answer = { ClaudeRequestRuntime.reply($0, to: clientFD) }
    close = {
      shutdown(clientFD, SHUT_RDWR)
      Darwin.close(clientFD)
    }
  }
}
