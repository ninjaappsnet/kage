import ComposableArchitecture
import SupacodeSettingsFeature
import SwiftUI

struct DeviceSettingsDebugTrigger: ViewModifier {
  let store: StoreOf<AppFeature>

  func body(content: Content) -> some View {
    #if DEBUG
      content
        .onAppear { RemoteKageFilesDebugCommands.shared.installIfRequested() }
        .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
          guard let command = RemoteKageFilesDebugCommands.shared.latest?.command, command.verb == "devices" else {
            return
          }
          switch command.argument {
          case "open":
            store.send(.settings(.setSelection(.devices)))
            store.send(.deviceSettings(.task))
          case "offer":
            store.send(.settings(.setSelection(.devices)))
            store.send(.deviceSettings(.pairingStarted(.success(Self.sampleOffer))))
          default:
            break
          }
        }
    #else
      content
    #endif
  }

  #if DEBUG
    private static let sampleOffer = DeviceAccessOffer(
      id: UUID(),
      inviteText: DevicePairingInvite(
        id: UUID(), key: Data(repeating: 7, count: 32), macName: "Sandbox Mac", user: "sandbox", port: 22,
        addresses: ["100.64.0.1", "sandbox.local"],
        hostKeys: ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHH"],
        expiresAt: Date(timeIntervalSinceNow: 300)
      ).text,
      expiresAt: Date(timeIntervalSinceNow: 300)
    )
  #endif
}
