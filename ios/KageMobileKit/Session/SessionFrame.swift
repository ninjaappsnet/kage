import Foundation

enum SessionFrame: Equatable, Sendable {
  case screen(DeviceWatchScreen)
  case output(Data)
  case ended
}
