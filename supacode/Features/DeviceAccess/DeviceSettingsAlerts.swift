import ComposableArchitecture
import Foundation

extension AlertState where Action == DeviceSettingsFeature.Action.Alert {
  static func removeDevice(_ device: PairedDevice) -> AlertState {
    AlertState {
      TextState("Remove \(device.name)?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmRemove(device.id)) {
        TextState("Remove")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState("It loses access to this Mac at once, and its open connections end.")
    }
  }
}
